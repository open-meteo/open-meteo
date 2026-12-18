import Foundation
import OmFileFormat
import Dispatch
import Logging
import OmFileIO
import Synchronization

/**
 Keep a file system tree in user-space memory. File and directory handles are kept open. Payloads can be associated which are also kept in memory.
 
 Additionally files from a remote S3 server can be cached. The S3 directory tree is periodically updated.
 */
final class OmFileSystemManager: Sendable {
    private static let initialized = Atomic(false)
    public static let instance: OmFileSystemManager = {
        let manager = OmFileSystemManager()
        initialized.store(true, ordering: .releasing)
        return manager
    }()

    /// Background refresh must not initialize storage for commands that do not use it.
    static var isInitialized: Bool {
        initialized.load(ordering: .acquiring)
    }
    
    let localFileSystem: OmFileSystemLocal.Directory
    
    let remoteFileSystem: OmFileSystemS3?

    /// Preallocated cache of resolved local series directories (including missing ones).
    /// Entries have no TTL: `OmFileSystemLocal.Directory` invalidates affected keys explicitly on
    /// `forceUpdate`, `publishedFile`, `reopenFile`, 60-second idle ignore, and 10-minute eject.
    /// Preallocating `minimumCapacity` prevents dictionary reallocations while holding the lock.
    private let localSeriesCache: Mutex<LocalSeriesCacheState>

    /// Upper bound and preallocated capacity of cached local series lookups.
    static let localSeriesCacheMaxEntries = 10_000

    private init() {
        /// Make om root directory with data, data_run and data_spatial
        var directories = [String: OmFileSystemLocal.Directory]()
        directories["data"] = try! OmFileSystemLocal.Directory(path: OpenMeteo.dataDirectory)
        if let dataRunDirectory = OpenMeteo.dataRunDirectory {
            directories["data_run"] = try! OmFileSystemLocal.Directory(path: dataRunDirectory)
        }
        if let dataSpatialDirectory = OpenMeteo.dataSpatialDirectory {
            directories["data_spatial"] = try! OmFileSystemLocal.Directory(path: dataSpatialDirectory)
        }
        
        self.localFileSystem = OmFileSystemLocal.Directory(directories: directories)
        self.remoteFileSystem = OpenMeteo.remoteDataDirectory.map {
            OmFileSystemS3(server: S3ServerHealth(client: .sharedRemoteData, logger: .init(label: "RemoteData"), servers: $0))
        }
        self.localSeriesCache = Mutex(LocalSeriesCacheState(maxEntries: Self.localSeriesCacheMaxEntries))
        self.localFileSystem.setSeriesInvalidationHandler { [weak self] invalidation in
            self?.invalidateLocalSeries(invalidation)
        }
    }
    
    init(localFileSystem: OmFileSystemLocal.Directory, remoteFileSystem: OmFileSystemS3?, localSeriesCacheCapacity: Int = OmFileSystemManager.localSeriesCacheMaxEntries) {
        self.localFileSystem = localFileSystem
        self.remoteFileSystem = remoteFileSystem
        self.localSeriesCache = Mutex(LocalSeriesCacheState(maxEntries: localSeriesCacheCapacity))
        self.localFileSystem.setSeriesInvalidationHandler { [weak self] invalidation in
            self?.invalidateLocalSeries(invalidation)
        }
    }

    func getDirectoryContents(path: String, localOnly: Bool) async throws -> (directories: Set<String>, files: [String: (lastModified: Timestamp, size: Int64)])? {
        var directories = Set<String>()
        var files = [String: (lastModified: Timestamp, size: Int64)]()
        
        if let local = await localFileSystem.getDirectory(fullPath: path) {
            await local.exportDirectories(directories: &directories, files: &files)
        }
        
        if localOnly == false, let remoteFileSystem, let remoteDir = try await remoteFileSystem.getRoot().getDirectory(fullPath: path) {
            await remoteDir.directory.exportDirectories(directories: &directories, files: &files)
        }
        
        return (directories, files)
    }
    
    func with<R, Key: OmFileManagable>(file: Key, fn: (_ value: Key.Payload) async throws -> R) async throws -> R? {
        let path = file.getRelativeFilePathWithData()
        assert(path.hasPrefix("/") == false)
        if let result = try await localFileSystem.withFile(at: path, fn: { file, directory in
            try await fn(file.getPayload(ofType: Key.Payload.self, in: directory))
        }) {
            return result
        }
        guard !OpenMeteo.remotePressureLevelsOnly || path.rangeFast(of: "hPa") != nil, let remoteFileSystem else {
            return nil
        }
        /// Check for remote file
        guard let object = try await remoteFileSystem.getRoot().getFile(fullPath: path) else {
            return nil
        }
        return try await object.with(fn: fn)
    }
    
