import Foundation
import OmFileIO
import OmTime
import Synchronization

typealias OmFileSystemManager = OmFileSystem<OpenMeteoFileTree<OmLocalFile>, OpenMeteoFileTree<OmRemoteFile>>

extension OmFileSystemManager {
    private static let initialized = Atomic(false)
    static let instance: OmFileSystemManager = {
        var paths = ["data": OpenMeteo.dataDirectory]
        paths["data_run"] = OpenMeteo.dataRunDirectory
        paths["data_spatial"] = OpenMeteo.dataSpatialDirectory
        let manager = try! OmFileSystemManager(paths: paths, server: OpenMeteo.remoteDataDirectory.map {
            S3ServerHealth(client: .sharedRemoteData, logger: .init(label: "RemoteData"), servers: $0)
        })
        initialized.store(true, ordering: .releasing)
        return manager
    }()

    /// Background refresh must not initialize storage for commands that do not use it.
    static var isInitialized: Bool {
        initialized.load(ordering: .acquiring)
    }

    struct Variable: Sendable {
        let directoryName: String

        init(name: consuming String, ensembleMember: Int, previousDay: Int) {
            var result = consume name
            if previousDay > 0 {
                result += "_previous_day"
                result += String(previousDay)
            }
            if ensembleMember > 0 {
                result += "_member"
                result += ensembleMember.zeroPadded(len: 2)
            }
            directoryName = result
        }
    }

    typealias Series<File: OmStoredFile> = OpenMeteoFileTree<File>.VariableIndexSnapshot
    typealias Read = (OmFileLocalRemoteOmReader, (file: Range<Int>, array: Range<Int>)) async throws -> Void
    typealias Prefetch = @Sendable (OmFileLocalRemoteOmReader, (file: Range<Int>, array: Range<Int>)) async throws -> Void

    /// Only prefetch callbacks can run concurrently. Reads may mutate a shared output buffer.
    nonisolated func prefetchChunks(domain: DomainRegistry, variable: borrowing Variable, time: TimerangeDt, chunkLength: Int,
                                    masterTimeRange: Range<Timestamp>?, rolling: Bool, _ prefetch: @escaping Prefetch) async throws {
        try await withChunks(domain: domain, variable: variable, time: time, chunkLength: chunkLength,
                             masterTimeRange: masterTimeRange, rolling: rolling, prefetch: prefetch, prefetch)
    }

    /// Read all local coverage first. Only gaps can trigger a listing, and even a
    /// remote master file spanning the whole request may only fill those gaps.
    nonisolated func withChunks(domain: DomainRegistry, variable: borrowing Variable, time: TimerangeDt, chunkLength: Int,
                                masterTimeRange: Range<Timestamp>?, rolling: Bool, prefetch: Prefetch? = nil, _ read: Read) async throws {
        let requested = time.toIndexTime()
        guard !requested.isEmpty, chunkLength > 0 else { return }
        // Only the local pass can request fallback. An empty array needs no heap storage.
        var gaps: [Range<Int>]? = server == nil ? nil : []
        if let local = try await localFiles(domain: domain, variable: variable) {
            try await readSeries(local, time: time, range: requested, chunkLength: chunkLength,
                                 masterTimeRange: masterTimeRange, rolling: rolling, gaps: &gaps, prefetch: prefetch, read)
        } else {
            gaps?.append(requested)
        }
        guard let gaps, !gaps.isEmpty,
              let cloud = try await remoteFiles(domain: domain, variable: variable) else { return }
        var noFallback: [Range<Int>]?
        for gap in gaps {
            try await readSeries(cloud, time: time, range: gap, chunkLength: chunkLength,
                                 masterTimeRange: masterTimeRange, rolling: rolling, gaps: &noFallback, prefetch: prefetch, read)
        }
    }

