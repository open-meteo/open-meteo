import Foundation
import OmFileIO
import OmTime
import Synchronization

typealias OmFileSystemManager = OmFileSystem<OpenMeteoFileTree>

extension OmFileSystem where Root == OpenMeteoFileTree {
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
        let name: String
        let ensembleMember: Int
        let previousDay: Int

        var directoryName: String {
            var result = name
            if previousDay > 0 {
                result += "_previous_day"
                result += String(previousDay)
            }
            if ensembleMember > 0 {
                result += "_member"
                result += ensembleMember.zeroPadded(len: 2)
            }
            return result
        }
    }

    typealias Series = OpenMeteoFileTree.VariableFiles<OmFileLocalRemoteOmReader>
    typealias Read = (OmFileLocalRemoteOmReader, (file: Range<Int>, array: Range<Int>)) async throws -> Void

    /// Read all local coverage first. Only gaps can trigger a listing, and even a
    /// remote master file spanning the whole request may only fill those gaps.
    nonisolated func withChunks(domain: DomainRegistry, variable: Variable, time: TimerangeDt, chunkLength: Int,
                                masterTimeRange: Range<Timestamp>?, rolling: Bool, _ read: Read) async throws {
        let requested = time.toIndexTime()
        guard !requested.isEmpty, chunkLength > 0 else { return }
        let local = try await files(domain: domain, variable: variable, remote: false)
        let gaps: [Range<Int>]
        if let local {
            gaps = try await readSeries(local, time: time, range: requested, chunkLength: chunkLength,
                                        masterTimeRange: masterTimeRange, rolling: rolling, collectGaps: server != nil, read)
            guard !gaps.isEmpty else { return }
        } else {
            guard server != nil else { return }
            gaps = [requested]
        }
        guard let cloud = try await files(domain: domain, variable: variable, remote: true) else { return }
        for gap in gaps {
            _ = try await readSeries(cloud, time: time, range: gap, chunkLength: chunkLength,
                                     masterTimeRange: masterTimeRange, rolling: rolling, collectGaps: false, read)
        }
    }

    /// The empty array stays allocation-free for fully local requests.
    private nonisolated func readSeries(_ directory: Series, time: TimerangeDt, range: Range<Int>, chunkLength: Int,
                                        masterTimeRange: Range<Timestamp>?, rolling: Bool, collectGaps: Bool,
                                        _ read: Read) async throws -> [Range<Int>] {
        let origin = time.toIndexTime().lowerBound
        var gaps = [Range<Int>]()
        var start = range.lowerBound
        if let masterTimeRange, let master = directory.master {
            let fileTime = TimerangeDt(range: masterTimeRange, dtSeconds: time.dtSeconds).toIndexTime()
            start = try await readArchive(master, fileTime: fileTime, range: range, origin: origin, directory: directory,
                                          chunkLength: chunkLength, collectGaps: collectGaps, gaps: &gaps, read)
        }
        guard start < range.upperBound else { return gaps }
        if !directory.yearRange.isEmpty {
            let first = time.range.lowerBound.toComponents().year
            let last = time.range.upperBound.add(-time.dtSeconds).toComponents().year
            for year in (first..<last + 1).clamped(to: directory.yearRange) {
                guard let entry = directory.year(year) else { continue }
                let fileTime = TimerangeDt(start: Timestamp(year, 1, 1), to: Timestamp(year + 1, 1, 1), dtSeconds: time.dtSeconds).toIndexTime()
                start = try await readArchive(entry, fileTime: fileTime, range: start..<range.upperBound, origin: origin,
                                              directory: directory, chunkLength: chunkLength, collectGaps: collectGaps, gaps: &gaps, read)
                if start >= range.upperBound { return gaps }
            }
        }
        if rolling, let entry = directory.rolling {
            let remaining = start..<range.upperBound
            let first = try await with(entry) { file -> Int? in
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
                                         collectGaps: collectGaps, gaps: &gaps, read)
                }
                return gaps
            }
        }
        try await readChunks(directory, range: start..<range.upperBound, origin: origin, chunkLength: chunkLength,
                             collectGaps: collectGaps, gaps: &gaps, read)
        return gaps
    }

    private nonisolated func readArchive(_ entry: OmFileEntry<OmFileLocalRemoteOmReader>, fileTime: Range<Int>,
                                         range: Range<Int>, origin: Int, directory: Series, chunkLength: Int,
                                         collectGaps: Bool, gaps: inout [Range<Int>], _ read: Read) async throws -> Int {
        guard let offsets = range.intersect(fileTime: fileTime) else { return range.lowerBound }
        let found: Void? = try await with(entry) { file in
            try await read(file, (offsets.file, offsets.array.add(range.lowerBound - origin)))
        }
        guard found != nil else { return range.lowerBound }
        if range.lowerBound < fileTime.lowerBound {
            try await readChunks(directory, range: range.lowerBound..<fileTime.lowerBound, origin: origin, chunkLength: chunkLength,
                                 collectGaps: collectGaps, gaps: &gaps, read)
        }
        return fileTime.upperBound
    }

    private nonisolated func readChunks(_ directory: Series, range: Range<Int>, origin: Int, chunkLength: Int,
                                        collectGaps: Bool, gaps: inout [Range<Int>], _ read: Read) async throws {
        // Floor division keeps dates before 1970 in the correct negative chunk.
        let first = range.lowerBound.moduloFraction(chunkLength).quotient
        let last = (range.upperBound - 1).moduloFraction(chunkLength).quotient
        let chunks = (first..<last + 1).clamped(to: directory.chunkRange)
        var cursor = range.lowerBound
        for chunk in chunks {
            guard let entry = directory.chunk(chunk) else { continue }
            let fileTime = chunk * chunkLength ..< (chunk + 1) * chunkLength
            guard let offsets = range.intersect(fileTime: fileTime) else { continue }
            let found: Void? = try await with(entry) { file in
                try await read(file, (offsets.file, offsets.array.add(range.lowerBound - origin)))
            }
            if found != nil && collectGaps {
                if cursor < fileTime.lowerBound { gaps.append(cursor..<fileTime.lowerBound) }
                cursor = fileTime.upperBound
            }
        }
        guard collectGaps else { return }
        // Never extend an existing local forecast with newer remote chunks.
        var end = range.upperBound
        if !directory.chunkRange.isEmpty && last >= directory.chunkRange.upperBound {
            guard first < directory.chunkRange.upperBound else { return }
            end = directory.chunkRange.upperBound * chunkLength
        }
        if cursor < end { gaps.append(cursor..<end) }
    }

    /// Return a copy-on-write snapshot from one inventory without splitting a path.
    func files(domain: DomainRegistry, variable: Variable, remote: Bool) async throws -> Series? {
        let now = Timestamp.now()
        let name = variable.directoryName
        guard let root = remote ? remoteRoot : localRoot else { return nil }
        let data = root.data
        if root.state.ready(now), data.state.ready(now),
           let model = data.children[domain], model.state.ready(now),
           let leaf = model.children[name], leaf.state.ready(now) {
            return leaf.files
        }
        try await refresh(root, now)
        try await refresh(data, now)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now)
        guard let leaf = model.children[name] else { return nil }
        try await refresh(leaf, now)
        return leaf.files
    }

    private func staticFiles(domain: DomainRegistry, remote: Bool) async throws -> OpenMeteoFileTree.StaticFiles? {
        let now = Timestamp.now()
        guard let root = remote ? remoteRoot : localRoot else { return nil }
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

    private func staticFile(domain: DomainRegistry, variable: ReaderStaticVariable, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        guard let files = try await staticFiles(domain: domain, remote: remote) else { return nil }
        switch variable {
        case .elevation: return files.elevation
        case .soilType: return files.soilType
        }
    }

    nonisolated func getStaticFile(domain: DomainRegistry, variable: ReaderStaticVariable) async throws -> OmFileLocalRemoteOmReader? {
        try await withFile(lookup: { remote in
            try await staticFile(domain: domain, variable: variable, remote: remote)
        }) { $0 }
    }

    func latitudeLine(_ latitude: Int, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        try await staticFiles(domain: .copernicus_dem90, remote: remote)?.latitudeLines[latitude]
    }

    nonisolated func withLatitudeLine<R>(_ latitude: Int, _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        try await withFile(lookup: { remote in try await latitudeLine(latitude, remote: remote) }, fn)
    }

    private func runFile(domain: DomainRegistry, run: Timestamp, variable: String, remote: Bool) async throws -> OmFileEntry<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        guard let root = remote ? remoteRoot : localRoot else { return nil }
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
        return try await withFile(lookup: { remote in
            try await runFile(domain: domain, run: timestamp, variable: variable, remote: remote)
        }, fn)
    }
}
