import Foundation
import Vapor
import AsyncHTTPClient
import NIOCore
import NIOFileSystem
import OmFileIO

/**
 Expose database as S3 endpoint. This can be used to pull data from one server to another. It is used only internally to transfer data between Open-Meteo API nodes. Note: This is only a limited implementation and not fully compatible.
 After upload, the local cached file manager is updated as well to immediately reflect the file changes
 
 List example:
 `http://127.0.0.1:8080/?list-type=2&delimiter=/&prefix=data/cmc_gem_gdps/shortwave_radiation/&apikey=123`
 
 Download exmaple
 `http://127.0.0.1:8080/data/cmc_gem_gdps/shortwave_radiation/chunk_1430.om?apikey=123`
 
 If `S3_READ_CREDENTIALS` is set to "key1:secret1,key2:secret2" the list and download endpoints accept AWS SigV4 signed GET requests in addition to API keys.
 
 If `S3_UPLOAD_CREDENTIALS` is set to "key1:secret1,key2:secret2" the endpoints accepts file uploads using S3 multi part uploads. The upload is non standard, meaning that additional headers for the final file size must be set. E.g. AKIAIOSFODNN7EXAMPLE:wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY
 
 If `S3_UPLOAD_REPLICATION_SERVERS` is set to "s3://key1:secret1@server1.tld/,s3://key1:secret1@server2.tld/" all uploads are replicated to those servers. Servers are checked every couple of seconds. If offline, they are ignored. Also non standard S3 implementation. Used to replicate uploads to a fail-over server in realtime. If the server is available. This is a blocking operation.
 
 If `S3_UPLOAD_LAZY_SERVERS` is set to "s3://key1:secret1@server1.tld/,s3://key1:secret1@server2.tld/" all uploads are lazily replicated to those servers after the sync replication completed. Used to upload data to large S3 storage servers afterwards
 
 TODO:
 - API key integration with accounting (1 call = 1KB traffic)
 */
struct S3DataController: RouteCollection {
    static let syncApiKeys: [String.SubSequence] = Environment.get("API_SYNC_APIKEYS")?.split(separator: ",") ?? []
    static let multipartChunkSize = 8 * 1024 * 1024
    static let uploadIdRange = 1_000_000_000...Int.max
    static let uploadMaximumFileSize = 500 << 30 // 500GB
    
    let multipartHashes = S3MultipartHashes()
    let readCredentials: [UploadCredential]
    let uploadCredentials: [UploadCredential]
    
    init(readCredentials: [UploadCredential]? = nil, uploadCredentials: [UploadCredential]? = nil) {
        self.uploadCredentials = uploadCredentials ?? UploadCredential.loadFromEnvironment(key: "S3_UPLOAD_CREDENTIALS")
        self.readCredentials = readCredentials ?? UploadCredential.loadFromEnvironment(key: "S3_READ_CREDENTIALS") + self.uploadCredentials
    }
    
    func boot(routes: RoutesBuilder) throws {
        routes.on(.HEAD, [], use: self.headRoot)
        if !Self.syncApiKeys.isEmpty || !self.readCredentials.isEmpty {
            routes.get("", use: self.list)
            routes.get("index.html", use: self.index)
            routes.get("openmeteo", use: self.list)
            routes.get("openmeteo-local", use: self.list)
        }

        // JSON metadata is public even without credentials. Other downloads authenticate in get.
        for root in ["data", "data_run", "data_spatial"] {
            routes.on(.HEAD, [PathComponent(stringLiteral: root), .catchall], use: self.get)
            routes.on(.HEAD, ["openmeteo", PathComponent(stringLiteral: root), .catchall], use: self.get)
            routes.on(.HEAD, ["openmeteo-local", PathComponent(stringLiteral: root), .catchall], use: self.get)
            routes.get(PathComponent(stringLiteral: root), "**", use: self.get)
            routes.get("openmeteo", PathComponent(stringLiteral: root), "**", use: self.get)
            routes.get("openmeteo-local", PathComponent(stringLiteral: root), "**", use: self.get)
        }
        
        if !self.uploadCredentials.isEmpty {
            for root in ["data", "data_run", "data_spatial"] {
                routes.on(.PUT, [PathComponent(stringLiteral: root), .catchall], body: .collect(maxSize: "9mb"), use: self.putObject)
                routes.on(.POST, [PathComponent(stringLiteral: root), .catchall], body: .collect(maxSize: "9mb"), use: self.postObject)
                routes.on(.DELETE, [PathComponent(stringLiteral: root), .catchall], use: self.deleteObject)
            }
        }
    }
    
    struct DownloadParams: Codable {
        let apikey: String?
    }
    
    func headRoot(_ req: Request) throws -> HTTPStatus {
        return .ok
    }
    
    struct UploadCredential: Sendable, Hashable {
        let accessKey: String
        let secretKey: String
        
        init(accessKey: String, secretKey: String) {
            self.accessKey = accessKey
            self.secretKey = secretKey
        }
        
        static func loadFromEnvironment(key: String) -> [UploadCredential] {
            guard let raw = Environment.get(key) else {
                return []
            }
            return raw.split(separator: ",").map { entry in
                guard let parsed = parseCredential(String(entry)) else {
                    fatalError("Could not parse S3 credentials \(entry)")
                }
                return parsed
            }
        }
        
        private static func parseCredential(_ raw: String) -> UploadCredential? {
            if let split = raw.firstIndex(of: ":") {
                let key = String(raw[..<split])
                let secret = String(raw[raw.index(after: split)...])
                guard !key.isEmpty, !secret.isEmpty else { return nil }
                return UploadCredential(accessKey: key, secretKey: secret)
            }
            return nil
        }
    }
    
    /// List all files in a specified directory
    func list(_ req: Request) async throws -> Response {
        OmMetrics.requestsS3ApiTotal.add(1, ordering: .relaxed)
        guard OmMetrics.requestsRunning.load(ordering: .relaxed) <= RateLimiter.concurrencyLimitTotal else {
            OmMetrics.requestsServiceOverloadedTotal.add(1, ordering: .relaxed)
            throw RateLimitError.serviceOverloaded
        }
        let params = try req.query.decode(S3List.ListV2Query.self)
        let localOnly = req.url.path == "/openmeteo-local" || req.url.path == "/openmeteo-local/"
        if params.apikey != nil || req.headers.first(name: .authorization) != nil {
            try authorizeReadRequest(req: req, apikey: params.apikey)
            return try await params.makeResponse(localOnly: localOnly)
        } else {
            return try await req.withFreeApiRateLimiter() { _ in
                try validateAllowedReferer(req)
                return (1, try await params.makeResponse(localOnly: localOnly))
            }
        }
    }
    
