//import OmFileFormat
import SystemPackage
import Foundation
import AsyncHTTPClient
import Logging
//import NIOFileSystem
import OmFileFormat
import OmTime

#if os(Linux)
import Glibc
#else
import Darwin
#endif


/**
 Caches a file system tree and keeps files and directories open.
 Provides functions to traverse the file tree to get individual files.
 
 Directories and its files are revalidated every couple of seconds to check for modifications by a background task.
 Directories are opened on-demand recursively. Only the parts that are used at least once, are loaded into memory.
 
 Typically files are revalidated every 5 seconds. After 60 seconds inactivity, they are not checked anymore.
 If a directory has not been revalidated for more then 10 seconds, on access it is revalidated.
 After 600 seconds file and directory handles are released
 A listed file holds no descriptor until it is first read, and releases it 5 to 11 minutes after its last read: unread for 300 seconds, checked once a minute while its directory is in use
 
 Files may have an associated payload that is initialised lazily but then kept in memory.
 E.g. om or JSON files are decoded only once.
 
 File metadata is loaded on demand and cached for subsequent reads and listings
 
 Skips all files starting with a dot or ending in tilde
 
 TODO:
 - Should use `getdents64` to speed up directory listing
 - Use `inotify` on linux to watch for modifications using events
 */
public enum OmFileSystemLocal {
    /// Revalidate directories on access after every 10 seconds. Usually the `revalidateBackgroundInterval` should already have revalidated this directory
    static let revalidateOnAccessInterval = 10
    /// Revalidate directories every 5 seconds in a background task
    static let revalidateBackgroundInterval = 5
    /// If a directory has not been accessed for more than 60 second, do not run background revalidation
    static let revalidateBackgroundIgnoreInterval = 60
    /// Remove directory and file handles after 10 minutes entirely
    static let revalidateBackgroundEjectInterval = 600
    /// Release the descriptor and payload of a file nobody read for 5 minutes, checked once a minute
    static let releaseIdleFileInterval = 300
    static let releaseCheckInterval = 60
    
