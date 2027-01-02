import AsyncAlgorithms
import Foundation
import NIOCore
import OmFileFormat
import OmFileIO

private struct GribRunFilenames {
    private let prefix: String

    init(run: Timestamp) {
        prefix = "\(run.format_YYYYMMddHH)-"
    }

    func forecast(variable: String, control: Bool) -> String {
        "\(prefix)\(variable)-\(control ? "control" : "members").grib2"
    }

    var elevation: String { "\(prefix)surface-geopotential.grib2" }
}

/// One forecast run. Feed the upstream objects in forecast order. Only
/// sections 0–6 and the five-byte section 7 prefix need to fit in memory.
final class EcmwfEnsembleGribStream<Variable: EcmwfVariableDownloadable> {
    typealias Field = EcmwfLocalGribFile.Field
    typealias Failure = EcmwfLocalGribFile.Failure

    private final class Output {
        let handle: FileHandle
        var offset = 0
        var fields = [Field]()

        private let path: String
        private let temporary: String
        private var published = false

        init(path: String) throws {
            self.path = path
            // Concurrent downloads must never truncate one another's partial grids.
            temporary = "\(path).\(UInt64.random(in: .min ... .max))~"
            handle = try FileHandle.createNewFile(file: temporary)
        }

        deinit {
            if !published { try? FileManager.default.removeItem(atPath: temporary) }
        }

        func publish() throws {
            try handle.close()
            try FileManager.default.moveFileOverwrite(from: temporary, to: path)
            published = true
        }

        func write(_ buffer: ByteBuffer) throws {
            try handle.write(buffer, atOffset: offset)
            offset += buffer.readableBytes
        }
    }

    private let directory: URL
    private let filenames: GribRunFilenames
    private let variables: Set<Variable>
    private let elevation: Bool
    private let members: Range<Int>
    private var outputs = [Variable: Output]()
    private var expectedHour: Int?
    private var destination: Output?
    private var elevationOutput: Output?
    private var writeElevation = false

    private enum State {
        case indicator, prefix, section, payload, trailer
    }

    private var state = State.indicator
    private var needed = 16
    private var header = ByteBuffer()
    private var section = 0
    private var remaining = 0
    private var sectionStart = 0
    private var identificationEnd = 0
    private var gridStart = 0
    private var productStart = 0
    private var product: GribMeta?
    private var bitmap = ByteBuffer()
    private var received = 0
    private let trailer = ByteBuffer(bytes: [55, 55, 55, 55])

    init(directory: URL, run: Timestamp, variables: [Variable], members: Range<Int>, elevation: Bool) {
        self.directory = directory
        self.filenames = GribRunFilenames(run: run)
        self.variables = Set(variables)
        self.elevation = elevation
        self.members = members
    }

    func consume(_ chunk: consuming ByteBuffer, hour: Int) throws {
        if let expectedHour, expectedHour != hour { throw invalid }
        expectedHour = hour
        while chunk.readableBytes > 0 {
            try Task.checkCancellation()
            let count = min(needed, chunk.readableBytes)
            guard let part = chunk.readSlice(length: count) else { throw Failure.invalidMetadata }
            if state == .payload {
                try write(part)
            } else {
                header.writeImmutableBuffer(part)
            }
            received += count
            needed -= count
            if needed == 0 { try advance() }
        }
    }

    func finishObject(expectedBytes: Int) throws {
        guard received == expectedBytes, received > 0, state == .indicator, needed == 16 else {
            throw Failure.invalidMessage(source: directory.path, offset: received)
        }
        received = 0
        expectedHour = nil
    }

    private var invalid: Failure {
        .invalidMessage(source: directory.path, offset: received)
    }