    /// Serve static files
    func get(_ req: Request) async throws -> Response {
        OmMetrics.requestsS3ApiTotal.add(1, ordering: .relaxed)
        guard OmMetrics.requestsRunning.load(ordering: .relaxed) <= RateLimiter.concurrencyLimitTotal else {
            OmMetrics.requestsServiceOverloadedTotal.add(1, ordering: .relaxed)
            throw RateLimitError.serviceOverloaded
        }
        guard req.url.path.hasPrefix("/"), req.url.path.hasSuffix("/") == false, req.url.path.onlyContainsAlphanumericDashSlashDot else {
            throw S3ApiError.forbidden
        }
        let isJson = req.url.path.hasSuffix(".json")
        let localOnly = req.url.path.hasPrefix("/openmeteo-local/")
        
        let mediaType = isJson ? HTTPMediaType.json : .binary
        if req.headers.first(name: .host) == "data-spatial.open-meteo.com" {
            return try await req.withFreeApiRateLimiter(fn: { _ in
                try validateAllowedReferer(req)
                let path = String(req.url.path.dropFirst(1))
                guard path.hasPrefix("data_spatial/") else {
                    throw S3ApiError.forbidden
                }
                return (1, try await req.asyncStreamFile(path: path, localOnly: localOnly, mediaType: mediaType))
            })
        }
        let params = try req.query.decode(DownloadParams.self)
        let path = String(req.url.path.dropFirst(1).dropPrefix("openmeteo/").dropPrefix("openmeteo-local/"))

        // Temporary compatibility workaround: redirect legacy ICON metadata to the native models.
        let redirectPath: String?
        switch path {
        case "data/dwd_icon/static/meta.json":
            redirectPath = "data/dwd_icon_global_native/static/meta.json"
        case "data/dwd_icon_eu/static/meta.json":
            redirectPath = "data/dwd_icon_eu_native/static/meta.json"
        case "data/dwd_icon_d2/static/meta.json":
            redirectPath = "data/dwd_icon_d2_native/static/meta.json"
        case "data/dwd_icon_d2_15min/static/meta.json":
            redirectPath = "data/dwd_icon_d2_native_15min/static/meta.json"
        case "data/dwd_icon_eps/static/meta.json":
            redirectPath = "data/dwd_icon_global_eps_native/static/meta.json"
        case "data/dwd_icon_eu_eps/static/meta.json":
            redirectPath = "data/dwd_icon_eu_eps_native/static/meta.json"
        case "data/dwd_icon_d2_eps/static/meta.json":
            redirectPath = "data/dwd_icon_d2_eps_native/static/meta.json"
        case "data/dwd_icon_eps_ensemble_mean/static/meta.json":
            redirectPath = "data/dwd_icon_global_eps_native_ensemble_mean/static/meta.json"
        case "data/dwd_icon_eu_eps_ensemble_mean/static/meta.json":
            redirectPath = "data/dwd_icon_eu_eps_native_ensemble_mean/static/meta.json"
        case "data/dwd_icon_d2_eps_ensemble_mean/static/meta.json":
            redirectPath = "data/dwd_icon_d2_eps_native_ensemble_mean/static/meta.json"
        default:
            redirectPath = nil
        }
        
        if let redirectPath {
            var location = req.url
            location.path = String(req.url.path.dropLast(path.count)) + redirectPath
            return Response(status: .temporaryRedirect, headers: ["Location": location.string])
        }

        if !isJson {
            try authorizeReadRequest(req: req, apikey: params.apikey)
        }
        
        return try await req.asyncStreamFile(path: path, localOnly: localOnly, mediaType: mediaType)
    }
    
    func putObject(_ req: Request) async throws -> Response {
        guard let body = req.body.data else {
            throw S3ApiError.expectedBodyPayload
        }
        try verifyRequestSignature(req: req, body: body, isRead: false)
        struct Params: Codable {
            let uploadId: Int?
            let partNumber: Int?
        }
        let query = try req.query.decode(Params.self)
        if let uploadId = query.uploadId, let part = query.partNumber {
            guard Self.uploadIdRange.contains(uploadId) else {
                throw S3ApiError.invalidUploadId
            }
            guard part >= 1, part <= Self.uploadMaximumFileSize / Self.multipartChunkSize else {
                throw S3ApiError.invalidPartNumber
            }
            guard let absolutePath = resolveObjectPath(req.url.path) else {
                throw S3ApiError.forbidden
            }
            let hash = try await writeMultipartPart(absolutePath: absolutePath, uploadId: uploadId, partNumber: part, body: body)
            try await replicateMultipartPart(req: req, uploadId: uploadId, partNumber: part, body: body)
            return makeUploadPartResponse(hash: hash)
        }
        
        try await uploadSinglePut(req: req, body: body)
        return Response(status: .ok)
    }
    
    func postObject(_ req: Request) async throws -> Response {
        let body = req.body.data
        try verifyRequestSignature(req: req, body: body ?? ByteBuffer(), isRead: false)
        struct Params: Codable {
            let uploadId: Int?
            let partNumber: Int?
        }
        
        if req.url.query == "uploads" {
            let prepared = try await initiateMultipartUpload(req)
            let modifiedDate = try req.headers.getXAmzMetaMtime() ?? .now()
            try await replicateMultipartInitiate(req: req, uploadId: prepared.uploadId, fileSize: prepared.fileSize, lastModified: modifiedDate)
            return prepared.response
        }
        
        let query = try req.query.decode(Params.self)
        if let uploadId = query.uploadId, let part = query.partNumber {
            guard Self.uploadIdRange.contains(uploadId) else {
                throw S3ApiError.invalidUploadId
            }
            guard let body else {
                throw S3ApiError.expectedBodyPayload
            }
            guard part >= 1, part <= Self.uploadMaximumFileSize / Self.multipartChunkSize else {
                throw S3ApiError.invalidPartNumber
            }
            guard let absolutePath = resolveObjectPath(req.url.path) else {
                throw S3ApiError.forbidden
            }
            let hash = try await writeMultipartPart(absolutePath: absolutePath, uploadId: uploadId, partNumber: part, body: body)
            try await replicateMultipartPart(req: req, uploadId: uploadId, partNumber: part, body: body)
            return makeUploadPartResponse(hash: hash)
        }
        
        if let uploadId = query.uploadId {
            guard Self.uploadIdRange.contains(uploadId) else {
                throw S3ApiError.invalidUploadId
            }
            guard let absolutePath = resolveObjectPath(req.url.path) else {
                throw S3ApiError.forbidden
            }
            guard let body else {
                throw S3ApiError.expectedCompletionXMLBody
            }
            let modifiedDate = try req.headers.getXAmzMetaMtime() ?? .now()
            let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
            do {
                try await validateMultipartCompletionBody(filePath: tempPath, body: body)
            } catch let error as FileSystemError where error.code == .notFound {
                req.logger.warning("Multipart upload completion, but temp file is missing. Validating the destination file instead")
                try await validateAlreadyCompletedUpload(filePath: absolutePath, body: body)
                return Response(status: .ok)
            }
            try await replicateMultipartComplete(req: req, uploadId: uploadId, body: body, lastModified: modifiedDate)
            try await finalizeMultipartUpload(req: req, absolutePath: absolutePath, uploadId: uploadId, lastModified: modifiedDate)
            return Response(status: .ok)
        }
        
        throw S3ApiError.unsupportedPostOperation
    }
    
