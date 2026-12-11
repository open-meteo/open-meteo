import VaporTesting
import AsyncHTTPClient
import Foundation
@testable import App
import Testing
import Vapor
import OmFileIO
import Synchronization

@Suite struct SyncCommandTests {
    @Test(arguments: ["temperature_2m", "really_download_only_primary_variables", "really_download_all_variables", "really_download_all_previous_day"])
    func bestMatchProbabilityModelsOnlySyncProbability(selection: String) throws {
        let models = try SyncCommand.parseModels("best_match")
        for model in SyncCommand.bestMatchProbabilityModels {
            #expect(models.contains(model))
            #expect(SyncCommand.variablesForModel(model, bestMatch: true, variables: [selection, "static"]) == ["precipitation_probability", "static"])
            #expect(SyncCommand.variablesForModel(model, bestMatch: false, variables: [selection, "static"]) == [selection, "static"])
        }
        for model in SyncCommand.bestMatchModels {
            #expect(SyncCommand.variablesForModel(model, bestMatch: true, variables: [selection, "static"]) == [selection, "static"])
        }
    }

    @Test func deterministicIconAddsOnlyEpsMeshFiles() throws {
        let variables = ["really_download_all_variables", "static"]
        let selections = try SyncCommand.modelSelections([("dwd_icon,dwd_icon_eu_native,dwd_icon_d2", variables)])
        let byModel = Dictionary(uniqueKeysWithValues: selections.map { ($0.model, $0.variables) })

        #expect(byModel[.dwd_icon_global_native] == variables)
        #expect(byModel[.dwd_icon_eu_native] == variables)
        #expect(byModel[.dwd_icon_global_eps_native] == ["static/grid.bin"])
        #expect(byModel[.dwd_icon_eu_eps_native] == ["static/grid.bin"])
        #expect(byModel[.dwd_icon_d2_eps_native] == nil)
    }

    @Test(arguments: ["dwd_icon_eps", "dwd_icon_global_eps_native", "best_match"])
    func existingEpsSelectionKeepsItsVariables(selection: String) throws {
        let variables = ["temperature_2m", "static"]
        let selections = try SyncCommand.modelSelections([("dwd_icon," + selection, variables)])
        let eps = selections.filter { $0.model == .dwd_icon_global_eps_native }

        #expect(eps.map(\.variables) == [selection == "best_match" ? ["precipitation_probability", "static"] : variables])
    }

    @Test(arguments: ["dwd_icon_global_eps_native", "dwd_icon_eps", "best_match"], [false, true])
    func explicitEpsSourceSuppliesMesh(selection: String, epsFirst: Bool) throws {
        let deterministic = ("dwd_icon,dwd_icon_eu", ["temperature_2m", "static"])
        let eps = (selection, ["precipitation_probability", "static"])
        let selections = try SyncCommand.modelSelections(epsFirst ? [eps, deterministic] : [deterministic, eps])
        let global = selections.filter { $0.model == .dwd_icon_global_eps_native }
        let european = selections.filter { $0.model == .dwd_icon_eu_eps_native }

        let epsServer = epsFirst ? 0 : 1
        let deterministicServer = epsFirst ? 1 : 0
        #expect(global.map(\.server) == [epsServer])
        #expect(global.map(\.variables) == [eps.1])
        let europeSelected = selection == "best_match"
        #expect(european.map(\.server) == [europeSelected ? epsServer : deterministicServer])
        #expect(european.map(\.variables) == [europeSelected ? eps.1 : ["static/grid.bin"]])
    }

