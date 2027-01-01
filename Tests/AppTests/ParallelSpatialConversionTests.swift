import Foundation
import Logging
import OmFileIO
@preconcurrency import OmFileFormat
import Testing
import VaporTesting
@testable import App

struct ParallelSpatialConversionTests {
    private let run = Timestamp(2026, 11, 24)

    @Test func explicitTimeAxisWithoutRollingRange() async throws {
        let buffer = DataAsClass(data: Data())
        let writer = OmFileWriter(fn: buffer, initialCapacity: 1024)
        let values = try writer.writeArray(data: [Float(12), 15], dimensions: [1, 1, 2], chunkDimensions: [1, 1, 2],
                                           compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
        let times = try writer.writeArray(data: [1_700_000_000, 1_700_010_800], dimensions: [2], chunkDimensions: [2],
                                          compression: .pfor_delta2d, scale_factor: 1, add_offset: 0)
        let root = try writer.write(array: values, name: "", children: [
            try writer.write(value: 1_700_000_000, name: "forecast_reference_time", children: []),
            try writer.write(array: times, name: "time", children: [])
        ])
        try writer.writeTrailer(rootVariable: root)
        let payload = try await OmFileLocalRemoteOmReader(backend: buffer)
        #expect(payload.timestamps == [Timestamp(1_700_000_000), Timestamp(1_700_010_800)])
        #expect(payload.timeRangeDt == nil)
    }

    @Test
    func collectedTimestepsProduceInterpolatedTimeSeriesHandle() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = StatisticsDomain(ny: 5)
        let time = TimerangeDt(start: run, nTime: 7, dtSeconds: domain.dtSeconds)
        let timesteps = [6, 0, 2].map { hour in
            (time: hour, data: (0..<domain.grid.count).map { Float($0 % 101 + hour) })
        }
        // Two rows per block, with a single row left for the final worker.
        let bytesPerWorker = 2 * domain.grid.nx * time.count * MemoryLayout<Float>.stride
        let chunks = (y: 1, x: 8)
        let writer = OmFileWriterHelper(dimensions: [domain.grid.ny, domain.grid.nx, time.count], chunks: [chunks.y, chunks.x, time.count])
        let written = try await writer.writeTemporaryTimeSeries(compressionType: .pfor_delta2d_int16, scalefactor: 1, timesteps: timesteps, time: time, grid: domain.grid, interpolation: .linear, nConcurrent: 3, bytesPerWorker: bytesPerWorker)
        #expect(try written.handle.wasDeleted())
        let handle = try await GenericVariableHandle(variable: EcmwfVariable.temperature_2m, time: run, member: 0, fn: written.handle, domain: domain)
        #expect(handle.time.range == time.range)
        #expect(handle.reader.getDimensions() == [UInt64(domain.grid.ny), UInt64(domain.grid.nx), 7])
        #expect(handle.reader.getChunkDimensions() == [UInt64(chunks.y), UInt64(chunks.x), 7])
        // Read a spatial slice directly into member 1 with a time offset,
        // leaving the other members and surrounding timesteps untouched.
        // Cross a writer block boundary and include the partial final block.
        let y: Range<UInt64> = 3..<5
        let x: Range<UInt64> = 7..<10
        var actual = Array3DFastTime(nLocations: y.count * x.count, nLevel: 3, nTime: 10)
        try await handle.reader.read(into: &actual.data, range: [y, x, 0..<7],
            intoCubeOffset: [0, 0, 12], intoCubeDimension: [UInt64(y.count), UInt64(x.count), 30])
        for row in 0..<y.count {
            for column in 0..<x.count {
                let location = row * x.count + column
                let sourceLocation = (row + Int(y.lowerBound)) * domain.grid.nx + column + Int(x.lowerBound)
                for member in 0..<3 {
                    for hour in 0..<10 {
                        let value = actual.data[(location * 3 + member) * 10 + hour]
                        if member == 1 && (2..<9).contains(hour) {
                            #expect(value == Float(sourceLocation % 101 + hour - 2))
                        } else {
                            #expect(value.isNaN)
                        }
                    }
                }
            }
        }
    }