    func deleteObject(_ req: Request) async throws -> Response {
        try verifyRequestSignature(req: req, body: ByteBuffer(), isRead: false)
        struct Params: Codable {
            let uploadId: Int
        }
        let query = try req.query.decode(Params.self)
        let uploadId = query.uploadId
        guard Self.uploadIdRange.contains(uploadId) else {
            throw S3ApiError.invalidUploadId
        }
        guard let absolutePath = resolveObjectPath(req.url.path) else {
            throw S3ApiError.forbidden
        }
        let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
        _ = try await FileSystem.shared.removeItem(at: FilePath(tempPath))
        await multipartHashes.remove(filePath: tempPath)
        try await replicateAbort(req: req, uploadId: uploadId)
        return Response(status: .noContent)
    }
    
    private func uploadSinglePut(req: Request, body: ByteBuffer) async throws {
        guard let absolutePath = resolveObjectPath(req.url.path) else {
            throw S3ApiError.forbidden
        }
        let uploadId = Int.random(in: Self.uploadIdRange)
        let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
        
        try await ensureParentDirectoryExists(forFileAt: absolutePath)
        let modifiedDate = try await FileSystem.shared.withFileHandle(forWritingAt: FilePath(tempPath), options: .newFile(replaceExisting: true)) { handle in
            try await handle.resize(to: .bytes(Int64(body.readableBytes)))
            try await handle.write(contentsOf: body, toAbsoluteOffset: 0)
            
            let modifiedDate = try req.headers.getXAmzMetaMtime() ?? .now()
            let ts = FileInfo.Timespec(seconds: Int(modifiedDate.timeIntervalSince1970), nanoseconds: 0)
            try await handle.setLastDataModificationTime(to: ts)
            try await handle.synchronize()
            return modifiedDate
        }
        try await replicateSinglePut(req: req, body: body, lastModified: modifiedDate)
        try FileManager.default.moveFileOverwrite(from: tempPath, to: absolutePath)
        
        let path = req.url.path
        await OmFileSystemManager.instance.publishedFile(at: path.dropFirst())
        
        for queue in await lazyReplicationQueues(req) {
            await queue.upload(buffer: body, objectName: String(path.dropFirst(1)), contentType: req.headers.first(name: "content-type") ?? "application/octet-stream", lastModified: modifiedDate)
        }
    }
    
    private struct MultipartInitPrepared {
        let response: Response
        let absolutePath: String
        let uploadId: Int
        let fileSize: Int64
    }
    
    private func initiateMultipartUpload(_ req: Request) async throws -> MultipartInitPrepared {
        guard let absolutePath = resolveObjectPath(req.url.path) else {
            throw S3ApiError.forbidden
        }
        guard let fileSizeRaw = req.headers.first(name: "x-file-size"),
              let fileSize = Int64(fileSizeRaw), fileSize >= 0, fileSize <= Self.uploadMaximumFileSize else {
            throw S3ApiError.missingOrInvalidFileSizeHeader
        }
        let uploadId: Int
        if let customUploadId = req.headers.first(name: "x-upload-id") {
            guard let id = Int(customUploadId), Self.uploadIdRange.contains(id) else {
                throw S3ApiError.invalidUploadId
            }
            uploadId = id
        } else {
            uploadId = Int.random(in: Self.uploadIdRange)
        }
        
        let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
        try await ensureParentDirectoryExists(forFileAt: absolutePath)
        _ = try await FileSystem.shared.withFileHandle(forWritingAt: FilePath(tempPath), options: .newFile(replaceExisting: true)) { handle in
            try await handle.resize(to: .bytes(fileSize))
        }
        
        await multipartHashes.remove(filePath: tempPath)
        let responseBody = """
        <?xml version=\"1.0\" encoding=\"UTF-8\"?>
        <InitiateMultipartUploadResult xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\">
            <Bucket>openmeteo</Bucket>
            <Key>\(req.url.path)</Key>
            <UploadId>\(uploadId)</UploadId>
        </InitiateMultipartUploadResult>
        """
        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/xml")
        return MultipartInitPrepared(
            response: Response(status: .ok, headers: headers, body: .init(string: responseBody)),
            absolutePath: absolutePath,
            uploadId: uploadId,
            fileSize: fileSize
        )
    }
    
    private func writeMultipartPart(absolutePath: String, uploadId: Int, partNumber: Int, body: ByteBuffer) async throws -> String {
        guard body.readableBytes <= Self.multipartChunkSize else {
            throw S3ApiError.chunkSizeExceeds8MB
        }
        let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
        let expectedParts: Int
        do {
            expectedParts = try await FileSystem.shared.withFileHandle(forWritingAt: FilePath(tempPath), options: .modifyFile(createIfNecessary: false)) { handle in
                let tempInfo = try await handle.fileHandle.info()

                let offset = Int64(partNumber - 1) * Int64(Self.multipartChunkSize)
                let numParts = (Int(tempInfo.size) + Self.multipartChunkSize - 1) / Self.multipartChunkSize
                let isLastPart = partNumber == numParts
                guard isLastPart || body.readableBytes == Self.multipartChunkSize else {
                    throw S3ApiError.partSizeNotChunkSize
                }
                guard offset + Int64(body.readableBytes) <= tempInfo.size else {
                    throw S3ApiError.partExceedsAllocatedFileSize
                }
                try await handle.write(contentsOf: body, toAbsoluteOffset: offset)
                try await handle.synchronize()
                return numParts
            }
        } catch let error as FileSystemError where error.code == .notFound {
            throw S3ApiError.noSuchUpload
        }
        let hash = body.readableBytesView.sha256Hex
        await multipartHashes.record(filePath: tempPath, partNumber: partNumber, expectedParts: expectedParts, hash: hash)
        return hash
    }
    
    private func validateAlreadyCompletedUpload(filePath: String, body: ByteBuffer) async throws {
        do {
            try await validateMultipartCompletionBody(filePath: filePath, body: body)
        } catch S3ApiError.multipartPartHashMismatch, S3ApiError.invalidNumberOfParts {
            throw S3ApiError.noSuchUpload
        } catch let error as FileSystemError where error.code == .notFound {
            throw S3ApiError.noSuchUpload
        }
    }