    private func advance() throws {
        switch state {
        case .indicator:
            guard header.getInteger(at: 0, as: UInt32.self) == 0x47524942,
                  header.getInteger(at: 7, as: UInt8.self) == 2,
                  let length = header.getInteger(at: 8, as: UInt64.self), (20...(1 << 40)).contains(length) else { throw invalid }
            remaining = Int(length) - 20 // Exclude the indicator and final "7777".
            section = 0
            bitmap.clear()
            try nextSection()
        case .prefix:
            guard let length = header.getInteger(at: sectionStart, as: UInt32.self).map(Int.init),
                  length >= 5, length <= remaining,
                  let number = header.getInteger(at: sectionStart + 4, as: UInt8.self).map(Int.init) else { throw invalid }
            switch (section, number) {
            case (0, 1), (1, 2), (1, 3), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7): break
            // A subsequent field can reuse the common identification and grid.
            case (7, 2), (7, 3), (7, 4):
                let start = number == 4 ? productStart : number == 3 ? gridStart : identificationEnd
                header.moveWriterIndex(to: start)
                header.writeInteger(UInt32(length))
                header.writeInteger(UInt8(number))
                sectionStart = start
            default: throw invalid
            }
            section = number
            remaining -= length
            needed = length - 5
            if number == 7 {
                try startField(payloadBytes: needed)
                state = .payload
            } else {
                // Bound malformed section lengths. Even a full 0.1° bitmap is under 1 MiB.
                guard length <= 16 * 1024 * 1024, number != 6 || length >= 6 else { throw invalid }
                state = .section
            }
            if needed == 0 { try advance() }
        case .section:
            switch section {
            case 1: identificationEnd = header.writerIndex
            case 3: gridStart = sectionStart
            case 4:
                productStart = sectionStart
                let start = sectionStart
                product = try header.withUnsafeReadableBytes { bytes in
                    try GribMeta(discipline: bytes[6], section: UnsafeRawBufferPointer(rebasing: bytes[start...]))
                }
            case 6:
                // Indicator 254 refers to the last explicit bitmap in this message.
                // Make each output readable independently of skipped fields.
                switch header.getInteger(at: sectionStart + 5, as: UInt8.self) {
                case 0:
                    bitmap.clear()
                    bitmap.writeBytes(header.readableBytesView[sectionStart...])
                case 254:
                    guard bitmap.readableBytes > 0 else { throw invalid }
                    header.moveWriterIndex(to: sectionStart)
                    header.writeImmutableBuffer(bitmap)
                default: break
                }
            default: break
            }
            try nextSection()
        case .payload:
            try write(trailer)
            destination = nil
            writeElevation = false
            if remaining == 0 {
                header.clear()
                state = .trailer
                needed = 4
            } else {
                try nextSection()
            }
        case .trailer:
            guard header == trailer else { throw invalid }
            header.clear()
            state = .indicator
            needed = 16
        }
    }

    private func nextSection() throws {
        guard remaining >= 5 else { throw Failure.invalidMetadata }
        sectionStart = header.writerIndex
        state = .prefix
        needed = 5
    }

    private func write(_ bytes: ByteBuffer) throws {
        try destination?.write(bytes)
        if writeElevation { try elevationOutput?.write(bytes) }
    }

    private func startField(payloadBytes: Int) throws {
        guard let product, let expectedHour else { throw invalid }
        let length = header.writerIndex + payloadBytes + 4 // Include the trailing 7777.
        header.setInteger(UInt64(length), at: 8)
        let variable = Variable.fromGribMeta(product).flatMap { field in
            variables.contains(field) && (expectedHour != 0 || !field.skipHourZero) ? field : nil
        }
        let member = Int(product.perturbationNumber ?? 0)
        writeElevation = elevation && expectedHour == 0 && member == 0 && Variable.StaticVariable.fromGribMeta(product) != nil
        guard variable != nil || writeElevation else { return }
        guard product.endHour == expectedHour, members.contains(member) else { throw invalid }
        if let variable {
            let output: Output
            if let existing = outputs[variable] {
                output = existing
            } else {
                let filename = filenames.forecast(variable: variable.rawValue, control: member == 0)
                output = try Output(path: directory.appendingPathComponent(filename).path)
                outputs[variable] = output
            }
            output.fields.append(Field(range: output.offset..<output.offset + length, header: product, hour: expectedHour))
            destination = output
        }
        if writeElevation && elevationOutput == nil {
            elevationOutput = try Output(path: directory.appendingPathComponent(filenames.elevation).path)
        }
        try write(header)
    }

    func finish() throws -> [Variable: EcmwfLocalGribFile] {
        guard received == 0, state == .indicator else { throw Failure.invalidMetadata }
        try elevationOutput?.publish()
        return try outputs.mapValues { output in
            let file = try EcmwfLocalGribFile(handle: output.handle, fields: output.fields)
            // Mappings remain valid after closing the descriptors.
            try output.publish()
            return file
        }
    }
}

extension Curl {
    struct DownloadChunk: Sendable {
        let fileIndex: Int
        let bytes: ByteBuffer
        /// Only the last range carries the expected file size.
        let finalLength: Int?
    }

    private enum DownloadResult: Sendable {
        case header(index: Int, length: Int)
        case chunk(sequence: Int, DownloadChunk)
    }