    @Test func s3PoolAndIndependentHttpServer() async throws {
        let eu1 = "s3://access:secret@data-eu01.open-meteo.com/openmeteo/"
        let eu2 = "s3://access:secret@data-eu02.open-meteo.com/openmeteo/"
        let ensemble = "https://ensemble-api.open-meteo.com/"
        let groups = try SyncCommand.parseServerGroups("\(eu1),\(eu2);\(ensemble)")
        #expect(groups.map { $0.map(\.uploadServer) } == [[eu1, eu2], [ensemble]])

        let pool = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: groups[0], checksHealth: false)
        let separate = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: groups[1], checksHealth: false)
        var selected = Set<String>()
        for index in 0..<100 {
            let directory = "data/model/variable_\(index)/"
            let server = try await pool.getServerFor(hash: directory.fnv1aHash64)
            selected.insert(server.uploadServer)
            #expect(try await pool.getServerFor(hash: directory.fnv1aHash64) == server)
            #expect(try await separate.getServerFor(hash: directory.fnv1aHash64).uploadServer == ensemble)
        }
        #expect(selected == Set([eu1, eu2]))
    }

    @Test(arguments: ["http://localhost:8080/", "https://openmeteo.s3.amazonaws.com/", "s3://key:secret@host/bucket/"])
    func singleServerStillSupported(server: String) throws {
        let groups = try SyncCommand.parseServerGroups(server)
        #expect(groups.map { $0.map(\.uploadServer) } == [[server]])
    }

    @Test(arguments: ["", ";", "s3://host/bucket", "s3://host/bucket/,", "https://host/;", "s3://host/bucket/,https://api/", "ftp://host/"])
    func invalidServerGroupsFail(server: String) {
        #expect(throws: ForecastApiError.self) { try SyncCommand.parseServerGroups(server) }
    }

    @Test func listingsUseHealthyPoolDirectoryRouting() async throws {
        var apps = [Application]()
        var endpoints = [S3BucketEndpoint]()
        let requests = Mutex([(server: Int, prefix: String)]())
        let probes = Mutex(Set<Int>())
        let modelPrefix = "data/ecmwf_ifs025/"
        let directories = (0..<20).map { "\(modelPrefix)variable_\($0)/" }
        var health: S3ServerHealth?
        do {
            for index in 0..<2 {
                let app = try await Application.make(.testing)
                apps.append(app)
                app.on(.HEAD, "**") { _ -> Response in
                    probes.withLock { _ = $0.insert(index) }
                    return Response(status: .ok)
                }
                app.get("**") { request -> Response in
                    let prefix = try request.query.get(String.self, at: "prefix")
                    requests.withLock { $0.append((index, prefix)) }
                    let contents = prefix == modelPrefix
                        ? directories.map { "<CommonPrefixes><Prefix>\($0)</Prefix></CommonPrefixes>" }.joined()
                        : ""
                    return Response(status: .ok, body: .init(string: "<ListBucketResult>\(contents)</ListBucketResult>"))
                }
                try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
                let port = try #require(app.http.server.shared.localAddress?.port)
                endpoints.append(.init(rawEndpoint: "s3://access:secret@127.0.0.1:\(port)/bucket/", profile: nil))
            }
            let app = try #require(apps.first)
            let pool = S3ServerHealth(client: .shared, logger: app.logger, servers: endpoints)
            health = pool
            try await SyncCommand().syncModel(application: app, concurrent: 2, endpoint: pool,
                                              model: .ecmwf_ifs025, variablesSig: ["really_download_all_variables"],
                                              phase: .data, yearRange: nil, pastDays: 7, apikey: nil, downloadPressureNow: true, region: nil)
            #expect(probes.withLock { $0 } == Set([0, 1]))
            let listed = requests.withLock { $0 }
            #expect(Set(listed.map(\.prefix)) == Set([modelPrefix] + directories))
            #expect(Set(listed.map(\.server)) == Set([0, 1]))
            for request in listed {
                #expect(try await pool.getServerFor(hash: request.prefix.fnv1aHash64) == endpoints[request.server])
            }
        } catch {
            await health?.stopMonitoring()
            for app in apps {
                await app.http.server.shared.shutdown()
                try await app.asyncShutdown()
            }
            throw error
        }
        await health?.stopMonitoring()
        for app in apps {
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
        }
    }

    @Test func boxAndPolygonCannotBeCombined() async throws {
        let app = try await Application.make(.testing)
        var context = CommandContext(console: app.console, input: CommandInput(arguments: ["sync", "ecmwf_ifs025", "temperature_2m", "--bounding-box", "1,2,3,4", "--polygon", "[[[[0,0], [1,0], [1,1], [0,0]]]]"]))
        context.application = app
        await #expect(throws: ForecastApiError.self) { try await SyncCommand().run(using: &context) }
        try await app.asyncShutdown()
    }

    @Test func regionalReadOptionsParse() throws {
        var input = CommandInput(arguments: ["sync", "ecmwf_ifs025", "temperature_2m", "--max-merge-gap-bytes", "1MB", "--max-concurrent-reads", "10"])
        let signature = try SyncCommand.Signature(from: &input)
        #expect(try ByteSizeParser.parseSizeStringToBytes(#require(signature.maxMergeGapBytes)) == 1024 * 1024)
        #expect(signature.maxConcurrentReads == 10)
        #expect(input.arguments.isEmpty)
    }

    @Test(arguments: [
        ["--max-merge-gap-bytes", "2MB"], ["--max-merge-gap-bytes", "\\-1KB"],
        ["--max-merge-gap-bytes", "nanMB"], ["--max-merge-gap-bytes", "1e100MB"],
        ["--max-concurrent-reads", "0"], ["--max-concurrent-reads", "33"],
        ["--concurrent", "0"], ["--concurrent", "33"]
    ])
    func invalidReadOptionsFailBeforeDownloading(options: [String]) async throws {
        let app = try await Application.make(.testing)
        var context = CommandContext(console: app.console, input: CommandInput(arguments: ["sync", "ecmwf_ifs025", "temperature_2m"] + options))
        context.application = app
        await #expect(throws: (any Error).self) { try await SyncCommand().run(using: &context) }
        try await app.asyncShutdown()
    }
}