    public actor Directory: Sendable, OmFileSystemDirectory {
        let fd: FileHandle?
        let inode: UInt64
        var lastRefresh: Timestamp
        var lastAccessed: Timestamp
        var lastReleaseCheck = Timestamp(0)
        private var files: [String: File] {
            didSet { seriesIndex = nil }
        }
        private var seriesIndex: OmFileSeriesIndex<File>?

        public func getSeriesIndex() -> OmFileSeriesIndex<File> {
            if let seriesIndex { return seriesIndex }
            let index = OmFileSeriesIndex(files: files)
            seriesIndex = index
            return index
        }
        private var directories: [String: Directory]
        
        public init(fd: FileHandle, inode: UInt64) {
            OmFileSystemMetrics.fileLocalDirectoriesOpen.add(1, ordering: .relaxed)
            self.fd = fd
            self.inode = inode
            self.files = [:]
            self.directories = [:]
            lastRefresh = Timestamp(0)
            lastAccessed = Timestamp(0)
        }
        
        public init(directories: [String: Directory]) {
            self.fd = nil
            self.inode = 0
            self.lastRefresh = Timestamp(0)
            self.directories = directories
            self.files = [:]
            lastAccessed = Timestamp(0)
        }
        
        public init(path: String) throws {
            OmFileSystemMetrics.fileLocalDirectoriesOpen.add(1, ordering: .relaxed)
            self.fd = try FileHandle.openFor(path: path, mode: .pathReadOnly)
            self.inode = 0
            self.files = [:]
            self.directories = [:]
            lastRefresh = Timestamp(0)
            lastAccessed = Timestamp(0)
        }
        
        deinit {
            OmFileSystemMetrics.fileLocalDirectoriesOpen.add(-1, ordering: .relaxed)
        }
        
        /// Should be called before any access to its contents
        public func updateIfRequired() {
            let now = Timestamp.now()
            lastAccessed = now
            if lastRefresh.olderThan(seconds: OmFileSystemLocal.revalidateOnAccessInterval, now: now) {
                forceUpdate()
            }
        }
        
        /// Should be called every second from a life cycle handler
        public func updateRecursivelyIfRequired(now: Timestamp) async {
            if self.fd != nil && lastAccessed.olderThan(seconds: OmFileSystemLocal.revalidateBackgroundEjectInterval, now: now) {
                /// If not used for more than 10 minutes, release cached file handles and payloads
                self.files = [:]
                self.directories = [:]
                lastRefresh = Timestamp(0)
                lastAccessed = Timestamp(0)
                return
            }
            if lastReleaseCheck.olderThan(seconds: OmFileSystemLocal.releaseCheckInterval, now: now) {
                lastReleaseCheck = now
                for file in files.values {
                    await file.releaseIfIdle(now: now)
                }
            }
            if self.fd != nil && lastAccessed.olderThan(seconds: OmFileSystemLocal.revalidateBackgroundIgnoreInterval, now: now) {
                return // Skip if not accessed for more than 60 seconds
            }
            if lastRefresh.olderThan(seconds: OmFileSystemLocal.revalidateBackgroundInterval, now: now) {
                forceUpdate()
            }
            for directory in directories.values {
                await directory.updateRecursivelyIfRequired(now: now)
            }
        }
        
        private func isCacheableName(_ name: String) -> Bool {
            !name.hasPrefix(".") && !name.hasSuffix("~") && name != "cache.bin" && name != "cache_file_meta.bin"
        }

        /// Updates files and directories by listing all files. Existing files are checked if the same inode is used.
        private func forceUpdate() {
            guard let fd = fd.map({FileHandle(fileDescriptor: dup($0.fileDescriptor))}) else {
                return
            }
            OmFileSystemMetrics.fileLocalDirectoryUpdatedTotal.add(1, ordering: .relaxed)
            guard let dir = fdopendir(fd.fileDescriptor) else {
                let error = String(cString: strerror(errno))
                print("[ WARNING ] OmFileSystemLocal: Skipping directory update: \(error)")
                return
            }
            defer { closedir(dir) }

            // dup() shares the same open file description (and directory offset),
            // so a previous scan may leave this stream at EOF. Always rewind.
            rewinddir(dir)

            var seenFiles = Set<String>()
            var seenDirectories = Set<String>()

            while let entry = readdir(dir) {
                let name = withUnsafeBytes(of: entry.pointee.d_name) {
                    String(cString: $0.assumingMemoryBound(to: CChar.self).baseAddress!)
                }
                guard isCacheableName(name) else { continue }
                let entryInode = UInt64(entry.pointee.d_ino)
                
                var isDirectory = false
                if entry.pointee.d_type == DT_DIR {
                    isDirectory = true
                } else if entry.pointee.d_type == DT_UNKNOWN {
                    // We need to do an additional stat on this to see if it's really a directory or not.
                    // This path should be uncommon.
                    if let statBuf = fd.fileStats(at: &entry.pointee.d_name.0) {
                        if (mode_t(statBuf.st_mode) & S_IFMT) == S_IFDIR {
                            isDirectory = true
                        }
                    }
                }
                if isDirectory {
                    seenDirectories.insert(name)
                    if let existing = directories[name], existing.inode == entryInode {
                        continue // directory name exists and is the same inode
                    }
                    OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(1, ordering: .relaxed)
                    do {
                        let fileFd = try fd.openRelative(path: name, mode: .pathReadOnly)
                        directories[name] = Directory(
                            fd: fileFd,
                            inode: entryInode
                        )
                    } catch {
                        print("[ WARNING ] OmFileSystemLocal: Failed to open directory \(name): \(error)")
                    }
                } else {
                    seenFiles.insert(name)
                    if let existing = files[name], existing.inode == entryInode {
                        continue // file name exists and is the same inode
                    }
                    OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
                    files[name] = File(inode: entryInode)
                }
            }
            for name in files.keys where !seenFiles.contains(name) {
                OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
                files.removeValue(forKey: name)
            }
            for name in directories.keys where !seenDirectories.contains(name) {
                OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(1, ordering: .relaxed)
                directories.removeValue(forKey: name)
            }
            lastRefresh = .now()
        }
        
        public func exportDirectories(directories: inout Set<String>, files: inout [String: (lastModified: Timestamp, size: Int64)]) async {
            for name in self.directories.keys {
                directories.insert(name)
            }
            for (name, attr) in self.files {
                guard files[name] == nil else {
                    continue
                }
                if let metadata = try? await attr.withRetry(in: self, name: name, fn: { file in
                    try await file.getMetadata(in: self, name: name)
                }) {
                    files[name] = (metadata.modificationTimestamp, metadata.size)
                }
            }
        }
        
        /// Return a sub directory and update its contents
        public func getDirectory(name: String) async -> Directory? {
            guard let directory = directories[name] else {
                return nil
            }
            await directory.updateIfRequired()
            return directory
        }
        
        /// Get a file from this directory. Does not updates its contents on access because the directory access was already doing it
        public func getFile(name: String) -> File? {
            return files[name]
        }
        
        /// Find a directory for a path. Valid paths are ``, `data/`
        public nonisolated func getDirectory(fullPath path: String) async -> Directory? {
            assert(path.hasPrefix("/") == false)
            assert(path == "" || path.hasSuffix("/") == true)
            let trimmedPath = path.dropLast()
            var directory = self
            var componentStart = trimmedPath.startIndex
            while componentStart < trimmedPath.endIndex {
                let nextSlash = trimmedPath[componentStart..<trimmedPath.endIndex].firstIndex(of: "/") ?? trimmedPath.endIndex
                let component = trimmedPath[componentStart..<nextSlash]
                guard let next = await directory.getDirectory(name: String(component)) else {
                    return nil
                }
                directory = next
                guard nextSlash < trimmedPath.endIndex else {
                    break
                }
                componentStart = trimmedPath.index(after: nextSlash)
            }
            return directory
        }
        
        /// Refresh the published name without listing its siblings. Cold directories are discovered on access.
        public func publishedFile(at path: Substring) async {
            if let slash = path.firstIndex(of: "/") {
                let name = String(path[..<slash])
                guard let child = directories[name] else {
                    // Discover the new directory on the next lookup.
                    lastRefresh = Timestamp(0)
                    return
                }
                await child.publishedFile(at: path.suffix(from: path.index(after: slash)))
                return
            }
            let name = String(path)
            guard lastRefresh != Timestamp(0), let fd, isCacheableName(name) else { return }
            guard let handle = try? fd.openRelative(path: name, mode: .fileReadOnly) else {
                lastRefresh = Timestamp(0)
                return
            }
            guard let stat = try? handle.fileStats() else {
                lastRefresh = Timestamp(0)
                return
            }
            guard files[name]?.inode != UInt64(stat.st_ino) else { return }
            OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
            files[name] = File(fd: handle, info: stat)
        }

        /// Open `name` again in place of `stale`, for a read that failed because another machine replaced the file. Returns the current entry if another request already did so
        /// A forced listing re-reads the directory handle, which a network file system serves from its cache for a while after a rename; an open by name always asks the server.
        public func reopenFile(name: String, stale: File) throws -> File? {
            guard let current = files[name], current === stale else {
                return files[name]
            }
            guard let handle = try fd?.openRelative(path: name, mode: .fileReadOnly) else {
                return nil
            }
            let reopened = File(inode: stale.inode, fd: handle)
            files[name] = reopened
            return reopened
        }

        /// Find an object for a path
        public nonisolated func getFile(fullPath path: String) async -> File? {
            return await getDirectoryAndFile(fullPath: path)?.file
        }

        /// Find an object and the directory that lists it for a path
        public nonisolated func getDirectoryAndFile(fullPath path: String) async -> (directory: Directory, file: File)? {
            assert(path.hasPrefix("/") == false)
            assert(path.hasSuffix("/") == false)
            let objectStart = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
            let object = path[objectStart..<path.endIndex]

            var directory = self
            var componentStart = path.startIndex
            while componentStart < objectStart {
                let nextSlash = path[componentStart..<objectStart].firstIndex(of: "/") ?? objectStart
                let component = path[componentStart..<nextSlash]
                guard let next = await directory.getDirectory(name: String(component)) else {
                    return nil
                }
                directory = next
                componentStart = path.index(after: nextSlash)
            }
            guard let file = await directory.getFile(name: String(object)) else {
                return nil
            }
            return (directory, file)
        }
    }
    