    /// Schedule ranges across file boundaries. HEAD requests and GETs share one
    /// concurrency limit. The callback always runs serially in (file, offset) order.
    func downloadChunked(files: [String], nConcurrent: Int, deadLineHours: Double? = nil, consume: (DownloadChunk) async throws -> Void) async throws {
        guard nConcurrent > 0, nConcurrent < Int.max, chunkSize > 0 else { throw CurlMemoryDownloadError.invalidRangeResponse }
        let channel = AsyncChannel<DownloadChunk>()
        async let producer: Void = produceChunks(files: files, nConcurrent: nConcurrent, deadLineHours: deadLineHours, channel: channel)
        // Queue one request window plus one chunk while the writer is busy.
        // A full buffer suspends the producer without dropping data.
        for await chunk in channel.buffer(policy: .bounded(nConcurrent + 1)) {
            try Task.checkCancellation()
            try await consume(chunk)
        }
        try await producer
        try Task.checkCancellation()
    }

    private func produceChunks(files: [String], nConcurrent: Int, deadLineHours: Double?, channel: AsyncChannel<DownloadChunk>) async throws {
        defer { channel.finish() }
        try await withThrowingTaskGroup(of: DownloadResult.self) { group in
            var estimatedBytesPerFile = 0
            var total = 0
            let progress = TransferAmountTracker(logger: logger, totalSize: nil, name: "Download")
            var lengths = [Int: Int]()
            var ready = [Int: DownloadChunk]()
            // Keep the original three-file HEAD lookahead. Large ensemble files
            // can fill every range slot without probing distant forecast hours.
            let lookahead = min(3, nConcurrent)
            var nextHeader = 0
            var file = 0
            var offset = 0
            var fileDeadline = self.deadline
            var scheduled = 0
            var delivered = 0
            var active = 0
            while file < files.count || delivered < scheduled {
                try Task.checkCancellation()
                // Count out-of-order results against the window so a slow first
                // range cannot cause an entire forecast to accumulate in memory.
                while active < nConcurrent && scheduled - delivered < nConcurrent {
                    if let length = lengths[file] {
                        let path = files[file]
                        if offset == 0 {
                            // A long queue must not consume later files' retry budgets.
                            fileDeadline = deadLineHours.map { Date().addingTimeInterval($0 * 3600) } ?? self.deadline
                            logger.info("Downloading \(path) (\(length.bytesHumanReadable))")
                        }
                        let end = offset + min(chunkSize, length - offset)
                        let range = offset..<end
                        let last = end == length
                        group.addTask { [file, scheduled, fileDeadline] in
                            let bytes = try await self.downloadRange(url: path, chunk: range, minSize: nil, deadline: fileDeadline, progress: progress)
                            return .chunk(sequence: scheduled, DownloadChunk(fileIndex: file, bytes: bytes, finalLength: last ? end : nil))
                        }
                        scheduled += 1
                        offset = end
                        if last {
                            lengths.removeValue(forKey: file)
                            file += 1
                            offset = 0
                        }
                    } else if nextHeader < files.count && nextHeader - file < lookahead {
                        let index = nextHeader
                        let path = files[index]
                        group.addTask {
                            let deadline = deadLineHours.map { Date().addingTimeInterval($0 * 3600) } ?? self.deadline
                            let head = try await self.initiateDownload(url: path, range: nil, minSize: nil, method: .HEAD, deadline: deadline, nConcurrent: 1, quiet: true, waitAfterLastModifiedBeforeDownload: nil)
                            guard let length = try head.contentLength(), length > 0 else {
                                throw CurlError.couldNotGetContentLengthForConcurrentDownload
                            }
                            return .header(index: index, length: length)
                        }
                        nextHeader += 1
                    } else {
                        break
                    }
                    active += 1
                }
                // Refill the request window between sends, even after several
                // out-of-order ranges become deliverable at once.
                if let next = ready.removeValue(forKey: delivered) {
                    await channel.send(next)
                    delivered += 1
                    continue
                }
                guard let result = try await group.next() else { throw CurlMemoryDownloadError.invalidRangeResponse }
                active -= 1
                switch result {
                case .header(let index, let length):
                    lengths[index] = length
                    if estimatedBytesPerFile == 0 {
                        estimatedBytesPerFile = length
                        total = length * files.count
                        logger.info("Estimated download: \(total.bytesHumanReadable) across \(files.count) files")
                    } else {
                        total += length - estimatedBytesPerFile
                    }
                    await progress.updateTotalSize(total)
                case .chunk(let sequence, let chunk):
                    ready[sequence] = chunk
                }
            }
        }
    }
}