struct SyncDownloadTests {
    private struct ShutdownServer: LifecycleHandler {
        func shutdownAsync(_ application: Application) async {
            await application.server.shutdown()
        }
    }

    @Test func allServerGroupsSyncStaticFilesBeforeDataWithIfsFirst() async throws {
        let observed = Mutex((active: 0, maximum: 0, prefixes: [String]()))
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.get { request async throws -> Response in
                let prefix = try request.query.get(String.self, at: "prefix")
                observed.withLock {
                    $0.active += 1
                    $0.maximum = max($0.maximum, $0.active)
                    $0.prefixes.append(prefix)
                }
                defer { observed.withLock { $0.active -= 1 } }
                try await Task.sleep(for: .milliseconds(20))
                return Response(status: .ok, body: .init(string: "<ListBucketResult></ListBucketResult>"))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let server = "http://127.0.0.1:\(port)/"
            var context = CommandContext(console: app.console, input: CommandInput(arguments: [
                "sync", "ncep_gfs013,ecmwf_ifs;ncep_hrrr_conus", "temperature_2m", "--server", "\(server);\(server)",
                "--concurrent", "32", "--max-concurrent-reads", "32"
            ]))
            context.application = app
            try await SyncCommand().run(using: &context)
            let result = observed.withLock { $0 }
            #expect(result.maximum == 1)
            let models = ["data/ecmwf_ifs/", "data/ncep_gfs013/", "data/ncep_hrrr_conus/"]
            #expect(result.prefixes == models.map { $0 + "static/" } + models)
        }
    }

    @Test(arguments: [1, 3]) func sharedRequestLimitAndAtomicReplacement(concurrent: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payloads = [Data((0..<210_000).map { UInt8($0 % 251) }), Data(repeating: 42, count: 110_000), Data(), Data([7])]
        let old = Data("old destination".utf8)
        let modified = "Mon, 01 Jun 2026 12:00:00 GMT"
        let observed = Mutex((active: 0, maximum: 0, firstFinished: false, overlapped: false))
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, ":file") { _ -> Response in
                Issue.record("Listing metadata should avoid HEAD requests")
                return Response(status: .internalServerError)
            }
            app.get(":file") { request async throws -> Response in
                let index = Int(request.parameters.get("file")!)!
                #expect(request.headers.first(name: "If-Match") == "\"version1\"")
                #expect(request.headers.first(name: "If-Unmodified-Since") == modified)
                let bounds = try #require(request.headers.first(name: "Range")).dropFirst(6).split(separator: "-")
                let range = try #require(Int(bounds[0]))..<(try #require(Int(bounds[1])) + 1)
                observed.withLock {
                    $0.active += 1
                    $0.maximum = max($0.maximum, $0.active)
                    if index == 1 && !$0.firstFinished { $0.overlapped = true }
                }
                defer { observed.withLock { $0.active -= 1 } }
                if index == 0 && range.lowerBound == 0 {
                    try await Task.sleep(for: .milliseconds(300))
                    #expect(try Data(contentsOf: directory.appendingPathComponent("0")) == old)
                    observed.withLock { $0.firstFinished = true }
                } else {
                    try await Task.sleep(for: .milliseconds(20))
                }
                return Response(status: .partialContent, headers: [
                    "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(payloads[index].count)",
                    "ETag": "\"version1\""
                ], body: .init(data: payloads[index].subdata(in: range)))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let files = try payloads.indices.map { index in
                let path = directory.appendingPathComponent("\(index)")
                try old.write(to: path)
                return SyncCommand.SyncFileDownload(url: "http://127.0.0.1:\(port)/\(index)", path: path.path,
                                                    size: payloads[index].count, eTag: "\"version1\"", lastModified: modified)
            }
            try await SyncCommand().downloadFiles(client: app.http1Client, files: files, nConcurrent: concurrent,
                                                   logger: app.logger, progress: .init(logger: app.logger, totalSize: nil), chunkSize: 100_000)
            for index in payloads.indices {
                let url = URL(fileURLWithPath: files[index].path)
                #expect(try Data(contentsOf: url) == payloads[index])
                let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                #expect(date == ISO8601DateFormatter().date(from: "2026-06-01T12:00:00Z"))
                #expect(!FileManager.default.fileExists(atPath: files[index].path + "~"))
            }
            let result = observed.withLock { $0 }
            #expect(result.maximum <= concurrent)
            if concurrent > 1 { #expect(result.overlapped) }
        }
    }