    private func validateMultipartCompletionBody(filePath: String, body: ByteBuffer) async throws {
        guard let completionXML = body.getString(at: body.readerIndex, length: body.readableBytes) else {
            throw S3ApiError.couldNotDecodeCompletionXML
        }
        let parts = try parseMultipartCompleteXML(completionXML)
        
        _ = try await FileSystem.shared.withFileHandle(forReadingAt: FilePath(filePath)) { handle in
            let fileSize = try await handle.getFileSize()
            guard fileSize > 0 else {
                if !parts.isEmpty {
                    guard parts.count == 1, parts[0].partNumber == 1 else {
                        throw S3ApiError.invalidNumberOfParts
                    }
                    guard parts[0].etagSha256.caseInsensitiveCompare(AWSSigner.emptyPayloadHash) == .orderedSame else {
                        throw S3ApiError.multipartPartHashMismatch
                    }
                }
                return
            }
            let expectedParts = Int((fileSize + Int64(Self.multipartChunkSize) - 1) / Int64(Self.multipartChunkSize))
            guard parts.count == expectedParts else {
                throw S3ApiError.invalidNumberOfParts
            }
            for (index, part) in parts.enumerated() {
                guard part.partNumber == index + 1 else {
                    throw S3ApiError.nonContiguousPartNumbers
                }
            }
            let cached = await multipartHashes.hashes(filePath: filePath)
            if cached.count == expectedParts && cached.allSatisfy({ !$0.isEmpty }) {
                for part in parts {
                    guard part.etagSha256.caseInsensitiveCompare(cached[part.partNumber - 1]) == .orderedSame else {
                        throw S3ApiError.multipartPartHashMismatch
                    }
                }
                return
            }
            var partIndex = 0
            for try await chunk in handle.readChunks(chunkLength: .bytes(Int64(Self.multipartChunkSize))) {
                guard partIndex < parts.count else {
                    throw S3ApiError.invalidNumberOfParts
                }
                let part = parts[partIndex]
                guard part.partNumber == partIndex + 1 else {
                    throw S3ApiError.nonContiguousPartNumbers
                }
                let actualHash = chunk.readableBytesView.sha256Hex
                guard part.etagSha256.caseInsensitiveCompare(actualHash) == .orderedSame else {
                    throw S3ApiError.multipartPartHashMismatch
                }
                partIndex += 1
            }
            
            guard partIndex == parts.count else {
                throw S3ApiError.invalidNumberOfParts
            }
        }
    }
    
    private func finalizeMultipartUpload(req: Request, absolutePath: String, uploadId: Int, lastModified: Timestamp) async throws {
        let tempPath = tempUploadPath(finalPath: absolutePath, uploadId: uploadId)
        try await FileSystem.shared.withFileHandle(forWritingAt: FilePath(tempPath), options: .modifyFile(createIfNecessary: false)) { handle in
            let ts = FileInfo.Timespec(seconds: Int(lastModified.timeIntervalSince1970), nanoseconds: 0)
            try await handle.setLastDataModificationTime(to: ts)
        }
        try FileManager.default.moveFileOverwrite(from: tempPath, to: absolutePath)
        await multipartHashes.remove(filePath: tempPath)
        
        let path = req.url.path
        await OmFileSystemManager.instance.publishedFile(at: path.dropFirst())
        
        let queues = await lazyReplicationQueues(req)
        guard !queues.isEmpty else { return }
        let handle = try Foundation.FileHandle(forReadingFrom: URL(fileURLWithPath: absolutePath))
        for queue in queues {
            let session = queue.startMultiPartUploads()
            await session.uploadMultipart(data: handle, objectName: String(path.dropFirst(1)), lastModified: lastModified)
            await queue.finishMultiPartUploads(session)
        }
    }
    
    private func parseMultipartCompleteXML(_ xml: String) throws -> [(partNumber: Int, etagSha256: Substring)] {
        guard let root = xml.xmlFirst("CompleteMultipartUpload") else {
            throw S3ApiError.invalidCompletionXML
        }
        return try root.xmlSection("Part").map { partSection in
            guard let partNumberString = partSection.xmlFirst("PartNumber"),
                  let etag = partSection.xmlFirst("ETag"),
                  let partNumber = Int(partNumberString), partNumber >= 1,
                  !etag.isEmpty else {
                throw S3ApiError.invalidCompletionXMLPart
            }
            return (partNumber, etag.trimmingQuotes())
        }
    }
    
    private func makeUploadPartResponse(hash: String) -> Response {
        var headers = HTTPHeaders()
        headers.add(name: "ETag", value: hash)
        return Response(status: .ok, headers: headers)
    }
    
    private func authorizeReadRequest(req: Request, apikey: String?) throws {
        if let apikey, Self.syncApiKeys.contains(where: { $0 == apikey }) {
            return
        }
        guard !self.readCredentials.isEmpty else {
            throw S3ApiError.invalidApiKey
        }
        try verifyRequestSignature(req: req, body: ByteBuffer(), isRead: true)
    }

    private func validateAllowedReferer(_ req: Request) throws {
        guard let host = req.getRefererHost() else {
            throw S3ApiError.forbidden
        }
        guard host == "localhost" || host == "open-meteo.com" || host.hasSuffix(".open-meteo.com") || host == "drizz.li" || host.hasSuffix(".maps-5aj.pages.dev") || host.hasSuffix("maps.info-427.workers.dev") else {
            throw S3ApiError.forbidden
        }
    }
    
    private func verifyRequestSignature(req: Request, body: ByteBuffer, isRead: Bool) throws {
        let credentials = isRead ? self.readCredentials : self.uploadCredentials
        guard !credentials.isEmpty else {
            throw isRead ? S3ApiError.missingReadCredentials : S3ApiError.missingUploadCredentials
        }
        if let contentLength = req.headers.first(name: .contentLength) {
            guard let expectedBodySize = Int(contentLength), expectedBodySize == body.readableBytes else {
                throw S3ApiError.incompleteBodyPayload(expected: Int(contentLength), actual: body.readableBytes)
            }
        }
        let payloadHash = body.readableBytesView.sha256Hex
        let host = req.headers.first(name: .host) ?? req.headers.first(name: "Host")
        guard let host else {
            throw S3ApiError.missingHostHeader
        }
        let canonicalURL = "\(req.scheme)://\(host)\(req.url.string)"
        
        for credentials in credentials {
            let signer = AWSSigner(accessKey: credentials.accessKey, secretKey: credentials.secretKey, region: "us-west-2", service: "s3")
            do {
                try signer.verify(url: canonicalURL, method: req.method, headers: req.headers, payloadHashSha256: payloadHash)
                return
            } catch AWSSigner.SigningError.invalidAccessKey {
                continue
            }
        }
        throw S3ApiError.unknownAccessKey
    }
    
