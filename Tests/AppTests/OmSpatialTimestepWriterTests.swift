import Foundation
import Logging
import OmFileIO
@preconcurrency import OmFileFormat
import Testing
import VaporTesting
@testable import App

struct OmSpatialTimestepWriterTests {
    @Test func waveDragRetainsPrecisionThroughStorageAndFormatting() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = MultistepTestDomain()
        let run = Timestamp(2026, 11, 24)
        let variable = EcmwfWaveVariable.wave_drag_coefficient
        let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: false, realm: nil, logger: Logger(label: "wave-drag-test"))
        try await writer.write(time: run, member: 0, variable: variable, data: Array(repeating: 0.00123, count: domain.grid.count))
        let handles = try await writer.finalise()
        let handle = try #require(handles.first)
        let values = try await handle.reader.read()
        #expect(values.allSatisfy { abs($0 - 0.00123) < 0.000005 })
        #expect(values[0].formatted(decimals: variable.unit.significantDigits) == "0.001")
        #expect(variable.unit.abbreviation == "fraction")
    }

    @Test func multistepWriterPreservesTimeAndMemberIdentity() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = MultistepTestDomain()
        let run = Timestamp(2026, 11, 17)
        let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: false, realm: nil, logger: Logger(label: "multistep-test"))
        let variable = EcmwfVariable.temperature_2m
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (hour, member) in [(6, 0), (3, 0), (3, 1)] {
                group.addTask {
                    try await writer.write(time: run.add(hours: hour), member: member, variable: variable, data: Array(repeating: Float(hour + member), count: domain.grid.count))
                }
            }
            try await group.waitForAll()
        }
        let handles = try await writer.finalise()
        #expect(await writer.writer.isEmpty)
        #expect(handles.count == 3)
        #expect(handles.map { $0.time.range.lowerBound } == [run.add(hours: 3), run.add(hours: 3), run.add(hours: 6)])
        for handle in handles {
            let hour = (handle.time.range.lowerBound.timeIntervalSince1970 - run.timeIntervalSince1970) / 3600
            let data = try await handle.reader.read()
            #expect(data == Array(repeating: Float(hour + handle.member), count: domain.grid.count))
        }
    }
}

/// PM10 is stored with one decimal. In a dust storm it exceeds 3276.6 µg/m³, the largest value 16-bit storage can hold.
struct HighPm10StorageTests {
    @Test func spatialFileKeepsDustStormValues() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = Pm10TestDomain()
        let run = Timestamp(1971, 1, 1)
        let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: false, realm: nil, logger: Logger(label: "pm10-test"))
        try await writer.write(time: run, member: 0, variable: CamsVariable.pm10, data: [0, 12.3, 3276.6, 3276.7, 4843, .nan])
        let handle = try #require(try await writer.finalise().first)
        let values = try await handle.reader.read()
        #expect(Array(values[0..<5]) == [0, 12.3, 3276.6, 3276.7, 4843])
        #expect(values[5].isNaN)
    }

    /// The first conversion after an update merges new values into a file that is still stored as 16-bit integers.
    @Test func timeSeriesAndFullRunKeepDustStormValues() async throws {
        let domain = Pm10TestDomain()
        // No CAMS data exists for 1971, so these paths cannot collide with downloaded files.
        let run = Timestamp(1971, 1, 1)
        let hour = run.timeIntervalSince1970 / domain.dtSeconds
        let chunk = OmFileType.domainChunk(domain: .cams_global, variable: "pm10", type: .chunk, chunk: hour / domain.omFileLength, ensembleMember: 0, previousDay: 0).getFilePath()
        let fullRun = OmFileType.run(domain: .cams_global, variable: "pm10", run: run.toIsoDateTime()).getFilePath()
        defer {
            try? FileManager.default.removeItem(atPath: chunk)
            try? FileManager.default.removeItem(atPath: fullRun)
        }
        let count = domain.grid.count
        let stored = Array2DFastTime(data: [Float](repeating: 100.5, count: count * 3), nLocations: count, nTime: 3)
        let storedTime = TimerangeDt(start: run.subtract(hours: 1), nTime: 3, dtSeconds: domain.dtSeconds)
        try await OmFileSplitter(domain).updateFromTimeOriented(variable: "pm10", array2d: stored, run: run, time: storedTime, scalefactor: 10, compression: .pfor_delta2d_int16)

        let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: false, realm: nil, logger: Logger(label: "pm10-test"))
        try await writer.write(time: run, member: 0, variable: CamsVariable.pm10, data: Array(repeating: 4843, count: count))
        try await writer.write(time: run.add(hours: 1), member: 0, variable: CamsVariable.pm10, data: Array(repeating: .nan, count: count))
        let handles = try await writer.finalise()

        try await withApp { app in
            try await GenericVariableHandle.convert(application: app, domain: domain, createNetcdf: false, run: run, handles: handles, concurrent: 1, writeUpdateJson: false, uploadQueues: [], generateFullRun: false)
        }
        let offset = UInt64(hour % domain.omFileLength)
        let merged = try await OmFileReader(mmapFile: chunk).expectArray(of: Float.self).read(range: [0..<1, 0..<1, offset - 1..<offset + 2])
        #expect(merged == [100.5, 4843, 100.5])

        try await GenericVariableHandle.generateFullRunData(logger: Logger(label: "pm10-test"), domain: domain, run: run, handles: handles, concurrent: 1, skipMeta: true)
        let full = try await OmFileReader(mmapFile: fullRun).expectArray(of: Float.self).read(range: [0..<1, 0..<1, 0..<2])
        #expect(full[0] == 4843)
        #expect(full[1].isNaN)
    }
}

private struct Pm10TestDomain: GenericDomain {
    var countEnsembleMember: Int { 1 }
    var grid: any Gridable { RegularGrid(nx: 3, ny: 2, latMin: 0, lonMin: 0, dx: 0.4, dy: 0.4) }
    var domainRegistry: DomainRegistry { .cams_global }
    var domainRegistryStatic: DomainRegistry? { nil }
    var dtSeconds: Int { 3600 }
    var updateIntervalSeconds: Int { 43200 }
    var masterTimeRange: Range<Timestamp>? { nil }
    var omFileLength: Int { 217 }
}

private struct MultistepTestDomain: GenericDomain {
    var countEnsembleMember: Int { 51 }
    var grid: any Gridable { RegularGrid(nx: 800, ny: 3, latMin: 0, lonMin: 0, dx: 0.1, dy: 0.1) }
    var domainRegistry: DomainRegistry { .ecmwf_ifs01_ensemble }
    var domainRegistryStatic: DomainRegistry? { nil }
    var dtSeconds: Int { 10800 }
    var updateIntervalSeconds: Int { 21600 }
    var masterTimeRange: Range<Timestamp>? { nil }
    var omFileLength: Int { 104 }
}