    private nonisolated func readSeries<File: OmStoredFile>(
        _ directory: borrowing Series<File>, time: TimerangeDt, range: Range<Int>, chunkLength: Int,
        masterTimeRange: Range<Timestamp>?, rolling: Bool, gaps: inout [Range<Int>]?, prefetch: Prefetch?, _ read: Read
    ) async throws {
        let origin = time.toIndexTime().lowerBound
        var start = range.lowerBound
        if let masterTimeRange, let master = directory.master {
            let fileTime = TimerangeDt(range: masterTimeRange, dtSeconds: time.dtSeconds).toIndexTime()
            start = try await readArchive(master, fileTime: fileTime, range: range, origin: origin, directory: directory,
                                          chunkLength: chunkLength, gaps: &gaps, prefetch: prefetch, read)
        }
        guard start < range.upperBound else { return }
        if !directory.yearRange.isEmpty {
            let first = time.range.lowerBound.toComponents().year
            let last = time.range.upperBound.add(-time.dtSeconds).toComponents().year
            for year in (first..<last + 1).clamped(to: directory.yearRange) {
                guard let entry = directory.year(year) else { continue }
                let fileTime = TimerangeDt(start: Timestamp(year, 1, 1), to: Timestamp(year + 1, 1, 1), dtSeconds: time.dtSeconds).toIndexTime()
                start = try await readArchive(entry, fileTime: fileTime, range: start..<range.upperBound, origin: origin,
                                              directory: directory, chunkLength: chunkLength, gaps: &gaps, prefetch: prefetch, read)
                if start >= range.upperBound { return }
            }
        }
        if rolling, let entry = directory.rolling {
            let remaining = start..<range.upperBound
            let first = try await entry.with(in: self) { (file: OmFileLocalRemoteOmReader) -> Int? in
                guard let fileTime = file.timeRangeDt?.toIndexTime() else { return nil }
                if let offsets = remaining.intersect(fileTime: fileTime) {
                    try await read(file, (offsets.file, offsets.array.add(remaining.lowerBound - origin)))
                }
                return fileTime.lowerBound
            }
            if let first, let first {
                // A local rolling forecast also caps future data. Older chunks may precede it.
                if start < first {
                    try await readChunks(directory, range: start..<min(first, range.upperBound), origin: origin, chunkLength: chunkLength,
                                         gaps: &gaps, prefetch: prefetch, read)
                }
                return
            }
        }
        try await readChunks(directory, range: start..<range.upperBound, origin: origin, chunkLength: chunkLength,
                             gaps: &gaps, prefetch: prefetch, read)
    }

    private nonisolated func readArchive<File: OmStoredFile>(
        _ entry: File, fileTime: Range<Int>, range: Range<Int>, origin: Int, directory: borrowing Series<File>,
        chunkLength: Int, gaps: inout [Range<Int>]?, prefetch: Prefetch?, _ read: Read
    ) async throws -> Int {
        guard let offsets = range.intersect(fileTime: fileTime) else { return range.lowerBound }
        let found: Void? = try await entry.with(in: self) { file in
            try await read(file, (offsets.file, offsets.array.add(range.lowerBound - origin)))
        }
        guard found != nil else { return range.lowerBound }
        if range.lowerBound < fileTime.lowerBound {
            try await readChunks(directory, range: range.lowerBound..<fileTime.lowerBound, origin: origin, chunkLength: chunkLength,
                                 gaps: &gaps, prefetch: prefetch, read)
        }
        return fileTime.upperBound
    }

    private nonisolated func readChunks<File: OmStoredFile>(
        _ directory: borrowing Series<File>, range: Range<Int>, origin: Int, chunkLength: Int,
        gaps: inout [Range<Int>]?, prefetch: Prefetch?, _ read: Read
    ) async throws {
        // Floor division keeps dates before 1970 in the correct negative chunk.
        let first = range.lowerBound.moduloFraction(chunkLength).quotient
        let last = (range.upperBound - 1).moduloFraction(chunkLength).quotient
        let chunks = (first..<last + 1).clamped(to: directory.chunkRange)
        if let prefetch {
            let parts = min(OpenMeteo.prefetchConcurrentFiles, chunks.count)
            if parts > 1 {
                // Keep contiguous files together and collect local gaps in time order.
                // The outer parts also cover any missing files outside the snapshot.
                let collectGaps = gaps != nil
                let snapshot = copy directory
                let missing = try await (0..<parts).mapConcurrent(nConcurrent: parts) { part in
                    let lower = part == 0 ? range.lowerBound : (chunks.lowerBound + part * chunks.count / parts) * chunkLength
                    let upper = part == parts - 1 ? range.upperBound : (chunks.lowerBound + (part + 1) * chunks.count / parts) * chunkLength
                    var localGaps: [Range<Int>]? = collectGaps ? [] : nil
                    try await self.readChunks(snapshot, range: lower..<upper, origin: origin, chunkLength: chunkLength,
                                              gaps: &localGaps, prefetch: nil, prefetch)
                    return localGaps
                }
                for case let part? in missing { gaps?.append(contentsOf: part) }
                return
            }
        }
        var cursor = range.lowerBound
        for chunk in chunks {
            guard let entry = directory.chunk(chunk) else { continue }
            let fileTime = chunk * chunkLength ..< (chunk + 1) * chunkLength
            guard let offsets = range.intersect(fileTime: fileTime) else { continue }
            let found: Void? = try await entry.with(in: self) { file in
                try await read(file, (offsets.file, offsets.array.add(range.lowerBound - origin)))
            }
            if found != nil && gaps != nil {
                if cursor < fileTime.lowerBound { gaps?.append(cursor..<fileTime.lowerBound) }
                cursor = fileTime.upperBound
            }
        }
        guard gaps != nil else { return }
        // Never extend an existing local forecast with newer remote chunks.
        var end = range.upperBound
        if !directory.chunkRange.isEmpty && last >= directory.chunkRange.upperBound {
            guard first < directory.chunkRange.upperBound else { return }
            end = directory.chunkRange.upperBound * chunkLength
        }
        if cursor < end { gaps?.append(cursor..<end) }
    }