    private func ensureParentDirectoryExists(forFileAt path: String) async throws {
        let parent = path.removeLastPathComponent()
        try await FileSystem.shared.createDirectory(at: FilePath(String(parent)), withIntermediateDirectories: true)
    }
    
    private func activeReplicationServers(_ req: Request) async -> [S3BucketEndpoint] {
        if req.headers.first(name: "x-replication") == "false" {
            return []
        }
        return await req.application.s3UploadReplicationServer.activeServers()
    }
    
    private func lazyReplicationQueues(_ req: Request) async -> [S3UploadQueue] {
        /// Do not lazy replicate data_spatial to backend storage
        guard req.url.path.hasPrefix("/data_spatial") == false else {
            return []
        }
        if req.headers.first(name: "x-replication") == "false" {
            return []
        }
        guard let servers = Environment.get("S3_UPLOAD_LAZY_SERVERS") else {
            return []
        }
        return await req.application.s3SyncManager.getQueues(buckets: servers)
    }
    
    private func replicateSinglePut(req: Request, body: ByteBuffer, lastModified: Timestamp) async throws {
        let servers = await activeReplicationServers(req)
        if servers.isEmpty { return }
        guard let bodyHash = req.headers.first(name: "x-amz-content-sha256") else {
            throw S3ApiError.missingSha256HashHeader
        }
        try await servers.foreachConcurrent(nConcurrent: 4) { server in
            var request = HTTPClientRequest(url: server.uploadURL(remotePath: "\(req.url.path.dropFirst(1))"))
            request.method = .PUT
            request.body = .bytes(body)
            request.headers.add(name: "x-amz-content-sha256", value: bodyHash)
            request.headers.add(name: "x-replication", value: "false")
            if let contentType = req.headers.first(name: .contentType) {
                request.headers.add(name: .contentType, value: contentType)
            }
            request.headers.add(name: "x-amz-meta-mtime", value: "\(lastModified.timeIntervalSince1970)")
            _ = try await req.application.dedicatedHttpClient.executeRetry(request, logger: req.logger, deadline: .minutes(5), timeoutPerRequest: .seconds(60))
        }
    }
    
    private func replicateMultipartInitiate(req: Request, uploadId: Int, fileSize: Int64, lastModified: Timestamp) async throws {
        let servers = await activeReplicationServers(req)
        if servers.isEmpty { return }
        try await servers.foreachConcurrent(nConcurrent: 4) { server in
            var request = HTTPClientRequest(url: server.uploadURL(remotePath: "\(req.url.path.dropFirst(1))?uploads"))
            request.method = .POST
            request.headers.add(name: "x-amz-content-sha256", value: AWSSigner.emptyPayloadHash)
            request.headers.add(name: "x-amz-meta-mtime", value: "\(lastModified.timeIntervalSince1970)")
            request.headers.add(name: "x-replication", value: "false")
            request.headers.add(name: "x-upload-id", value: "\(uploadId)")
            request.headers.add(name: "x-file-size", value: "\(fileSize)")
            _ = try await req.application.dedicatedHttpClient.executeRetry(request, logger: req.logger, deadline: .minutes(2), timeoutPerRequest: .seconds(5))
        }
    }
    
    /// Preserve a sibling's missing-session response across the forwarding hop.
    func forwardMultipartRequest(_ request: HTTPClientRequest, req: Request, deadline: Date, timeout: TimeAmount) async throws {
        do {
            _ = try await req.application.dedicatedHttpClient.executeRetry(request, logger: req.logger, deadline: deadline, timeoutPerRequest: timeout)
        } catch CurlErrorNonRetry.other(.gone) {
            throw S3ApiError.noSuchUpload
        }
    }

    private func replicateMultipartPart(req: Request, uploadId: Int, partNumber: Int, body: ByteBuffer) async throws {
        let servers = await activeReplicationServers(req)
        if servers.isEmpty { return }
        guard let bodyHash = req.headers.first(name: "x-amz-content-sha256") else {
            throw S3ApiError.missingSha256HashHeader
        }
        try await servers.foreachConcurrent(nConcurrent: 4) { server in
            var request = HTTPClientRequest(url: server.uploadURL(remotePath: "\(req.url.path.dropFirst(1))?partNumber=\(partNumber)&uploadId=\(uploadId)"))
            request.method = .PUT
            request.body = .bytes(body)
            request.headers.add(name: "x-amz-content-sha256", value: bodyHash)
            request.headers.add(name: "x-replication", value: "false")
            try await forwardMultipartRequest(request, req: req, deadline: .minutes(5), timeout: .seconds(60))
        }
    }
    
    private func replicateMultipartComplete(req: Request, uploadId: Int, body: ByteBuffer, lastModified: Timestamp) async throws {
        let servers = await activeReplicationServers(req)
        if servers.isEmpty { return }
        guard let bodyHash = req.headers.first(name: "x-amz-content-sha256") else {
            throw S3ApiError.missingSha256HashHeader
        }
        //let bodyLength = body.readableBytes
        try await servers.foreachConcurrent(nConcurrent: 4) { server in
            var request = HTTPClientRequest(url: server.uploadURL(remotePath: "\(req.url.path.dropFirst(1))?uploadId=\(uploadId)"))
            request.method = .POST
            request.body = .bytes(body)
            request.headers.add(name: "x-amz-content-sha256", value: bodyHash)
            request.headers.add(name: "x-replication", value: "false")
            request.headers.add(name: .contentType, value: "application/xml")
            request.headers.add(name: "x-om-meta-mtime", value: "\(lastModified.timeIntervalSince1970)")
            try await forwardMultipartRequest(request, req: req, deadline: .minutes(2), timeout: .seconds(5))
        }
    }
    
    private func replicateAbort(req: Request, uploadId: Int) async throws {
        let servers = await activeReplicationServers(req)
        if servers.isEmpty { return }
        try await servers.foreachConcurrent(nConcurrent: 4) { server in
            var request = HTTPClientRequest(url: server.uploadURL(remotePath: "\(req.url.path.dropFirst(1))?uploadId=\(uploadId)"))
            request.method = .DELETE
            request.headers.add(name: "x-amz-content-sha256", value: AWSSigner.emptyPayloadHash)
            request.headers.add(name: "x-replication", value: "false")
            _ = try await req.application.dedicatedHttpClient.executeRetry(request, logger: req.logger, deadline: .minutes(2), timeoutPerRequest: .seconds(5))
        }
    }
    
