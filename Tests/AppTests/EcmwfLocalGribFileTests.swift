import Foundation
import NIOCore
import OmFileFormat
import Testing
@testable import App

struct EcmwfLocalGribFileTests {
    @Test func concurrentCachedFieldReads() async throws {
        let data = try #require(Data(base64Encoded: Self.wind))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = EcmwfEnsembleGribStream<EcmwfVariable>(directory: directory, run: Timestamp(2026, 11, 24, 6), variables: [.wind_u_component_10m, .wind_v_component_10m], members: 1..<51, elevation: false)
        try writer.consume(ByteBuffer(bytes: data + data), hour: 0)
        try writer.finishObject(expectedBytes: data.count * 2)
        let files = try writer.finish()
        try await withThrowingTaskGroup(of: Void.self) { group in
            let cases: [(EcmwfVariable, [Float])] = [(.wind_u_component_10m, [3, 4, 5, 6]), (.wind_v_component_10m, [4, 5, 6, 7])]
            for (variable, expected) in cases {
                let written = try #require(files[variable])
                let path = directory.appendingPathComponent("2026112406-\(variable.rawValue)-members.grib2").path
                let handle = try FileHandle.openFileReading(file: path)
                let cached = try EcmwfLocalGribFile(handle: handle, source: path)
                try handle.close()
                #expect(cached.fields.map(\.range) == [0..<186, 186..<372])
                for file in [written, cached] {
                    for field in file.fields {
                        group.addTask {
                            let values = try file.withMessage(field: field) { try $0.getFloat() }
                            #expect(values == expected)
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
        let truncated = directory.appendingPathComponent("truncated.grib2")
        try data.dropLast().write(to: truncated)
        #expect(throws: EcmwfLocalGribFile.Failure.self) { try EcmwfLocalGribFile(handle: FileHandle.openFileReading(file: truncated.path), source: truncated.path) }
    }

    // GRIB2 template 4.1, two packed 2x2 wind fields. Independently checked
    // with grib_ls: paramIds 165 and 166, level 10, ranges 3...6 and 4...7.
    static let wind = "R1JJQv//AAIAAAAAAAABAwAAABUBAGIAAAQAAQfXAxcMAAAAAgAAAEgDAAAAAAQAAAAABv///////////////////wAAAAIAAAACAAAAAP////8Dk4cAAAAAADAAAAAAAcnDgAAehIAAHoSAAAAAACUEAAAAAQICAP+AAAAAAQAAAABnAAAAAAr///////8DATIAAAAVBQAAAAQAAEBAAAAAAAAACAAAAAAGBv8AAAAJBwABAgMAAAAlBAAAAAECAwD/gAAAAAEAAAAAZwAAAAAK////////AwEyAAAAFQUAAAAEAABAgAAAAAAAAAgAAAAABgb/AAAACQcAAQIDNzc3Nw=="

    @Test func filtersSubmessagesAcrossByteBoundaries() throws {
        let data = try #require(Data(base64Encoded: Self.wind))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = EcmwfEnsembleGribStream<EcmwfVariable>(directory: directory, run: Timestamp(2026, 11, 24, 6), variables: [.wind_v_component_10m], members: 1..<51, elevation: false)
        for byte in data {
            try writer.consume(ByteBuffer(bytes: [byte]), hour: 0)
        }
        try writer.finishObject(expectedBytes: data.count)
        let files = try writer.finish()
        #expect(files.count == 1)
        let file = try #require(files[.wind_v_component_10m])
        try #require(file.fields.count == 1)
        #expect(try file.withMessage(field: file.fields[0]) { try $0.getDouble() } == [4, 5, 6, 7])
    }

    @Test func separatesPressureLevelsAndRestoresSharedBitmap() throws {
        var data = try #require(Data(base64Encoded: Self.wind))
        // Set both fields to U (131), with fixed pressure surfaces in Pa.
        for (start, pressure) in [(109, 50_000), (182, 85_000)] {
            data[start + 10] = 2
            data[start + 22] = 100
            withUnsafeBytes(of: UInt32(pressure).bigEndian) {
                data.replaceSubrange(start + 24..<start + 28, with: $0)
            }
        }
        // First section 6 has four valid points. The second reuses that bitmap.
        data[245] = 254
        data[170] = 7
        data[172] = 0
        data.insert(0xf0, at: 173)
        data[15] += 1
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = EcmwfEnsembleGribStream<EcmwfVariable>(directory: directory, run: Timestamp(2026, 11, 24, 6), variables: [.wind_u_component_500hPa, .wind_u_component_850hPa], members: 1..<51, elevation: false)
        try writer.consume(ByteBuffer(bytes: data), hour: 0)
        try writer.finishObject(expectedBytes: data.count)
        let files = try writer.finish()
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == ["2026112406-wind_u_component_500hPa-members.grib2", "2026112406-wind_u_component_850hPa-members.grib2"])
        let file = try #require(files[.wind_u_component_850hPa])
        #expect(try file.withMessage(field: file.fields[0]) { try $0.getDouble() } == [4, 5, 6, 7])
    }

    @Test func elevationUsesSurfaceGeopotentialAndMasksSea() throws {
        let elevation = try DownloadEcmwfCommand.elevation(
            geopotential: [9806.65, -980.665, 100, .nan, 50],
            landSeaMask: [1, 0.5, 0.49, 1, .nan]
        )
        #expect(abs(elevation[0] - 1000) < 0.001)
        #expect(abs(elevation[1] + 100) < 0.001)
        #expect(elevation[2] == -999)
        #expect(elevation[3].isNaN)
        #expect(elevation[4].isNaN)
    }

    @Test func staticFieldsResolveByDisciplineAndSurface() throws {
        let examples: [(String, UInt8, EcmwfStaticVariable?)] = [
            ("AAAAIgQAAAAAAAAC/6EAAAABAAAAAAH//////////////w==", 2, .landSeaMask),
            ("AAAAIgQAAAAAAwQC/6EAAAABAAAAAAH//////////////w==", 0, .geopotential),
            ("AAAAIgQAAAAAAwQC/6EAAAABAAAAAGQAAADqYP///////w==", 0, nil) // Exclude pressure-level geopotential.
        ]
        for (encoded, discipline, expected) in examples {
            let bytes = try #require(Data(base64Encoded: encoded))
            let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: discipline, section: $0) }
            #expect(EcmwfVariable.StaticVariable.fromGribMeta(meta) == expected)
        }
    }

    // AIFS ENS 2026-12-30 00 UTC, step 6. Cloud layers include pressure boundaries.
    @Test func aifsCloudLayersAndAccumulations() throws {
        let examples: [(String, EcmwfVariable)] = [
            ("AAAAJQQAAAABBgEEAgL///8BAAAABgH//////wj//////wYwMw==", .cloud_cover),
            ("AAAAJQQAAAABBgMEAgL///8BAAAABgH//////2QAAAE4gAYgMw==", .cloud_cover_low),
            ("AAAAJQQAAAABBgQEAgL///8BAAAABmQAAAE4gGQAAACvyAYoMw==", .cloud_cover_mid),
            ("AAAAJQQAAAABBgUEAgL///8BAAAABmQAAACvyAj//////wYxMw==", .cloud_cover_high),
            ("AAAAPQQAAAALATQEAgL///8BAAAAAAH//////////////wYmMwfqDB4GAAABAAAAAAECAQAAAAb/AAAAAA==", .precipitation),
            ("AAAAPQQAAAALASUEAgL///8BAAAAAAH//////////////wYFMwfqDB4GAAABAAAAAAECAQAAAAb/AAAAAA==", .showers),
            ("AAAAPQQAAAALATUEAgL///8BAAAAAAH//////////////wYVMwfqDB4GAAABAAAAAAECAQAAAAb/AAAAAA==", .snowfall_water_equivalent)
        ]
        for (encoded, expected) in examples {
            let bytes = try #require(Data(base64Encoded: encoded))
            let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: 0, section: $0) }
            #expect(meta.endHour == 6)
            #expect(EcmwfVariable.fromGribMeta(meta) == expected)
            #expect(expected.multiplyAdd(domain: .aifs025_ensemble, dtSeconds: 21600) == nil)
        }
    }

