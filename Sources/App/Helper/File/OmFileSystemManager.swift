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

    /// Recent local series directory lookups, including missing ones. Only used without a remote file system.
    /// Parallel requests otherwise queue on the shared root and domain directory actors for every read.
    private let localSeriesCache = Mutex<[LocalSeriesKey: LocalSeriesEntry]>([:])

    /// Recently opened static files, including missing ones. Only used without a remote file system.
    /// Every reader of every location opens the elevation file of its domain.
    private let localStaticFileCache = Mutex<[StaticFileKey: StaticFileEntry]>([:])

    /// How long a local series lookup is reused. Directories are only revalidated every 5 to 10 seconds anyway.
    private let localSeriesCacheNanoseconds: UInt64

    /// Upper bound of cached lookups. Expired entries are removed by the background task.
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
        self.localSeriesCacheNanoseconds = 1_000_000_000
    }
    
    init(localFileSystem: OmFileSystemLocal.Directory, remoteFileSystem: OmFileSystemS3?, localSeriesCacheNanoseconds: UInt64 = 1_000_000_000) {
        self.localFileSystem = localFileSystem
        self.remoteFileSystem = remoteFileSystem
        self.localSeriesCacheNanoseconds = localSeriesCacheNanoseconds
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
        guard !OpenMeteo.remotePressureLevelsOnly || path.contains("hPa"), let remoteFileSystem else {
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
        removeExpiredLocalSeries(now: DispatchTime.now().uptimeNanoseconds)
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
        // Local only: reuse a lookup of the last second. The lock is never held while resolving.
        let key = LocalSeriesKey(domain: domain, variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        let now = DispatchTime.now().uptimeNanoseconds
        if let entry = localSeriesCache.withLock({ $0[key] }), now < entry.validUntil {
            return entry.local.map { SeriesDirectory(local: $0, remote: nil) }
        }
        let name = Self.seriesDirectoryName(variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        let local = await getLocalSeries(domain: domain, name: name)
        let entry = LocalSeriesEntry(local: local, validUntil: now + localSeriesCacheNanoseconds)
        localSeriesCache.withLock {
            if $0.count >= Self.localSeriesCacheMaxEntries && $0[key] == nil {
                $0.removeAll(keepingCapacity: true)
            }
            $0[key] = entry
        }
        return local.map { SeriesDirectory(local: $0, remote: nil) }
    }

    /// Reader of the elevation or soil type file of a domain. Reused for at most the lifetime of a local series lookup.
    func getStaticFile(domain: DomainRegistry, type: ReaderStaticVariable) async -> (any OmFileReaderArrayProtocol<Float>)? {
        let file: OmFileType
        switch type {
        case .soilType:
            file = .staticFile(domain: domain, variable: "soil_type", chunk: nil)
        case .elevation:
            file = .staticFile(domain: domain, variable: "HSURF", chunk: nil)
        }
        guard remoteFileSystem == nil else {
            return try? await get(file: file)?.reader
        }
        let key = StaticFileKey(domain: domain, type: type)
        let now = DispatchTime.now().uptimeNanoseconds
        if let entry = localStaticFileCache.withLock({ $0[key] }), now < entry.validUntil {
            return entry.reader
        }
        let reader = try? await get(file: file)?.reader
        localStaticFileCache.withLock {
            $0[key] = StaticFileEntry(reader: reader, validUntil: now + localSeriesCacheNanoseconds)
        }
        return reader
    }

    struct StaticFileKey: Hashable {
        let domain: DomainRegistry
        let type: ReaderStaticVariable
    }

    /// An opened reader only reads its memory-mapped or cached file
    struct StaticFileEntry: @unchecked Sendable {
        /// Nil if the file does not exist
        let reader: (any OmFileReaderArrayProtocol<Float>)?
        /// Uptime in nanoseconds
        let validUntil: UInt64
    }

    /// Drop expired local series lookups, so they do not keep replaced directories open.
    func removeExpiredLocalSeries(now: UInt64) {
        localSeriesCache.withLock { cache in
            guard !cache.isEmpty else { return }
            cache = cache.filter { now < $0.value.validUntil }
        }
        localStaticFileCache.withLock { cache in
            guard !cache.isEmpty else { return }
            cache = cache.filter { now < $0.value.validUntil }
        }
    }

    struct LocalSeriesKey: Hashable {
        let domain: DomainRegistry
        let variable: String
        let ensembleMember: Int
        let previousDay: Int
    }

    typealias LocalSeries = (index: OmFileSeriesIndex<OmFileSystemLocal.File>, directory: OmFileSystemLocal.Directory)

    struct LocalSeriesEntry: Sendable {
        /// Nil if the series directory does not exist locally
        let local: LocalSeries?
        /// Uptime in nanoseconds
        let validUntil: UInt64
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

    private func getLocalSeries(domain: DomainRegistry, name: String) async -> LocalSeries? {
        guard let localDirectory = await localFileSystem
            .getDirectory(name: "data")?
            .getDirectory(name: domain.rawValue)?
            .getDirectory(name: name) else {
            return nil
        }
        return (index: await localDirectory.getSeriesIndex(), directory: localDirectory)
    }

    private func resolveSeriesDirectory(domain: DomainRegistry, variable: String, ensembleMember: Int, previousDay: Int) async throws -> SeriesDirectory? {
        let name = Self.seriesDirectoryName(variable: variable, ensembleMember: ensembleMember, previousDay: previousDay)
        let local = await getLocalSeries(domain: domain, name: name)
        var remoteDirectory: OmFileSystemS3.DirectoryWithContext?
        if !OpenMeteo.remotePressureLevelsOnly || variable.contains("hPa"), let remoteFileSystem {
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
