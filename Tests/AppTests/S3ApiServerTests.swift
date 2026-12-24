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

    @Test func rejectsPaddedSeriesUploads() async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "test", secretKey: "test")
            let controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])
            let body = ByteBuffer(string: "test")
            for name in ["chunk_01.om", "year_02020.om"] {
                let request = try makeSignedRequest(app: app, method: .PUT, uri: "/data/dwd_icon/temperature_2m/\(name)",
                                                    body: body, credential: credential, additionalHeaders: [:])
                await #expect(throws: S3ApiError.forbidden) {
                    _ = try await controller.putObject(request)
                }
            }
        }
    }

    @Test func singlePutUpload() async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
            let controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])
            let file = "single-\(UUID().uuidString).om"
            let objectName = "dwd_icon/static/\(file)"
            let path = "/data/\(objectName)"
            let absolutePath = OpenMeteo.dataDirectory + objectName
            try? FileManager.default.removeItemIfExists(at: absolutePath)
            try FileManager.default.createDirectory(atPath: "\(OpenMeteo.dataDirectory)dwd_icon/static/", withIntermediateDirectories: true)
            let dir = try await OmFileSystemManager.instance.localDirectory(at: "data/dwd_icon/static/")
            #expect(dir != nil)
            #expect(try await OmFileSystemManager.instance.file(at: "data/" + objectName, remote: false, refresh: false)?.local == nil)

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
            let storedFile = try await OmFileSystemManager.instance.file(at: "data/" + objectName, remote: false, refresh: false)?.local
            #expect(storedFile != nil)

            let stored = try await storedFile?.fd?.readToEnd()
            #expect(stored == payload)
        }
    }

    @Test(arguments: [false, true]) func multipartUpload(restartBeforeCompletion: Bool) async throws {
        try await withApp { app in
            let credential = S3DataController.UploadCredential(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
            var controller = S3DataController(readCredentials: [credential], uploadCredentials: [credential])

            let file = "multipart-\(UUID().uuidString).om"
            let objectName = "dwd_icon/static/\(file)"
            let path = "/data/\(objectName)"
            let absolutePath = OpenMeteo.dataDirectory + objectName
            
            try? FileManager.default.removeItemIfExists(at: absolutePath)
            try FileManager.default.createDirectory(atPath: "\(OpenMeteo.dataDirectory)dwd_icon/static/", withIntermediateDirectories: true)
            let dir = try await OmFileSystemManager.instance.localDirectory(at: "data/dwd_icon/static/")
            
            #expect(dir != nil)
            #expect(try await OmFileSystemManager.instance.file(at: "data/" + objectName, remote: false, refresh: false)?.local == nil)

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
            let storedFile = try await OmFileSystemManager.instance.file(at: "data/" + objectName, remote: false, refresh: false)?.local
            #expect(storedFile != nil)

            let stored = try await storedFile?.fd?.readToEnd()
            #expect(stored == payload)
            
            let listRequest = try makeSignedRequest(
                app: app,
                method: .GET,
                uri: "/?list-type=2&delimiter=/&prefix=data/dwd_icon/static/",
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

    @Test func runAndSpatialTreesKeepDistinctFilesAtTheSameRun() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dated = "dwd_icon_d2_native/2026/08/30/1230Z/"
        let run = root.appendingPathComponent("data_run/" + dated)
        let spatial = root.appendingPathComponent("data_spatial/" + dated)
        for directory in [run, spatial] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let om = try await makeElevationFile([1, 2, 3, 4])
        defer { om.remove() }
        try FileManager.default.copyItem(atPath: om.path, toPath: run.appendingPathComponent("temperature_2m.om").path)
        let json = Data("""
        {"reference_time":"2026-08-30T12:30:00Z","created_at":"2026-08-30T13:30:00Z","variables":["temperature_2m"],"valid_times":[],"temporal_resolution_seconds":3600}
        """.utf8)
        try json.write(to: root.appendingPathComponent("data_run/dwd_icon_d2_native/latest.json"))
        try json.write(to: run.appendingPathComponent("meta.json"))
        let names = ["meta.json", "meta_model-levels.json", "2026-08-30T1330.om", "2026-08-30T1330_model-levels.om"]
        for name in names {
            try Data(name.utf8).write(to: spatial.appendingPathComponent(name))
        }
        let fs = try OmFileSystemManager(paths: [
            "data_run": root.appendingPathComponent("data_run").path,
            "data_spatial": root.appendingPathComponent("data_spatial").path
        ], server: nil)
        let timestamp = Timestamp(2026, 8, 30, 12, 30)
        let latest = try await fs.get(file: FullRunMetaFile.latest(.dwd_icon_d2_native))
        #expect(latest?.variables == ["temperature_2m"])
        let meta = try await fs.get(file: FullRunMetaFile.run(.dwd_icon_d2_native, timestamp))
        #expect(meta?.temporal_resolution_seconds == 3600)
        let values = try await fs.withRun(domain: .dwd_icon_d2_native, run: timestamp.toIsoDateTime(), variable: "temperature_2m") {
            try await $0.reader.read()
        }
        #expect(values == [1, 2, 3, 4])
        for name in names {
            let actual = try await fs.withFile(at: "data_spatial/" + dated + name) { $0.name } remote: { _ in nil }
            #expect(actual == name)
        }
        let missing = try await fs.withFile(at: "data_spatial/" + dated + "2026-08-30T1430.om") { $0.name } remote: { _ in nil }
        #expect(missing == nil)
    }

    @Test func fileReadsListS3OnlyAfterLocalMiss() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = root.appendingPathComponent("data")
        let folder = data.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let chunk = try await makeElevationFile([1, 2, 3, 4])
        defer { chunk.remove() }
        for index in [0, 1, 3] {
            try FileManager.default.copyItem(atPath: chunk.path, toPath: folder.appendingPathComponent("chunk_\(index).om").path)
        }
        let runs = root.appendingPathComponent("data_run")
        let run = runs.appendingPathComponent("dwd_icon/2026/08/30/1200Z")
        let terrain = data.appendingPathComponent("dwd_icon/static")
        let dem = data.appendingPathComponent("copernicus_dem90/static")
        for directory in [run, terrain, dem] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for file in [run.appendingPathComponent("temperature_2m.om"), terrain.appendingPathComponent("HSURF.om"),
                     terrain.appendingPathComponent("soil_type.om"), dem.appendingPathComponent("lat_-1.om")] {
            try FileManager.default.copyItem(atPath: chunk.path, toPath: file.path)
        }
        let json = Data("""
        {"reference_time":"2026-08-30T12:00:00Z","created_at":"2026-08-30T13:30:00Z","variables":["temperature_2m"],"valid_times":[],"temporal_resolution_seconds":3600}
        """.utf8)
        try json.write(to: runs.appendingPathComponent("dwd_icon/latest.json"))
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            let requests = Mutex(0)
            app.get { _ -> String in
                requests.withLock { $0 += 1 }
                return "<ListBucketResult/>"
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let server = S3ServerHealth(client: app.http1Client, logger: app.logger,
                                        servers: [.init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)], checksHealth: false)
            let fs = try OmFileSystemManager(paths: ["data": data.path, "data_run": runs.path], server: server)
            #expect(try await Dem90.read(lat: -1, lon: -180, fileSystem: fs) == 1)
            for variable in [ReaderStaticVariable.elevation, .soilType] {
                let file = try await fs.getStaticFile(domain: .dwd_icon, variable: variable)
                #expect(try await file?.reader.read() == [1, 2, 3, 4])
            }
            let latest = try await fs.get(file: FullRunMetaFile.latest(.dwd_icon))
            #expect(latest?.variables == ["temperature_2m"])
            let runValues = try await fs.withRun(domain: .dwd_icon, run: Timestamp(2026, 8, 30, 12).toIsoDateTime(), variable: "temperature_2m") {
                try await $0.reader.read()
            }
            #expect(runValues == [1, 2, 3, 4])
            let splitter = OmFileSplitter(domain: .dwd_icon, nMembers: 1, nx: 1, ny: 1, nTimePerFile: 4, masterTimeRange: nil)
            let time = TimerangeDt(start: Timestamp(7200), nTime: 6, dtSeconds: 3600).toSettings()
            let temperature = IconSurfaceVariable.temperature_2m
            try await splitter.willNeed(variable: "temperature_2m", location: 0..<1, level: 0, time: time, fileSystem: fs)
            let values = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: time, fileSystem: fs)
            #expect(values == [3, 4, 1, 2, 3, 4])
            #expect(requests.withLock { $0 } == 0)

            let extended = TimerangeDt(start: Timestamp(7200), nTime: 12, dtSeconds: 3600).toSettings()
            let partial = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: extended, fileSystem: fs)
            #expect(requests.withLock { $0 } == 1)
            #expect(partial.prefix(6) == [3, 4, 1, 2, 3, 4])
            #expect(partial[6..<10].allSatisfy { $0.isNaN })
            #expect(partial.suffix(2) == [1, 2])
        }
    }

    @Test func splitterPropagatesListingFailureOnlyForMissingData() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let chunk = try await makeElevationFile([1, 2, 3, 4])
        defer { chunk.remove() }
        try FileManager.default.copyItem(atPath: chunk.path, toPath: folder.appendingPathComponent("chunk_0.om").path)
        try FileManager.default.copyItem(atPath: chunk.path, toPath: folder.appendingPathComponent("chunk_2.om").path)
        let server = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let fs = try OmFileSystemManager(paths: ["data": root.path], server: server)
        let splitter = OmFileSplitter(domain: .dwd_icon, nMembers: 1, nx: 1, ny: 1, nTimePerFile: 4, masterTimeRange: nil)
        let time = TimerangeDt(start: Timestamp(3600), nTime: 3, dtSeconds: 3600).toSettings()
        let temperature = IconSurfaceVariable.temperature_2m
        try await splitter.willNeed(variable: "temperature_2m", location: 0..<1, level: 0, time: time, fileSystem: fs)
        let values = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: time, fileSystem: fs)
        #expect(values == [2, 3, 4])
        // S3 is unavailable, but the local forecast ends at timestep 12.
        let tail = TimerangeDt(start: Timestamp(10 * 3600), nTime: 4, dtSeconds: 3600).toSettings()
        try await splitter.willNeed(variable: "temperature_2m", location: 0..<1, level: 0, time: tail, fileSystem: fs)
        let forecast = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: tail, fileSystem: fs)
        #expect(forecast.prefix(2) == [3, 4])
        #expect(forecast.suffix(2).allSatisfy { $0.isNaN })
        let future = TimerangeDt(start: Timestamp(12 * 3600), nTime: 4, dtSeconds: 3600).toSettings()
        let beyond = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: future, fileSystem: fs)
        #expect(beyond.allSatisfy { $0.isNaN })
        // A hole inside the known range also needs a successful listing.
        let gap = TimerangeDt(start: Timestamp(0), nTime: 12, dtSeconds: 3600).toSettings()
        await #expect(throws: S3ServerHealthError.allEndpointsUnavailable) {
            try await splitter.willNeed(variable: "temperature_2m", location: 0..<1, level: 0, time: gap, fileSystem: fs)
        }
        let missing = TimerangeDt(start: Timestamp(-3600 * 4), nTime: 8, dtSeconds: 3600).toSettings()
        await #expect(throws: S3ServerHealthError.allEndpointsUnavailable) {
            try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: missing, fileSystem: fs)
        }
    }

    @Test func splitterRefreshesPublishedChunksAndReplacedDirectories() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = url.appendingPathComponent("dwd_icon")
        let variable = model.appendingPathComponent("temperature_2m_previous_day1_member02")
        try FileManager.default.createDirectory(at: variable, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try await makeElevationFile([1, 2, 3, 4])
        defer { first.remove() }
        let second = try await makeElevationFile([5, 6, 7, 8])
        defer { second.remove() }
        let chunk = variable.appendingPathComponent("chunk_0.om")
        try FileManager.default.copyItem(atPath: first.path, toPath: chunk.path)
        let fs = try OmFileSystemManager(paths: ["data": url.path], server: nil)
        let splitter = OmFileSplitter(domain: .dwd_icon, nMembers: 1, nx: 1, ny: 1, nTimePerFile: 4, masterTimeRange: nil)
        let time = TimerangeDt(start: Timestamp(0), nTime: 5, dtSeconds: 3600).toSettings(ensembleMember: 2, previousDay: 1)
        let temperature = IconSurfaceVariable.temperature_2m

        try await splitter.willNeed(variable: "temperature_2m", location: 0..<1, level: 0, time: time, fileSystem: fs)
        let initial = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: time, fileSystem: fs)
        #expect(initial.prefix(4) == [1, 2, 3, 4])
        #expect(initial[4].isNaN)

        try Data(contentsOf: URL(fileURLWithPath: second.path)).write(to: chunk, options: .atomic)
        await fs.publishedFile(at: "data/dwd_icon/temperature_2m_previous_day1_member02/chunk_0.om")
        let updated = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: time, fileSystem: fs)
        #expect(updated.prefix(4) == [5, 6, 7, 8])

        try FileManager.default.moveItem(at: variable, to: model.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: variable, withIntermediateDirectories: false)
        try FileManager.default.copyItem(atPath: first.path, toPath: chunk.path)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        let replaced = try await splitter.read(variable: temperature, location: 0..<1, level: 0, time: time, fileSystem: fs)
        #expect(replaced.prefix(4) == [1, 2, 3, 4])
    }

    @Test func remoteRunListingsKeepModelMetadataAndDatedChildren() async throws {
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            let names = [
                "data/meteoswiss_icon_ch1/static/nn_weights.om",
                "data_run/dwd_icon/latest.json",
                "data_run/dwd_icon/2026/08/30/1200Z/meta.json",
                "data_run/dwd_icon/2026/08/30/1200Z/temperature_2m.om",
                "data_spatial/dwd_icon/latest.json",
                "data_spatial/dwd_icon/in-progress.json",
                "data_spatial/dwd_icon/2026/08/30/1200Z/meta_model-levels.json",
                "data_spatial/dwd_icon/2026/08/30/1200Z/2026-08-30T1300_model-levels.om"
            ]
            let ignored = ["data_spatial/dwd_icon/unknown.json", "data_spatial/dwd_icon/bad-year/meta.json",
                           "data_spatial/dwd_icon/2026/08/30/1200Z/temperature_2m.om"]
            let latitudePath = "data/copernicus_dem90/static/lat_-1.om"
            let objects = names + ignored + [latitudePath]
            app.get { request -> String in
                let prefix = request.query[String.self, at: "prefix"] ?? ""
                var children = Set<String>()
                var xml = "<ListBucketResult>"
                for name in objects where name.hasPrefix(prefix) {
                    let remainder = name.dropFirst(prefix.count)
                    if let slash = remainder.firstIndex(of: "/") {
                        children.insert(prefix + remainder[...slash])
                    } else {
                        xml += """
                        <Contents><Key>\(name)</Key><LastModified>2026-01-01T00:00:00.000Z</LastModified>
                        <Size>5</Size><ETag>&quot;test&quot;</ETag></Contents>
                        """
                    }
                }
                for child in children {
                    xml += "<CommonPrefixes><Prefix>\(child)</Prefix></CommonPrefixes>"
                }
                return xml + "</ListBucketResult>"
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let server = S3ServerHealth(client: app.http1Client, logger: app.logger,
                                        servers: [.init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)], checksHealth: false)
            let fs = try OmFileSystemManager(paths: [:], server: server)
            let line = try #require(try await fs.latitudeLine(-1, remote: true)?.remote?.file)
            #expect(try await fs.file(at: latitudePath, remote: true)?.remote?.file === line)
            let staticFiles = try await fs.listObjectsXML(path: "data/meteoswiss_icon_ch1/static/", localOnly: false)
            #expect(staticFiles.xmlFirst("Key") == "data/meteoswiss_icon_ch1/static/nn_weights.om")
            #expect(staticFiles.xmlFirst("Size") == "5")
            for name in names {
                let key = try await fs.withFile(at: name) { _ in "unexpected local file" } remote: {
                    $0.file.directory + $0.file.objectName
                }
                #expect(key == name)
            }
            for name in ignored {
                #expect(try await fs.file(at: name, remote: true) == nil)
            }
            let listing = try await fs.listObjectsXML(path: "data_spatial/dwd_icon/", localOnly: false)
            let local = try await fs.listObjectsXML(path: "data_spatial/dwd_icon/", localOnly: true)
            #expect(local.xmlFirst("KeyCount") == "0")
            #expect(listing.xmlFirst("KeyCount") == "3")
            #expect(listing.xmlSection("CommonPrefixes").compactMap { $0.xmlFirst("Prefix") } == ["data_spatial/dwd_icon/2026/"])
            #expect(Set(listing.xmlSection("Key").compactMap { $0.split(separator: "/").last }) == ["latest.json", "in-progress.json"])
        }
    }

    @Test func cachedVariableTracksRemoteListingsAndNewLocalDirectories() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            let chunk = Mutex(1)
            app.get { request -> String in
                let prefix = request.query[String.self, at: "prefix"] ?? ""
                let child: String
                switch prefix {
                case "": child = "data/"
                case "data/": child = "data/dwd_icon/"
                case "data/dwd_icon/": child = "data/dwd_icon/temperature_2m/"
                case "data/dwd_icon/temperature_2m/":
                    let index = chunk.withLock { $0 }
                    return """
                    <ListBucketResult><Contents><Key>\(prefix)chunk_\(index).om</Key>
                    <LastModified>2026-01-01T00:00:00.000Z</LastModified><Size>5</Size>
                    <ETag>&quot;test&quot;</ETag></Contents></ListBucketResult>
                    """
                default:
                    Issue.record("Unexpected object request during listing")
                    return "<ListBucketResult/>"
                }
                return "<ListBucketResult><CommonPrefixes><Prefix>\(child)</Prefix></CommonPrefixes></ListBucketResult>"
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let server = S3ServerHealth(client: app.http1Client, logger: app.logger,
                                        servers: [.init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)], checksHealth: false)
            let fs = try OmFileSystemManager(paths: ["data": url.path], server: server)
            let variable = OmFileSystemManager.Variable(name: "temperature_2m", ensembleMember: 0, previousDay: 0)
            #expect(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunkRange == 1..<2)
            chunk.withLock { $0 = 2 }
            await fs.backgroundTaskRemote(now: Timestamp.now().add(121))
            #expect(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunkRange == 2..<3)

            let folder = url.appendingPathComponent("dwd_icon/temperature_2m")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let localChunk = folder.appendingPathComponent("chunk_2.om")
            try Data().write(to: localChunk)
            try Data().write(to: folder.appendingPathComponent("chunk_3.om"))
            await fs.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_3.om")
            #expect(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunkRange == 2..<4)

            let raw = try #require(try await fs.file(at: "data/dwd_icon/temperature_2m/chunk_2.om", remote: true))
            let local = try #require(raw.local)
            let remote = try #require(raw.remote?.file)
            let typed = try #require(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunk(2))
            #expect(typed.local === local)
            #expect(typed.remote?.file === remote)

            let prefix = "data/dwd_icon/temperature_2m/"
            let listing = try await fs.listObjectsXML(path: prefix, localOnly: false)
            #expect(listing.xmlFirst("KeyCount") == "2")
            #expect(Set(listing.xmlSection("Key").map(String.init)) == [prefix + "chunk_2.om", prefix + "chunk_3.om"])
            #expect(Array(listing.xmlSection("Size")) == ["0", "0"])

            chunk.withLock { $0 = 4 }
            await fs.backgroundTaskRemote(now: Timestamp.now().add(121))
            let inventory = try #require(try await fs.files(domain: .dwd_icon, variable: variable, remote: true))
            #expect(inventory.chunkRange == 2..<5)
            #expect(inventory.chunk(4)?.remote != nil)
            let future = TimerangeDt(start: Timestamp(16 * 3600), nTime: 4, dtSeconds: 3600)
            try await fs.withChunks(domain: .dwd_icon, variable: variable, time: future, chunkLength: 4,
                                    masterTimeRange: nil, rolling: false) { _, _ in
                Issue.record("A cached remote chunk extended the local forecast")
            }

            chunk.withLock { $0 = 1 }
            await fs.backgroundTaskRemote(now: Timestamp.now().add(121))
            let localOnly = try #require(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunk(2))
            #expect(localOnly.local === local)
            #expect(localOnly.remote == nil)

            chunk.withLock { $0 = 2 }
            await fs.backgroundTaskRemote(now: Timestamp.now().add(121))
            let restored = try #require(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunk(2)?.remote?.file)
            try FileManager.default.removeItem(at: localChunk)
            await fs.backgroundTaskLocal(now: Timestamp.now().add(6))
            let remoteOnly = try #require(try await fs.files(domain: .dwd_icon, variable: variable, remote: true)?.chunk(2))
            #expect(remoteOnly.local == nil)
            #expect(remoteOnly.remote?.file === restored)
        }
    }

    private func makeSeries(fs: OmFileSystemManager, remoteNames: [String]) async throws -> OpenMeteoFileTree.VariableFiles<TestPayload> {
        let server = S3ServerHealth(client: .shared, logger: .init(label: "series-fallback-test"), servers: [], checksHealth: false)
        let node = OpenMeteoFileTree.Series<TestPayload>(prefix: "")
        for name in remoteNames {
            let remote = OmRemoteFile(directory: "", objectName: name, contentLength: 5, lastModified: .init(0), eTag: "\"test\"")
            let disk = try await fs.file(at: "data/dwd_icon/temperature_2m/" + name, remote: false)?.local
            let key = try #require(node.fileKey(name))
            node.setFile(.init(local: disk, remote: .init(file: remote, context: server)), for: key)
        }
        return node.files
    }

    @Test(arguments: ["chunk_1.om", "year_2025.om", "master_0.om", "rolling.om"], [false, true])
    func seriesFallsBackAfterLocalDeletion(name: String, duringRetry: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = url.appendingPathComponent(name)
        try Data("local".utf8).write(to: path)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let series = try await makeSeries(fs: fs, remoteNames: [name])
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
        case "chunk_1.om": result = try await fs.with(series.chunk(1), read)
        case "year_2025.om": result = try await fs.with(series.year(2025), read)
        case "master_0.om": result = try await fs.with(series.master, read)
        default: result = try await fs.with(series.rolling, read)
        }
        #expect(result == "remote")
    }

    @Test(arguments: [true, false])
    func sharedDirectorySurvivesRemovalFromOneSource(localFirst: Bool) throws {
        let parent = OpenMeteoFileTree.DataTree(prefix: "data/dwd_icon/")
        let series = try #require(parent.child("temperature_2m", create: true) as? OpenMeteoFileTree.VariableDirectory)
        let directory = OmLocalDirectory(fd: .nullDevice, inode: 0, prefix: series.state.prefix)
        series.state.local = directory
        series.state.remote = OmRemoteListing()
        let server = S3ServerHealth(client: .shared, logger: .init(label: "removal-test"), servers: [], checksHealth: false)
        let disk = OmLocalFile(directory: directory, name: "chunk_1.om", inode: 1)
        let cloud = OmRemoteFile(directory: series.state.prefix, objectName: disk.name, contentLength: 5, lastModified: .init(0), eTag: "\"test\"")
        series.setFile(.init(local: disk, remote: .init(file: cloud, context: server)), for: .chunk(1))

        parent.removeContentsLocal(preserveFiles: [], preserveDirectories: ["temperature_2m"])
        let kept = parent.removeContentsRemote(preserveFiles: [], preserveDirectories: ["temperature_2m"])
        #expect(kept.isEmpty)
        #expect(series.files.chunk(1)?.local === disk)
        #expect(series.files.chunk(1)?.remote?.file === cloud)

        let retired: [OmRemoteFile]
        if localFirst {
            parent.removeContentsLocal(preserveFiles: [], preserveDirectories: [])
            #expect(parent.children["temperature_2m"] === series)
            #expect(series.files.chunk(1)?.local == nil)
            #expect(series.files.chunk(1)?.remote?.file === cloud)
            retired = parent.removeContentsRemote(preserveFiles: [], preserveDirectories: [])
        } else {
            retired = parent.removeContentsRemote(preserveFiles: [], preserveDirectories: [])
            #expect(parent.children["temperature_2m"] === series)
            #expect(series.files.chunk(1)?.local === disk)
            #expect(series.files.chunk(1)?.remote == nil)
            parent.removeContentsLocal(preserveFiles: [], preserveDirectories: [])
        }
        #expect(parent.children.isEmpty)
        #expect(series.files.chunkRange.isEmpty)
        #expect(retired.count == 1 && retired.first === cloud)
    }

    @Test func seriesTracksLocalChunksSeparatelyFromSparseRanges() throws {
        let node = OpenMeteoFileTree.Series<TestPayload>(prefix: "")
        let directory = OmLocalDirectory(fd: .nullDevice, inode: 0, prefix: "")
        let server = S3ServerHealth(client: .shared, logger: .init(label: "series-range-test"), servers: [], checksHealth: false)
        for name in ["chunk_-5.om", "chunk_3.om", "chunk_20.om", "year_2000.om", "year_2025.om"] {
            let remote = OmRemoteFile(directory: "", objectName: name, contentLength: 5, lastModified: .init(0), eTag: "\"test\"")
            node.setFile(.init(local: nil, remote: .init(file: remote, context: server)), for: try #require(node.fileKey(name)))
        }
        let original = node.files
        #expect(original.chunkRange == -5..<21)
        let key = try #require(node.fileKey("chunk_3.om"))
        let disk = OmLocalFile(directory: directory, name: "chunk_3.om", inode: 1)
        node.setFile(.init(local: disk, remote: original.chunk(3)?.remote), for: key)
        #expect(node.files.chunkRange == -5..<21)
        #expect(node.files.lastLocalChunk == 3)
        node.setFile(nil, for: try #require(node.fileKey("chunk_-5.om")))
        #expect(node.files.chunkRange == 3..<21)
        let newer = try #require(node.fileKey("chunk_20.om"))
        let newerLocal = OmLocalFile(directory: directory, name: "chunk_20.om", inode: 2)
        node.setFile(.init(local: newerLocal, remote: original.chunk(20)?.remote), for: newer)
        #expect(node.files.lastLocalChunk == 20)
        node.removeContentsLocal(preserveFiles: [.chunk(3)], preserveDirectories: [])
        #expect(node.files.lastLocalChunk == 3)
        #expect(node.files.chunk(20)?.remote?.file === original.chunk(20)?.remote?.file)
        #expect(node.files.chunkRange == 3..<21)
        let retired = node.removeContentsRemote(preserveFiles: [.year(2000)], preserveDirectories: [])
        #expect(Set(retired.map(\.objectName)) == ["chunk_3.om", "chunk_20.om", "year_2025.om"])
        #expect(node.files.chunk(3)?.local === disk)
        #expect(node.files.chunk(3)?.remote == nil)
        #expect(node.files.chunkRange == 3..<4)
        #expect(node.files.yearRange == 2000..<2001)
        #expect(original.yearRange == 2000..<2026)
        node.removeContentsLocal(preserveFiles: [], preserveDirectories: [])
        #expect(node.files.lastLocalChunk == nil)
        #expect(node.files.chunkRange.isEmpty)
    }

    @Test func seriesPreservesLocalResultsAndExposesAllChunks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("local".utf8).write(to: url.appendingPathComponent("chunk_1.om"))
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let series = try await makeSeries(fs: fs, remoteNames: ["chunk_0.om", "chunk_1.om", "chunk_2.om"])
        #expect(try await fs.with(series.chunk(1)) { $0.source } == "local")
        let optional: String?? = try await fs.with(series.chunk(1)) {
            $0.source == "local" ? nil : "remote"
        }
        #expect(optional != nil)
        #expect(optional! == nil)
        #expect(try await fs.with(series.chunk(0)) { $0.source } == "remote")
        #expect(try await fs.with(series.chunk(2)) { $0.source } == "remote")
        #expect(try await fs.with(series.year(2025)) { $0.source } == nil)
        await #expect(throws: (any Error).self) {
            try await fs.with(series.chunk(1)) { _ -> String in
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
        try FileManager.default.createDirectory(at: url.appendingPathComponent("data/dwd_icon/static"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = "data/dwd_icon/static/missing.om"
        let present = "data/dwd_icon/static/present.om"
        for name in [missing, present] {
            try Data("local".utf8).write(to: url.appendingPathComponent(name))
        }

        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            let listings = Mutex(0)
            app.get("**") { request -> Response in
                if request.url.path.hasSuffix(missing) || request.url.path.hasSuffix(present) {
                    return Response(status: .partialContent, headers: ["ETag": "\"test\"", "Content-Range": "bytes 0-4/5"], body: .init(string: "cloud"))
                }
                listings.withLock { $0 += 1 }
                let prefix = request.query[String.self, at: "prefix"] ?? ""
                if let slash = missing.dropFirst(prefix.count).firstIndex(of: "/") {
                    return Response(status: .ok, body: .init(string: "<ListBucketResult><CommonPrefixes><Prefix>\(missing[...slash])</Prefix></CommonPrefixes></ListBucketResult>"))
                }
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
            let manager = try OmFileSystemManager(paths: ["": url.path], server: server)
            let localOnly = try OmFileSystemManager(paths: ["": url.path])
            _ = try await manager.localDirectory(at: "data/dwd_icon/static/")
            _ = try await localOnly.localDirectory(at: "data/dwd_icon/static/")
            try FileManager.default.removeItem(at: url.appendingPathComponent(missing))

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