    private func tempUploadPath(finalPath: String, uploadId: Int) -> String {
        return "\(finalPath).\(uploadId)~"
    }
    
    /// Get absolute object path for local storage
    private func resolveObjectPath(_ path: String) -> String? {
        guard !path.isEmpty,
              path.first == "/",
              path.last != "/",
              !path.contains(".."),
              !path.contains("//"),
              path.onlyContainsAlphanumericDashSlashDot else {
            return nil
        }
        let directory: Substring
        if path.starts(with: "/data/") {
            if path.hasSuffix(".om"), let slash = path.lastIndex(of: "/"), !path[..<slash].hasSuffix("/static") {
                let stem = path[path.index(after: slash)...].dropLast(3)
                if stem.hasPrefix("chunk_") || stem.hasPrefix("year_") {
                    guard let separator = stem.firstIndex(of: "_"),
                          OpenMeteoFileTree.VariableDirectory.parseIndex(stem[stem.index(after: separator)...]) != nil else { return nil }
                }
            }
            directory = OpenMeteo.dataDirectory.dropLast("/data/".count)
        } else if path.starts(with: "/data_run/") {
            directory = (OpenMeteo.dataRunDirectory ?? OpenMeteo.dataDirectory.replacingLastPathComponent(with: "data_run")).dropLast("/data_run/".count)
        } else if path.starts(with: "/data_spatial/") {
            directory = (OpenMeteo.dataSpatialDirectory ?? OpenMeteo.dataDirectory.replacingLastPathComponent(with: "data_spatial")).dropLast("/data_spatial/".count)
        } else {
            return nil
        }
        return "\(directory)\(path)"
    }
}

extension Request {
    /// Get the `Referer` header and extract the hostname if available
    func getRefererHost() -> Substring? {
        guard let referer = headers.first(name: .referer) else {
            return nil
        }
        guard let schemeRange = referer.rangeFast(of: "http://") ?? referer.rangeFast(of: "https://") else {
            return nil
        }
        let hostStart = schemeRange.upperBound
        guard hostStart < referer.endIndex else {
            return nil
        }
        let hostEnd = referer[hostStart...].firstIndex(where: { $0 == "/" || $0 == ":" }) ?? referer.endIndex
        guard hostStart < hostEnd else {
            return nil
        }
        return referer[hostStart..<hostEnd]
    }
}

extension S3List.ListV2Query {
    func makeResponse(localOnly: Bool) async throws -> Response {
        let path = self.prefix
        guard self.list_type == 2, self.delimiter == "/", path.hasPrefix("/") == false, (path == "" || path.hasSuffix("/") == true), path.onlyContainsAlphanumericDashSlashDot else {
            throw S3ApiError.forbidden
        }
        let directory = try await OmFileSystemManager.instance.getDirectoryContents(path: path, localOnly: localOnly)
        // eTag uses "timestamp-filesize" for local files
        let filesXml = directory.files.map { (name, attr) in
            let eTag = "\(Int(attr.0.timeIntervalSince1970))-\(attr.1)"
            return """
            <Contents>
                <Key>\(path)\(name)</Key>
                <LastModified>\(attr.0.s3ListXmlDateFormat)</LastModified>
                <Size>\(attr.1)</Size>
                <ETag>&quot;\(eTag)&quot;</ETag>
                <StorageClass>STANDARD</StorageClass>
            </Contents>
            """
        }.joined(separator: "\n")
        
        let directoriesXml = directory.directories.map {
            """
            <CommonPrefixes>
            <Prefix>\(path)\($0)/</Prefix>
            </CommonPrefixes>
            """
        }.joined(separator: "\n")
        
        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/xml")
        return Response(status: .ok, headers: headers, body: .init(string: """
        <?xml version="1.0" encoding="UTF-8"?>
        <ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
            <Name>openmeteo</Name>
            <Prefix>\(path)</Prefix>
            <KeyCount>\(directory.directories.count + directory.files.count)</KeyCount>
            <MaxKeys>1000</MaxKeys>
            <Delimiter>/</Delimiter>
            <IsTruncated>false</IsTruncated>
            \(directoriesXml)
            \(filesXml)
        </ListBucketResult>
        """))
    }
}

enum S3ApiError: AbortError, Equatable {
    case invalidApiKey
    case forbidden
    case expectedBodyPayload
    case incompleteBodyPayload(expected: Int?, actual: Int)
    case invalidUploadId
    case noSuchUpload
    case invalidPartNumber
    case expectedCompletionXMLBody
    case unsupportedPostOperation
    case missingOrInvalidFileSizeHeader
    case chunkSizeExceeds8MB
    case partExceedsAllocatedFileSize
    case partSizeNotChunkSize
    case couldNotDecodeCompletionXML
    case invalidNumberOfParts
    case nonContiguousPartNumbers
    case multipartPartHashMismatch
    case invalidCompletionXML
    case invalidCompletionXMLPart
    case missingReadCredentials
    case missingUploadCredentials
    case missingHostHeader
    case missingSha256HashHeader
    case invalidRequestSignature
    case unknownAccessKey
    case invalidXAmzMetaMtimeHeaderValue
    
    var status: NIOHTTP1.HTTPResponseStatus {
        switch self {
        case .noSuchUpload:
            return .gone
        case .invalidApiKey:
            return .unauthorized
        case .forbidden:
            return .forbidden
        case .missingReadCredentials, .missingUploadCredentials:
            return .serviceUnavailable
        case .missingHostHeader, .invalidRequestSignature, .unknownAccessKey:
            return .unauthorized
        case .incompleteBodyPayload:
            return .requestTimeout
        default:
            return .badRequest
        }
    }
    
