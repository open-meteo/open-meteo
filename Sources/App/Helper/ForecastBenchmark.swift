#if FORECAST_BENCHMARK
import Foundation
import OmFileFormat
import OmFileIO
import OmTime

package struct ForecastBenchmarkQuery: Sendable {
    package enum Workload: String, CaseIterable, Sendable {
        case berlin = "Berlin.ecmwf_ifs025.hourly"
        case distributed = "Forecast.distributed100"
        case nearby = "Forecast.nearby100"
        case concurrent = "Forecast.concurrent32"
        case derived = "Forecast.derived"
        case splitter = "OmFileSplitter.read"
    }

    private enum Failure: Error {
        case invalidVariable(String)
        case missingReader
        case missingData(String)
        case incompleteForecast(Workload)
    }

    private typealias Point = (latitude: Float, longitude: Float)
    private static let berlin: Point = (52.52, 13.41)
    // Four days before the boundary between IFS chunks 1500 and 1501.
    private static let start = Timestamp(2023, 6, 1)
    private let time = TimerangeDt(start: start, nTime: 7 * 24, dtSeconds: 3600).toSettings()
    private let nativeTime = TimerangeDt(start: start, nTime: 7 * 8, dtSeconds: 10800).toSettings()
    private let splitter = OmFileSplitter(EcmwfDomain.ifs025)
    private let gridpoint: Int
    private let variables: [ForecastVariable]
    private let locations: [Point]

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
        if workload == .derived {
            names += ["wind_speed_10m", "wind_direction_10m", "apparent_temperature", "wet_bulb_temperature_2m", "vapour_pressure_deficit"]
        }
        variables = try names.map {
            guard let variable = ForecastVariable(rawValue: $0) else { throw Failure.invalidVariable($0) }
            return variable
        }
        switch workload {
        case .distributed: locations = Self.distributed
        case .nearby: locations = Self.nearby
        case .concurrent: locations = Array(Self.distributed.prefix(32))
        default: locations = [Self.berlin]
        }
        gridpoint = try Self.gridpoint(Self.berlin)
        if !FileManager.default.fileExists(atPath: directory) {
            try Self.writeFixtures(directory: directory, splitter: splitter)
        }

        if workload == .splitter {
            let values = try await readChunks()
            guard values.count == 56, values.allSatisfy(\.isFinite), values[0] == 12, values[32] == 12 else {
                throw Failure.incompleteForecast(workload)
            }
            return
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
        let inputs: [(EcmwfIfsVariable, [Float])] = [
            (.temperature_2m, [12, 10, 13, 17, 21, 23, 19, 15]),
            (.relative_humidity_2m, [78, 84, 75, 60, 48, 42, 54, 69]),
            (.wind_u_component_10m, [2, 3, 2, 4, 3, 2, 1, 2]),
            (.wind_v_component_10m, [-1, 1, 3, 2, 1, -1, -2, -3]),
            (.shortwave_radiation, [0, 0, 90, 410, 690, 550, 230, 15])
        ]
        for (variable, cycle) in inputs {
            let points = variable == .temperature_2m || variable == .relative_humidity_2m ? distributed + nearby + [berlin] : [berlin]
            let starts = try Set(points.map { point in
                let index = try gridpoint(point)
                return index - (index % nx) % width
            })
            let path = directory + "ecmwf_ifs025/" + variable.omFileName.file
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let file = try FileHandle.createNewFile(file: path + "/chunk_1500.om")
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
            let root = try writer.write(array: array.finalise(), name: "", children: [])
            try writer.writeTrailer(rootVariable: root)
            try file.close()
            // The 104 native steps span exactly 13 daily cycles.
            try FileManager.default.copyItem(atPath: path + "/chunk_1500.om", toPath: path + "/chunk_1501.om")
        }
    }

    package func readChunks() async throws -> [Float] {
        try await splitter.read(variable: EcmwfIfsVariable.temperature_2m, location: gridpoint..<gridpoint + 1, level: 0, time: nativeTime)
    }

    package func readLocations() async throws -> [[[Float]]] {
        try await locations.asyncMap { try await read(at: $0) }
    }

    package func readConcurrent() async throws -> [[[Float]]] {
        try await locations.mapConcurrent(nConcurrent: locations.count) { try await read(at: $0) }
    }

    package func read() async throws -> [[Float]] {
        try await read(at: Self.berlin)
    }

    private func read(at point: Point) async throws -> [[Float]] {
        guard let reader = try await MultiDomains.ecmwf_ifs025.getReaders(
            lat: point.latitude, lon: point.longitude, elevation: .nan, mode: .land, options: GenericReaderOptions(),
            biasCorrection: false, include15Min: false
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
    // Hourly shortwave means in W/m² from ZensunTests.berlinShortwaveRadiationRoundTrip.
    private let radiation: [Float] = [
        0, 0, 0, 0.5, 38, 139.25, 277, 428.5, 574.75, 698.75, 793.75, 846.25,
        853.75, 816.5, 735.5, 623.75, 489, 339.5, 190.75, 67.5, 4.5, 0, 0, 0
    ]
    private let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.528915, lonMin: 13.423877, dx: 1, dy: 1)
    private let hourly = TimerangeDt(start: Timestamp(2026, 6, 26), nTime: 24, dtSeconds: 3600)
    // Backward averages for the first hour end at 23:15, 23:30, 23:45 and 00:00 UTC.
    private let fine = TimerangeDt(start: Timestamp(2026, 6, 25, 23, 15), nTime: 96, dtSeconds: 900)

    private enum Failure: Error { case invalidInterpolation }

    package init() throws {
        var values = gapped()
        interpolateInPlace(&values)
        for result in [values, interpolate()] {
            // Check midnight, local noon and daily energy against the Berlin reference.
            guard result.count == fine.count, result.allSatisfy(\.isFinite), result[0] == 0,
                  abs(result[47] - 857) <= 7, abs(result.mean() / radiation.mean() - 1) < 0.001 else {
                throw Failure.invalidInterpolation
            }
        }
    }

    package func gapped() -> [Float] {
        var values = [Float](repeating: .nan, count: fine.count)
        for i in radiation.indices {
            values[4 * i + 3] = radiation[i]
        }
        return values
    }

    package func interpolateInPlace(_ values: inout [Float]) {
        values.interpolateInplaceSolarBackwardsAveraged(time: fine, grid: grid, locationRange: 0..<1)
    }

    package func interpolate() -> [Float] {
        radiation.interpolateSolarBackwards(timeOld: hourly, timeNew: fine, latitude: grid.latMin, longitude: grid.lonMin, scalefactor: 1, direct: false)
    }
}
#endif