    // ECMWF 2026-12-30 00 UTC section 4 samples, checked independently with
    // grib_get. The same temperature code selects 2t, t, mn2t3 or mx2t6.
    @Test func productDefinitionsResolveVariablesAndEndSteps() throws {
        let examples: [(String, UInt8, Int, Int, EcmwfVariable)] = [
            ("AAAAJQQAAAABAwEE/6EAAAABAAAAAwH///////////////8SMw==", 10, 18, 3, .sea_level_height_msl),
            ("AAAAJQQAAAABAw4E/6EAAAABAAAAAwH///////////////8ZMw==", 10, 25, 3, .ocean_u_current),
            ("AAAAJQQAAAABARME/6EAAAABAAAAAwH///////////////8fMw==", 0, 31, 3, .precipitation_type),
            ("AAAAJQQAAAABAw8E/6EAAAABAAAAAwH///////////////8NMw==", 10, 13, 3, .ocean_v_current),
            ("AAAAJQQAAAABAgEE/6EAAAABAAAAAwH///////////////8fMw==", 10, 31, 3, .sea_ice_thickness),
            ("AAAAJQQAAAABAAAE/6EAAAABAAAAA2cAAAAAAv////////8VMw==", 0, 21, 3, .temperature_2m),
            ("AAAAIgQAAAAAAAAC/6EAAAABAAAAA2QAAADqYP///////w==", 0, 0, 3, .temperature_600hPa),
            ("AAAAPQQAAAALAAAE/6EAAAABAAAAAGcAAAAAAv////////8aMwfqDB4DAAABAAAAAAMCAQAAAAMNAAAA4Q==", 0, 26, 3, .temperature_2m_min),
            ("AAAAOgQAAAAIAAAC/6EAAAABAAAAkGcAAAAAAv///////wfrAQUGAAABAAAAAAICAQAAAAYNAAAA4Q==", 0, 0, 150, .temperature_2m_max),
            ("AAAAJQQAAAABAxIE/6EAAAABAAAAA5cAAAAAApcAAAAAA/8BMw==", 2, 1, 3, .soil_temperature_28_to_100cm),
            ("AAAAPQQAAAALAcEE/6EAAAABAAAAAAH///////////////8YMwfqDB4DAAABAAAAAAECAQAAAAMNAAAA4Q==", 0, 24, 3, .precipitation)
        ]
        for (encoded, discipline, member, hour, expected) in examples {
            let bytes = try #require(Data(base64Encoded: encoded))
            let header = try bytes.withUnsafeBytes { try GribMeta(discipline: discipline, section: $0) }
            #expect(Int(header.perturbationNumber ?? 0) == member)
            #expect(header.endHour == hour)
            #expect(EcmwfVariable.fromGribMeta(header) == expected)
        }
    }

