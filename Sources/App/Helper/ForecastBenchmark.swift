#if FORECAST_BENCHMARK
import AsyncHTTPClient
import Foundation
import OmFileFormat
import OmFileIO
import OmTime

package struct ForecastBenchmarkQuery: Sendable {
    package enum Workload: String, CaseIterable, Sendable {
        case berlin = "Berlin.ecmwf_ifs025.hourly"
        case berlinBestMatch = "Berlin.best_match.construction"
        case newYorkBestMatch = "NewYork.best_match.construction"
        case distributed = "Forecast.distributed100"
        case nearby = "Forecast.nearby100"
        case concurrent = "Forecast.concurrent32"
        case derived = "Forecast.derived"
        case daily = "Forecast.daily"
        case dni15min = "Forecast.dni15min"
        case sameChunk = "Reader.concurrentSameChunk"
        case resolveFields = "Reader.resolveFields"
        case splitter = "OmFileSplitter.read"
        case typedLookup = "Filesystem.typedLookup"
        case cachedLookup = "Filesystem.cachedLookup"
        case uncachedLookup = "Filesystem.uncachedLookup"
        case remoteUncachedLookup = "Filesystem.remoteUncachedLookup"
        case remoteCachedLookup = "Filesystem.remoteCachedLookup"
        case concurrentLookup = "Filesystem.concurrentLookup"
        case listObjectsXML = "Filesystem.listObjectsXML"
    }

    private enum Failure: Error {
        case invalidVariable(String)
        case invalidStaticFile(String)
        case missingReader
        case missingData(String)
        case incompleteForecast(Workload)
    }

    private typealias Point = (latitude: Float, longitude: Float)
    private static let berlin: Point = (52.52, 13.41)
    // Four days before the boundary between IFS chunks 1500 and 1501.
    private static let start = Timestamp(2023, 6, 1)
    private static let solarStart = Timestamp(2026, 6, 26)
    private static let dailyVariables: [ForecastVariableDaily] = [
        .temperature_2m_min, .temperature_2m_max, .temperature_2m_mean, .precipitation_sum
    ]
    private static let dailyTime = TimerangeDt(start: start, nTime: 7, dtSeconds: 86400).toSettings()
    // The first eight native steps all lie in chunk_1500.om.
    private static let singleDay = TimerangeDt(start: start, nTime: 8, dtSeconds: 10800).toSettings()
    private let time: TimerangeDtAndSettings
    private let nativeTime = TimerangeDt(start: start, nTime: 7 * 8, dtSeconds: 10800).toSettings()
    private let splitter = OmFileSplitter(EcmwfDomain.ifs025)
    private let gridpoint: Int
    private let variables: [ForecastVariable]
    private let locations: [Point]
    private let remote: OmRemoteFileWithContext?

    private static let lookupVariables = (0..<32).map {
        OmFileSystemManager.Variable(name: "benchmark_variable_\($0)", ensembleMember: 0, previousDay: 0)
    }
    private static let history = "ecmwf_ifs025/benchmark_history/"

    private static let distributed: [Point] = (0..<100).map { i in
        let latitude = Float(i / 10) * 15 - 65
        let longitude = Float(i % 10) * 36 - 162
        return (latitude, longitude)
    }
    private static let nearby: [Point] = (0..<100).map { i in
        let latitude: Float = 51.25 + Float(i / 10) * 0.25
        let longitude: Float = 12.25 + Float(i % 10) * 0.25
        return (latitude, longitude)
    }

    package init(directory: String, workload: Workload) async throws {
        var names = ["temperature_2m", "relative_humidity_2m", "dew_point_2m"]
        if workload == .dni15min {
            names = ["direct_normal_irradiance"]
            time = TimerangeDt(start: Self.solarStart, nTime: 96, dtSeconds: 900).toSettings()
        } else {
            time = TimerangeDt(start: Self.start, nTime: 7 * 24, dtSeconds: 3600).toSettings()
        }
        if workload == .resolveFields {
            names = ["temperature_2m", "cloud_cover", "temperature_850hPa", "temperature_310m"]
        }
        if workload == .derived {
            names += ["wind_speed_10m", "wind_direction_10m", "apparent_temperature", "wet_bulb_temperature_2m", "vapour_pressure_deficit"]
        }
        variables = try names.map {
            guard let variable = ForecastVariable(rawValue: $0) else { throw Failure.invalidVariable($0) }
            return variable
        }
        switch workload {
        case .newYorkBestMatch: locations = [(40.7128, -74.0060)]
        case .distributed: locations = Self.distributed
        case .nearby: locations = Self.nearby
        case .concurrent: locations = Array(Self.distributed.prefix(32))
        default: locations = [Self.berlin]
        }
        gridpoint = try Self.gridpoint(Self.berlin)
        if !FileManager.default.fileExists(atPath: directory) {
            try Self.writeFixtures(directory: directory, splitter: splitter)
        }

        if workload == .remoteCachedLookup || workload == .remoteUncachedLookup {
            remote = try await Self.prepareRemote(directory: directory)
            try await remoteLookup()
            return
        }
        remote = nil
        switch workload {
        case .typedLookup:
            try await typedLookup()
            return
        case .cachedLookup, .uncachedLookup:
            try await localLookup()
            return
        case .concurrentLookup:
            try await concurrentLookup()
            return
        case .listObjectsXML:
            let source = directory + "ecmwf_ifs025/temperature_2m/chunk_1500.om"
            // Standalone profiling shares these links across timing and diagnostics.
            if !FileManager.default.fileExists(atPath: directory + Self.history + "chunk_0.om") {
                for index in 0..<1000 {
                    try FileManager.default.linkItem(atPath: source, toPath: directory + Self.history + "chunk_\(index).om")
                }
            }
            let xml = try await listObjectsXML()
            guard xml.xmlFirst("KeyCount") == "1000", xml.xmlSection("Contents").allSatisfy({ (Int($0.xmlFirst("Size") ?? "") ?? 0) > 0 }) else {
                throw Failure.missingData(Self.history)
            }
            return
        case .berlinBestMatch, .newYorkBestMatch:
            try await Self.prepareBestMatchFiles(directory: directory, workload: workload)
            let readers = try await constructBestMatch()
            // Berlin includes the native ICON-D2 RUC reader. New York selects HRRR.
            guard let mixer = readers.result.hourly as? GenericReaderMultiSameType<ForecastVariable>,
                  mixer.readersHighestFirst.count == (workload == .berlinBestMatch ? 8 : 6),
                  readers.result.daily != nil else { throw Failure.incompleteForecast(workload) }
            return
        case .dni15min:
            let forecast = try await read()
            guard let dni = forecast.first, dni.count == 96, dni.allSatisfy({ $0.isFinite && $0 >= 0 }),
                  dni[0] == 0, dni[48] > 500, dni[95] == 0 else {
                throw Failure.incompleteForecast(workload)
            }
            return
        case .daily:
            let series = try await readDaily()
            let expected: [Float] = [9, 24, 16.25, 3]
            guard series.count == expected.count else { throw Failure.incompleteForecast(workload) }
            for (values, value) in zip(series, expected) {
                guard values.count == 7, values.allSatisfy({ abs($0 - value) < 0.01 }) else {
                    throw Failure.incompleteForecast(workload)
                }
            }
            return
        case .sameChunk:
            let series = try await readConcurrentSameChunk()
            guard series.count == 32, series.allSatisfy({ $0 == [12, 10, 13, 17, 21, 23, 19, 15] }) else {
                throw Failure.incompleteForecast(workload)
            }
            return
        case .resolveFields:
            guard resolveFields() == 5 else { throw Failure.incompleteForecast(workload) }
            return
        case .splitter:
            let values = try await readChunks()
            guard values.count == 56, values.allSatisfy(\.isFinite), values[0] == 12, values[32] == 12 else {
                throw Failure.incompleteForecast(workload)
            }
            return
        default: break
        }
        for point in locations {
            let forecast = try await read(at: point)
            // At midnight, 12 °C and 78% relative humidity give a dew point of 8.28 °C.
            guard forecast.allSatisfy({ $0.count == 168 && $0.allSatisfy(\.isFinite) }),
                  forecast[0][0] == 12, forecast[1][0] == 78, abs(forecast[2][0] - 8.28) < 0.01 else {
                throw Failure.incompleteForecast(workload)
            }
        }
    }

    private static func gridpoint(_ point: Point) throws -> Int {
        guard let index = EcmwfDomain.ifs025.grid.findPoint(lat: point.latitude, lon: point.longitude) else {
            throw Failure.missingReader
        }
        return index
    }

    /// Only grid chunks touched by the queries carry data. Empty chunks share a zero-byte payload.
    private static func writeFixtures(directory: String, splitter: OmFileSplitter) throws {
        let nx = splitter.nx
        let width = splitter.chunknLocations
        let nt = splitter.nTimePerFile
        let inputs: [(EcmwfIfsVariable, Int, [Float])] = [
            (.temperature_2m, 1500, [12, 10, 13, 17, 21, 23, 19, 15]),
            (.temperature_2m_min, 1500, [11, 9, 10, 12, 16, 20, 18, 14]),
            (.temperature_2m_max, 1500, [16, 12, 14, 18, 22, 24, 23, 20]),
            (.precipitation, 1500, [0, 0, 0, 1, 2, 0, 0, 0]),
            (.relative_humidity_2m, 1500, [78, 84, 75, 60, 48, 42, 54, 69]),
            (.wind_u_component_10m, 1500, [2, 3, 2, 4, 3, 2, 1, 2]),
            (.wind_v_component_10m, 1500, [-1, 1, 3, 2, 1, -1, -2, -3]),
            (.shortwave_radiation, 1500, [0, 0, 90, 410, 690, 550, 230, 15]),
            // Berlin shortwave reference for 2026-06-26, averaged over the preceding three
            // hours at 00, 03, …, 21 UTC and rounded to the IFS storage precision (W/m²).
            (.shortwave_radiation, 1586, [0, 0, 151, 567, 831, 725, 340, 24])
        ]
        for (variable, firstChunk, cycle) in inputs {
            let points = variable == .temperature_2m || variable == .relative_humidity_2m ? distributed + nearby + [berlin] : [berlin]
            let starts = try Set(points.map { point in
                let index = try gridpoint(point)
                return index - (index % nx) % width
            })
            let path = directory + "ecmwf_ifs025/" + variable.omFileName.file
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let file = try FileHandle.createNewFile(file: path + "/chunk_\(firstChunk).om")
            let writer = OmFileWriter(fn: file, initialCapacity: 4096)
            let array = try writer.prepareArray(
                type: Float.self, dimensions: [UInt64(splitter.ny), UInt64(nx), UInt64(nt)],
                chunkDimensions: [1, UInt64(width), UInt64(nt)],
                compression: .pfor_delta2d_int16, scale_factor: variable.scalefactor, add_offset: 0
            )
            let values = (0..<(width * nt)).map { cycle[$0 % cycle.count] }
            for y in 0..<splitter.ny {
                for x in stride(from: 0, to: nx, by: width) {
                    if starts.contains(y * nx + x) {
                        try array.writeData(array: values, arrayDimensions: [1, UInt64(width), UInt64(nt)])
                    } else {
                        try array.writeCompressedChunk(UnsafeRawBufferPointer(start: nil, count: 0))
                    }
                }
            }
            // Match OmFileSplitter.updateFromTimeOrientedStreaming3D. Both chunks
            // belong to the same seven-day forecast, including its last native step.
            let run = firstChunk == 1500 ? start : solarStart
            let lastValidTime = run.add(days: 7).add(-EcmwfDomain.ifs025.dtSeconds)
            let root = try writer.write(array: array.finalise(), name: "", children: [
                try writer.write(value: run.timeIntervalSince1970, name: "forecast_reference_time", children: []),
                try writer.write(value: lastValidTime.timeIntervalSince1970, name: "forecast_last_valid_time", children: [])
            ])
            try writer.writeTrailer(rootVariable: root)
            try file.close()
            // The 104 native steps span exactly 13 daily cycles.
            try FileManager.default.copyItem(atPath: path + "/chunk_\(firstChunk).om", toPath: path + "/chunk_\(firstChunk + 1).om")
        }
        // Standalone runs can cache the model directory before the filesystem cases run.
        // Create every variable directory before the first lookup, sharing one real OM file.
        try FileManager.default.createDirectory(atPath: directory + history, withIntermediateDirectories: true)
        for variable in lookupVariables {
            let path = directory + "ecmwf_ifs025/" + variable.directoryName
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try FileManager.default.linkItem(atPath: directory + "ecmwf_ifs025/temperature_2m/chunk_1500.om", toPath: path + "/chunk_1500.om")
        }
    }

    private static func lookup(_ variable: OmFileSystemManager.Variable) async throws {
        let manager = OmFileSystemManager.instance
        let files = try await manager.localFiles(domain: .ecmwf_ifs025, variable: variable)
        let dimensions = try await files?.chunk(1500)?.with(in: manager) { (file: OmFileLocalRemoteOmReader) in file.reader.getDimensionsCount() }
        guard dimensions == 3 else { throw Failure.missingData(variable.directoryName) }
    }

    package func typedLookup() async throws {
        try await Self.lookup(.surface(.temperature_2m))
    }

    package func localLookup() async throws {
        try await Self.lookup(Self.lookupVariables[0])
    }

    package func evictReader() async throws {
        if let remote {
            guard await remote.file.evictForBenchmark() else { throw Failure.missingReader }
        } else {
            let files = try await OmFileSystemManager.instance.localFiles(domain: .ecmwf_ifs025, variable: Self.lookupVariables[0])
            guard let local = files?.chunk(1500), await local.evictForBenchmark() else { throw Failure.missingReader }
        }
    }

    private static func prepareRemote(directory: String) async throws -> OmRemoteFileWithContext {
        let prefix = "ecmwf_ifs025/temperature_2m/"
        let name = "chunk_1500.om"
        let bytes = try Data(contentsOf: URL(fileURLWithPath: directory + prefix + name))
        // No endpoints or health checks. Populate the real block cache from the local fixture.
        let context = S3ServerHealth(client: .shared, logger: .init(label: "benchmark"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "data/" + prefix, objectName: name, contentLength: bytes.count,
                                lastModified: start, eTag: #""0123456789abcdef0123456789abcdef""#)
        let backend = await file.makeCachedClient(context: context)
        let seed = OmReaderBlockCache(backend: DataAsClass(data: bytes), cache: OpenMeteo.dataBlockCache, cacheKey: backend.cacheKey)
        _ = try await seed.getData(offset: 0, count: bytes.count)
        guard try seed.cachedOnly().getData(offset: 0, count: bytes.count) == bytes else {
            throw Failure.missingData(name)
        }
        return OmRemoteFileWithContext(file: file, context: context)
    }

    package func remoteLookup() async throws {
        let dimensions = try await remote?.with { (payload: OmFileLocalRemoteOmReader) in
            payload.reader.getDimensionsCount()
        }
        guard dimensions == 3 else { throw Failure.missingReader }
    }

    package func concurrentLookup() async throws {
        try await Self.lookupVariables.foreachConcurrent(nConcurrent: 32) { try await Self.lookup($0) }
    }

    package func listObjectsXML() async throws -> String {
        try await OmFileSystemManager.instance.listObjectsXML(path: "data/" + Self.history, localOnly: true)
    }

    private static func prepareBestMatchFiles(directory: String, workload: Workload) async throws {
        // Both locations probe ICON-D2 before the US branch. RUC shares its static files.
        var native: [IconNativeDomains] = [.iconNative, .iconD2Native, .iconEpsNative, .iconEuEpsNative]
        var elevations: [DomainRegistry] = [
            .dwd_icon, .dwd_icon_d2, .dwd_icon_eps, .dwd_icon_eu_eps,
            .ncep_gfs013, .ncep_gfs025, .ncep_gefs025, .ncep_gefs05,
            .ecmwf_ifs025, .ecmwf_ifs025_ensemble, .ecmwf_ifs
        ]
        if workload == .berlinBestMatch {
            native.append(.iconEuNative)
            elevations.append(.dwd_icon_eu)
        } else {
            elevations.append(contentsOf: [.ncep_hrrr_conus, .ncep_nbm_conus])
        }
        for domain in native {
            let registry = domain.nativeGridFile.registry
            try await linkStaticFile("\(registry.rawValue)/static/grid.bin", directory: directory)
            // ICON-EU EPS publishes its native mesh without an elevation file.
            if domain != .iconEuEpsNative { elevations.append(registry) }
        }
        for registry in elevations {
            let path = "\(registry.rawValue)/static/\(StaticOmFile.elevation.rawValue)"
            try await linkStaticFile(path, directory: directory)
            guard try await OmFileSystemManager.instance.getStaticFile(domain: registry, variable: .elevation) != nil else {
                throw Failure.invalidStaticFile(path)
            }
        }
        // Fail setup if a mesh is invalid instead of timing a silent legacy fallback.
        for domain in native { _ = try await domain.load() }
    }

    private static func linkStaticFile(_ path: String, directory: String) async throws {
        let files = FileManager.default
        let link = URL(fileURLWithPath: directory).appendingPathComponent(path)
        if files.fileExists(atPath: link.path) { return }
        let cached = URL(fileURLWithPath: ".build/forecast-static").appendingPathComponent(path)
        if !files.fileExists(atPath: cached.path) {
            try files.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Limit retries for benchmark setup and use only the persistent fixture cache.
            let curl = Curl(logger: .init(label: "ForecastBenchmark"), client: .shared, deadLineHours: 3 / 60, retryError4xx: false)
            try await curl.download(
                url: "https://openmeteo.s3.amazonaws.com/data/" + path,
                toFile: cached.path, bzip2Decode: false, minSize: 1, cacheDirectory: nil
            )
        }
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: cached)
        // Earlier setup checks can already have cached the parent directory listing.
        await OmFileSystemManager.instance.publishedFile(at: "data/\(path)"[...])
    }

    package struct BestMatchReaders {
        fileprivate let result: MultiDomains.ForecastReaderResult
    }

    package func constructBestMatch() async throws -> BestMatchReaders {
        let point = locations[0]
        guard let result = try await MultiDomains.best_match.getReaders(
            lat: point.latitude, lon: point.longitude, elevation: .nan, mode: .land,
            options: GenericReaderOptions(), biasCorrection: false, include15Min: false
        ) else { throw Failure.missingReader }
        return BestMatchReaders(result: result)
    }

    /// Four runtime keys across three schemas, with both hits and misses.
    package func resolveFields() -> Int {
        var hits = 0
        for variable in variables {
            let key = variable.weatherVariable
            if Gfs013DownloadSurfaceVariable.fromWeather(key) != nil { hits += 1 }
            if NbmPressureVariable.fromWeather(key) != nil { hits += 1 }
            if EcmwfSeasVariableUpperLevel.fromWeather(key) != nil { hits += 1 }
        }
        return hits
    }

    package func readChunks() async throws -> [Float] {
        try await splitter.read(variable: .surface(.temperature_2m), interpolation: EcmwfIfsVariable.temperature_2m.interpolation, location: gridpoint..<gridpoint + 1, level: 0, time: nativeTime)
    }

    package func readLocations() async throws -> [[[Float]]] {
        try await locations.asyncMap { try await read(at: $0) }
    }

    package func readConcurrent() async throws -> [[[Float]]] {
        try await locations.mapConcurrent(nConcurrent: locations.count) { try await read(at: $0) }
    }

    package func readConcurrentSameChunk() async throws -> [[Float]] {
        // Each task owns its reader. All 32 hit the same file and compressed chunk.
        try await (0..<32).mapConcurrent(nConcurrent: 32) { _ in
            let reader = try await GenericReader(
                domain: EcmwfDomain.ifs025, schema: .ecmwfIfs, position: gridpoint, options: GenericReaderOptions()
            )
            return try await reader.get(variable: .surface(.temperature_2m), time: Self.singleDay).data
        }
    }

    package func readDaily() async throws -> [[Float]] {
        guard let reader = try await MultiDomains.ecmwf_ifs025.getReaders(
            lat: Self.berlin.latitude, lon: Self.berlin.longitude, elevation: .nan, mode: .land,
            options: GenericReaderOptions(), biasCorrection: false, include15Min: false
        )?.daily else { throw Failure.missingReader }
        for variable in Self.dailyVariables {
            _ = try await reader.prefetchData(variable: variable, time: Self.dailyTime)
        }
        return try await Self.dailyVariables.asyncMap { variable in
            guard let series = try await reader.get(variable: variable, time: Self.dailyTime) else {
                throw Failure.missingData(variable.rawValue)
            }
            return series.data
        }
    }

    package func read() async throws -> [[Float]] {
        try await read(at: Self.berlin)
    }

    private func read(at point: Point) async throws -> [[Float]] {
        guard let reader = try await MultiDomains.ecmwf_ifs025.getReaders(
            lat: point.latitude, lon: point.longitude, elevation: .nan, mode: .land, options: GenericReaderOptions(),
            biasCorrection: false, include15Min: time.dtSeconds == 900
        )?.hourly else { throw Failure.missingReader }
        for variable in variables {
            _ = try await reader.prefetchData(variable: variable, time: time)
        }
        var result = [[Float]]()
        result.reserveCapacity(variables.count)
        for variable in variables {
            guard let series = try await reader.get(variable: variable, time: time) else {
                throw Failure.missingData(variable.rawValue)
            }
            result.append(series.data)
        }
        return result
    }
}

package struct SolarBenchmark {
    package enum Workload: String, CaseIterable, Sendable {
        case interpolate = "Solar.interpolate"
        case inPlace = "Solar.inPlace"
        case inPlace1024 = "Solar.inPlace1024"
    }

    // Hourly shortwave means in W/m² from ZensunTests.berlinShortwaveRadiationRoundTrip.
    private let radiation: [Float] = [
        0, 0, 0, 0.5, 38, 139.25, 277, 428.5, 574.75, 698.75, 793.75, 846.25,
        853.75, 816.5, 735.5, 623.75, 489, 339.5, 190.75, 67.5, 4.5, 0, 0, 0
    ]
    private let grid: RegularGrid
    private let hourly = TimerangeDt(start: Timestamp(2026, 6, 26), nTime: 24, dtSeconds: 3600)
    // Backward averages for the first hour end at 23:15, 23:30, 23:45 and 00:00 UTC.
    private let fine = TimerangeDt(start: Timestamp(2026, 6, 25, 23, 15), nTime: 96, dtSeconds: 900)

    private enum Failure: Error { case invalidInterpolation }

    package init(workload: Workload) throws {
        // A compact 32 × 32 tile shares the Berlin input but has distinct solar geometry per cell.
        let side = workload == .inPlace1024 ? 32 : 1
        grid = RegularGrid(nx: side, ny: side, latMin: 52.528915, lonMin: 13.423877, dx: 0.01, dy: 0.01)
        var values = workload == .interpolate ? interpolate() : gapped()
        if workload != .interpolate {
            interpolateInPlace(&values)
        }
        let expectedMean = radiation.mean()
        guard values.count == grid.count * fine.count else { throw Failure.invalidInterpolation }
        for offset in stride(from: 0, to: values.count, by: fine.count) {
            // Check midnight, local noon and daily energy against the Berlin reference.
            let result = values[offset..<offset + fine.count]
            guard result.allSatisfy(\.isFinite), result[offset] == 0,
                  abs(result[offset + 47] - 857) <= 7, abs(result.mean() / expectedMean - 1) < 0.001 else {
                throw Failure.invalidInterpolation
            }
        }
    }

    package func gapped() -> [Float] {
        var values = [Float](repeating: .nan, count: grid.count * fine.count)
        for offset in stride(from: 0, to: values.count, by: fine.count) {
            for i in radiation.indices {
                values[offset + 4 * i + 3] = radiation[i]
            }
        }
        return values
    }

    package func interpolateInPlace(_ values: inout [Float]) {
        values.interpolateInplaceSolarBackwardsAveraged(time: fine, grid: grid, locationRange: 0..<grid.count)
    }

    package func interpolate() -> [Float] {
        radiation.interpolateSolarBackwards(timeOld: hourly, timeNew: fine, latitude: grid.latMin, longitude: grid.lonMin, scalefactor: 1, direct: false)
    }
}
#endif
