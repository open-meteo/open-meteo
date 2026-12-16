import Foundation
import Vapor
import OmFileIO
import OmFileFormat

/// Repair already timestamp-corrected SARAH-3 archives. Run with ingestion stopped.
/// Run repair-eumetsat-sarah-sunset --execute to write all yearly and chunk files
/// to shortwave_radiation_corrected and direct_radiation_corrected for API review, leaving the originals untouched.
/// Omit --execute to count repairs without writing. Use --file year_2020.om to test one file.
struct EumetsatSarahRepairSunsetCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Option(name: "file", help: "Only process this filename for both SARAH radiation variables, e.g. year_2020.om or chunk_12345.om")
        var file: String?

        @Option(name: "concurrent", short: "c", help: "Number of radiation file pairs to process in parallel (default: 1)")
        var concurrent: Int?

        @Flag(name: "execute", help: "Write both radiation variables to _corrected files; otherwise only count repairs")
        var execute: Bool
    }

    var help: String { "Repair isolated gaps, nighttime NaNs and invalid radiation in timestamp-corrected SARAH-3 files" }

    func run(using context: CommandContext, signature: Signature) async throws {
        let concurrent = signature.concurrent ?? 1
        guard concurrent > 0 else {
            throw Abort(.badRequest, reason: "--concurrent must be greater than zero")
        }
        let logger = context.application.logger
        let execute = signature.execute
        let domain = EumetsatSarahDomain.sarah3_30min
        let variables = ["shortwave_radiation", "direct_radiation"]
        var names = Set<String>()
        for variable in variables {
            let directory = domain.domainRegistry.directory + variable
            guard FileManager.default.fileExists(atPath: directory) else { continue }
            names.formUnion(try FileManager.default.contentsOfDirectory(atPath: directory).filter {
                $0.hasSuffix(".om") && ($0.hasPrefix("year_") || $0.hasPrefix("chunk_"))
            })
        }
        if let file = signature.file {
            guard names.contains(file) else {
                throw Abort(.badRequest, reason: "SARAH file not found: \(file). Pass a year_YYYY.om or chunk_INDEX.om filename")
            }
            names = [file]
        }
        try await names.sorted(by: >).foreachConcurrent(nConcurrent: concurrent) { name in
            let files = variables.map { domain.domainRegistry.directory + $0 + "/" + name }
                .filter { FileManager.default.fileExists(atPath: $0) }
            try await repairFiles(files: files, domain: domain, execute: execute, logger: logger)
        }
        context.application.logger.info("Processed \(names.count) SARAH radiation file groups")
    }

    private struct FileState {
        let file: String
        let reader: OmFileReaderArray<MmapFile, Float>
        let dimensions: [UInt64]
        let chunks: [UInt64]
        let handle: FileHandle?
        let fileWriter: OmFileWriter<FileHandle>?
        let writer: OmFileWriterArray<Float, FileHandle>?
        let output: String
        let temporary: String
        var repaired = 0
        var limited = 0
        var validation = ValidationSummary()
    }

    func repairFiles(files: [String], domain: EumetsatSarahDomain, execute: Bool, logger: Logger) async throws {
        guard let first = files.first else { return }
        let grid = domain.grid
        let name = URL(fileURLWithPath: first).deletingPathExtension().lastPathComponent
        let start: Timestamp
        let expectedCount: Int
        if name.hasPrefix("year_"), let year = Int(name.dropFirst(5)), (1983...2100).contains(year) {
            start = Timestamp(year, 1, 1)
            expectedCount = TimerangeDt(start: start, to: Timestamp(year + 1, 1, 1), dtSeconds: domain.dtSeconds).count
        } else if name.hasPrefix("chunk_"), let index = Int(name.dropFirst(6)), index >= 0 {
            start = Timestamp(index * domain.omFileLength * domain.dtSeconds)
            expectedCount = domain.omFileLength
        } else {
            throw Abort(.badRequest, reason: "Expected year_YYYY.om or chunk_INDEX.om")
        }
        var states = [FileState]()
        var handles = [(FileHandle, String)]()
        defer {
            for (handle, temporary) in handles {
                try? handle.close()
                try? FileManager.default.removeItem(atPath: temporary)
            }
        }
        for file in files {
            let reader = try await OmFileReader(mmapFile: file).expectArray(of: Float.self)
            let dimensions = Array(reader.getDimensions())
            guard dimensions == [UInt64(grid.count), UInt64(expectedCount)] || dimensions == [UInt64(grid.ny), UInt64(grid.nx), UInt64(expectedCount)] else {
                throw Abort(.badRequest, reason: "Unexpected SARAH-3 file dimensions: \(dimensions)")
            }
            let chunks = Array(reader.getChunkDimensions())
            logger.info("Processing \(file), chunks=\(chunks)")
            let output = Self.correctedFilePath(file)
            if execute {
                try FileManager.default.createDirectory(at: URL(fileURLWithPath: output).deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let temporary = output + ".sunset-repair~"
            let handle = execute ? try FileHandle.createNewFile(file: temporary) : nil
            if let handle { handles.append((handle, temporary)) }
            let fileWriter = handle.map { OmFileWriter(fn: $0, initialCapacity: 1024 * 1024 * 10) }
            let writer = try fileWriter?.prepareArray(type: Float.self,
                dimensions: dimensions, chunkDimensions: chunks, compression: reader.compression,
                scale_factor: reader.scaleFactor, add_offset: reader.addOffset)
            states.append(FileState(file: file, reader: reader, dimensions: dimensions, chunks: chunks,
                handle: handle, fileWriter: fileWriter, writer: writer, output: output, temporary: temporary))
        }
        // Both variables use the same spatial chunks. Compute solar radiation once per
        // native spatial chunk for the entire time interval and reuse it for both fields.
        let spatialDimensions = Array(states[0].dimensions.dropLast()).map(Int.init)
        let spatialChunks = Array(states[0].chunks.dropLast()).map(Int.init)
        let blocks = Self.spatialBlocks(dimensions: spatialDimensions, chunks: spatialChunks)
        let solarTime = TimerangeDt(start: start, nTime: expectedCount + 1, dtSeconds: domain.dtSeconds)
        for (blockIndex, spatialRange) in blocks.enumerated() {
            try Task.checkCancellation()
            let locations = spatialRange.count == 1 ? Array(spatialRange[0]) : spatialRange[0].flatMap { y in spatialRange[1].map { y * grid.nx + $0 } }
            let solar = Zensun.calculateRadiationBackwardsAveraged(grid: grid,
                locationRange: locations, timerange: solarTime)
            for stateIndex in states.indices {
                let state = states[stateIndex]
                let chunks = state.chunks
                let reader = state.reader
                let writer = state.writer
                for t in stride(from: 0, to: expectedCount, by: Int(chunks.last!)) {
                    let end = min(t + Int(chunks.last!), expectedCount)
                    // Read neighbouring samples from the same file across internal time chunks.
                    let lower = max(t - 1, 0)
                    let upper = min(end + 1, expectedCount)
                    let readCount = upper - lower
                    let ranges = spatialRange.map { $0.toUInt64() } + [UInt64(lower)..<UInt64(upper)]
                    let source: [Float]
                    if ranges.count == 2 {
                        source = try await reader.read(range: [ranges[0], ranges[1]])
                    } else {
                        source = try await reader.read(range: [ranges[0], ranges[1], ranges[2]])
                    }
                    var output = [Float]()
                    output.reserveCapacity(locations.count * (end - t))
                    for i in locations.indices {
                        for step in t..<end {
                            let index = i * readCount + step - lower
                            var value = source[index]
                            let next = step + 1 < expectedCount ? source[index + 1] : .nan
                            let previous = step > 0 ? source[index - 1] : .nan
                            if value < 0, let replacement = Self.reconstructNegative(value,
                                previous: previous, next: next,
                                solarPrevious: step > 0 ? solar[i, step - 1] : .nan,
                                solarCurrent: solar[i, step], solarNext: solar[i, step + 1]) {
                                value = replacement
                                states[stateIndex].repaired += 1
                            }
                            // Fully dark intervals need no neighbouring observations or KT.
                            // Retain the file-start fallback when the next interval is dark.
                            if value.isNaN, Self.isDark(solarFactor: solar[i, step]) || (step == 0 && Self.isDark(solarFactor: solar[i, step + 1])) {
                                value = 0
                                states[stateIndex].repaired += 1
                            } else if step > 0, value.isNaN, let replacement = Self.reconstruct(previous: previous,
                                solarPrevious: solar[i, step - 1], solarCurrent: solar[i, step], solarNext: solar[i, step + 1]) {
                                value = replacement
                                states[stateIndex].repaired += 1
                            } else if step > 0, value.isNaN, let replacement = Self.reconstructSunrise(
                                previous: previous, next: next, solarPrevious: solar[i, step - 1],
                                solarCurrent: solar[i, step], solarNext: solar[i, step + 1])
                                ?? Self.reconstructDaytime(previous: previous, next: next, solarPrevious: solar[i, step - 1],
                                    solarCurrent: solar[i, step], solarNext: solar[i, step + 1]) {
                                value = replacement
                                states[stateIndex].repaired += 1
                            }
                            let limited = Self.limitRadiation(value, solarFactor: solar[i, step],
                                next: next, solarNext: solar[i, step + 1])
                            if limited < value { states[stateIndex].limited += 1 }
                            if let failure = states[stateIndex].validation.observe(value: limited,
                                previous: previous, next: next, solarFactor: solar[i, step]) {
                                let coordinates = grid.getCoordinates(gridpoint: locations[i])
                                let timestamp = start.add(step * domain.dtSeconds)
                                let solarPrevious = step > 0 ? solar[i, step - 1] : .nan
                                let toa = max(solar[i, step], 0) * Zensun.solarConstant
                                logger.warning("SARAH validation sample reason=\(failure.rawValue) file=\(state.file) location=\(locations[i]) lat=\(coordinates.latitude) lon=\(coordinates.longitude) time=\(timestamp.iso8601_YYYY_MM_dd_HH_mm)Z step=\(step) previous=\(previous) original=\(source[index]) corrected=\(limited) next=\(next) solar_previous=\(solarPrevious) solar_current=\(solar[i, step]) solar_next=\(solar[i, step + 1]) toa_wm2=\(toa)")
                            }
                            output.append(limited)
                        }
                    }
                    try writer?.writeData(array: output,
                        arrayDimensions: spatialRange.map { UInt64($0.count) } + [UInt64(end - t)],
                        arrayOffset: nil, arrayCount: nil)
                }
            }
            if blockIndex % 1000 == 0 { logger.info("SARAH sunset repair: block \(blockIndex)/\(blocks.count)") }
        }
        // Validate both variables before replacing either review file. Only isolated
        // holes can be identified reliably from the two original neighbours.
        for state in states {
            let check = state.validation
            logger.info("Validation \(state.file): missing=\(check.missing), missing_with_neighbours=\(check.missingWithNeighbours), missing_one_neighbour=\(check.missingOneNeighbour), above_toa=\(check.aboveToa), invalid=\(check.invalid), diagnostic_limit_per_category=\(ValidationSummary.diagnosticLimit)")
        }
        guard states.allSatisfy({ !$0.validation.hasFailures }) else {
            throw Abort(.unprocessableEntity, reason: "SARAH validation failed; corrected files were not replaced. See validation counts above.")
        }
        for state in states {
            if let writer = state.writer, let fileWriter = state.fileWriter, let handle = state.handle {
                let root = try fileWriter.write(array: try writer.finalise(), name: "", children: [])
                try fileWriter.writeTrailer(rootVariable: root)
                try handle.close()
                try FileManager.default.moveFileOverwrite(from: state.temporary, to: state.output)
            }
            logger.info("\(execute ? "Wrote" : "Would write") \(state.output), repairing \(state.repaired) missing or invalid observations and limiting \(state.limited) radiation peaks from \(state.file)")
        }
    }

    /// Ignore cancellation residuals below 0.01 W/m², far below SARAH's 1 W/m² precision.
    @inline(__always)
    static func isDark(solarFactor: Float) -> Bool {
        solarFactor.isFinite && solarFactor * Zensun.solarConstant <= 0.01
    }

    /// Validate generated values against their original adjacent observations and the
    /// interval's top-of-atmosphere radiation. Entirely unobserved areas may stay missing.
    struct ValidationSummary {
        enum Failure: String {
            case missingWithNeighbours = "missing_with_neighbours"
            case missingOneNeighbour = "missing_one_neighbour"
            case aboveToa = "above_toa"
            case invalid
        }

        // Separate limits ensure frequent missing samples do not hide rare invalid values.
        static let diagnosticLimit = 20
        var missing = 0
        var missingWithNeighbours = 0
        var missingOneNeighbour = 0
        var aboveToa = 0
        var invalid = 0

        var hasFailures: Bool { missingWithNeighbours > 0 || aboveToa > 0 || invalid > 0 }

        /// Count every failure; return a category for the first diagnosticLimit examples
        /// of each category, per file. Entirely unobserved areas are counted but not logged.
        @discardableResult
        mutating func observe(value: Float, previous: Float, next: Float, solarFactor: Float) -> Failure? {
            if value.isNaN {
                missing += 1
                if previous.isFinite && next.isFinite {
                    missingWithNeighbours += 1
                    return missingWithNeighbours <= Self.diagnosticLimit ? .missingWithNeighbours : nil
                }
                // Outage and file boundaries are warnings only.
                if previous.isFinite || next.isFinite {
                    missingOneNeighbour += 1
                    return missingOneNeighbour <= Self.diagnosticLimit ? .missingOneNeighbour : nil
                }
                return nil
            }
            guard value.isFinite, value >= 0, solarFactor.isFinite else {
                invalid += 1
                return invalid <= Self.diagnosticLimit ? .invalid : nil
            }
            if value > max(solarFactor, 0) * Zensun.solarConstant {
                aboveToa += 1
                return aboveToa <= Self.diagnosticLimit ? .aboveToa : nil
            }
            return nil
        }
    }

    static func observedKt(_ value: Float, solar: Float) -> Float? {
        guard value.isFinite, value >= 0, solar.isFinite, !isDark(solarFactor: solar) else { return nil }
        let kt = value / (solar * Zensun.solarConstant)
        return kt.isFinite && kt <= 0.9 ? kt : nil
    }

    /// Only interpolate a single missing interval between two original observations.
    static func reconstructDaytime(previous: Float, next: Float, solarPrevious: Float, solarCurrent: Float, solarNext: Float) -> Float? {
        guard previous.isFinite, previous >= 0, next.isFinite, next >= 0,
              solarCurrent.isFinite, !isDark(solarFactor: solarCurrent) else { return nil }
        let before = observedKt(previous, solar: solarPrevious)
        let after = observedKt(next, solar: solarNext)
        let kt: Float
        if let before, let after {
            kt = (before + after) / 2
        } else if let usable = before ?? after {
            kt = usable
        } else {
            return nil
        }
        return kt * solarCurrent * Zensun.solarConstant
    }

    /// Negative observations are invalid. Prefer the next original KT, falling back to
    /// the previous one. Leave unreconstructable observations for validation to reject.
    static func reconstructNegative(_ value: Float, previous: Float, next: Float,
                                    solarPrevious: Float, solarCurrent: Float, solarNext: Float) -> Float? {
        guard value < 0, solarCurrent.isFinite else { return nil }
        if isDark(solarFactor: solarCurrent) { return 0 }
        guard let kt = observedKt(next, solar: solarNext) ?? observedKt(previous, solar: solarPrevious) else { return nil }
        let result = kt * solarCurrent * Zensun.solarConstant
        return result.isFinite ? result : nil
    }

    /// Replace radiation above 90% of extraterrestrial radiation using the next observed KT.
    /// Missing, dark or excessive next samples fall back to KT = 0.8.
    static func limitRadiation(_ value: Float, solarFactor: Float, next: Float = .nan, solarNext: Float = .nan) -> Float {
        guard solarFactor.isFinite else { return value }
        let extraterrestrial = max(solarFactor, 0) * Zensun.solarConstant
        guard value > 0.9 * extraterrestrial else { return value }
        if next.isFinite, next >= 0, solarNext.isFinite, solarNext > 0 {
            let kt = next / (solarNext * Zensun.solarConstant)
            if kt.isFinite, kt <= 0.9 {
                return kt * extraterrestrial
            }
        }
        return 0.8 * extraterrestrial
    }

    static func correctedFilePath(_ file: String) -> String {
        let source = URL(fileURLWithPath: file)
        return source.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(source.deletingLastPathComponent().lastPathComponent + "_corrected")
            .appendingPathComponent(source.lastPathComponent).path
    }

    /// Iterate in the same order as the file's chunk index, preserving its spatial layout.
    static func spatialBlocks(dimensions: [Int], chunks: [Int]) -> [[Range<Int>]] {
        if dimensions.count == 1 {
            return stride(from: 0, to: dimensions[0], by: chunks[0]).map {
                [$0..<min($0 + chunks[0], dimensions[0])]
            }
        }
        return stride(from: 0, to: dimensions[0], by: chunks[0]).flatMap { y in
            stride(from: 0, to: dimensions[1], by: chunks[1]).map { x in
                [y..<min(y + chunks[0], dimensions[0]), x..<min(x + chunks[1], dimensions[1])]
            }
        }
    }

    /// A sunrise hole cannot use KT from the preceding zero observation at low sun.
    /// Use the next original observation; the 5 W/m² solar cutoff matches the SARAH
    /// instantaneous-to-average conversion. Do not bridge outages or daytime gaps.
    static func reconstructSunrise(previous: Float, next: Float, solarPrevious: Float, solarCurrent: Float, solarNext: Float) -> Float? {
        guard previous == 0, next.isFinite, next >= 0,
              solarPrevious.isFinite, solarPrevious * Zensun.solarConstant < 5,
              solarCurrent.isFinite, solarCurrent >= max(solarPrevious, 0),
              solarNext.isFinite, solarNext > solarCurrent else { return nil }
        let kt = next / (solarNext * Zensun.solarConstant)
        let result = kt * solarCurrent * Zensun.solarConstant
        return result.isFinite ? result : nil
    }

    /// Fill fully dark intervals unconditionally, or reconstruct the final sunlit interval.
    /// KT uses the immediately preceding observed interval, never a repair.
    static func reconstruct(previous: Float, solarPrevious: Float, solarCurrent: Float, solarNext: Float) -> Float? {
        // Cancellation near the horizon can leave tiny residuals of either sign.
        if isDark(solarFactor: solarCurrent) { return 0 }
        guard previous.isFinite, previous >= 0,
              solarPrevious.isFinite, solarCurrent.isFinite, solarNext.isFinite,
              isDark(solarFactor: solarNext) else { return nil }
        guard solarPrevious > 0, solarCurrent > 0, solarCurrent < solarPrevious else { return nil }
        let kt = previous / (solarPrevious * Zensun.solarConstant)
        let result = kt * solarCurrent * Zensun.solarConstant
        return result.isFinite ? result : nil
    }
}
