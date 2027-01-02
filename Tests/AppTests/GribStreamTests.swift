import Foundation
import NIOCore
import SwiftEccodes
import Testing
@testable import App

@Suite struct GribStreamTests {
    @Test func metadataPreservesLocalCodesAndFractionalDepths() throws {
        var bytes = try #require(Data(base64Encoded: "AAAAIgQAAAAAAAAC/6EAAAABAAAAA2QAAADqYP///////w=="))
        bytes[17] = 0 // minutes
        bytes[21] = 30
        bytes[22...27] = Data([106, 2, 0, 0, 0, 7]) // 0.07 metres
        bytes[28] = 220 // local surface code
        let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: 200, section: $0) }
        #expect(meta.discipline == nil)
        #expect(meta.disciplineCode == 200)
        #expect(meta.forecastTime.unit == .minute)
        #expect(meta.forecastTime.seconds == 1800)
        #expect(meta.endHour == nil)
        #expect(meta.perturbationNumber == nil)
        #expect(meta.firstSurface.type == .depthBelowLand)
        #expect(meta.firstSurface.value.integer() == nil)
        #expect(meta.firstSurface.value.integer(decimalPlaces: -2) == 7)
        #expect(meta.secondSurface.type == nil)
        #expect(meta.secondSurface.code == 220)
        bytes[8] = 99
        #expect(throws: GribMeta.Failure.unsupportedTemplate(99)) {
            try bytes.withUnsafeBytes { try GribMeta(discipline: 200, section: $0) }
        }
    }
  
    @Test func maskedGridPreservesMissingCells() throws {
        // A 2 × 2 GRIB2 field with 3 m/s on the diagonal and two missing cells.
        let packed = try #require(Data(base64Encoded:
            "R1JJQv//AAIAAAAAAAAAtAAAABUBAGIAAAQAAQfXAxcMAAAAAgAAAEgDAAAAAAQAAAAABv///////////////////wAAAAIAAAACAAAAAP////8Dk4cAAAAAADAAAAAAAcnDgAAehIAAHoSAAAAAACIEAAAAAAICAP+AAAAAAQAAAAAB//////////////8AAAAVBQAAAAIAAEBAAAAAAAAAAAAAAAAHBgCQAAAABQc3Nzc3"
        ))
        let grid = try packed.withUnsafeBytes { bytes in
            let message = try SwiftEccodes.getMessage(memory: bytes)
            return try message.to2D(nx: 2, ny: 2, shift180LongitudeAndFlipLatitudeIfRequired: false)
        }
        #expect(grid.array.data[0] == 3)
        #expect(grid.array.data[1].isNaN)
        #expect(grid.array.data[2].isNaN)
        #expect(grid.array.data[3] == 3)
    }

    @Test func concurrentWindSubmessagesStayInTheirStreams() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<64 {
                let chunkSize = [1, 17, 245, 490][index % 4]
                group.addTask {
                    try await preservesWindSubmessageOrder(chunkSize: chunkSize)
                }
            }
            try await group.waitForAll()
        }
    }

    @Test(arguments: [1, 17, 245, 490])
    func preservesWindSubmessageOrder(chunkSize: Int) async throws {
        // Synthetic ecCodes regular_ll_sfc_grib2 fixture: one message containing
        // U = 3 m/s followed by V = 4 m/s, each on a 2 x 2 grid, as in NAM packing.
        let packed = try #require(Data(base64Encoded:
            "R1JJQv//AAIAAAAAAAAA9QAAABUBAGIAAAQAAQfXAxcMAAAAAgAAAEgDAAAAAAQAAAAABv///////////////////wAAAAIAAAACAAAAAP////8Dk4cAAAAAADAAAAAAAcnDgAAehIAAHoSAAAAAACIEAAAAAAICAP+AAAAAAQAAAAAB//////////////8AAAAVBQAAAAQAAEBAAAAAAAAAAAAAAAAGBv8AAAAFBwAAACIEAAAAAAIDAP+AAAAAAQAAAAAB//////////////8AAAAVBQAAAAQAAECAAAAAAAAAAAAAAAAGBv8AAAAFBzc3Nzc="
        ))
        // Repeat to exercise draining submessages before reading the next message.
        let bytes = Array(packed + packed)
        let stream = AsyncStream<ByteBuffer> { continuation in
            for offset in stride(from: 0, to: bytes.count, by: chunkSize) {
                continuation.yield(ByteBuffer(bytes: bytes[offset..<min(offset + chunkSize, bytes.count)]))
            }
            continuation.finish()
        }
        var parameters = [Int]()
        var values = [[Float]]()
        for try await message in stream.decodeGrib() {
            parameters.append(try #require(message.get(attribute: "parameterNumber").flatMap(Int.init)))
            values.append(try message.getFloat())
        }
        #expect(parameters == [2, 3, 2, 3])
        #expect(values == [[3, 3, 3, 3], [4, 4, 4, 4], [3, 3, 3, 3], [4, 4, 4, 4]])
    }
}