    /// File needs to be in sync with size and modification timestamp.
    public actor File: OmFileSystemFile {
        /// The open descriptor. A listed file holds none until it is first read
        public private(set) var fd: FileHandle?
        let inode: UInt64 // Last directory-entry inode, used to invalidate the cache during scans
        private(set) var metadata: Metadata?

        public struct Metadata: Sendable {
            public let size: Int64
            public let modificationTimestamp: Timestamp

            init(info: stat) {
                size = Int64(info.st_size)
                modificationTimestamp = info.modificationTimestamp
            }
        }

        /// Retains the descriptor and the metadata of that same opened file.
        public struct OpenedFile: Sendable {
            public let fd: FileHandle
            public let metadata: Metadata
            public var size: Int64 { metadata.size }
            public var modificationTimestamp: Timestamp { metadata.modificationTimestamp }
        }
        
        /// Reference to the open-meteo file or json file
        private var payload: PayloadState
        
        private enum PayloadState {
            /// `lastRead` is in seconds since 1970, kept in the payload's spare bytes, for releasing idle files
            case none(lastRead: UInt32)
            case initialising([CheckedContinuation<OmLocalPayload, any Error>])
            case ready(OmLocalPayload, lastRead: UInt32)
            case error(Error, lastRead: UInt32)
        }
        private var nowSeconds: UInt32 { UInt32(clamping: Timestamp.now().timeIntervalSince1970) }
        
        init(inode: UInt64, fd: FileHandle? = nil) {
            if fd != nil {
                OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
            }
            self.inode = inode
            self.fd = fd
            self.metadata = nil
            payload = .none(lastRead: 0)
        }

        init(fd: FileHandle, info: stat) {
            OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
            self.fd = fd
            self.inode = UInt64(info.st_ino)
            self.metadata = Metadata(info: info)
            payload = .none(lastRead: 0)
        }

        /// Metadata-only lookups do not open or retain a file descriptor.
        public func getMetadata(in directory: Directory, name: some OmLocalFileName) throws -> Metadata {
            if let metadata { return metadata }
            if let fd {
                let metadata = Metadata(info: try fd.fileStats())
                self.metadata = metadata
                return metadata
            }
            let fileName = name.fileName
            guard let directoryFd = directory.fd else {
                throw FileSystemCacheError.cannotOpenFile(name: fileName, errno: ENOENT, error: "No directory")
            }
            guard let info = directoryFd.fileStats(at: fileName) else {
                let code = errno
                throw FileSystemCacheError.cannotOpenFile(name: fileName, errno: code, error: String(cString: strerror(code)))
            }
            guard UInt64(info.st_ino) == inode else {
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "\(fileName) was replaced after it was listed")
            }
            let metadata = Metadata(info: info)
            self.metadata = metadata
            return metadata
        }
        