    var reason: String {
        switch self {
        case .invalidApiKey:
            return "Invalid API key"
        case .forbidden:
            return "Forbidden"
        case .expectedBodyPayload:
            return "Expected body payload"
        case .incompleteBodyPayload(let expected, let actual):
            let expectedDescription = expected.map(String.init) ?? "a valid Content-Length"
            return "Incomplete body payload: expected \(expectedDescription) bytes, received \(actual)"
        case .noSuchUpload:
            return "NoSuchUpload"
        case .invalidUploadId:
            return "Invalid uploadId"
        case .invalidPartNumber:
            return "Invalid partNumber"
        case .expectedCompletionXMLBody:
            return "Expected completion XML body"
        case .unsupportedPostOperation:
            return "Unsupported POST operation"
        case .missingOrInvalidFileSizeHeader:
            return "Missing or invalid x-file-size header"
        case .chunkSizeExceeds8MB:
            return "Chunk size exceeds 8MB"
        case .partExceedsAllocatedFileSize:
            return "Part exceeds allocated file size"
        case .partSizeNotChunkSize:
            return "Part size must be equal to chunk size"
        case .couldNotDecodeCompletionXML:
            return "Could not decode completion XML"
        case .invalidNumberOfParts:
            return "Invalid number of parts"
        case .nonContiguousPartNumbers:
            return "Part numbers must be contiguous and start at 1"
        case .multipartPartHashMismatch:
            return "Multipart part hash mismatch"
        case .invalidCompletionXML:
            return "Invalid completion XML"
        case .invalidCompletionXMLPart:
            return "Invalid completion XML part"
        case .missingReadCredentials:
            return "No read credentials configured"
        case .missingUploadCredentials:
            return "No upload credentials configured"
        case .missingHostHeader:
            return "Missing Host header"
        case .missingSha256HashHeader:
            return "Missing SHA256 hash header"
        case .invalidRequestSignature:
            return "Invalid request signature"
        case .unknownAccessKey:
            return "Unknown access key"
        case .invalidXAmzMetaMtimeHeaderValue:
            return "Invalid x-amz-meta-mtime header value"
        }
    }
}

extension StringProtocol {
    func trimmingWhitespace() -> Self.SubSequence {
        var start = startIndex
        while start < endIndex && self[start].isWhitespace {
            formIndex(after: &start)
        }
        var end = endIndex
        while end > start {
            let before = index(before: end)
            if !self[before].isWhitespace {
                break
            }
            end = before
        }
        return self[start..<end]
    }
    
    func trimmingQuotes() -> Self.SubSequence {
        var start = startIndex
        while start < endIndex && self[start] == "\"" {
            formIndex(after: &start)
        }
        var end = endIndex
        while end > start {
            let before = index(before: end)
            if self[before] != "\"" {
                break
            }
            end = before
        }
        return self[start..<end]
    }
}

extension String {
    /// Only contains A-Z, a-z, 0-9, _, and -
    var onlyContainsAlphanumericAndDash: Bool {
        for byte in self.utf8 {
            let isUpperAZ = byte >= 65 && byte <= 90
            let isLowerAZ = byte >= 97 && byte <= 122
            let isDigit = byte >= 48 && byte <= 57
            let isAllowedSymbol = byte == 95 || byte == 45 // _ or -
            guard isUpperAZ || isLowerAZ || isDigit || isAllowedSymbol else {
                return false
            }
        }
        return true
    }
    
    /// Only contains A-Z, a-z, 0-9, _, -  / and .
    var onlyContainsAlphanumericDashSlashDot: Bool {
        for byte in self.utf8 {
            let isUpperAZ = byte >= 65 && byte <= 90
            let isLowerAZ = byte >= 97 && byte <= 122
            let isDigit = byte >= 48 && byte <= 57
            let isAllowedSymbol = byte == 95 || byte == 45 || byte == 47 || byte == 46 // _ or - or / or .
            guard isUpperAZ || isLowerAZ || isDigit || isAllowedSymbol else {
                return false
            }
        }
        return true
    }
    
    func removeLastPathComponent() -> Substring {
        let baseEnd = self.hasSuffix("/") ? self.index(before: self.endIndex) : self.endIndex
        guard let slashPos = self[..<baseEnd].lastIndex(of: "/") else {
            return Substring(self)
        }
        return self[..<slashPos]
    }
    
    func replacingLastPathComponent(with component: String) -> String {
        return "\(self.removeLastPathComponent())/\(component)/"
    }
    
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

extension StringProtocol {
    func dropPrefix(_ prefix: String) -> some StringProtocol {
        if self.starts(with: prefix) {
            return self.dropFirst(prefix.count)
        }
        return self[...]
    }
}

extension Request {
    /// Resolve a source before creating the response. Only this preparation phase may
    /// reopen a stale local file or fall back to remote storage; the body never restarts.
    func asyncStreamFile(
        path: String,
        localOnly: Bool,
        fileSystem: OmFileSystemManager = .instance,
        chunkSize: Int = NonBlockingFileIO.defaultChunkSize,
        mediaType: HTTPMediaType,
        onCompleted: @escaping @Sendable (Result<Void, Error>) async throws -> () = { _ in }
    ) async throws -> Response {
        let response = try await fileSystem.withFile(at: path, localOnly: localOnly) { file in
            try await localFileStreamResponse(file, chunkSize: chunkSize, mediaType: mediaType, onCompleted: onCompleted)
        } remote: { file in
            let client = await file.file.makeCachedClient(context: file.context)
            let cached = OmReaderBlockCache(backend: client, cache: OpenMeteo.dataBlockCache, cacheKey: client.cacheKey)
            let size = Int64(client.count)
            return try fileStreamResponse(size: size, modificationTimestamp: client.lastModified,
                                          mediaType: mediaType, onCompleted: onCompleted) { stream, offset, byteCount in
                let end = offset + Int64(byteCount)
                for block in offset / Int64(chunkSize)..<end.divideRoundedUp(divisor: Int64(chunkSize)) {
                    let blockStart = block * Int64(chunkSize)
                    let blockEnd = min(size, (block + 1) * Int64(chunkSize))
                    let readOffset = max(offset, blockStart)
                    let readEnd = min(end, blockEnd)
                    let chunk = try await cached.getByteBuffer(offset: Int(readOffset), count: Int(readEnd - readOffset))
                    try await stream.writeBuffer(chunk)
                }
            }
        }
        guard let response else { throw Abort(.notFound) }
        return response
    }

    private func localFileStreamResponse(
        _ file: OmLocalFile,
        chunkSize: Int,
        mediaType: HTTPMediaType,
        onCompleted: @escaping @Sendable (Result<Void, Error>) async throws -> ()
    ) async throws -> Response {
        let opened = try await file.openWithMetadata()
        return try fileStreamResponse(size: opened.size, modificationTimestamp: opened.modificationTimestamp,
                                      mediaType: mediaType, onCompleted: onCompleted) { stream, offset, byteCount in
            let chunks = opened.fd.readChunks(in: offset..<(offset + Int64(byteCount)), chunkLength: .bytes(Int64(chunkSize)))
            for try await chunk in chunks {
                try await stream.writeBuffer(chunk)
            }
        }
    }

