import Foundation
import Logging
import OmFileIO
import OmTime
import Synchronization

/// Local and S3 files share the Open-Meteo hierarchy. Available files vary by model and upload settings.
///
/// ```text
/// data/<model>/
/// ├── static/
/// │   ├── meta.json
/// │   ├── HSURF.om, soil_type.om
/// │   ├── coordinates.om, nn_weights.om, grid.bin
/// │   ├── lat_<latitude>.om               DEM90 latitude lines
/// │   └── <name>.om                       other model-specific fields
/// └── <variable>/
///     ├── chunk_<index>.om
///     ├── year_<year>.om
///     ├── master_<index>.om
///     ├── rolling.om
///     └── linear_bias_seasonal.om
///
/// data_run/<model>/
/// ├── latest.json
/// └── YYYY/MM/DD/HHmmZ/
///     ├── meta.json
///     └── <variable>.om                   one variable across the forecast horizon
///
/// data_spatial/<model>/
/// ├── latest<suffix>.json
/// ├── in-progress<suffix>.json
/// └── YYYY/MM/DD/HHmmZ/
///     ├── meta<suffix>.json
///     └── <validTime><suffix>.om          multiple variables at one valid time
/// ```
///
/// The dated prefixes identify the UTC run, e.g. `2026/08/30/1200Z/`. Spatial files for
/// the same valid time share that directory, e.g. `2026-08-30T1300.om` and
/// `2026-08-30T1300_model-levels.om`. The optional realm suffix also applies to JSON filenames.
///
/// This actor owns the only directory tree. Scans and S3 listings reconcile the
/// two sources directly in its typed entries. Readers retain immutable snapshots.
///
/// TODO:
/// - Variables should be mapped to an enum with a combination of `ForecastSurfaceVariable`, `ForecastVariableWeekly` and `ForecastVariableMonthly`. However, first the API middleware needs to be rebuild and additional cases for files like `river_discharge_member05.om` added (or glofas needs to be rewritten).
actor OmFileSystemManager {
    private static let initialized = Atomic(false)
    static let instance: OmFileSystemManager = {
        let manager = OmFileSystemManager()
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

    static let revalidateOnAccessInterval = 10
    static let revalidateBackgroundInterval = 5
    static let revalidateBackgroundIgnoreInterval = 60
    static let revalidateBackgroundEjectInterval = 600
    static let releaseIdleFileInterval = 300
    static let releaseCheckInterval = 60

    nonisolated let server: S3ServerHealth?
    let logger = Logger(label: "OmFileSystemManager")
    private var mounts: [String: FileHandle]
    lazy var root: Root = makeRoot()

    private init() {
        var paths = ["data": OpenMeteo.dataDirectory]
        paths["data_run"] = OpenMeteo.dataRunDirectory
        paths["data_spatial"] = OpenMeteo.dataSpatialDirectory
        try! self.init(paths: paths, server: OpenMeteo.remoteDataDirectory.map {
            S3ServerHealth(client: .sharedRemoteData, logger: .init(label: "RemoteData"), servers: $0)
        })
    }

    init(paths: [String: String], server: S3ServerHealth? = nil) throws {
        mounts = try paths.mapValues { try FileHandle.openDirectory(path: $0) }
        self.server = server
    }

    private func makeRoot() -> Root {
        let root = Root(prefix: "")
        if server != nil { root.state.remote = RemoteListing() }
        for (name, fd) in mounts {
            guard let node = name.isEmpty ? root : root.child(name, create: true) else {
                logger.warning("Ignoring unmapped mount \(name)/")
                continue
            }
            attach(fd, inode: 0, to: node)
        }
        mounts.removeAll()
        return root
    }

    func attach(_ fd: FileHandle, inode: UInt64, to node: any Directory) {
        let prefix = node.state.prefix
        node.state.local = LocalDirectory(fd: fd, inode: inode) { [weak self] stale in
            try await self?.reopen(stale, prefix: prefix)
        }
    }

    /// The common path walks only the actor-owned typed nodes. No path splitting,
    /// directory snapshots, or cross-actor metadata checks are needed on a hit.
    func files(domain: DomainRegistry, variable: Variable) async throws -> VariableFiles<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        let name = variable.directoryName
        let data = root.data
        if ready(root, now), ready(data, now),
           let model = data.children[domain], ready(model, now),
           let leaf = model.children[name], ready(leaf, now) {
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

    private func staticFiles(domain: DomainRegistry, remote: Bool) async throws -> StaticFiles? {
        let now = Timestamp.now()
        let data = root.data
        if ready(root, now, remote), ready(data, now, remote),
           let model = data.children[domain], ready(model, now, remote),
           let files = model.staticFiles, ready(files, now, remote) {
            return files
        }
        try await refresh(root, now, remote)
        try await refresh(data, now, remote)
        guard let model = data.children[domain] else { return nil }
        try await refresh(model, now, remote)
        guard let files = model.staticFiles else { return nil }
        try await refresh(files, now, remote)
        return files
    }

    private func staticFile(domain: DomainRegistry, variable: ReaderStaticVariable, remote: Bool) async throws -> File<OmFileLocalRemoteOmReader>? {
        guard let files = try await staticFiles(domain: domain, remote: remote) else { return nil }
        switch variable {
        case .elevation: return files.elevation
        case .soilType: return files.soilType
        }
    }

    nonisolated func getStaticFile(domain: DomainRegistry, variable: ReaderStaticVariable) async throws -> OmFileLocalRemoteOmReader? {
        if let payload = try await staticFile(domain: domain, variable: variable, remote: false)?.withLocal({ $0 }) {
            return payload
        }
        guard server != nil else { return nil }
        return try await staticFile(domain: domain, variable: variable, remote: true)?.remote?.with { (payload: OmFileLocalRemoteOmReader) in payload }
    }

    func latitudeLine(_ latitude: Int, remote: Bool) async throws -> File<OmFileLocalRemoteOmReader>? {
        try await staticFiles(domain: .copernicus_dem90, remote: remote)?.latitudeLines[latitude]
    }

    nonisolated func withLatitudeLine<R>(_ latitude: Int, _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        if let result = try await latitudeLine(latitude, remote: false)?.withLocal(fn) { return result }
        guard server != nil else { return nil }
        return try await latitudeLine(latitude, remote: true)?.remote?.with(fn: fn)
    }

    private func runFile(domain: DomainRegistry, run: Timestamp, variable: String, remote: Bool) async throws -> File<OmFileLocalRemoteOmReader>? {
        let now = Timestamp.now()
        let (y, m, d) = run.utcDateComponents
        try await refresh(root, now, remote)
        let models = root.dataRun
        try await refresh(models, now, remote)
        guard let model = models.children[domain] else { return nil }
        try await refresh(model, now, remote)
        guard let year = model.children[y] else { return nil }
        try await refresh(year, now, remote)
        guard let month = year.children[m] else { return nil }
        try await refresh(month, now, remote)
        guard let day = month.children[d] else { return nil }
        try await refresh(day, now, remote)
        guard let files = day.children[run] else { return nil }
        try await refresh(files, now, remote)
        return files.variables[variable]
    }

    nonisolated func withRun<R>(domain: DomainRegistry, run: IsoDateTime, variable: String,
                                _ fn: (OmFileLocalRemoteOmReader) async throws -> R) async throws -> R? {
        let timestamp = run.toTimestamp()
        if let result = try await runFile(domain: domain, run: timestamp, variable: variable, remote: false)?.withLocal(fn) {
            return result
        }
        guard server != nil else { return nil }
        return try await runFile(domain: domain, run: timestamp, variable: variable, remote: true)?.remote?.with(fn: fn)
    }

    private func ready(_ node: some Directory, _ now: Timestamp, _ includeRemote: Bool = true) -> Bool {
        if node.state.local != nil {
            node.state.lastLocalAccess = now
            guard let scan = node.state.lastScan, !scan.olderThan(seconds: Self.revalidateOnAccessInterval, now: now) else { return false }
        }
        if includeRemote, let remote = node.state.remote {
            remote.lastAccess = now
            guard let scan = remote.lastValidated, !scan.olderThan(seconds: 600, now: now) else { return false }
        }
        return true
    }

    private func refresh(_ node: any Directory, _ now: Timestamp, _ includeRemote: Bool = true) async throws {
        if node.state.local != nil {
            node.state.lastLocalAccess = now
            if node.state.lastScan?.olderThan(seconds: Self.revalidateOnAccessInterval, now: now) != false {
                try scan(node, now: now)
            }
        }
        if includeRemote, let remote = node.state.remote {
            remote.lastAccess = now
            if remote.lastValidated?.olderThan(seconds: 600, now: now) != false {
                try await updateRemote(node)
            }
        }
    }

    /// HTTP listing and streaming use the same child and file slots as typed reads.
    func directory(_ prefix: Substring, remote: Bool, refresh: Bool = true) async throws -> (any Directory)? {
        let now = Timestamp.now()
        var node: any Directory = root
        var path = prefix
        if refresh { try await self.refresh(node, now, remote) }
        while !path.isEmpty {
            guard let slash = path.firstIndex(of: "/"), slash != path.startIndex,
                  let child = node.child(String(path[..<slash])), child.state.present else { return nil }
            node = child
            if refresh { try await self.refresh(node, now, remote) }
            path = path[path.index(after: slash)...]
        }
        return node
    }

    func file(at path: String, remote: Bool, refresh: Bool = true) async throws -> File<Void>? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        return try await directory(path[..<start], remote: remote, refresh: refresh)?.getFile(String(path[start...]))
    }

    /// Only fall back to S3 after a local miss. Optional nil from a successful
    /// callback is still a successful result.
    nonisolated func withFile<R>(at path: String, localOnly: Bool = false,
                                 local: (LocalFile, LocalDirectory) async throws -> R,
                                 remote: (OmRemoteFileWithContext) async throws -> R?) async throws -> R? {
        if let disk = try await file(at: path, remote: false)?.local,
           let result = try await disk.file.withRetry(in: disk.directory, fn: { try await local($0, disk.directory) }) {
            return result
        }
        guard !localOnly, server != nil, let cloud = try await file(at: path, remote: true)?.remote else { return nil }
        return try await remote(cloud)
    }

    func getDirectoryContents(path: String, localOnly: Bool) async throws -> (directories: Set<String>, files: [String: (lastModified: Timestamp, size: Int64)]) {
        guard let node = try await directory(path[...], remote: !localOnly) else { return ([], [:]) }
        var directories = Set<String>()
        node.eachChild { child in
            if child.state.local != nil || (!localOnly && child.state.remote != nil) {
                directories.insert(child.state.name)
            }
        }
        // Pin only this response's candidates while metadata reads suspend.
        var entries = [File<Void>]()
        node.eachFile { entries.append($0) }
        var files = [String: (lastModified: Timestamp, size: Int64)](minimumCapacity: entries.count)
        for entry in entries {
            if let disk = entry.local {
                do {
                    if let metadata = try await disk.file.withRetry(in: disk.directory, fn: { try await $0.getMetadata(in: disk.directory) }) {
                        files[entry.name] = (metadata.modificationTimestamp, metadata.size)
                        continue
                    }
                } catch {
                    logger.warning("Could not stat \(path)\(entry.name): \(error)")
                }
            }
            if !localOnly, let cloud = entry.remote {
                files[entry.name] = await cloud.file.listingMetadata
            }
        }
        return (directories, files)
    }

    nonisolated func with<R, Key: OmFileManagable>(file: Key, fn: (Key.Payload) async throws -> R) async throws -> R? {
        try await withFile(at: file.getRelativeFilePathWithData()) { file, directory in
            try await fn(file.getPayload(ofType: Key.Payload.self, in: directory))
        } remote: { file in
            try await file.with(fn: fn)
        }
    }

    nonisolated func get<Key: OmFileManagable>(file: Key) async throws -> Key.Payload? {
        try await with(file: file) { $0 }
    }
}
