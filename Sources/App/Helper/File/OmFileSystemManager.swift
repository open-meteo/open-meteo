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
        directories["data"] = try! OmFileSystemLocal.Directory(path: OpenMeteo.dataDirectory, openFilesOnFirstRead: OpenMeteo.dataReadBackendPread)
        if let dataRunDirectory = OpenMeteo.dataRunDirectory {
            directories["data_run"] = try! OmFileSystemLocal.Directory(path: dataRunDirectory, openFilesOnFirstRead: OpenMeteo.dataReadBackendPread)
        }
        if let dataSpatialDirectory = OpenMeteo.dataSpatialDirectory {
            directories["data_spatial"] = try! OmFileSystemLocal.Directory(path: dataSpatialDirectory, openFilesOnFirstRead: OpenMeteo.dataReadBackendPread)
        }
        
        self.localFileSystem = OmFileSystemLocal.Directory(directories: directories)
        self.remoteFileSystem = OpenMeteo.remoteDataDirectory.map {
            OmFileSystemS3(server: S3ServerHealth(client: .sharedRemoteData, logger: .init(label: "RemoteData"), servers: $0))
        }
    }
    
    enum FileType {
        case local(OmFileSystemLocal.File)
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
    
    /// Called after a file has been uploaded using the integrated S3 server
    func updateLocalDirectory(path: String) async {
        await localFileSystem.getDirectory(fullPath: path)?.updateIfRequired(force: true)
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
                _ = try await file.open(in: directory, name: name)
            } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                return nil
            } catch OmFileFormatSwiftError.cannotReadFile(let code, _) where OpenMeteo.dataReadBackendPread && code == ESTALE {
                guard let reopened = await directory.reopenFile(name: name.fileName, stale: file) else { return nil }
                do {
                    _ = try await reopened.open(in: directory, name: name)
                } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                    return nil
                }
                return .local(reopened)
            }
            return .local(file)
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
            return try await object.with(payloadType: Key.Payload.self, in: directory, name: LastPathComponent(path: path), fn: fn)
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
        let local = await localDirectory?.getSeriesIndex()
        var remote: OmFileSystemS3.DirectoryWithContext?
        if !OpenMeteo.remotePressureLevelsOnly || variable.contains("hPa"), let remoteFileSystem {
            remote = try await remoteFileSystem.getRoot()
                .getDirectory(name: "data")?
                .getDirectory(name: domain.rawValue)?
                .getDirectory(name: name)
        }
        guard local != nil || remote != nil else {
            return nil
        }
        return SeriesDirectory(local: local, localDirectory: localDirectory, remote: await remote?.directory.getSeriesIndex(), context: remote)
    }

    struct SeriesDirectory {
        let local: OmFileSeriesIndex<OmFileSystemLocal.File>?
        /// Only used to open a local file again after a stale read
        let localDirectory: OmFileSystemLocal.Directory?
        let remote: OmFileSeriesIndex<OmFileSystemS3.File>?
        let context: OmFileSystemS3.DirectoryWithContext?

        /// If local files are present, do not read future chunks from the remote server.
        /// This keeps current forecasts local while allowing remote fallback for older chunks.
        var chunkRange: Range<Int> {
            guard let local = local?.chunkRange, !local.isEmpty else { return remote?.chunkRange ?? 0..<0 }
            guard let remote = remote?.chunkRange, !remote.isEmpty else { return local }
            return min(local.lowerBound, remote.lowerBound)..<local.upperBound
        }

        var yearRange: Range<Int> {
            guard let local = local?.yearRange, !local.isEmpty else { return remote?.yearRange ?? 0..<0 }
            guard let remote = remote?.yearRange, !remote.isEmpty else { return local }
            return min(local.lowerBound, remote.lowerBound)..<max(local.upperBound, remote.upperBound)
        }

        func getChunk(index: Int) -> LocalOrRemoteFile? {
            if let file = local?.chunks[index] { return .local(file, localDirectory, .chunk(index)) }
            if let local, !local.chunkRange.isEmpty, index >= local.chunkRange.upperBound { return nil }
            if let file = remote?.chunks[index], let context {
                return .remote(context.withContext(file: file))
            }
            return nil
        }

        func getYear(year: Int) -> LocalOrRemoteFile? {
            if let file = local?.years[year] { return .local(file, localDirectory, .year(year)) }
            if let file = remote?.years[year], let context {
                return .remote(context.withContext(file: file))
            }
            return nil
        }

        func getMaster() -> LocalOrRemoteFile? {
            if let file = local?.master { return .local(file, localDirectory, .master) }
            if let file = remote?.master, let context {
                return .remote(context.withContext(file: file))
            }
            return nil
        }

        func getRolling() -> LocalOrRemoteFile? {
            if let file = local?.rolling { return .local(file, localDirectory, .rolling) }
            if let file = remote?.rolling, let context {
                return .remote(context.withContext(file: file))
            }
            return nil
        }
    }

    /// Which file of a series directory, so its name is built only when a stale read opens it again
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

    enum LocalOrRemoteFile {
        case local(OmFileSystemLocal.File, OmFileSystemLocal.Directory?, SeriesFile)
        case remote(OmFileSystemS3.FileWithContext)
        
        func with<R, Key: OmFileManagable>(payloadType: Key.Type, fn: (_ value: Key.Payload) async throws -> R) async throws -> R? {
            switch self {
            case .local(let file, let directory, let seriesFile):
                return try await file.with(payloadType: Key.Payload.self, in: directory, name: seriesFile, fn: fn)
            case .remote(let file):
                return try await file.with(fn: fn)
            }
        }
    }

}

extension OmFileSystemLocal.File {
    /// On a network file system, a file that another machine replaced fails reads with ESTALE or EIO until the directory is listed again, so the read is retried once on the file opened again by name.
    /// A file removed after the listing reads as missing.
    nonisolated func with<T: OmLocalPayload, R>(payloadType: T.Type, in directory: OmFileSystemLocal.Directory?, name: some OmLocalFileName, fn: (T) async throws -> R) async throws -> R? {
        do {
            return try await fn(getPayload(ofType: T.self, in: directory, name: name))
        } catch where OpenMeteo.dataReadBackendPread && error.isStaleFileRead {
            guard let reopened = await directory?.reopenFile(name: name.fileName, stale: self) else {
                throw error
            }
            do {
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
