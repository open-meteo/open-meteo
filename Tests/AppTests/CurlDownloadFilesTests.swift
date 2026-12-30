import AsyncHTTPClient
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting
@testable import App

struct CurlDownloadFilesTests {
    private struct ShutdownServer: LifecycleHandler {
        func shutdownAsync(_ application: Application) async {
            await application.server.shutdown()
        }
    }

    @Test func ensembleReusesControlAndCachedMembersByRun() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let requests = Mutex(0)
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, "**") { request in
                Response(status: .ok, body: .init(data: try Self.windFields(for: request)))
            }
            app.get("**") { request in
                requests.withLock { $0 += 1 }
                let data = try Self.windFields(for: request)
                let range = "0-\(data.count - 1)"
                #expect(request.headers.first(name: "Range") == "bytes=\(range)")
                return Response(status: .partialContent, headers: ["Content-Range": "bytes \(range)/\(data.count)"], body: .init(data: data))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let base = "http://127.0.0.1:\(port)/"
            let curl = Curl(logger: app.logger, client: HTTPClient.shared)
            let command = DownloadEcmwfCommand()
            let run = Timestamp(2026, 11, 24)
            let wind = EcmwfVariable.wind_u_component_10m
            _ = try await command.downloadRunGribFiles(curl: curl, root: directory, domain: .ifs01, base: base, run: run, hours: [0, 3], variables: [wind], downloadConcurrent: 2)
            #expect(requests.withLock { $0 } == 2)

            // The source omits temperature. Its absence must not trigger a re-download.
            for _ in 0..<2 {
                let result = try await command.downloadRunGribFiles(curl: curl, root: directory, domain: .ifs01_ensemble, base: base, run: run, hours: [0, 3], variables: [wind, .temperature_2m], downloadConcurrent: 2)
                let files = try #require(result.files[wind])
                try #require(files.count == 2)
                #expect(files[0].fields.map(\.member) == [0, 0])
                #expect(files[1].fields.map(\.member) == [1, 2, 1, 2])
                #expect(files[1].fields.map(\.hour) == [0, 0, 3, 3])
                #expect(requests.withLock { $0 } == 4)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == [
                "2026112400-wind_u_component_10m-control.grib2", "2026112400-wind_u_component_10m-members.grib2"
            ])
            _ = try await command.downloadRunGribFiles(curl: curl, root: directory, domain: .ifs01, base: base, run: run.add(hours: 6), hours: [0, 3], variables: [wind], downloadConcurrent: 2)
            #expect(requests.withLock { $0 } == 6)
        }
    }

    private static func windFields(for request: Request) throws -> Data {
        var message = try #require(Data(base64Encoded: EcmwfLocalGribFileTests.wind))
        let members = request.url.path.contains("/enfo/") ? 1...2 : 0...0
        let hour: UInt8 = request.url.path.contains("-3h-") ? 3 : 0
        var data = Data()
        for member in members {
            // Both wind components carry their own GRIB2 product definition.
            for start in [109, 182] {
                message[start + 21] = hour
                message[start + 35] = UInt8(member)
            }
            data.append(message)
        }
        return data
    }

    @Test(arguments: [1, 4]) func streamsRangesInOrderWithBoundedRequests(concurrent: Int) async throws {
        // Distinct full ranges followed by a one-byte tail.
        let payload = Data(repeating: 1, count: 1 << 20) + Data(repeating: 2, count: 1 << 20) + Data([3])
        let observed = Mutex((active: 0, maximum: 0))
        let secondFile = DownloadTestSignal()
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, ":file") { _ in Response(status: .ok, body: .init(data: payload)) }
            app.get(":file") { request async throws -> Response in
                let bounds = try #require(request.headers.first(name: "Range")).dropFirst(6).split(separator: "-")
                let start = try #require(Int(bounds[0]))
                let end = try #require(Int(bounds[1]))
                observed.withLock {
                    $0.active += 1
                    $0.maximum = max($0.maximum, $0.active)
                }
                defer { observed.withLock { $0.active -= 1 } }
                // Three ranges per file. Force file B to start before A's first range returns.
                if request.url.path == "/a" && start == 0 && concurrent > 1 {
                    #expect(await secondFile.wait())
                } else if request.url.path == "/b" {
                    secondFile.signal()
                }
                return Response(status: .partialContent, headers: [
                    "Content-Range": "bytes \(start)-\(end)/\(payload.count)"
                ], body: .init(data: payload.subdata(in: start..<(end + 1))))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let curl = Curl(logger: app.logger, client: HTTPClient.shared, chunkSizeMB: 1)
            var received = ByteBuffer()
            var lengths = [Int]()
            let files = ["a", "b"].map { "http://127.0.0.1:\(port)/\($0)" }
            try await curl.downloadChunked(files: files, nConcurrent: concurrent) { chunk in
                #expect(chunk.fileIndex == lengths.count)
                received.writeImmutableBuffer(chunk.bytes)
                if let length = chunk.finalLength {
                    #expect(received == ByteBuffer(data: payload))
                    received.clear()
                    lengths.append(length)
                }
            }
            #expect(lengths == [payload.count, payload.count])
            #expect(observed.withLock { $0.maximum } <= concurrent)
        }
    }

    @Test(arguments: [false, true])
    func buffersOrderedChunksDuringSlowConsumption(failConsumer: Bool) async throws {
        struct ConsumerError: Error {}
        let secondStarted = DownloadTestSignal()
        let fifthStarted = DownloadTestSignal()
        let delivered = Mutex(0)
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, ":index") { _ in Response(status: .ok, body: .init(data: Data([0]))) }
            app.get(":index") { request async throws -> Response in
                let index = try #require(request.parameters.get("index", as: Int.self))
                #expect(request.headers.first(name: "Range") == "bytes=0-0")
                // Two active ranges, three buffered chunks and one in the consumer.
                #expect(index < delivered.withLock { $0 } + 6)
                if index == 0 {
                    #expect(await secondStarted.wait())
                } else if index == 1 {
                    secondStarted.signal()
                } else if index == 4 {
                    fifthStarted.signal()
                }
                return Response(status: .partialContent, headers: ["Content-Range": "bytes 0-0/1"], body: .init(data: Data([UInt8(index)])))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let curl = Curl(logger: app.logger, client: HTTPClient.shared)
            let files = (0..<9).map { "http://127.0.0.1:\(port)/\($0)" }
            do {
                try await curl.downloadChunked(files: files, nConcurrent: 2) { chunk in
                    #expect(chunk.fileIndex == delivered.withLock { $0 })
                    #expect(chunk.bytes == ByteBuffer(bytes: [UInt8(chunk.fileIndex)]))
                    #expect(chunk.finalLength == 1)
                    if chunk.fileIndex == 0 {
                        // The fifth GET must start while the first callback is still busy.
                        #expect(await fifthStarted.wait())
                        if failConsumer { throw ConsumerError() }
                    }
                    delivered.withLock { $0 += 1 }
                }
                #expect(!failConsumer)
                #expect(delivered.withLock { $0 } == 9)
            } catch is ConsumerError {
                #expect(failConsumer)
                #expect(delivered.withLock { $0 } == 0)
            }
        }
    }

    @Test func retriesBeforeDeliveringTruncatedChunks() async throws {
        let payload = Data([1, 2, 3])
        let attempts = Mutex(0)
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, "file") { _ in Response(status: .ok, body: .init(data: payload)) }
            app.get("file") { _ -> Response in
                let attempt = attempts.withLock { $0 += 1; return $0 }
                // The consumer must never receive the truncated first attempt.
                return Response(status: .partialContent, headers: ["Content-Range": "bytes 0-2/3"],
                                body: .init(data: attempt == 1 ? Data([255]) : payload))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let curl = Curl(logger: app.logger, client: HTTPClient.shared)
            var received = ByteBuffer()
            var lengths = [Int]()
            try await curl.downloadChunked(files: ["http://127.0.0.1:\(port)/file"], nConcurrent: 2) { chunk in
                received.writeImmutableBuffer(chunk.bytes)
                if let length = chunk.finalLength { lengths.append(length) }
            }
            #expect(lengths == [payload.count])
            #expect(received == ByteBuffer(data: payload))
            #expect(attempts.withLock { $0 } == 2)
        }
    }

}

/// Coordinate concurrent range requests even on a busy CI runner.
struct DownloadTestSignal: Sendable {
    private let channel = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))

    func signal() {
        channel.continuation.yield(())
    }

    func wait() async -> Bool {
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            channel.continuation.finish()
        }
        defer { timeout.cancel() }
        for await _ in channel.stream { return true }
        return false
    }
}