        deinit {
            if fd != nil {
                OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
            }
        }

        /// Open the current file by name without a stat call. The listing's inode is only a
        /// cache invalidation hint: a replacement before the first read is read directly.
        public func open(in directory: Directory, name: some OmLocalFileName) throws -> FileHandle {
            switch payload {
            case .none: payload = .none(lastRead: nowSeconds)
            case .ready(let read, _): payload = .ready(read, lastRead: nowSeconds)
            case .error(let error, _): payload = .error(error, lastRead: nowSeconds)
            case .initialising: break
            }
            if let fd {
                return fd
            }
            let fileName = name.fileName
            guard let opened = try directory.fd?.openRelative(path: fileName, mode: .fileReadOnly) else {
                throw FileSystemCacheError.cannotOpenFile(name: fileName, errno: ENOENT, error: "No directory")
            }
            OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
            fd = opened
            // An earlier metadata-only lookup may describe a file replaced before this open.
            metadata = nil
            return opened
        }

        /// Load metadata from the retained descriptor only when a caller needs it, such as
        /// an HTTP response. Handle-only and payload reads do not take this path.
        public func openWithMetadata(in directory: Directory, name: some OmLocalFileName) throws -> OpenedFile {
            let fd = try open(in: directory, name: name)
            return OpenedFile(fd: fd, metadata: try getMetadata(in: directory, name: name))
        }