    @Test func changedRemoteFileRefreshesMetadataAndRestarts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("file")
        let old = Data("keep until complete".utf8)
        try old.write(to: path)
        let payload = Data((0..<2500).map { UInt8($0 % 251) })
        let requests = Mutex((heads: 0, stale: 0))
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.on(.HEAD, "file") { _ throws -> Response in
                requests.withLock { $0.heads += 1 }
                #expect(try Data(contentsOf: path) == old)
                return Response(status: .ok, headers: ["ETag": "\"new\""], body: .init(data: payload))
            }
            app.get("file") { request throws -> Response in
                if request.headers.first(name: "If-Match") == "\"old\"" {
                    requests.withLock { $0.stale += 1 }
                    return Response(status: .preconditionFailed)
                }
                #expect(request.headers.first(name: "If-Match") == "\"new\"")
                let bounds = try #require(request.headers.first(name: "Range")).dropFirst(6).split(separator: "-")
                let range = try #require(Int(bounds[0]))..<(try #require(Int(bounds[1])) + 1)
                return Response(status: .partialContent, headers: [
                    "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(payload.count)", "ETag": "\"new\""
                ], body: .init(data: payload.subdata(in: range)))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let file = SyncCommand.SyncFileDownload(url: "http://127.0.0.1:\(port)/file", path: path.path,
                                                    size: 3000, eTag: "\"old\"", lastModified: nil)
            try await SyncCommand().downloadFiles(client: app.http1Client, files: [file], nConcurrent: 3,
                                                   logger: app.logger, progress: .init(logger: app.logger, totalSize: nil), chunkSize: 1000)
            #expect(try Data(contentsOf: path) == payload)
            #expect(requests.withLock { $0.heads } == 1)
            #expect(requests.withLock { $0.stale } >= 1)
        }
    }

    @Test func streamsFragmentsToDiskAndRetriesTruncatedRanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("file")
        let old = Data("old".utf8)
        try old.write(to: path)
        let payload = Data((0..<50_000).map { UInt8($0 % 251) })
        let attempts = Mutex(0)
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.get("file") { _ -> Response in
                let attempt = attempts.withLock { $0 += 1; return $0 }
                return Response(status: .partialContent, headers: ["Content-Range": "bytes 0-49999/50000"], body: .init(managedAsyncStream: { writer in
                    if attempt == 1 {
                        try await writer.write(.buffer(ByteBuffer(bytes: Array(repeating: UInt8(255), count: 1024))))
                        #if !os(Linux)
                        // The fragment reaches disk before the response (or range) finishes.
                        let temporary = URL(fileURLWithPath: path.path + "~")
                        for _ in 0..<100 {
                            if (try? Data(contentsOf: temporary).count) == 1024 { break }
                            try await Task.sleep(for: .milliseconds(10))
                        }
                        #expect(try Data(contentsOf: temporary) == Data(repeating: 255, count: 1024))
                        #endif
                        #expect(try Data(contentsOf: path) == old)
                        // End early. The next attempt must overwrite these incorrect bytes.
                    } else {
                        for offset in stride(from: 0, to: payload.count, by: 1024) {
                            let end = min(offset + 1024, payload.count)
                            try await writer.write(.buffer(ByteBuffer(data: payload.subdata(in: offset..<end))))
                        }
                    }
                }))
            }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let file = SyncCommand.SyncFileDownload(url: "http://127.0.0.1:\(port)/file", path: path.path,
                                                    size: payload.count, eTag: nil, lastModified: nil)
            try await SyncCommand().downloadFiles(client: app.http1Client, files: [file], nConcurrent: 3,
                                                   logger: app.logger, progress: .init(logger: app.logger, totalSize: nil))
            #expect(try Data(contentsOf: path) == payload)
            #expect(attempts.withLock { $0 } == 2)
        }
    }

    @Test func invalidRangePreservesDestinationAndCleansTemporaryFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("file")
        let old = Data("old".utf8)
        try old.write(to: path)
        try await withApp { app in
            app.lifecycle.use(ShutdownServer())
            app.get("file") { _ in Response(status: .ok, body: .init(string: "bad")) }
            try await app.server.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let file = SyncCommand.SyncFileDownload(url: "http://127.0.0.1:\(port)/file", path: path.path,
                                                    size: 3, eTag: nil, lastModified: nil)
            await #expect(throws: CurlMemoryDownloadError.self) {
                try await SyncCommand().downloadFiles(client: app.http1Client, files: [file], nConcurrent: 2,
                                                       logger: app.logger, progress: .init(logger: app.logger, totalSize: nil))
            }
            #expect(try Data(contentsOf: path) == old)
            #expect(!FileManager.default.fileExists(atPath: path.path + "~"))
        }
    }
}
