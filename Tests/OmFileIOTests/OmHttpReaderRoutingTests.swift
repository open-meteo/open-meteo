import Foundation
import OmFileFormat
import Testing
import Vapor
import Synchronization
import OmTime
@testable import OmFileIO

struct OmHttpReaderRoutingTests {
    @Test(arguments: [false, true])
    func authenticationIsValidAcrossRetries(s3: Bool) async throws {
        let app = try await Application.make(.testing)
        let headers = Mutex<[HTTPHeaders]>([])
        app.get("range.om") { request throws -> Response in
            #expect(request.headers.first(name: "Range") == "bytes=65536-131071")
            #expect(request.headers.first(name: "If-Match") == "\"version\"")
            #expect(request.headers.first(name: "Accept-Encoding") == "identity")
            if s3 {
                let host = try #require(request.headers.first(name: "Host"))
                let signer = AWSSigner(accessKey: "access", secretKey: "secret/encoded", region: "us-west-2", service: "s3")
                try signer.verify(url: "http://\(host)/range.om", method: .GET, headers: request.headers,
                                  payloadHashSha256: Data().sha256Hex)
            } else {
                #expect(request.headers.basicAuthorization?.username == "access")
                #expect(request.headers.basicAuthorization?.password == "secret/encoded")
            }
            let attempt = headers.withLock { $0.append(request.headers); return $0.count }
            if attempt == 1 { return Response(status: .serviceUnavailable) }
            return Response(status: .partialContent, body: .init(data: Data(repeating: 7, count: 65_536)))
        }
        do {
            try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let endpoint = "\(s3 ? "s3" : "http")://access:secret%2Fencoded@127.0.0.1:\(port)/"
            let context = S3ServerHealth(client: .shared, logger: .init(label: "auth-test"),
                servers: [.init(rawEndpoint: endpoint, profile: nil)], checksHealth: false)
            let reader = OmHttpReaderBackend(context: context, directory: "", objectName: "range.om",
                count: 131_072, eTag: "\"version\"", lastModified: .init(1))
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
            defer { try? FileManager.default.removeItem(atPath: path) }
            let cache = AtomicCacheCoordinator(cache: try AtomicBlockCache<MmapFile>(file: path, blockSize: 65_536, blockCount: 64),
                                               maxConcurrentFetches: 1)
            let cached = OmReaderBlockCache(backend: reader, cache: cache, cacheKey: 1)
            let result = try await cached.getData(offset: 65_536, count: 65_536)
            #expect(result.count == 65_536)
            #expect(headers.withLock { $0.count } == 2)
            headers.withLock { $0.removeAll() }
            #expect(try await reader.getData(offset: 65_536, count: 65_536).readableBytes == 65_536)
            #expect(headers.withLock { $0.count } == 2)
        } catch {
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
            throw error
        }
        await app.http.server.shared.shutdown()
        try await app.asyncShutdown()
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