        /// Drop the descriptor and payload of a file not read for `releaseIdleFileInterval`. Requests still reading keep the payload, and with it the descriptor
        func releaseIfIdle(now: Timestamp) {
            let lastRead: UInt32
            switch payload {
            case .initialising: return
            case .none where fd == nil: return
            case .none(let read), .ready(_, let read), .error(_, let read): lastRead = read
            }
            guard Int(lastRead) <= now.timeIntervalSince1970 - OmFileSystemLocal.releaseIdleFileInterval else { return }
            payload = .none(lastRead: 0)
            if fd != nil {
                OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
                fd = nil
            }
        }

        /// `directory` and `name` are only used to open the file on its first read when the listing did not open it
        public func getPayload<T: OmLocalPayload>(ofType: T.Type, in directory: Directory, name: some OmLocalFileName) async throws -> T {
            switch payload {
            case .none:
                // A failed open is not kept as the payload's error, so the next read opens again
                let opened = try open(in: directory, name: name)
                self.payload = .initialising([])
                do {
                    let payload = try await T(fd: opened)
                    guard case .initialising(let queued) = self.payload else {
                        fatalError("State was not .initialising()")
                    }
                    self.payload = .ready(payload, lastRead: nowSeconds)
                    queued.forEach {
                        $0.resume(with: .success(payload))
                    }
                    return payload
                } catch {
                    guard case .initialising(let queued) = self.payload else {
                        fatalError("State was not .initialising()")
                    }
                    // Do not cache the cancellation as terminal error.
                    if error is CancellationError {
                        self.payload = .none(lastRead: nowSeconds)
                    } else {
                        self.payload = .error(error, lastRead: nowSeconds)
                    }
                    queued.forEach({
                        $0.resume(throwing: error)
                    })
                    throw error
                }
            case .initialising(let queue):
                let payload = try await withCheckedThrowingContinuation { continuation in
                    self.payload = .initialising(queue + [continuation])
                }
                guard let payload = payload as? T else {
                    fatalError("Payload was not of correct type \(T.self)")
                }
                return payload
            case .ready(let payload, _):
                guard let payload = payload as? T else {
                    fatalError("Payload was not of correct type \(T.self)")
                }
                self.payload = .ready(payload, lastRead: nowSeconds)
                return payload
            case .error(let error, _):
                throw error
            }
        }
    }
}


public extension OmFileSystemLocal.File {
    /// Retry the operation once on a freshly opened file after ESTALE/EIO. Missing files
    /// return nil so the caller can try remote storage; other errors propagate.
    /// The callback may run twice. Use it to prepare a stream, never to write its body.
    nonisolated(nonsending) func withRetry<R>(in directory: OmFileSystemLocal.Directory, name: some OmLocalFileName, fn: (OmFileSystemLocal.File) async throws -> R) async throws -> R? {
        do {
            return try await fn(self)
        } catch where error.isStaleFileRead {
            do {
                guard let reopened = try await directory.reopenFile(name: name.fileName, stale: self) else {
                    return nil
                }
                return try await fn(reopened)
            } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
                return nil
            }
        } catch FileSystemCacheError.cannotOpenFile(_, let code, _) where code == ENOENT {
            return nil
        }
    }
}