    private struct ForecastVariable: GenericVariable {
        let rawValue: String
        var omFileName: (file: String, level: Int) { (rawValue, 0) }
        var scalefactor: Float { 10 }
        var interpolation: ReaderInterpolation { rawValue.hasPrefix("__rain_") ? .backwards_sum : .linear }
        var unit: SiUnit { .metre }
        var isElevationCorrectable: Bool { false }
        var storePreviousForecast: Bool { false }
    }

    private func convertRolling(_ handles: [GenericVariableHandle], domain: StatisticsDomain, path: URL) async throws -> OmFileLocalRemoteOmReader {
        try await withApp { app in
            try await GenericVariableHandle.convert(application: app, domain: domain, createNetcdf: false, run: run,
                                                    handles: handles, concurrent: 1, writeUpdateJson: false, uploadQueues: [])
        }
        return try await OmFileLocalRemoteOmReader(fd: FileHandle.openFileReading(file: path.path))
    }

    @Test func nativeRollingForecastRoundTrip() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        // Exercise a partial location tile and a fifth column after a group of four.
        let domain = StatisticsDomain(nx: 513, ny: 1, countEnsembleMember: 2, domainRegistry: .ecmwf_ifs01_ensemble)
        let time = TimerangeDt(start: run, nTime: 8, dtSeconds: 3600)
        let variable = ForecastVariable(rawValue: "__native_\(UUID().uuidString)")
        let file = OmFileType.domainChunk(domain: domain.domainRegistry, variable: variable.rawValue, type: .rolling, chunk: nil, ensembleMember: 0, previousDay: 0)
        let path = URL(fileURLWithPath: file.getFilePath())
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        let samples = [0, 1, 2, 6, 7].map { run.add(hours: $0) }
        let writer = OmFileWriterHelper(dimensions: [1, domain.nx, samples.count], chunks: [1, 8, samples.count])
        var handles = [GenericVariableHandle]()
        for member in 0..<2 {
            let steps = [6, 0, 7, 2, 1].map { hour in
                (time: hour, data: (0..<domain.nx).map { Float(member * 100 + $0 + hour) })
            }
            let written = try await writer.writeTemporaryTimeSeries(compressionType: .pfor_delta2d_int16, scalefactor: 10, timesteps: steps, time: time, grid: domain.grid, interpolation: nil, nConcurrent: 2)
            #expect(written.timestamps == samples)
            handles.append(try await GenericVariableHandle(variable: variable, time: run, member: member, fn: written.handle, domain: domain, timestamps: written.timestamps))
        }
        let payload = try await convertRolling(handles, domain: domain, path: path)
        #expect(payload.timestamps == samples)
        #expect(payload.timeRangeDt == time)
        #expect(payload.reader.getDimensions() == [1, 513, 2, 5])
        let raw = try await payload.reader.read(range: [0..<1, 512..<513, 0..<2, 0..<5])
        #expect(raw == [512, 513, 514, 518, 519, 612, 613, 614, 618, 619])