    // AIFS ENS wave 2026-12-30 00 UTC, control and perturbed section 4 headers.
    @Test func aifsWaveProducts() throws {
        let examples: [(String, Int, EcmwfWaveVariable)] = [
            ("AAAAJQQAAAABABAEAgL///8BAAAABmYAAAAACv///////wUAMw==", 0, .wave_drag_coefficient),
            ("AAAAMAQAAABoAAMHAAAAABUAAAAAGQQCAv///wEAAAAAAf//////////////Bg8z", 15, .wave_height_21_to_25s)
        ]
        for (encoded, member, variable) in examples {
            let bytes = try #require(Data(base64Encoded: encoded))
            let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: 10, section: $0) }
            #expect(meta.perturbationNumber == UInt8(member))
            #expect(EcmwfWaveVariable.fromGribMeta(meta) == variable)
        }
    }

    @Test func waveBandUsesPeriodBoundsAndShiftedMemberOffset() throws {
        var bytes = try #require(Data(base64Encoded: "AAAAMAQAAABoAAMHAAAAAAoAAAAADAT/bQAAAAEAAAADZQAAAAAA/////////xgz"))
        let header = try bytes.withUnsafeBytes { try GribMeta(discipline: 10, section: $0) }
        #expect(Int(header.perturbationNumber ?? 0) == 24)
        #expect(header.endHour == 3)
        #expect(EcmwfWaveVariable.fromGribMeta(header) == .wave_height_10_to_12s)
        #expect(EcmwfVariable.fromGribMeta(header) == nil)
        bytes[21] = 13 // No ECMWF band from 10 to 13 seconds.
        let unknown = try bytes.withUnsafeBytes { try GribMeta(discipline: 10, section: $0) }
        #expect(EcmwfWaveVariable.fromGribMeta(unknown) == nil)
        bytes[3] = 37
        #expect(throws: GribMeta.Failure.invalidSection) {
            try bytes.prefix(37).withUnsafeBytes { try GribMeta(discipline: 10, section: $0) }
        }
    }

    @Test func rejectsIncompleteEnsembleObject() throws {
        let data = try #require(Data(base64Encoded: Self.wind))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cached = directory.appendingPathComponent("2026112406-wind_v_component_10m-members.grib2")
        let previous = Data([1, 2, 3])
        try previous.write(to: cached)
        do {
            let writer = EcmwfEnsembleGribStream<EcmwfVariable>(directory: directory, run: Timestamp(2026, 11, 24, 6), variables: [.wind_v_component_10m], members: 1..<51, elevation: false)
            try writer.consume(ByteBuffer(bytes: data.dropLast()), hour: 0)
            #expect(throws: EcmwfLocalGribFile.Failure.self) { try writer.finishObject(expectedBytes: data.count - 1) }
        }
        #expect(try Data(contentsOf: cached) == previous)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [cached.lastPathComponent])
    }
}
