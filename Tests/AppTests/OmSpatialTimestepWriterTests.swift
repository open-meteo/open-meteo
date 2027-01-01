import Foundation
import Logging
import OmFileIO
import Testing
@testable import App

struct OmSpatialTimestepWriterTests {
    @Test func era5PressureSurvivesPacking() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = MultistepTestDomain(domainRegistry: .copernicus_era5)
        let run = Timestamp(2026, 11, 17)
        let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: run, storeOnDisk: false, realm: nil, logger: Logger(label: "pressure-test"))
        try await writer.write(member: 0, variable: Era5Variable.pressure_msl, data: Array(repeating: 101320, count: domain.grid.count))
        let handles = try await writer.finalise()
        let handle = try #require(handles.first)
        let values = try await handle.reader.read()
        #expect(values.first == 101320)
        let field = try #require(ReaderSchema.era5.field(.surface(.pressure_msl)))
        let pressure = field.metadata(for: domain.domainRegistry).scale(data: values, modelElevation: 0, targetElevation: 0)
        #expect(pressure.unit == .hectopascal)
        #expect(pressure.data.first == 1013.2)
    }

    @Test func duplicateFieldsShareStorageAcrossSchemas() async throws {
        try FileManager.default.createDirectory(atPath: OpenMeteo.tempDirectory, withIntermediateDirectories: true)
        let domain = MultistepTestDomain()
        let run = Timestamp(2026, 11, 17)
        let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: run, storeOnDisk: false, realm: nil, logger: Logger(label: "field-test"))
        let field = EcmwfVariable.temperature_2m.weatherField
        let data = Array(repeating: Float(4), count: domain.grid.count)
        try await writer.write(member: 0, variable: field, data: data)
        #expect(await writer.contains(member: 0, variable: EcmwfIfsVariable.temperature_2m))
        #expect(await !writer.contains(member: 1, variable: field))
        try await writer.write(member: 0, variable: EcmwfIfsVariable.temperature_2m, data: data)
        try await writer.write(member: 0, variable: field.ensemble(isSpread: true), data: data)
        let handles = try await writer.finalise()
        #expect(handles.map { $0.variable.omFileName.file } == ["temperature_2m", "temperature_2m_spread"])
        #expect(handles.map { $0.variable.unit } == [.celsius, .kelvin])
    }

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

private struct MultistepTestDomain: GenericDomain {
    var countEnsembleMember: Int { 51 }
    var grid: any Gridable { RegularGrid(nx: 800, ny: 3, latMin: 0, lonMin: 0, dx: 0.1, dy: 0.1) }
    var domainRegistry: DomainRegistry = .ecmwf_ifs01_ensemble
    var domainRegistryStatic: DomainRegistry? { nil }
    var dtSeconds: Int { 10800 }
    var updateIntervalSeconds: Int { 21600 }
    var masterTimeRange: Range<Timestamp>? { nil }
    var omFileLength: Int { 104 }
}