        // Both interpolation endpoints lie outside this request.
        let fs = try OmFileSystemManager(paths: ["data": OpenMeteo.dataDirectory])
        let om = OmFileSplitter(domain)
        let query = TimerangeDt(start: run.add(hours: 3), nTime: 3, dtSeconds: 3600).toSettings()
        try await om.willNeed(variable: variable.rawValue, location: 2..<4, level: 1, time: query, fileSystem: fs)
        let result = try await om.read(variable: variable, location: 2..<4, level: 1, time: query, fileSystem: fs)
        #expect(result == [105, 106, 107, 106, 107, 108])
        let early = TimerangeDt(start: run.add(hours: 1), nTime: 2, dtSeconds: 3600).toSettings()
        #expect(try await om.read(variable: variable, location: 2..<3, level: 0, time: early, fileSystem: fs) == [3, 4])
    }

    @Test func iconEpsKeepsSpatialForecastStepsUntilRead() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = StatisticsDomain(ny: 1, countEnsembleMember: 2, domainRegistry: .dwd_icon_eps)
        let variable = ForecastVariable(rawValue: "__icon_eps_\(UUID().uuidString)")
        let file = OmFileType.domainChunk(domain: domain.domainRegistry, variable: variable.rawValue, type: .rolling, chunk: nil, ensembleMember: 0, previousDay: 0)
        let path = URL(fileURLWithPath: file.getFilePath())
        defer { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }

        // Sample the hourly to three-hourly transition and a twelve-hour gap.
        let hours = [0, 47, 48, 51, 120, 132]
        var handles = [GenericVariableHandle]()
        for hour in hours.reversed() {
            let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: run.add(hours: hour),
                                                 storeOnDisk: false, realm: nil, logger: Logger(label: "icon-eps-test"))
            for member in 0..<2 {
                if member == 1 && hour == 48 { continue }
                let data = [Float](repeating: Float(hour + 200 * member), count: domain.grid.count)
                try await writer.write(member: member, variable: variable, data: data)
            }
            handles += try await writer.finalise()
        }
        let payload = try await convertRolling(handles, domain: domain, path: path)
        #expect(payload.timestamps == hours.map { run.add(hours: $0) })
        #expect(payload.reader.getDimensions() == [1, 17, 2, 6])
        let raw = try await payload.reader.read(range: [0..<1, 0..<1, 0..<2, 1..<4])
        #expect(raw.prefix(3) == [47, 48, 51])
        #expect(raw[3] == 247 && raw[4].isNaN && raw[5] == 251)

        let fs = try OmFileSystemManager(paths: ["data": OpenMeteo.dataDirectory])
        let om = OmFileSplitter(domain)
        let query = TimerangeDt(start: run.add(hours: 126), nTime: 1, dtSeconds: 3600).toSettings()
        #expect(try await om.read(variable: variable, location: 0..<1, level: 1, time: query, fileSystem: fs) == [326])
    }

    @Test func rollingAccumulationsUseOriginalIntervals() async throws {
        let domain = DomainRegistry.ecmwf_ifs01_ensemble
        let om = OmFileSplitter(domain: domain, nMembers: 2, nx: 1, ny: 1, nTimePerFile: 12, masterTimeRange: nil)
        let time = TimerangeDt(start: run, nTime: 11, dtSeconds: 3600)
        let variable = ForecastVariable(rawValue: "__rain_\(UUID().uuidString)")
        let file = OmFileType.domainChunk(domain: domain, variable: variable.rawValue, type: .rolling, chunk: nil, ensembleMember: 0, previousDay: 0)
        let url = URL(fileURLWithPath: file.getFilePath())
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let samples = [3, 6, 10].map { run.add(hours: $0) }
        try await om.updateFromTimeOrientedStreaming3D(variable: variable.rawValue, run: run, time: time, scalefactor: 10,
            onlyGeneratePreviousDays: false, timestamps: samples) { _, _, _ in
            [3, 6, 12, 12, 9, 20]
        }
        let fs = try OmFileSystemManager(paths: ["data": OpenMeteo.dataDirectory])
        let query = TimerangeDt(start: run.add(hours: 3), nTime: 5, dtSeconds: 3600).toSettings()
        let values = try await om.read(variable: variable, location: 0..<1, level: 0, time: query, fileSystem: fs)
        #expect(values == [1, 2, 2, 2, 3])
        let member = try await om.read(variable: variable, location: 0..<1, level: 1, time: time.toSettings(), fileSystem: fs)
        #expect(member[0].isNaN)
        #expect(member.dropFirst() == [4, 4, 4, 3, 3, 3, 5, 5, 5, 5])
    }

    @Test func rollingForecastReplacesIntermediateStepsAndKeepsTail() async throws {
        let domain = DomainRegistry.ecmwf_ifs01_ensemble
        let om = OmFileSplitter(domain: domain, nMembers: 2, nx: 1, ny: 1, nTimePerFile: 12, masterTimeRange: nil)
        let variable = "__rolling_\(UUID().uuidString)"
        let file = OmFileType.domainChunk(domain: domain, variable: variable, type: .rolling, chunk: nil, ensembleMember: 0, previousDay: 0)
        let url = URL(fileURLWithPath: file.getFilePath())
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try file.createDirectory()
        // An old rolling file with a regular axis and no explicit timestamps.
        let history = TimerangeDt(start: run.subtract(hours: 1), nTime: 8, dtSeconds: 3600)
        let buffer = DataAsClass(data: Data())
        let writer = OmFileWriter(fn: buffer, initialCapacity: 1024)
        let data = try writer.writeArray(data: (0..<16).map(Float.init), dimensions: [1, 1, 2, 8], chunkDimensions: [1, 1, 1, 8], compression: .pfor_delta2d_int16, scale_factor: 1, add_offset: 0)
        let root = try writer.write(array: data, name: "", children: [
            try writer.write(value: history.range.lowerBound.timeIntervalSince1970, name: "time_start", children: []),
            try writer.write(value: history.range.upperBound.timeIntervalSince1970, name: "time_end", children: []),
            try writer.write(value: 3600, name: "dt_seconds", children: [])
        ])
        try writer.writeTrailer(rootVariable: root)
        try buffer.data.write(to: url)
        let forecast = TimerangeDt(start: run, nTime: 5, dtSeconds: 3600)
        for _ in 0..<2 {
            try await om.updateFromTimeOrientedStreaming3D(variable: variable, run: run, time: forecast, scalefactor: 1,
                onlyGeneratePreviousDays: false, timestamps: [run, run.add(hours: 1), run.add(hours: 4)]) { _, _, _ in
                [100, .nan, 104, 110, 111, 114]
            }
            let result = try await OmFileLocalRemoteOmReader(fd: FileHandle.openFileReading(file: url.path))
            #expect(result.timestamps == [-1, 0, 1, 4, 5, 6].map { run.add(hours: $0) })
            #expect(try await result.reader.read() == [0, 100, 2, 104, 6, 7, 8, 110, 111, 114, 14, 15])
        }
    }

    private struct StatisticsDomain: GenericDomain {
        var nx = 17
        var ny = 4
        var countEnsembleMember = 1
        var grid: any Gridable { RegularGrid(nx: nx, ny: ny, latMin: 0, lonMin: 0, dx: 0.1, dy: 0.1) }
        var domainRegistry: DomainRegistry = .ecmwf_ifs01_ensemble_mean
        var domainRegistryStatic: DomainRegistry? { nil }
        var dtSeconds: Int { 3600 }
        var updateIntervalSeconds: Int { 21600 }
        var masterTimeRange: Range<Timestamp>? { nil }
        var omFileLength: Int { 1024 }
    }

    enum Failure: Error { case expected }

    @Test(arguments: [1, 3])
    func parallelBlocksPreserveHistoryOrderAndAtomicReplacement(members: Int) async throws {
        let nx = 800
        let ny = 4
        let om = OmFileSplitter(domain: .ecmwf_ifs01_ensemble, nMembers: members, nx: nx, ny: ny, nTimePerFile: 1024, masterTimeRange: nil, chunknLocations: 8)
        // Cross a normal time-chunk boundary. For ensembles, use the same input
        // to exercise rolling retention and preservation of the old forecast tail.
        let hour = Timestamp(2026, 11, 17).timeIntervalSince1970 / 3600
        let run = Timestamp((hour / 1024 * 1024 + 1022) * 3600)
        let history = TimerangeDt(start: run.subtract(hours: 3), nTime: 9, dtSeconds: 3600)
        let forecast = TimerangeDt(start: run, nTime: 4, dtSeconds: 3600)
        let variable = "__parallel_conversion_test_\(UUID().uuidString)"
        let file: (Int?) -> OmFileType = { chunk in
            .domainChunk(domain: .ecmwf_ifs01_ensemble, variable: variable, type: members == 1 ? .chunk : .rolling, chunk: chunk, ensembleMember: 0, previousDay: 0)
        }
        let directory = URL(fileURLWithPath: file(nil).getFilePath()).deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await om.updateFromTimeOrientedStreaming3D(variable: variable, run: history.range.lowerBound, time: history, scalefactor: 1, onlyGeneratePreviousDays: false) { y, x, memberRange in
            var data = [Float]()
            for row in y {
                for column in x {
                    for member in memberRange {
                        for t in 0..<history.count {
                            data.append(Float(100 + (Int(row) * nx + Int(column)) % 13 + Int(member) * 20 + t))
                        }
                    }
                }
            }
            return ArraySlice(data)
        }
        let statisticsWriter = try OmEnsembleStatisticsWriter(domain: StatisticsDomain(nx: nx, ny: ny), variable: EcmwfVariable.temperature_2m, time: forecast, chunkLocations: 8)
        try await om.updateFromTimeOrientedStreaming3D(variable: variable, run: run, time: forecast, scalefactor: 1, onlyGeneratePreviousDays: false, concurrent: 4, statisticsWriter: statisticsWriter) { y, x, memberRange in
            var data = [Float]()
            for row in y {
                for column in x {
                    for member in memberRange {
                        for t in 0..<forecast.count {
                            data.append(t.isMultiple(of: 2) ? .nan : Float(200 + (Int(row) * nx + Int(column)) % 13 + Int(member) * 20 + t))
                        }
                    }
                }
            }
            return ArraySlice(data)
        }
        let statistics = try await statisticsWriter.finalise()
        let means = try await statistics[0].reader.read()
        for location in 0..<nx * ny {
            for t in 0..<forecast.count {
                let value = means[location * forecast.count + t]
                if t.isMultiple(of: 2) {
                    #expect(value.isNaN)
                } else {
                    #expect(value == Float(200 + location % 13 + (members - 1) * 10 + t))
                }
            }
        }
        var files = [String: Data]()
        // The run starts two hours before the chunk boundary, after three hours of history.
        let periods = members == 1 ? [0..<5, 5..<9] : [0..<9]
        for period in periods {
            let hour = history.range.lowerBound.timeIntervalSince1970 / 3600 + period.lowerBound
            let path = file(members == 1 ? hour / 1024 : nil).getFilePath()
            let reader = try await OmFileReader<MmapFile>(mmapFile: path)
            let array = try reader.expectArray(of: Float.self)
            let values: [Float]
            if members == 1 {
                #expect(array.getDimensions() == [UInt64(ny), UInt64(nx), 1024])
                #expect(try await reader.getChild(name: "forecast_reference_time")?.readScalar() == run.timeIntervalSince1970)
                #expect(try await reader.getChild(name: "forecast_last_valid_time")?.readScalar() == run.add(hours: 5).timeIntervalSince1970)
                let metadata = try await reader.getTimeMetadata()
                #expect(metadata.time == nil && metadata.range == nil)
                let start = UInt64(hour % 1024)
                values = try await array.read(range: [0..<UInt64(ny), 0..<UInt64(nx), start..<(start + UInt64(period.count))])
            } else {
                #expect(try await reader.getTimeMetadata().range == history)
                #expect(array.getDimensions() == [UInt64(ny), UInt64(nx), UInt64(members), UInt64(history.count)])
                values = try await array.read()
            }
            for location in 0..<nx * ny {
                for member in 0..<members {
                    let base = (location * members + member) * period.count
                    let offset = location % 13 + member * 20
                    for (column, t) in period.enumerated() {
                        // Only forecast hours 1 and 3 contain replacements.
                        let expected = t == 4 || t == 6 ? 200 + offset + t - 3 : 100 + offset + t
                        #expect(values[base + column] == Float(expected))
                    }
                }
            }
            files[path] = try Data(contentsOf: URL(fileURLWithPath: path))
        }
        // A failed worker must not publish partially rewritten destination files.
        await #expect(throws: Failure.self) {
            try await om.updateFromTimeOrientedStreaming3D(variable: variable, run: run, time: forecast, scalefactor: 1, onlyGeneratePreviousDays: false, concurrent: 4) { y, x, memberRange in
                if y.lowerBound != 0 || x.lowerBound != 0 { throw Failure.expected }
                let values = [Float](repeating: 999, count: y.count * x.count * memberRange.count * forecast.count)
                return ArraySlice(values)
            }
        }
        for (path, original) in files {
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
        }
    }
}
