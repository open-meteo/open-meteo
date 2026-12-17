import Foundation
import OmFileFormat
import Testing
@testable import App

@Suite struct HrrrGustAggregationTests {
    @Test func hourlyGustKeepsThePrecedingHourMaximumAcrossFallback() async {
        // The reader indexes DATA_DIRECTORY once per process.
        await #expect(processExitsWith: .success) {
            try await Self.checkGusts()
        }
    }

    private static func checkGusts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try #require(setenv("DATA_DIRECTORY", directory.path + "/", 1) == 0)
        unsetenv("DATA_RUN_DIRECTORY")
        unsetenv("DATA_SPATIAL_DIRECTORY")
        unsetenv("REMOTE_DATA_DIRECTORY")

        let hourlyDomain = GfsDomain.hrrr_conus
        let quarterHourlyDomain = GfsDomain.hrrr_conus_15min
        let grid = hourlyDomain.grid
        let position = grid.nx * (grid.ny / 2) + grid.nx / 2
        let gust = HrrrVariable.surface(.wind_gusts_10m)
        // The hours 0 and 1:15 samples sit outside the first hour's window.
        // The second hour is missing its 1:30 sample and needs hourly fallback.
        var quarterHourSamples = [Float](repeating: 0, count: 36)
        quarterHourSamples.replaceSubrange(0..<9, with: [50, 7, 15, 12, 8, 60, .nan, 3, 4])
        quarterHourSamples[12] = 8 // Hour 3
        quarterHourSamples[24] = .nan // Hour 6
        try writeChunk(quarterHourSamples, for: gust, domain: quarterHourlyDomain, position: position, in: directory)
        try writeChunk([0, 19, 6, 20, 0, 0, 6, 0, 0], for: gust, domain: hourlyDomain, position: position, in: directory)

        let model = MultiDomains.gfs_hrrr
        let options = try GenericReaderOptions()
        let mixed = try await model.getDomainAndVariable(include15Min: true)
        let reader = try #require(await model.getReaders(gridpoint: position, mapping: mixed, options: options).hourly)
        let forecastGust = try #require(ForecastVariable(rawValue: gust.rawValue))
        let hourly = TimerangeDt(start: Timestamp(3600), nTime: 2, dtSeconds: 3600).toSettings()
        _ = try await reader.prefetchData(variable: forecastGust, time: hourly)
        #expect(try await reader.get(variable: forecastGust, time: hourly)?.data == [15, 6])

        let firstHour = TimerangeDt(start: Timestamp(3600), nTime: 1, dtSeconds: 3600).toSettings()
        #expect(try await reader.get(variable: forecastGust, time: firstHour)?.data == [15])

        let quarterHourly = TimerangeDt(start: Timestamp(900), nTime: 4, dtSeconds: 900).toSettings()
        #expect(try await reader.get(variable: forecastGust, time: quarterHourly)?.data == [7, 15, 12, 8])

        let halfHourly = TimerangeDt(start: Timestamp(3600), nTime: 1, dtSeconds: 1800).toSettings()
        #expect(try await reader.get(variable: forecastGust, time: halfHourly)?.data == [8])

        let firstThreeHourStep = TimerangeDt(start: Timestamp(10800), nTime: 1, dtSeconds: 10800).toSettings()
        #expect(try await reader.get(variable: forecastGust, time: firstThreeHourStep)?.data == [8])

        let threeHourly = TimerangeDt(start: Timestamp(10800), nTime: 2, dtSeconds: 10800).toSettings()
        // The existing mixer smooths the sample at hour 3 towards the native gust of 20.
        #expect(try await reader.get(variable: forecastGust, time: threeHourly)?.data == [17, 6])

        let sixHourly = TimerangeDt(start: Timestamp(0), nTime: 1, dtSeconds: 21600).toSettings()
        #expect(try await reader.get(variable: forecastGust, time: sixHourly)?.data == [50])

        let native = try #require(await model.getReaders(gridpoint: position, options: options).hourly)
        #expect(try await native.get(variable: forecastGust, time: hourly)?.data == [19, 6])
        #expect(try await native.get(variable: forecastGust, time: threeHourly)?.data == [20, 6])
    }

    private static func writeChunk(_ samples: [Float], for variable: HrrrVariable, domain: GfsDomain, position: Int, in directory: URL) throws {
        let file = OmFileType.domainChunk(
            domain: domain.domainRegistry, variable: variable.rawValue,
            type: .chunk, chunk: 0, ensembleMember: 0, previousDay: 0
        )
        let relativePath = file.getRelativeFilePathWithData().dropFirst("data/".count)
        let path = directory.appendingPathComponent(String(relativePath))
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let handle = try FileHandle.createNewFile(file: path.path)
        defer { try? handle.close() }

        let grid = domain.grid
        var values = [Float](repeating: 0, count: grid.ny * grid.nx * samples.count)
        let start = position * samples.count
        values.replaceSubrange(start..<start + samples.count, with: samples)
        let writer = OmFileWriter(fn: handle, initialCapacity: 1024)
        let array = try writer.writeArray(
            data: values, dimensions: [UInt64(grid.ny), UInt64(grid.nx), UInt64(samples.count)],
            chunkDimensions: [1, 128, UInt64(samples.count)],
            compression: .pfor_delta2d_int16, scale_factor: 10, add_offset: 0
        )
        try writer.writeTrailer(rootVariable: try writer.write(array: array, name: "", children: []))
    }
}