extension DownloadEcmwfCommand {
    /// Each variable has its control file first, followed by the perturbed file when available.
    func downloadRunGribFiles<Variable: EcmwfVariableDownloadable>(curl: Curl, root: URL? = nil, domain: EcmwfDomain, base: String, run: Timestamp, hours: [Int], variables: [Variable], downloadConcurrent: Int, requireElevation: Bool = false) async throws -> (files: [Variable: [EcmwfLocalGribFile]], elevationPath: String?) {
        guard !variables.isEmpty else { throw EcmwfLocalGribFile.Failure.invalidMetadata }
        let control = try await downloadGribSource(curl: curl, root: root, domain: domain.controlDomain, control: true, base: base, run: run, hours: hours, variables: variables, downloadConcurrent: downloadConcurrent)
        var elevationPath = control.elevationPath
        if requireElevation && elevationPath == nil {
            // Older caches may lack geopotential. Stream just hour zero, keeping the forecast cache.
            let elevation = try await downloadGribSource(curl: curl, root: root, domain: domain.controlDomain, control: true, base: base, run: run, hours: [0], variables: [Variable](), downloadConcurrent: downloadConcurrent)
            elevationPath = elevation.elevationPath
        }
        var files = control.files.mapValues { [$0] }
        if domain.isEnsemble {
            let perturbed = try await downloadGribSource(curl: curl, root: root, domain: domain, control: false, base: base, run: run, hours: hours, variables: variables, downloadConcurrent: downloadConcurrent)
            for (variable, file) in perturbed.files {
                files[variable, default: []].append(file)
            }
        }
        return (files, elevationPath)
    }

    private func downloadGribSource<Variable: EcmwfVariableDownloadable>(curl: Curl, root: URL?, domain: EcmwfDomain, control: Bool, base: String, run: Timestamp, hours: [Int], variables: [Variable], downloadConcurrent: Int) async throws -> (files: [Variable: EcmwfLocalGribFile], elevationPath: String?) {
        let manager = FileManager.default
        guard !hours.isEmpty, downloadConcurrent > 0 else { throw EcmwfLocalGribFile.Failure.invalidMetadata }
        let root = root ?? URL(fileURLWithPath: domain.downloadDirectory)
        let filenames = GribRunFilenames(run: run)
        let elevation = root.appendingPathComponent(filenames.elevation).path
        let canSaveElevation = control && !domain.isWave && !domain.isPressureLevels
        let hasElevation = canSaveElevation && manager.fileExists(atPath: elevation)
        var files = [Variable: EcmwfLocalGribFile](minimumCapacity: variables.count)
        for variable in variables where files[variable] == nil {
            try Task.checkCancellation()
            let filename = filenames.forecast(variable: variable.rawValue, control: control)
            let path = root.appendingPathComponent(filename).path
            guard manager.fileExists(atPath: path) else { continue }
            let handle = try FileHandle.openFileReading(file: path)
            files[variable] = try EcmwfLocalGribFile(handle: handle, source: path)
            try handle.close()
        }
        // A source may omit requested variables. Trust the run's cached selection
        // instead of transferring every forecast hour again for absent fields.
        if !files.isEmpty || (variables.isEmpty && hasElevation) {
            curl.logger.info("Using cached GRIB files for \(domain.rawValue) \(run.iso8601_YYYY_MM_dd_HH_mm)")
            return (files, hasElevation ? elevation : nil)
        }

        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let members = control ? 0..<1 : 1..<domain.countEnsembleMember
        let writer = EcmwfEnsembleGribStream(directory: root, run: run, variables: variables, members: members, elevation: canSaveElevation && !hasElevation)
        let filesToDownload = try hours.map { hour in
            let urls = domain.getUrl(base: base, run: run, hour: hour)
            guard let url = control ? urls.first : urls.last else {
                throw EcmwfLocalGribFile.Failure.invalidMetadata
            }
            return url
        }
        // Free the previous cycle's storage before downloading this source.
        try Task.checkCancellation()
        let previous = GribRunFilenames(run: run.subtract(hours: 6))
        for variable in variables {
            let filename = previous.forecast(variable: variable.rawValue, control: control)
            try manager.removeItemIfExists(at: root.appendingPathComponent(filename).path)
        }
        if canSaveElevation && !hasElevation {
            try manager.removeItemIfExists(at: root.appendingPathComponent(previous.elevation).path)
        }
        try await curl.downloadChunked(files: filesToDownload, nConcurrent: downloadConcurrent, deadLineHours: 5.5) { chunk in
            try writer.consume(chunk.bytes, hour: hours[chunk.fileIndex])
            if let length = chunk.finalLength { try writer.finishObject(expectedBytes: length) }
        }
        try Task.checkCancellation()
        files = try writer.finish()
        curl.logger.info("Stored \(files.count) GRIB files for \(hours.count) hours, \(files.values.reduce(0) { $0 + $1.mapping.count }.bytesHumanReadable)")
        return (files, canSaveElevation && manager.fileExists(atPath: elevation) ? elevation : nil)
    }
}
