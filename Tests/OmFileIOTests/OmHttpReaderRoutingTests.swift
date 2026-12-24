import Testing
import Vapor
import Synchronization
import OmTime
@testable import OmFileIO

struct OmHttpReaderRoutingTests {
    @Test func objectPathsKeepStableUTF8Hashes() {
        #expect("data/model/temperature_2m/".fnv1aHash64.addFnv1aHash("chunk_1500.om") == 0xd9289fd9e90bd79b)
        #expect("data/météo/".fnv1aHash64.addFnv1aHash("風.om") == 0x35389194df10d5fc)
    }

    @Test(arguments: ["", "data/model/temperature_2m/"])
    func objectReadsUseDirectoryEndpoint(prefix: String) async throws {
        var apps = [Application]()
        let requests = Mutex([Int]())
        do {
            var endpoints = [S3BucketEndpoint]()
            for index in 0..<2 {
                let app = try await Application.make(.testing)
                apps.append(app)
                app.on(.HEAD, "**") { _ -> Response in
                    requests.withLock { $0.append(index) }
                    return Response(status: .ok, headers: [
                        "Content-Length": "1", "ETag": "\"replica-\(index)\"",
                        "Last-Modified": "Wed, 11 Nov 2026 12:00:00 GMT"
                    ])
                }
                app.get("**") { request -> Response in
                    requests.withLock { $0.append(index) }
                    #expect(request.headers.first(name: "Range") == "bytes=0-0")
                    #expect(request.headers.first(name: "If-Match") == "\"replica-\(index)\"")
                    return Response(status: .partialContent, body: .init(string: "x"))
                }
                try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
                let port = try #require(app.http.server.shared.localAddress?.port)
                endpoints.append(.init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil))
            }
            let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: endpoints, checksHealth: false)
            let directoryEndpoint = try await context.getServerFor(hash: prefix.fnv1aHash64)
            let expectedIndex = try #require(endpoints.firstIndex(of: directoryEndpoint))
            // Pick a key that would go to the other replica under full-object hashing.
            var object: String?
            for index in 0..<100 {
                let candidate = "\(prefix)chunk_\(index).om"
                if try await context.getServerFor(hash: candidate.fnv1aHash64) != directoryEndpoint {
                    object = "chunk_\(index).om"
                    break
                }
            }
            let key = try #require(object)
            let reader = try await OmHttpReaderBackend(context: context, directory: prefix, objectName: key)
            #expect(reader.eTag == "\"replica-\(expectedIndex)\"")
            #expect(try await reader.getData(offset: 0, count: 1).readableBytes == 1)
            let listedReader = OmHttpReaderBackend(context: context, directory: prefix, objectName: key, count: 1,
                                                   eTag: "\"replica-\(expectedIndex)\"", lastModified: Timestamp(1))
            #expect(try await listedReader.getData(offset: 0, count: 1).readableBytes == 1)
            #expect(requests.withLock { $0 } == [expectedIndex, expectedIndex, expectedIndex])
        } catch {
            for app in apps {
                await app.http.server.shared.shutdown()
                try await app.asyncShutdown()
            }
            throw error
        }
        for app in apps {
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
        }
    }
}
