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

    /// Consume the local prefix first. Only a missing file can trigger an S3 listing.
    /// Resume at the first unread timestep so a remote archive cannot overwrite local data.
    nonisolated func withChunks(domain: DomainRegistry, variable: Variable, time: TimerangeDt, chunkLength: Int,
                                masterTimeRange: Range<Timestamp>?, rolling: Bool,
                                _ read: (OmFileLocalRemoteOmReader, (file: Range<Int>, array: Range<Int>)) async throws -> Void) async throws {
        var requested = time.toIndexTime()
        var start = requested.lowerBound
        var remote = false
        while start < requested.upperBound {
            let localOnly = !remote && server != nil
            guard let directory = try await files(domain: domain, variable: variable, remote: remote) else {
                guard localOnly else { return }
                remote = true
                continue
            }
            if let masterTimeRange, let master = directory.master {
                let fileTime = TimerangeDt(range: masterTimeRange, dtSeconds: time.dtSeconds).toIndexTime()
                if let offsets = (start..<requested.upperBound).intersect(fileTime: fileTime) {
                    try await with(master, localOnly: localOnly) { file in
                        try await read(file, (offsets.file, offsets.array.add(start - requested.lowerBound)))
                        start = fileTime.upperBound
                    }
                }
            }
            if start >= requested.upperBound { return }
            if !directory.yearRange.isEmpty {
                let first = time.range.lowerBound.toComponents().year
                let last = time.range.upperBound.add(-time.dtSeconds).toComponents().year
                for year in (first..<last + 1).clamped(to: directory.yearRange) {
                    let fileTime = TimerangeDt(start: Timestamp(year, 1, 1), to: Timestamp(year + 1, 1, 1), dtSeconds: time.dtSeconds).toIndexTime()
                    if localOnly && fileTime.lowerBound > start { break }
                    guard let offsets = (start..<requested.upperBound).intersect(fileTime: fileTime) else { continue }
                    try await with(directory.year(year), localOnly: localOnly) { file in
                        try await read(file, (offsets.file, offsets.array.add(start - requested.lowerBound)))
                        start = fileTime.upperBound
                    }
                    if start >= requested.upperBound { return }
                }
            }
            let remaining = start..<requested.upperBound
            let delta = start - requested.lowerBound
            if rolling, let entry = directory.rolling {
                let found: Void? = try await with(entry, localOnly: localOnly) { file in
                    if let range = file.timeRangeDt, let offsets = remaining.intersect(fileTime: range.toIndexTime()) {
                        try await read(file, (offsets.file, offsets.array.add(delta)))
                    }
                }
                if found != nil { return }
            }

            let chunks = remaining.divideRoundedUp(divisor: chunkLength)
            for chunk in localOnly ? chunks : chunks.clamped(to: directory.chunkRange) {
                let fileTime = chunk * chunkLength ..< (chunk + 1) * chunkLength
                guard let offsets = remaining.intersect(fileTime: fileTime) else { continue }
                let found: Void? = try await with(directory.chunk(chunk), localOnly: localOnly) { file in
                    try await read(file, (offsets.file, offsets.array.add(delta)))
                }
                if localOnly && found == nil { break }
                start = fileTime.upperBound
            }
            guard localOnly, start < requested.upperBound else { return }
            // S3 may fill gaps in local history, but must never extend a local forecast.
            // Bound the entire fallback, including remote archives and rolling files.
            if let last = directory.lastLocalChunk, last + 1 < chunks.upperBound {
                guard last >= chunks.lowerBound else { return }
                let cutoff = (last + 1) * chunkLength
                guard start < cutoff else { return }
                requested = requested.lowerBound..<cutoff
            }
            remote = true
        }
    }

    /// The common path walks only the actor-owned typed nodes. No path splitting,
    /// directory snapshots, or cross-actor metadata checks are needed on a hit.
    func files(domain: DomainRegistry, variable: Variable, remote: Bool) async throws -> OpenMeteoFileTree.VariableFiles<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        let name = variable.directoryName
        let root = self.root
        let data = root.data
        if root.state.ready(now, remote: remote), data.state.ready(now, remote: remote),
           let model = data.children[domain], model.state.ready(now, remote: remote),
           let leaf = model.children[name], leaf.state.ready(now, remote: remote) {
            return leaf.files
        }
        try await refresh(root, now, remote: remote)
        try await refresh(data, now, remote: remote)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now, remote: remote)
        guard let leaf = model.children[name] else { return nil }
        try await refresh(leaf, now, remote: remote)
        return leaf.files
    }

    private func staticFiles(domain: DomainRegistry, remote: Bool) async throws -> OpenMeteoFileTree.StaticFiles? {
        let now = Timestamp.now()
        let root = self.root
        let data = root.data
        if root.state.ready(now, remote: remote), data.state.ready(now, remote: remote),
           let model = data.children[domain], model.state.ready(now, remote: remote),
           let files = model.staticFiles, files.state.ready(now, remote: remote) {
            return files
        }
        try await refresh(root, now, remote: remote)
        try await refresh(data, now, remote: remote)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now, remote: remote)
        guard let files = model.staticFiles else { return nil }
        try await refresh(files, now, remote: remote)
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
        let (y, m, d) = run.utcDateComponents
        try await refresh(root, now, remote: remote)
        let models = root.dataRun
        try await refresh(models, now, remote: remote)
        guard let model = models.children[domain] else { return nil }
        try await refresh(model, now, remote: remote)
        guard let year = model.children[y] else { return nil }
        try await refresh(year, now, remote: remote)
        guard let month = year.children[m] else { return nil }
        try await refresh(month, now, remote: remote)
        guard let day = month.children[d] else { return nil }
        try await refresh(day, now, remote: remote)
        guard let files = day.children[run] else { return nil }
        try await refresh(files, now, remote: remote)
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