extension Error {
    /// The read failed because another machine replaced the file. `pread` reports the errno as `cannotReadFile`, `FileHandle` (used on the first read of a file) as the underlying error of an NSError
    public var isStaleFileRead: Bool {
        if case .cannotStatFile(let code, _)? = self as? FileHandleError {
            return code == ESTALE || code == EIO
        }
        if case .cannotOpenFile(_, let code, _)? = self as? FileSystemCacheError {
            return code == ESTALE || code == EIO
        }
        if case .cannotReadFile(let code, _)? = self as? OmFileFormatSwiftError {
            return code == ESTALE || code == EIO
        }
        let posix = (self as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return posix?.domain == NSPOSIXErrorDomain && (posix?.code == Int(ESTALE) || posix?.code == Int(EIO))
    }
}

fileprivate extension FileHandle {
    enum OFlags {
        case fileReadOnly
        case pathReadOnly
        
        var flags: Int32 {
            switch self {
            case .fileReadOnly:
                return O_RDONLY
            case .pathReadOnly:
                return O_RDONLY | O_DIRECTORY
            }
        }
    }
    
    /// Open file for reading
    static func openFor(path: UnsafePointer<CChar>, mode: OFlags) throws -> FileHandle {
        var fd: Int32 = -1
        repeat {
            fd = open(path, mode.flags)
        } while fd == -1 && errno == EINTR
        guard fd != -1 else {
            let error = String(cString: strerror(errno))
            throw FileSystemCacheError.cannotOpenFile(name: String(cString: path), errno: errno, error: error)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if case .fileReadOnly = mode {
            handle.adviseRandomAccess()
        }
        return handle
    }
    
    /// Open file relative to current directory
    func openRelative(path: UnsafePointer<CChar>, mode: OFlags) throws -> FileHandle {
        var fd: Int32 = -1
        repeat {
            fd = openat(fileDescriptor, path, mode.flags)
        } while fd == -1 && errno == EINTR
        guard fd != -1 else {
            let error = String(cString: strerror(errno))
            throw FileSystemCacheError.cannotOpenFile(name: String(cString: path), errno: errno, error: error)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if case .fileReadOnly = mode {
            handle.adviseRandomAccess()
        }
        return handle
    }

    /// Disable automatic readahead for random reads. Unsupported hints must not fail the open.
    private func adviseRandomAccess() {
        #if os(Linux)
        _ = posix_fadvise(fileDescriptor, 0, 0, POSIX_FADV_RANDOM)
        #else
        _ = fcntl(fileDescriptor, F_RDAHEAD, 0)
        #endif
    }
}

/// A file name that is only built when a file has to be opened by name
public protocol OmLocalFileName: Sendable {
    var fileName: String { get }
}

extension String: OmLocalFileName {
    public var fileName: String { self }
}

public enum FileSystemCacheError: Error {
    case cannotOpenFile(name: String, errno: Int32, error: String)
}

/*
import SystemPackage
import Foundation

// MARK: - Native Layout Abstraction Layer
#if os(Linux)
import Glibc
// Re-maps layout properties to standard Linux 64-bit kernel interfaces
public typealias PlatformDirent = linux_dirent64
#elseif os(macOS) || os(iOS)
import Darwin
// Re-maps layout properties to standard Apple Darwin definitions
public typealias PlatformDirent = dirent
#endif

/// A portable Swift model representing a discovered filesystem object
public struct DirectoryEntry {
    public let inode: UInt64
    public let name: String
    public let type: UInt8
}

// MARK: - Safe Directory Iterator
public struct FileDescriptorDirectoryIterator: IteratorProtocol {
    public typealias Element = DirectoryEntry
    
    private let fileDescriptor: FileDescriptor
    private var buffer: [UInt8]
    private var bufferBytesRead: Int = 0
    private var bufferPosition: Int = 0
    private var isEndOfDirectory: Bool = false
    
    // Tracks the opaque directory base cookie required exclusively by macOS getdirentries
    #if os(macOS) || os(iOS)
    private var basep: Int = 0
    #endif

    public init(fileDescriptor: FileDescriptor, bufferSize: Int = 32768) {
        self.fileDescriptor = fileDescriptor
        self.buffer = Array(repeating: 0, count: bufferSize)
    }

    public mutating func next() -> DirectoryEntry? {
        while true {
            // 1. If user-space memory buffer runs completely dry, pull next batch from OS kernel
            if bufferPosition >= bufferBytesRead {
                if isEndOfDirectory { return nil }
                fetchNextChunk()
                if bufferBytesRead <= 0 { return nil }
            }
            
            // 2. Fetch memory boundaries of the active variable-length record
            let currentOffset = bufferPosition
            
            // Re-bind raw contiguous memory addresses safely to read C field lengths
            let recordLength: Int = buffer.withUnsafeBufferPointer { ptr in
                let baseAddress = ptr.baseAddress!.advanced(by: currentOffset)
                #if os(Linux)
                // Offset matching 'unsigned short d_reclen' on Linux systems
                let lengthOffset = MemoryLayout<UInt64>.size + MemoryLayout<Int64>.size
                return Int(baseAddress.advanced(by: lengthOffset).assumingMemoryBound(to: UInt16.self).pointee)
                #elseif os(macOS) || os(iOS)
                // Offset matching 'uint16_t d_reclen' on Darwin systems
                let lengthOffset = MemoryLayout<UInt64>.size + MemoryLayout<UInt64>.size
                return Int(baseAddress.advanced(by: lengthOffset).assumingMemoryBound(to: UInt16.self).pointee)
                #endif
            }
            
            // Advance cursor forward to point to the immediate next layout boundary
            bufferPosition += recordLength
            
            // Guard clause checking for corrupted filesystems or invalid record returns
            if recordLength == 0 {
                isEndOfDirectory = true
                return nil
            }
            
            // 3. Extract exact entry values directly out of our raw staging frame
            let parsedEntry = buffer.withUnsafeBufferPointer { ptr -> DirectoryEntry? in
                let baseAddress = ptr.baseAddress!.advanced(by: currentOffset)
                
                #if os(Linux)
                let inode = baseAddress.assumingMemoryBound(to: UInt64.self).pointee
                let typeOffset = MemoryLayout<UInt64>.size + MemoryLayout<Int64>.size + MemoryLayout<UInt16>.size
                let fileType = baseAddress.advanced(by: typeOffset).assumingMemoryBound(to: UInt8.self).pointee
                let nameOffset = typeOffset + MemoryLayout<UInt8>.size
                let nameString = String(cString: baseAddress.advanced(by: nameOffset).assumingMemoryBound(to: CChar.self))
                #elseif os(macOS) || os(iOS)
                let inode = baseAddress.assumingMemoryBound(to: UInt64.self).pointee
                let typeOffset = MemoryLayout<UInt64>.size + MemoryLayout<UInt64>.size + MemoryLayout<UInt16>.size + MemoryLayout<UInt8>.size
                let fileType = baseAddress.advanced(by: typeOffset).assumingMemoryBound(to: UInt8.self).pointee
                let nameOffset = typeOffset + MemoryLayout<UInt8>.size
                let nameString = String(cString: baseAddress.advanced(by: nameOffset).assumingMemoryBound(to: CChar.self))
                #endif
                
                // Skip the explicit shell self (.) and parent (..) layout targets
                if nameString == "." || nameString == ".." { return nil }
                
                return DirectoryEntry(inode: inode, name: nameString, type: fileType)
            }
            
            // If the element wasn't skipped (i.e., not "." or ".."), return it to the loop
            if let entry = parsedEntry {
                return entry
            }
        }
    }
    
    private mutating func fetchNextChunk() {
        bufferPosition = 0
        
        buffer.withUnsafeMutableBufferPointer { ptr in
            let rawBufferPointer = UnsafeMutableRawPointer(ptr.baseAddress!)
            
            #if os(Linux)
            // Executes raw 64-bit Linux getdents system trap call (sys_getdents64 = 217)
            let result = syscall(SYS_getdents64, fileDescriptor.rawValue, rawBufferPointer, ptr.count)
            bufferBytesRead = Int(result)
            #elseif os(macOS) || os(iOS)
            // Executes matching historical Darwin system stream read calls
            let result = getdirentries(fileDescriptor.rawValue, rawBufferPointer.assumingMemoryBound(to: CChar.self), ptr.count, &basep)
            bufferBytesRead = Int(result)
            #endif
        }
        
        if bufferBytesRead <= 0 {
            isEndOfDirectory = true
        }
    }
}

// MARK: - Concrete Custom Sequence Wrapper
public struct FileDescriptorDirectorySequence: Sequence {
    private let fileDescriptor: FileDescriptor
    private let bufferSize: Int

    public init(fileDescriptor: FileDescriptor, bufferSize: Int = 32768) {
        self.fileDescriptor = fileDescriptor
        self.bufferSize = bufferSize
    }

    public func makeIterator() -> FileDescriptorDirectoryIterator {
        return FileDescriptorDirectoryIterator(fileDescriptor: fileDescriptor, bufferSize: bufferSize)
    }
}
*/