    /// Check if the file is available locally or remotely.
    /// `with<R>()` is recommended to automatically reload files if they are modified during execution
    /// Note: If the file is remote, the reader may throw `CurlError.fileModifiedSinceLastDownload` if the file was modified on the remote end
    func get<Key: OmFileManagable>(file: Key) async throws -> Key.Payload? {
        return try await self.with(file: file) {
            return $0
        }
    }
    
    /// Called every second from a life cycle handler on an available thread
    func backgroundTaskRemote() async {
        let logger = Logger(label: "OmFileSystemManager backgroundTaskRemote")
        let start = DispatchTime.now()
        await remoteFileSystem?.updateRecursivelyIfRequired()
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Remote S3 file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }
    
    /// Called every second from a life cycle handler on an available thread
    func backgroundTaskLocal() async {
        let logger = Logger(label: "OmFileSystemManager backgroundTaskLocal")
        let start = DispatchTime.now()
        await localFileSystem.updateRecursivelyIfRequired(now: .now())
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Local file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }
}

extension OmFileSystemManager {
    /// Resolve the variable directory once and retain its copy-on-write file indexes.
    /// Returns nil when neither an accessible local nor remote directory exists.
    func getSeriesDirectory(domain: DomainRegistry, variable: String, ensembleMember: Int, previousDay: Int) async throws -> SeriesDirectory? {
        guard remoteFileSystem == nil else {
            return try await resolveSeriesDirectory(domain: domain, variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        }
        let local = await getCachedLocalSeries(domain: domain, variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        return local.map { SeriesDirectory(local: $0, remote: nil) }
    }

    var localSeriesCacheCount: Int {
        localSeriesCache.withLock { $0.entries.count }
    }

    var localSeriesCacheCapacity: Int {
        localSeriesCache.withLock { $0.entries.capacity }
    }

    struct LocalSeriesKey: Hashable {
        let domain: DomainRegistry
        let variable: String
        let ensembleMember: Int
        let previousDay: Int
    }

    typealias LocalSeries = (index: OmFileSeriesIndex<OmFileSystemLocal.File>, directory: OmFileSystemLocal.Directory)

    private enum LocalSeriesEntry: Sendable {
        case found(LocalSeries)
        /// Retain the deepest existing ancestor (`domain` or `data`) to keep its `lastAccessed` updated.
        case missing(OmFileSystemLocal.Directory)
    }

    private struct LocalSeriesCacheState {
        var entries: [LocalSeriesKey: LocalSeriesEntry]
        var generation: UInt64 = 0
        let maxEntries: Int

        init(maxEntries: Int) {
            self.maxEntries = maxEntries
            self.entries = maxEntries > 0 ? Dictionary(minimumCapacity: maxEntries) : [:]
        }
    }

    private func getCachedLocalSeries(domain: DomainRegistry, variable: String, ensembleMember: Int, previousDay: Int) async -> LocalSeries? {
        let key = LocalSeriesKey(domain: domain, variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        let (cached, generation, enabled) = localSeriesCache.withLock { state -> (LocalSeriesEntry?, UInt64, Bool) in
            guard state.maxEntries > 0 else { return (nil, 0, false) }
            return (state.entries[key], state.generation, true)
        }
        if let cached {
            switch cached {
            case .found(let local):
                local.directory.markAccessedIfNeeded()
                return local
            case .missing(let ancestor):
                ancestor.markAccessedIfNeeded()
                return nil
            }
        }
        let name = Self.seriesDirectoryName(variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        guard let dataDir = await localFileSystem.getDirectory(name: "data") else {
            return nil
        }
        guard let domainDir = await dataDir.getDirectory(name: domain.rawValue) else {
            if enabled {
                storeLocalSeries(.missing(dataDir), for: key, ifGeneration: generation)
            }
            return nil
        }
        guard let variableDir = await domainDir.getDirectory(name: name) else {
            if enabled {
                storeLocalSeries(.missing(domainDir), for: key, ifGeneration: generation)
            }
            return nil
        }
        let local: LocalSeries = (index: await variableDir.getSeriesIndex(), directory: variableDir)
        if enabled {
            storeLocalSeries(.found(local), for: key, ifGeneration: generation)
        }
        return local
    }

    private func storeLocalSeries(_ entry: LocalSeriesEntry, for key: LocalSeriesKey, ifGeneration expectedGeneration: UInt64) {
        localSeriesCache.withLock { state in
            guard state.generation == expectedGeneration else { return }
            if state.entries.count >= state.maxEntries && state.entries[key] == nil {
                state.entries.removeAll(keepingCapacity: true)
            }
            state.entries[key] = entry
        }
    }

    private func invalidateLocalSeries(_ invalidation: OmFileSystemLocal.SeriesInvalidation) {
        switch invalidation {
        case .all:
            localSeriesCache.withLock { state in
                state.generation &+= 1
                state.entries.removeAll(keepingCapacity: true)
            }
        case .domain(let domain):
            guard let registry = DomainRegistry(rawValue: domain) else { return }
            var toRemove = [LocalSeriesKey]()
            toRemove.reserveCapacity(256)
            localSeriesCache.withLock { state in
                state.generation &+= 1
                guard !state.entries.isEmpty else { return }
                for key in state.entries.keys where key.domain == registry {
                    toRemove.append(key)
                }
                for key in toRemove {
                    state.entries.removeValue(forKey: key)
                }
            }
        case .domains(let domains):
            var registries = Set<DomainRegistry>()
            registries.reserveCapacity(domains.count)
            for domain in domains {
                if let registry = DomainRegistry(rawValue: domain) {
                    registries.insert(registry)
                }
            }
            guard !registries.isEmpty else { return }
            var toRemove = [LocalSeriesKey]()
            toRemove.reserveCapacity(256)
            localSeriesCache.withLock { state in
                state.generation &+= 1
                guard !state.entries.isEmpty else { return }
                for key in state.entries.keys where registries.contains(key.domain) {
                    toRemove.append(key)
                }
                for key in toRemove {
                    state.entries.removeValue(forKey: key)
                }
            }
        case .variable(let domain, let name):
            guard let registry = DomainRegistry(rawValue: domain) else { return }
            let parsed = Self.parseSeriesKey(domain: registry, name: name)
            let raw = (parsed.ensembleMember != 0 || parsed.previousDay != 0)
                ? LocalSeriesKey(domain: registry, variable: name, ensembleMember: 0, previousDay: 0)
                : nil
            localSeriesCache.withLock { state in
                state.generation &+= 1
                state.entries.removeValue(forKey: parsed)
                if let raw {
                    state.entries.removeValue(forKey: raw)
                }
            }
        case .variables(let domain, let names):
            guard let registry = DomainRegistry(rawValue: domain) else { return }
            var keys = [LocalSeriesKey]()
            keys.reserveCapacity(names.count)
            for name in names {
                let parsed = Self.parseSeriesKey(domain: registry, name: name)
                keys.append(parsed)
                if parsed.ensembleMember != 0 || parsed.previousDay != 0 {
                    keys.append(LocalSeriesKey(domain: registry, variable: name, ensembleMember: 0, previousDay: 0))
                }
            }
            localSeriesCache.withLock { state in
                state.generation &+= 1
                for key in keys {
                    state.entries.removeValue(forKey: key)
                }
            }
        }
    }

    private static func seriesDirectoryName(variable: String, ensembleMember: Int, previousDay: Int) -> String {
        // The common case reuses the variable string without allocating a path.
        var name = variable
        if previousDay > 0 {
            name += "_previous_day"
            name += String(previousDay)
        }
        if ensembleMember > 0 {
            name += "_member"
            name += ensembleMember.zeroPadded(len: 2)
        }
        return name
    }

    /// Invert `seriesDirectoryName` so directory-level invalidations map back to cache keys in O(1).
    private static func parseSeriesKey(domain: DomainRegistry, name: String) -> LocalSeriesKey {
        var variable = name[...]
        var ensembleMember = 0
        var previousDay = 0
        if let range = variable.rangeFast(of: "_member"),
           let member = Int(variable[range.upperBound...]),
           member > 0 {
            ensembleMember = member
            variable = variable[..<range.lowerBound]
        }
        if let range = variable.rangeFast(of: "_previous_day"),
           let day = Int(variable[range.upperBound...]),
           day > 0 {
            previousDay = day
            variable = variable[..<range.lowerBound]
        }
        return LocalSeriesKey(domain: domain, variable: String(variable), ensembleMember: ensembleMember, previousDay: previousDay)
    }

    private func resolveSeriesDirectory(domain: DomainRegistry, variable: String, ensembleMember: Int, previousDay: Int) async throws -> SeriesDirectory? {
        let local = await getCachedLocalSeries(domain: domain, variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        let name = Self.seriesDirectoryName(variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        var remoteDirectory: OmFileSystemS3.DirectoryWithContext?
        if !OpenMeteo.remotePressureLevelsOnly || variable.rangeFast(of: "hPa") != nil, let remoteFileSystem {
            remoteDirectory = try await remoteFileSystem.getRoot()
                .getDirectory(name: "data")?
                .getDirectory(name: domain.rawValue)?
                .getDirectory(name: name)
        }
        let remote: (index: OmFileSeriesIndex<OmFileSystemS3.File>, context: OmFileSystemS3.DirectoryWithContext)?
        if let remoteDirectory {
            remote = (index: await remoteDirectory.directory.getSeriesIndex(), context: remoteDirectory)
        } else {
            remote = nil
        }
        guard local != nil || remote != nil else {
            return nil
        }
        return SeriesDirectory(local: local, remote: remote)
    }

    struct SeriesDirectory {
        /// A local index always retains the directory needed to open its files.
        let local: (index: OmFileSeriesIndex<OmFileSystemLocal.File>, directory: OmFileSystemLocal.Directory)?
        /// A remote index always retains the context needed to read its files.
        let remote: (index: OmFileSeriesIndex<OmFileSystemS3.File>, context: OmFileSystemS3.DirectoryWithContext)?

        /// If local files are present, do not read future chunks from the remote server.
        /// This keeps current forecasts local while allowing remote fallback for older chunks.
        var chunkRange: Range<Int> {
            guard let local = local?.index.chunkRange, !local.isEmpty else { return remote?.index.chunkRange ?? 0..<0 }
            guard let remote = remote?.index.chunkRange, !remote.isEmpty else { return local }
            return min(local.lowerBound, remote.lowerBound)..<local.upperBound
        }

        var yearRange: Range<Int> {
            guard let local = local?.index.yearRange, !local.isEmpty else { return remote?.index.yearRange ?? 0..<0 }
            guard let remote = remote?.index.yearRange, !remote.isEmpty else { return local }
            return min(local.lowerBound, remote.lowerBound)..<max(local.upperBound, remote.upperBound)
        }

        func withChunk<R, Key: OmFileManagable>(index: Int, payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            if let local, !local.index.chunkRange.isEmpty, index >= local.index.chunkRange.upperBound { return nil }
            return try await withFile(local: local?.index.chunks[index], remote: remote?.index.chunks[index], payloadType: payloadType, fn: fn)
        }

        func withYear<R, Key: OmFileManagable>(year: Int, payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.years[year], remote: remote?.index.years[year], payloadType: payloadType, fn: fn)
        }

        func withMaster<R, Key: OmFileManagable>(payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.master, remote: remote?.index.master, payloadType: payloadType, fn: fn)
        }

        func withRolling<R, Key: OmFileManagable>(payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.rolling, remote: remote?.index.rolling, payloadType: payloadType, fn: fn)
        }

        /// Keep both candidates until the local read succeeds, so a deleted local file can
        /// fall back to its remote copy without refreshing the directory snapshot.
        private func withFile<R, Key: OmFileManagable>(local: OmFileSystemLocal.File?, remote: OmFileSystemS3.File?, payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            if let file = local, let local = self.local,
               let result = try await file.with(payloadType: Key.Payload.self, in: local.directory, fn: fn) {
                return result
            }
            guard let file = remote, let remote = self.remote else { return nil }
            return try await remote.context.withContext(file: file).with(fn: fn)
        }
    }
}

extension OmFileSystemLocal.Directory {
    /// Resolve a local path and share the same missing-file and stale-read recovery as
    /// series reads. A successful callback returning nil remains a successful result.
    nonisolated func withFile<R>(at path: String, fn: (OmFileSystemLocal.File, OmFileSystemLocal.Directory) async throws -> R) async throws -> R? {
        guard let (directory, file) = await getDirectoryAndFile(fullPath: path) else { return nil }
        return try await file.withRetry(in: directory) { file in
            try await fn(file, directory)
        }
    }
}

extension OmFileSystemLocal.File {
    nonisolated func with<T: OmLocalPayload, R>(payloadType: T.Type, in directory: OmFileSystemLocal.Directory, fn: (T) async throws -> R) async throws -> R? {
        try await withRetry(in: directory) { file in
            try await fn(file.getPayload(ofType: T.self, in: directory))
        }
    }
}
