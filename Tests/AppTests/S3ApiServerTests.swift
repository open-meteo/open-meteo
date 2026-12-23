import Foundation
@testable import App
import Testing
import Synchronization
import Vapor
import VaporTesting
import AsyncHTTPClient
import NIOCore
@testable import OmFileIO
import OmFileFormat

@Suite(.serialized)
struct S3ApiServerTests {
    @Test func rejectsIncompleteRequestBody() async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
            let controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])
            let body = ByteBuffer(string: "truncated")
            let request = try makeSignedRequest(
                app: app,
                method: .PUT,
                uri: "/data/s3-upload-tests/incomplete.bin",
                body: body,
                credential: credential,
                additionalHeaders: [:]
            )
            request.headers.replaceOrAdd(name: .contentLength, value: "100")

            await #expect(throws: S3ApiError.incompleteBodyPayload(expected: 100, actual: body.readableBytes)) {
                _ = try await controller.putObject(request)
            }
        }
    }

    @Test func singlePutUpload() async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
            let controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])
            let file = "single-\(UUID().uuidString).bin"
            let objectName = "s3-upload-tests/\(file)"
            let path = "/data/\(objectName)"
            let absolutePath = OpenMeteo.dataDirectory + objectName
            try? FileManager.default.removeItemIfExists(at: absolutePath)
            try FileManager.default.createDirectory(atPath: "\(OpenMeteo.dataDirectory)s3-upload-tests/", withIntermediateDirectories: true)
            await OmFileSystemManager.instance.localFileSystem.publishedFile(at: "data/s3-upload-tests/")
            let dir = await OmFileSystemManager.instance.localFileSystem.getDirectory(fullPath: "data/s3-upload-tests/")
            #expect(dir != nil)
            #expect(await dir?.getFile(name: file) == nil)

            let payload = Data("single-put-upload".utf8)
            var body = ByteBufferAllocator().buffer(capacity: payload.count)
            body.writeData(payload)

            defer {
                try? FileManager.default.removeItem(atPath: absolutePath)
            }

            let request = try makeSignedRequest(
                app: app,
                method: .PUT,
                uri: path,
                body: body,
                credential: credential,
                additionalHeaders: [:]
            )

            let response = try await controller.putObject(request)
            #expect(response.status == .ok)
            
            /// Check that the cached local directory got updated and now contains the new file
            let storedFile = await dir?.getFile(name: file)
            #expect(storedFile != nil)

            let stored = try await storedFile?.fd?.readToEnd()
            #expect(stored == payload)
        }
    }

    @Test(arguments: [false, true]) func multipartUpload(restartBeforeCompletion: Bool) async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
            var controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])

            let file = "multipart-\(UUID().uuidString).bin"
            let objectName = "s3-upload-tests/\(file)"
            let path = "/data/\(objectName)"
            let absolutePath = OpenMeteo.dataDirectory + objectName
            
            try? FileManager.default.removeItemIfExists(at: absolutePath)
            try FileManager.default.createDirectory(atPath: "\(OpenMeteo.dataDirectory)s3-upload-tests/", withIntermediateDirectories: true)
            await OmFileSystemManager.instance.localFileSystem.publishedFile(at: "data/s3-upload-tests/")
            let dir = await OmFileSystemManager.instance.localFileSystem.getDirectory(fullPath: "data/s3-upload-tests/")
            
            #expect(dir != nil)
            #expect(await dir?.getFile(name: file) == nil)

            let uploadId = "1234567891"
            let payload = Data("multipart-upload-body".utf8)

            defer {
                try? FileManager.default.removeItem(atPath: absolutePath)
                try? FileManager.default.removeItem(atPath: "\(absolutePath).\(uploadId)~")
            }

            // Step 1: initiate multipart upload
            let initiateRequest = try makeSignedRequest(
                app: app,
                method: .POST,
                uri: "\(path)?uploads",
                body: ByteBuffer(),
                credential: credential,
                additionalHeaders: [
                    "x-file-size": "\(payload.count)",
                    "x-upload-id": uploadId
                ]
            )
            let initiateResponse = try await controller.postObject(initiateRequest)
            #expect(initiateResponse.status == .ok)
            #expect(initiateResponse.body.buffer!.string == """
                <?xml version="1.0" encoding="UTF-8"?>
                <InitiateMultipartUploadResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
                    <Bucket>openmeteo</Bucket>
                    <Key>\(path)</Key>
                    <UploadId>\(uploadId)</UploadId>
                </InitiateMultipartUploadResult>
                """)

            // Step 2: upload first part
            var partBody = ByteBufferAllocator().buffer(capacity: payload.count)
            partBody.writeData(payload)
            let partRequest = try makeSignedRequest(
                app: app,
                method: .PUT,
                uri: "\(path)?partNumber=1&uploadId=\(uploadId)",
                body: partBody,
                credential: credential,
                additionalHeaders: [:]
            )
            let partResponse = try await controller.putObject(partRequest)
            #expect(partResponse.headers["ETag"].first == payload.sha256Hex)
            #expect(partResponse.status == .ok)

            if restartBeforeCompletion {
                // A fresh controller has no cached hashes, as after a process restart.
                controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])
            }

            // Step 3: complete multipart upload
            let completionXmlInvalidSHA = "<CompleteMultipartUpload><Part><PartNumber>1</PartNumber><ETag>\"WRONG_SHA256\"</ETag></Part></CompleteMultipartUpload>"
            let completeRequestInvalidSHA = try makeSignedRequest(
                app: app,
                method: .POST,
                uri: "\(path)?uploadId=\(uploadId)",
                body: ByteBuffer(string: completionXmlInvalidSHA),
                credential: credential,
                additionalHeaders: [:]
            )
            await #expect(throws: S3ApiError.multipartPartHashMismatch) {
                let _ = try await controller.postObject(completeRequestInvalidSHA)
            }
            
            let completionXml = "<CompleteMultipartUpload><Part><PartNumber>1</PartNumber><ETag>\"\(payload.sha256Hex)\"</ETag></Part></CompleteMultipartUpload>"
            let completeRequest = try makeSignedRequest(
                app: app,
                method: .POST,
                uri: "\(path)?uploadId=\(uploadId)",
                body: ByteBuffer(string: completionXml),
                credential: credential,
                additionalHeaders: [:]
            )
            let completeResponse = try await controller.postObject(completeRequest)
            #expect(completeResponse.status == .ok)

            // A retried completion validates the already-moved destination and returns successfully.
            let duplicateCompleteRequest = try makeSignedRequest(
                app: app,
                method: .POST,
                uri: "\(path)?uploadId=\(uploadId)",
                body: ByteBuffer(string: completionXml),
                credential: credential,
                additionalHeaders: [:]
            )
            let duplicateCompleteResponse = try await controller.postObject(duplicateCompleteRequest)
            #expect(duplicateCompleteResponse.status == .ok)
            await #expect(throws: S3ApiError.noSuchUpload) {
                _ = try await controller.postObject(completeRequestInvalidSHA)
            }
            
            /// Check that the cached local directory got updated and now contains the new file
            let storedFile = await dir?.getFile(name: file)
            #expect(storedFile != nil)

            let stored = try await storedFile?.fd?.readToEnd()
            #expect(stored == payload)
            
            let listRequest = try makeSignedRequest(
                app: app,
                method: .GET,
                uri: "/?list-type=2&delimiter=/&prefix=data/s3-upload-tests/",
                body: ByteBuffer(),
                credential: credential,
                additionalHeaders: [:]
            )
            let listResponse = try await controller.list(listRequest)
            #expect(listResponse.status == .ok)
            #expect(listResponse.body.buffer!.string.contains("<Key>data/\(objectName)</Key>"))
            
            let getRequest = try makeSignedRequest(
                app: app,
                method: .GET,
                uri: path,
                body: ByteBuffer(),
                credential: credential,
                additionalHeaders: [:]
            )
            let getResponse = try await controller.get(getRequest)
            #expect(getResponse.status == .ok)
            #expect(try await getResponse.body.collect(on: app.eventLoopGroup.next()).get()?.string == "multipart-upload-body")
        }
    }

    @Test func missingMultipartSessionReturnsGone() async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "test", secretKey: "secret")
            let controller = S3DataController(uploadCredentials: [credential])
            let path = "/data/s3-upload-tests/\(UUID().uuidString).om?uploadId=1234567891"
            let part = try makeSignedRequest(app: app, method: .PUT, uri: path + "&partNumber=1",
                                             body: ByteBuffer(string: "part"), credential: credential, additionalHeaders: [:])
            let complete = try makeSignedRequest(app: app, method: .POST, uri: path,
                                                 body: ByteBuffer(string: "<CompleteMultipartUpload></CompleteMultipartUpload>"),
                                                 credential: credential, additionalHeaders: [:])
            #expect(S3ApiError.noSuchUpload.status == .gone)
            await #expect(throws: S3ApiError.noSuchUpload) { _ = try await controller.putObject(part) }
            await #expect(throws: S3ApiError.noSuchUpload) { _ = try await controller.postObject(complete) }
        }
    }

    @Test func replicaMissingMultipartSessionIsForwardedWithoutRetry() async throws {
        try await withApp { app in
            let attempts = Atomic<Int>(0)
            app.put("replica-part") { _ -> HTTPStatus in
                attempts.wrappingAdd(1, ordering: .relaxed)
                return .gone
            }
            try await withLoopbackServer(app) { port in
                let controller = S3DataController()
                let req = Request(application: app, on: app.eventLoopGroup.next())
                var forwarded = HTTPClientRequest(url: "http://127.0.0.1:\(port)/replica-part")
                forwarded.method = .PUT
                await #expect(throws: S3ApiError.noSuchUpload) {
                    try await controller.forwardMultipartRequest(forwarded, req: req, deadline: .seconds(5), timeout: .seconds(2))
                }
                #expect(attempts.load(ordering: .relaxed) == 1)
            }
        }
    }

    enum MissingPartScenario: CaseIterable {
        case replaySucceeds
        case fileReplaySucceeds
        case replayFails
    }

    @Test(arguments: MissingPartScenario.allCases)
    func missingPartRestartsUploadOnce(scenario: MissingPartScenario) async throws {
        try await withApp { app in
            let initiations = Atomic<Int>(0)
            let aborts = Atomic<Int>(0)
            let replayedParts = Atomic<Int>(0)
            app.post("object") { _ -> String in
                let id = initiations.wrappingAdd(1, ordering: .relaxed).newValue
                return "<UploadId>\(id)</UploadId>"
            }
            app.put("object") { req -> Response in
                let id = try req.query.get(Int.self, at: "uploadId")
                if id == 1 || scenario == .replayFails {
                    return Response(status: .gone)
                }
                #expect(req.body.data == ByteBuffer(string: "part"))
                replayedParts.wrappingAdd(1, ordering: .relaxed)
                return Response(status: .ok, headers: ["ETag": "part"])
            }
            app.delete("object") { _ -> HTTPStatus in
                aborts.wrappingAdd(1, ordering: .relaxed)
                return .noContent
            }
            try await withLoopbackServer(app) { port in
                let client = app.dedicatedHttpClient
                let executor = LimitedConcurrencyExecutor(maxConcurrency: 1)
                let source = ByteBuffer(string: "part")
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                if scenario == .fileReplaySucceeds {
                    try Data("part".utf8).write(to: file)
                }
                defer {
                    if scenario == .fileReplaySucceeds { try? FileManager.default.removeItem(at: file) }
                }
                let upload = {
                    if scenario == .fileReplaySucceeds {
                        return try await S3Uploader.uploadMultipart(client: client, file: file.path, url: "http://127.0.0.1:\(port)/object", lastModified: .now(), executor: executor)
                    }
                    return try await S3Uploader.uploadMultipart(client: client, data: source, url: "http://127.0.0.1:\(port)/object", lastModified: .now(), executor: executor)
                }
                if scenario == .replayFails {
                    do {
                        _ = try await upload()
                        Issue.record("Expected the upload to fail")
                    } catch CurlErrorNonRetry.other(.gone) {
                        // The terminal error reaches the caller.
                    }
                } else {
                    _ = try await upload()
                    #expect(replayedParts.load(ordering: .relaxed) == 1)
                }
                #expect(initiations.load(ordering: .relaxed) == 2)
                #expect(aborts.load(ordering: .relaxed) == (scenario == .replayFails ? 2 : 1))
            }
        }
    }

    private func withLoopbackServer(_ app: Application, _ run: (Int) async throws -> Void) async throws {
        let server = app.http.server.shared
        try await server.start(address: .hostname("127.0.0.1", port: 0))
        do {
            let port = try #require(server.localAddress?.port)
            try await run(port)
        } catch {
            await server.shutdown()
            throw error
        }
        await server.shutdown()
    }

    private func makeSignedRequest(
        app: Application,
        method: HTTPMethod,
        uri: String,
        body: ByteBuffer,
        credential: S3DataController.UploadCredential,
        additionalHeaders: [String: String]
    ) throws -> Request {
        var clientRequest = HTTPClientRequest(url: "https://localhost\(uri)")
        clientRequest.method = method

        for (name, value) in additionalHeaders {
            clientRequest.headers.add(name: name, value: value)
        }

        let payloadHash = body.readableBytesView.sha256Hex
        clientRequest.headers.replaceOrAdd(name: "x-amz-content-sha256", value: payloadHash)

        let signer = AWSSigner(
            accessKey: credential.accessKey,
            secretKey: credential.secretKey,
            region: "us-west-2",
            service: "s3"
        )
        try signer.sign(request: &clientRequest)

        return Request(
            application: app,
            method: method,
            url: URI(string: uri),
            headers: clientRequest.headers,
            collectedBody: .init(buffer: body),
            on: app.eventLoopGroup.next()
        )
    }
}

struct S3MultipartHashesTests {
    @Test func preallocatesHashesAndExpiresUploadEntries() async {
        let cache = S3MultipartHashes()
        let start = Date(timeIntervalSince1970: 10000)
        await cache.record(filePath: "upload", partNumber: 2, expectedParts: 3, hash: "second", now: start)
        #expect(await cache.hashes(filePath: "upload", now: start) == ["", "second", ""])
        await cache.record(filePath: "upload", partNumber: 1, expectedParts: 3, hash: "first", now: start.addingTimeInterval(1800))
        await cache.record(filePath: "upload", partNumber: 2, expectedParts: 3, hash: "retry", now: start.addingTimeInterval(1801))
        #expect(await cache.hashes(filePath: "upload", now: start.addingTimeInterval(3600)) == ["first", "retry", ""])
        #expect(await cache.hashes(filePath: "upload", now: start.addingTimeInterval(3601)).isEmpty)
        await cache.record(filePath: "upload", partNumber: 3, expectedParts: 3, hash: "third", now: start.addingTimeInterval(3602))
        #expect(await cache.hashes(filePath: "upload", now: start.addingTimeInterval(3603)) == ["", "", "third"])
        #expect(await cache.hashes(filePath: "other", now: start.addingTimeInterval(3603)).isEmpty)
        await cache.remove(filePath: "upload", now: start.addingTimeInterval(3604))
        #expect(await cache.hashes(filePath: "upload", now: start.addingTimeInterval(3605)).isEmpty)
    }
}

struct LocalFileFallbackTests {
    private struct Key: OmFileManagable {
        typealias Payload = TestPayload
        let path: String
        func getRelativeFilePathWithData() -> String { path }
        func getFilePath() -> String { path }
    }

    private struct TestPayload: OmFilePayload {
        let source: String
        init(fd: FileHandle) async throws { source = "local" }
        init(file: OmHttpReaderBackend) async throws { source = "remote" }
        func cachedOnly() async throws -> Self { self }
        func updateMetaData(file: OmHttpReaderBackend) async throws -> Self { self }
        func preloadBackground(from previous: any OmRemotePayload) async throws {}
        func markAsRemoteDeleted() {}
    }

    private func makeSeries(local: OmFileSystemLocal.Directory, remoteNames: [String]) async -> OmFileSystemManager.SeriesDirectory {
        let server = S3ServerHealth(client: .shared, logger: .init(label: "series-fallback-test"), servers: [], checksHealth: false)
        let context = OmFileSystemS3.DirectoryWithContext(directory: .init(prefix: ""), context: server)
        let remote = Dictionary(uniqueKeysWithValues: remoteNames.map { name in
            (name, OmFileSystemS3.File(directory: "", objectName: name, contentLength: 5, lastModified: .init(0), eTag: "\"test\""))
        })
        return OmFileSystemManager.SeriesDirectory(local: (index: await local.getSeriesIndex(), directory: local),
                                                    remote: (index: .init(files: remote), context: context))
    }

    @Test(arguments: ["chunk_1.om", "year_2025.om", "master_0.om", "rolling.om"], [false, true])
    func seriesFallsBackAfterLocalDeletion(name: String, duringRetry: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let path = url.appendingPathComponent(name)
        try Data("local".utf8).write(to: path)
        let local = try OmFileSystemLocal.Directory(path: url.path)
        await local.updateIfRequired()
        let series = await makeSeries(local: local, remoteNames: [name])
        if !duringRetry { try FileManager.default.removeItem(at: path) }
        let read: (TestPayload) async throws -> String = { payload in
            if payload.source == "local" {
                try FileManager.default.removeItem(at: path)
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "File disappeared during read")
            }
            return payload.source
        }
        let result: String?
        switch name {
        case "chunk_1.om": result = try await series.withChunk(index: 1, payloadType: Key.self, fn: read)
        case "year_2025.om": result = try await series.withYear(year: 2025, payloadType: Key.self, fn: read)
        case "master_0.om": result = try await series.withMaster(payloadType: Key.self, fn: read)
        default: result = try await series.withRolling(payloadType: Key.self, fn: read)
        }
        #expect(result == "remote")
    }

    @Test func seriesPreservesLocalResultsAndChunkBoundary() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("local".utf8).write(to: url.appendingPathComponent("chunk_1.om"))
        let local = try OmFileSystemLocal.Directory(path: url.path)
        await local.updateIfRequired()
        let series = await makeSeries(local: local, remoteNames: ["chunk_0.om", "chunk_1.om", "chunk_2.om"])
        #expect(try await series.withChunk(index: 1, payloadType: Key.self) { $0.source } == "local")
        let optional: String?? = try await series.withChunk(index: 1, payloadType: Key.self) {
            $0.source == "local" ? nil : "remote"
        }
        #expect(optional != nil)
        #expect(optional! == nil)
        #expect(try await series.withChunk(index: 0, payloadType: Key.self) { $0.source } == "remote")
        #expect(try await series.withChunk(index: 2, payloadType: Key.self) { $0.source } == nil)
        #expect(try await series.withYear(year: 2025, payloadType: Key.self) { $0.source } == nil)
        await #expect(throws: (any Error).self) {
            try await series.withChunk(index: 1, payloadType: Key.self) { _ -> String in
                throw FileSystemCacheError.cannotOpenFile(name: "chunk_1.om", errno: EACCES, error: "Permission denied")
            }
        }
    }

    private struct ShutdownServer: LifecycleHandler {
        func shutdownAsync(_ application: Application) async {
            await application.server.shutdown()
        }
    }

    @Test(arguments: [false, true])
    func removedLocalFileFallsBackToRemote(remoteExists: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = "missing_hPa.bin"
        let present = "present_hPa.bin"
        for name in [missing, present] {
            try Data("local".utf8).write(to: url.appendingPathComponent(name))
        }
        let local = try OmFileSystemLocal.Directory(path: url.path)
        await local.updateIfRequired()
        try FileManager.default.removeItem(at: url.appendingPathComponent(missing))

        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            let listings = Mutex(0)
            app.get("**") { request -> Response in
                if request.url.path.hasSuffix(missing) || request.url.path.hasSuffix(present) {
                    return Response(status: .partialContent, headers: ["ETag": "\"test\"", "Content-Range": "bytes 0-4/5"], body: .init(string: "cloud"))
                }
                listings.withLock { $0 += 1 }
                let contents = remoteExists ? """
                <Contents><Key>\(missing)</Key><LastModified>2026-01-01T00:00:00.000Z</LastModified><ETag>&quot;test&quot;</ETag><Size>5</Size></Contents>
                <Contents><Key>\(present)</Key><LastModified>2026-01-01T00:00:00.000Z</LastModified><ETag>&quot;test&quot;</ETag><Size>5</Size></Contents>
                """ : ""
                return Response(status: .ok, body: .init(string: "<ListBucketResult>\(contents)</ListBucketResult>"))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let server = S3ServerHealth(client: app.http1Client, logger: app.logger,
                                        servers: [.init(rawEndpoint: "s3://access:secret@127.0.0.1:\(port)/bucket/", profile: nil)], checksHealth: false)
            let manager = OmFileSystemManager(localFileSystem: local, remoteFileSystem: OmFileSystemS3(server: server))

            let request = Request(application: app, on: app.eventLoopGroup.next())
            await #expect(throws: Abort.self) {
                try await request.asyncStreamFile(path: missing, localOnly: true, fileSystem: manager, mediaType: .binary)
            }
            #expect(listings.withLock { $0 } == 0)

            // A successful callback returning nil must not be mistaken for a missing local file.
            let optional: String?? = try await manager.with(file: Key(path: present)) { _ -> String? in nil }
            #expect(optional != nil)
            #expect(optional! == nil)
            #expect(listings.withLock { $0 } == 0)

            if remoteExists {
                let response = try await request.asyncStreamFile(path: missing, localOnly: false, fileSystem: manager, mediaType: .binary)
                #expect(response.status == .ok)
                #expect(try await response.body.collect(on: request.eventLoop).get()?.string == "cloud")
                let ranged = Request(application: app, on: request.eventLoop)
                ranged.headers.replaceOrAdd(name: .range, value: "bytes=1-3")
                let partial = try await ranged.asyncStreamFile(path: missing, localOnly: false, fileSystem: manager, mediaType: .binary)
                #expect(partial.status == .partialContent)
                #expect(partial.headers.first(name: .contentRange) == "bytes 1-3/5")
                #expect(try await partial.body.collect(on: request.eventLoop).get()?.string == "lou")
                let conditional = Request(application: app, on: request.eventLoop)
                conditional.headers.replaceOrAdd(name: .ifNoneMatch, value: try #require(response.headers.first(name: .eTag)))
                let unchanged = try await conditional.asyncStreamFile(path: missing, localOnly: false, fileSystem: manager, mediaType: .binary)
                #expect(unchanged.status == .notModified)
            } else {
                await #expect(throws: Abort.self) {
                    try await request.asyncStreamFile(path: missing, localOnly: false, fileSystem: manager, mediaType: .binary)
                }
            }
            let source = try await manager.with(file: Key(path: missing)) { $0.source }
            #expect(source == (remoteExists ? "remote" : nil))
            #expect(listings.withLock { $0 } > 0)

            let localOnly = OmFileSystemManager(localFileSystem: local, remoteFileSystem: nil)
            await #expect(throws: Abort.self) {
                try await request.asyncStreamFile(path: missing, localOnly: false, fileSystem: localOnly, mediaType: .binary)
            }
            #expect(try await localOnly.with(file: Key(path: missing)) { $0.source } == nil)

            // Once a response is prepared, a read failure must fail its body, never resolve a new source.
            let completions = Mutex([Bool]())
            let response = try await request.asyncStreamFile(path: present, localOnly: false, fileSystem: manager, chunkSize: 1, mediaType: .binary) { result in
                completions.withLock { values in
                    switch result {
                    case .success: values.append(true)
                    case .failure: values.append(false)
                    }
                }
            }
            let before = listings.withLock { $0 }
            let writer = try FileHandle(forWritingTo: url.appendingPathComponent(present))
            try writer.truncate(atOffset: 1)
            try writer.close()
            await #expect(throws: S3UploaderError.self) {
                try await response.body.collect(on: request.eventLoop).get()
            }
            #expect(completions.withLock { $0 } == [false])
            #expect(listings.withLock { $0 } == before)
        }
    }
}