    func localFiles(domain: DomainRegistry, variable: borrowing Variable) async throws -> Series<OmLocalFile>? {
        try await files(domain: domain, variable: variable, in: localRoot)
    }

    func remoteFiles(domain: DomainRegistry, variable: borrowing Variable) async throws -> Series<OmRemoteFile>? {
        try await files(domain: domain, variable: variable, in: remoteRoot)
    }

    /// Return a copy-on-write snapshot from one inventory without splitting a path.
    private func files<File: OmStoredFile>(domain: DomainRegistry, variable: borrowing Variable, in root: OpenMeteoFileTree<File>?) async throws -> Series<File>? {
        let now = Timestamp.now()
        guard let root else { return nil }
        let data = root.data
        if root.state.ready(now), data.state.ready(now),
           let model = data.children[domain], model.state.ready(now),
           let leaf = model.children[variable.directoryName], leaf.state.ready(now) {
            return leaf.snapshot()
        }
        try await refresh(root, now)
        try await refresh(data, now)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now)
        guard let leaf = model.children[variable.directoryName] else { return nil }
        try await refresh(leaf, now)
        return leaf.snapshot()
    }

    private func staticFiles<File: OmStoredFile>(domain: DomainRegistry, in root: OpenMeteoFileTree<File>?) async throws -> OpenMeteoFileTree<File>.StaticFiles? {
        let now = Timestamp.now()
        guard let root else { return nil }
        let data = root.data
        if root.state.ready(now), data.state.ready(now),
           let model = data.children[domain], model.state.ready(now),
           let files = model.staticFiles, files.state.ready(now) {
            return files
        }
        try await refresh(root, now)
        try await refresh(data, now)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now)
        guard let files = model.staticFiles else { return nil }
        try await refresh(files, now)
        return files
    }

    private func staticFile<File: OmStoredFile>(domain: DomainRegistry, variable: ReaderStaticVariable, in root: OpenMeteoFileTree<File>?) async throws -> File? {
        guard let files = try await staticFiles(domain: domain, in: root) else { return nil }
        switch variable {
        case .elevation: return files.elevation
        case .soilType: return files.soilType
        }
    }

    nonisolated func getStaticFile(domain: DomainRegistry, variable: ReaderStaticVariable) async throws -> OmFileLocalRemoteOmReader? {
        try await withFile(local: { try await $0.staticFile(domain: domain, variable: variable, in: $0.localRoot) },
                           remote: { try await $0.staticFile(domain: domain, variable: variable, in: $0.remoteRoot) }) { $0 }
    }

    func latitudeLine<File: OmStoredFile>(_ latitude: Int, in root: OpenMeteoFileTree<File>?) async throws -> File? {
        try await staticFiles(domain: .copernicus_dem90, in: root)?.latitudeLines[latitude]
    }

    nonisolated func withLatitudeLine<R>(_ latitude: Int, _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        try await withFile(local: { try await $0.latitudeLine(latitude, in: $0.localRoot) },
                           remote: { try await $0.latitudeLine(latitude, in: $0.remoteRoot) }, fn)
    }

    private func runFile<File: OmStoredFile>(domain: DomainRegistry, run: Timestamp, variable: String, in root: OpenMeteoFileTree<File>?) async throws -> File? {
        let now = Timestamp.now()
        guard let root else { return nil }
        let (y, m, d) = run.utcDateComponents
        try await refresh(root, now)
        let models = root.dataRun
        try await refresh(models, now)
        guard let model = models.children[domain] else { return nil }
        try await refresh(model, now)
        guard let year = model.children[y] else { return nil }
        try await refresh(year, now)
        guard let month = year.children[m] else { return nil }
        try await refresh(month, now)
        guard let day = month.children[d] else { return nil }
        try await refresh(day, now)
        guard let files = day.children[run] else { return nil }
        try await refresh(files, now)
        return files.variables[variable]
    }

    nonisolated func withRun<R>(domain: DomainRegistry, run: IsoDateTime, variable: String,
                                _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        let timestamp = run.toTimestamp()
        return try await withFile(local: { try await $0.runFile(domain: domain, run: timestamp, variable: variable, in: $0.localRoot) },
                                  remote: { try await $0.runFile(domain: domain, run: timestamp, variable: variable, in: $0.remoteRoot) }, fn)
    }
}
