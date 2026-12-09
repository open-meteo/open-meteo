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
    }
    
    init(localFileSystem: OmFileSystemLocal.Directory, remoteFileSystem: OmFileSystemS3?) {
        self.localFileSystem = localFileSystem
        self.remoteFileSystem = remoteFileSystem
    }

    enum FileType {
        case local(OmFileSystemLocal.File.OpenedFile)
        case remote(OmReaderBlockCache<OmHttpReaderBackend, MmapFile>)
        
        var modificationTimestamp: Timestamp {
            switch self {
            case .local(let fileEntry):
                return fileEntry.modificationTimestamp
            case .remote(let s3File):
                return s3File.backend.lastModified
            }
        }
        
        var size: Int64 {
            switch self {
            case .local(let fileEntry):
                return fileEntry.size
            case .remote(let s3File):
                return Int64(s3File.backend.count)
            }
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
    
    func getFile(path: String, localOnly: Bool) async throws -> FileType? {
        if let (directory, file) = await localFileSystem.getDirectoryAndFile(fullPath: path) {
            // As in `with`: a file removed since the listing is missing, a replaced one is opened again once
            let name = LastPathComponent(path: path)
            do {
                return .local(try await file.openWithMetadata(in: directory, name: name))
            } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                // The listing outlived the local file; try the remote copy below.
            } catch where error.isStaleFileRead {
                do {
                    if let reopened = try await directory.reopenFile(name: name.fileName, stale: file) {
                        return .local(try await reopened.openWithMetadata(in: directory, name: name))
                    }
                } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                    // The replacement also disappeared; try the remote copy below.
                }
            }
        }
        if localOnly == false, (!OpenMeteo.remotePressureLevelsOnly || path.contains("hPa")), let remoteFileSystem, let file = try await remoteFileSystem.getRoot().getFile(fullPath: path) {
            let client = await file.file.makeCachedClient(context: file.context)
            let file = OmReaderBlockCache(backend: client, cache: OpenMeteo.dataBlockCache, cacheKey: client.cacheKey)
            return .remote(file)
        }
        return nil
    }
    
    func with<R, Key: OmFileManagable>(file: Key, fn: (_ value: Key.Payload) async throws -> R) async throws -> R? {
        let path = file.getRelativeFilePathWithData()
        assert(path.hasPrefix("/") == false)
        if let (directory, object) = await localFileSystem.getDirectoryAndFile(fullPath: path) {
            if let result = try await object.with(payloadType: Key.Payload.self, in: directory, name: LastPathComponent(path: path), fn: fn) {
                return result
            }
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
        let localDirectory = await localFileSystem
            .getDirectory(name: "data")?
            .getDirectory(name: domain.rawValue)?
            .getDirectory(name: name)
        let local: (index: OmFileSeriesIndex<OmFileSystemLocal.File>, directory: OmFileSystemLocal.Directory)?
        if let localDirectory {
            local = (index: await localDirectory.getSeriesIndex(), directory: localDirectory)
        } else {
            local = nil
        }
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
            return try await withFile(local: local?.index.chunks[index], remote: remote?.index.chunks[index], name: .chunk(index), payloadType: payloadType, fn: fn)
        }

        func withYear<R, Key: OmFileManagable>(year: Int, payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.years[year], remote: remote?.index.years[year], name: .year(year), payloadType: payloadType, fn: fn)
        }

        func withMaster<R, Key: OmFileManagable>(payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.master, remote: remote?.index.master, name: .master, payloadType: payloadType, fn: fn)
        }

        func withRolling<R, Key: OmFileManagable>(payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            try await withFile(local: local?.index.rolling, remote: remote?.index.rolling, name: .rolling, payloadType: payloadType, fn: fn)
        }

        /// Keep both candidates until the local read succeeds, so a deleted local file can
        /// fall back to its remote copy without refreshing the directory snapshot.
        private func withFile<R, Key: OmFileManagable>(local: OmFileSystemLocal.File?, remote: OmFileSystemS3.File?, name: SeriesFile, payloadType: Key.Type, fn: (Key.Payload) async throws -> R) async throws -> R? {
            if let file = local, let local = self.local,
               let result = try await file.with(payloadType: Key.Payload.self, in: local.directory, name: name, fn: fn) {
                return result
            }
            guard let file = remote, let remote = self.remote else { return nil }
            return try await remote.context.withContext(file: file).with(fn: fn)
        }
    }

    /// Which file of a series directory, so its name is built only when metadata or opening requires it
    enum SeriesFile: OmLocalFileName {
        case chunk(Int), year(Int), master, rolling

        var fileName: String {
            switch self {
            case .chunk(let index): return "chunk_\(index).om"
            case .year(let year): return "year_\(year).om"
            case .master: return "master_0.om"
            case .rolling: return "rolling.om"
            }
        }
    }
}

extension OmFileSystemLocal.File {
    /// On a network file system, a file that another machine replaced fails reads with ESTALE or EIO until the directory is listed again, so the read is retried once on the file opened again by name.
    /// A file removed after the listing reads as missing.
    nonisolated func with<T: OmLocalPayload, R>(payloadType: T.Type, in directory: OmFileSystemLocal.Directory, name: some OmLocalFileName, fn: (T) async throws -> R) async throws -> R? {
        do {
            return try await fn(getPayload(ofType: T.self, in: directory, name: name))
        } catch where error.isStaleFileRead {
            do {
                guard let reopened = try await directory.reopenFile(name: name.fileName, stale: self) else {
                    return nil
                }
                return try await fn(reopened.getPayload(ofType: T.self, in: directory, name: name))
            } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                return nil
            }
        } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
            return nil
        }
    }
}

/// The last component of a relative path, built only when a file has to be opened by name
struct LastPathComponent: OmLocalFileName {
    let path: String

    var fileName: String {
        String(path[(path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex)...])
    }
}