    /// The source and headers are fixed before the body runs. Failures terminate the stream
    /// without appending diagnostic text to binary file contents or switching sources.
    private func fileStreamResponse(
        size: Int64,
        modificationTimestamp: Timestamp,
        mediaType: HTTPMediaType,
        onCompleted: @escaping @Sendable (Result<Void, Error>) async throws -> (),
        writeBody: @escaping @Sendable (AsyncBodyStreamWriter, Int64, Int) async throws -> Void
    ) throws -> Response {
        let request = self
        let contentRange: HTTPHeaders.Range?
        if let rangeFromHeaders = request.headers.range {
            if rangeFromHeaders.unit == .bytes && rangeFromHeaders.ranges.count == 1 {
                contentRange = rangeFromHeaders
            } else {
                contentRange = nil
            }
        } else if request.headers.contains(name: .range) {
            // Range header was supplied but could not be parsed i.e. it was invalid
            request.logger.debug("Range header was provided in request but was invalid")
            throw Abort(.badRequest)
        } else {
            contentRange = nil
        }

        // Generate ETag value, "last modified date in epoch time" + "-" + "file size"
        let eTag = "\"\(modificationTimestamp.timeIntervalSince1970)-\(size)\""
        
        // Create empty headers array.
        var headers: HTTPHeaders = [:]

        // Respond with lastModified header
        headers.replaceOrAdd(name: .lastModified, value: modificationTimestamp.lastModifiedHttpDateFormat)

        headers.replaceOrAdd(name: .eTag, value: eTag)
        headers.contentType = mediaType
        
        /// Disable response compression for HEAD requests, content range and non JSON request
        if self.method == .HEAD || contentRange != nil || mediaType != .json {
            headers.responseCompression = .disable
        }

        // Check if file has been cached already and return NotModified response if the etags match
        if eTag == request.headers.first(name: .ifNoneMatch) {
            // Per RFC 9110 here: https://www.rfc-editor.org/rfc/rfc9110.html#status.304
            // and here: https://www.rfc-editor.org/rfc/rfc9110.html#name-content-encoding
            // A 304 response MUST include the ETag header and a Content-Length header matching what the original resource's content length would have been were this a 200 response.
            headers.replaceOrAdd(name: .contentLength, value: size.description)
            return Response(status: .notModified, version: .http1_1, headersNoUpdate: headers, body: .empty)
        }
        
        // Ensure that file has NOT been modified
        if let ifMatch = request.headers.first(name: .ifMatch), eTag != ifMatch {
            return Response(status: .preconditionFailed, headers: headers)
        }
        
        // Check `If-Unmodified-Since` header and return precondition failed if modified
        if let ifUnmodifiedSince = try request.headers.first(name: .ifUnmodifiedSince)?.parseLastModifiedDate() {
            guard ifUnmodifiedSince >= modificationTimestamp else {
                return Response(status: .preconditionFailed, headers: headers)
            }
        }

        // Create the HTTP response.
        let response = Response(status: .ok, headers: headers)
        let offset: Int64
        let byteCount: Int
        if let contentRange = contentRange {
            response.status = .partialContent
            response.headers.add(name: .acceptRanges, value: contentRange.unit.serialize())
            if let firstRange = contentRange.ranges.first {
                do {
                    let range = try firstRange.asResponseContentRange(limit: Int(size))
                    response.headers.contentRange = HTTPHeaders.ContentRange(unit: contentRange.unit, range: range)
                    (offset, byteCount) = try firstRange.asByteBufferBounds(withMaxSize: Int(size), logger: request.logger)
                } catch {
                    throw Abort(.badRequest)
                }
            } else {
                offset = 0
                byteCount = Int(size)
            }
        } else {
            offset = 0
            byteCount = Int(size)
        }
                
        response.body = .init(asyncStream: { stream in
            do {
                try await writeBody(stream, offset, byteCount)
                try await stream.write(.end)
            } catch {
                OmMetrics.streamingErrors.record(error)
                request.logger.info("Error during file streaming. Error \(error)")
                try? await stream.write(.error(error))
                try await onCompleted(.failure(error))
                return
            }
            try await onCompleted(.success(()))
        }, count: byteCount, byteBufferAllocator: request.byteBufferAllocator)
        return response
    }
}

extension HTTPHeaders {
    /// rclone encodes modification time in `x-amz-meta-mtime` as a floating point seconds past epoch
    /// On custom implementation multipart upload complete `x-om-meta-mtime` is set
    /// Nil is header is not set, throws is malformated
    func  getXAmzMetaMtime() throws -> Timestamp? {
        guard let seconds = self.first(name: "x-amz-meta-mtime") ?? self.first(name: "x-om-meta-mtime") else {
            return nil
        }
        guard let seconds = Double(seconds) else {
            throw S3ApiError.invalidXAmzMetaMtimeHeaderValue
        }
        return Timestamp(Int(seconds))
    }
}

extension HTTPHeaders.Range.Value {
    
    fileprivate func asByteBufferBounds(withMaxSize size: Int, logger: Logger) throws -> (offset: Int64, byteCount: Int) {
        switch self {
            case .start(let value):
                guard value <= size, value >= 0 else {
                    logger.debug("Requested range start was invalid: \(value)")
                    throw Abort(.badRequest)
                }
                return (offset: numericCast(value), byteCount: size - value)
            case .tail(let value):
                guard value <= size, value >= 0 else {
                    logger.debug("Requested range end was invalid: \(value)")
                    throw Abort(.badRequest)
                }
                return (offset: numericCast(size - value), byteCount: value)
            case .within(let start, let end):
                guard start >= 0, end >= 0, start <= end, start <= size, end <= size else {
                    logger.debug("Requested range was invalid: \(start)-\(end)")
                    throw Abort(.badRequest)
                }
                let (byteCount, overflow) =  (end - start).addingReportingOverflow(1)
                guard !overflow else {
                    logger.debug("Requested range was invalid: \(start)-\(end)")
                    throw Abort(.badRequest)
                }
                return (offset: numericCast(start), byteCount: byteCount)
        }
    }
}

/// A best-effort cache; missing hashes are validated by reading the uploaded file.
actor S3MultipartHashes {
    private var entries: [String: (recordedAt: Date, hashes: [String])] = [:]

    func record(filePath: String, partNumber: Int, expectedParts: Int, hash: String, now: Date = Date()) {
        expire(now: now)
        if entries[filePath] == nil {
            entries[filePath] = (recordedAt: now, hashes: Array(repeating: "", count: max(1, expectedParts)))
        }
        guard partNumber >= 1, partNumber <= entries[filePath]!.hashes.count else { return }
        entries[filePath]!.hashes[partNumber - 1] = hash
    }

    func hashes(filePath: String, now: Date = Date()) -> [String] {
        expire(now: now)
        return entries[filePath]?.hashes ?? []
    }

    func remove(filePath: String, now: Date = Date()) {
        expire(now: now)
        entries.removeValue(forKey: filePath)
    }

    private func expire(now: Date) {
        let cutoff = now.addingTimeInterval(-3600)
        for filePath in entries.compactMap({ $0.value.recordedAt < cutoff ? $0.key : nil }) {
            entries.removeValue(forKey: filePath)
        }
    }
}
