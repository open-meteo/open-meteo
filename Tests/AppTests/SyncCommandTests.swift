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
                                              yearRange: nil, pastDays: 7, apikey: nil, downloadPressureNow: true, region: nil)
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
        ["--concurrent", "0"], ["--concurrent", "33"],
        ["--concurrent", "13", "--max-concurrent-reads", "10"]
    ])
    func invalidReadOptionsFailBeforeDownloading(options: [String]) async throws {
        let app = try await Application.make(.testing)
        var context = CommandContext(console: app.console, input: CommandInput(arguments: ["sync", "ecmwf_ifs025", "temperature_2m"] + options))
        context.application = app
        await #expect(throws: (any Error).self) { try await SyncCommand().run(using: &context) }
        try await app.asyncShutdown()
    }
}
