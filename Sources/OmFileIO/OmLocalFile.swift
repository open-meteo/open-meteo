import Foundation
import OmFileFormat
import OmTime
import Synchronization

/// File needs to be in sync with size and modification timestamp.
package actor OmLocalFile {
    /// Pin the original directory for reads that outlive a scan or eviction.
    nonisolated let directory: OmLocalDirectory
    /// Reuses the filename from the directory scan; reads and retries never rebuild it.
    nonisolated let name: String
    /// The open descriptor. A listed file holds none until it is first read
    private(set) var fd: FileHandle?
    nonisolated let inode: UInt64 // Last directory-entry inode, used to invalidate the cache during scans

    /// The actor writes both values together. Listings need only this snapshot,
    /// so a relaxed load never has to synchronize access to the descriptor.
    private nonisolated let cachedMetadata: Atomic<Metadata?>
    nonisolated var metadata: Metadata? {
        cachedMetadata.load(ordering: .relaxed)
    }

    struct Metadata: Sendable {
        let size: Int64
        let modificationTimestamp: Timestamp
    }

    /// Retains the descriptor and the metadata of that same opened file.
    package struct OpenedFile: Sendable {
        package let fd: FileHandle
        let metadata: Metadata
        package var size: Int64 { metadata.size }
        package var modificationTimestamp: Timestamp { metadata.modificationTimestamp }
    }

    /// Reference to the open-meteo file or json file
    private var payload: PayloadState

    /// Only allocated on contention. The file actor owns all queue mutations.
    private final class Waiters {
        var queue = [CheckedContinuation<OmLocalPayload, Error>]()
    }

    private enum PayloadState {
        /// `lastRead` is in seconds since 1970, kept in the payload's spare bytes, for releasing idle files
        case none(lastRead: UInt32)
        case initialising(Waiters?)
        case ready(OmLocalPayload, lastRead: UInt32)
        case error(Error, lastRead: UInt32)
    }
    private var nowSeconds: UInt32 { UInt32(clamping: Timestamp.now().timeIntervalSince1970) }

    init(directory: OmLocalDirectory, name: String, inode: UInt64, fd: FileHandle? = nil, metadata: Metadata? = nil) {
        self.directory = directory
        self.name = name
        if fd != nil {
            OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
        }
        self.inode = inode
        self.fd = fd
        self.cachedMetadata = Atomic(metadata)
        payload = .none(lastRead: 0)
    }

    /// Retry the operation once on a freshly opened file after ESTALE/EIO. Missing files
    /// return nil so the caller can try remote storage; other errors propagate.
    /// The callback may run twice. Use it to prepare a stream, never to write its body.
    nonisolated(nonsending) func withRetry<R>(reopen: () async throws -> OmLocalFile?, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        do {
            do {
                return try await fn(self)
            } catch where error.isStaleFileRead {
                guard let fresh = try await reopen() else { return nil }
                return try await fn(fresh)
            }
        } catch FileSystemCacheError.cannotOpenFile(_, ENOENT, _) {
            return nil
        }
    }

    /// Metadata-only lookups do not open or retain a file descriptor.
    func getMetadata() throws -> Metadata {
        if let metadata { return metadata }
        let metadata: Metadata
        if let fd {
            metadata = Metadata(info: try fd.fileStats())
        } else {
            guard let info = directory.fd.fileStats(at: name) else {
                let code = errno
                throw FileSystemCacheError.cannotOpenFile(name: name, errno: code, error: String(cString: strerror(code)))
            }
            guard UInt64(info.st_ino) == inode else {
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "\(name) was replaced after it was listed")
            }
            metadata = Metadata(info: info)
        }
        cachedMetadata.store(metadata, ordering: .relaxed)
        return metadata
    }

    deinit {
        if fd != nil {
            OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
        }
    }

    /// Open the current file by name without a stat call. The listing's inode is only a
    /// cache invalidation hint: a replacement before the first read is read directly.
    func open() throws -> FileHandle {
        switch payload {
        case .none: payload = .none(lastRead: nowSeconds)
        case .ready(let read, _): payload = .ready(read, lastRead: nowSeconds)
        case .error(let error, _): payload = .error(error, lastRead: nowSeconds)
        case .initialising: break
        }
        if let fd {
            return fd
        }
        let opened = try directory.fd.openRelative(path: name, mode: .fileReadOnly)
        OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
        fd = opened
        // An earlier metadata-only lookup may describe a file replaced before this open.
        cachedMetadata.store(nil, ordering: .relaxed)
        return opened
    }

    /// Load metadata from the retained descriptor only when a caller needs it, such as
    /// an HTTP response. Handle-only and payload reads do not take this path.
    package func openWithMetadata() throws -> OpenedFile {
        let fd = try open()
        return OpenedFile(fd: fd, metadata: try getMetadata())
    }

    /// Drop the descriptor and payload of a file not read for `releaseIdleFileInterval`. Requests still reading keep the payload, and with it the descriptor
    func releaseIfIdle(now: Timestamp) {
        let lastRead: UInt32
        switch payload {
        case .initialising: return
        case .none where fd == nil: return
        case .none(let read), .ready(_, let read), .error(_, let read): lastRead = read
        }
        guard Int(lastRead) <= now.timeIntervalSince1970 - OmFileSystemIntervals.releaseIdleFileInterval else { return }
        payload = .none(lastRead: 0)
        if fd != nil {
            OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
            fd = nil
        }
    }

    func getPayload<T: OmLocalPayload>(ofType: T.Type) async throws -> T {
        switch payload {
        case .none:
            // A failed open is not kept as the payload's error, so the next read opens again
            let opened = try open()
            self.payload = .initialising(nil)
            do {
                let payload = try await T(fd: opened)
                guard case .initialising(let queued) = self.payload else {
                    fatalError("State was not .initialising()")
                }
                self.payload = .ready(payload, lastRead: nowSeconds)
                queued?.queue.forEach { $0.resume(returning: payload) }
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
                queued?.queue.forEach { $0.resume(throwing: error) }
                throw error
            }
        case .initialising(let pending):
            let waiters = pending ?? Waiters()
            if pending == nil { payload = .initialising(waiters) }
            let payload = try await withCheckedThrowingContinuation { waiters.queue.append($0) }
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

extension OmLocalFile.Metadata: AtomicOptionalRepresentable {
    init(info: stat) {
        size = Int64(info.st_size)
        modificationTimestamp = info.modificationTimestamp
    }

    static func encodeAtomicRepresentation(_ value: consuming Self) -> WordPair.AtomicRepresentation {
        WordPair.encodeAtomicRepresentation(WordPair(first: UInt(bitPattern: Int(value.size)),
                                                     second: UInt(bitPattern: value.modificationTimestamp.timeIntervalSince1970)))
    }

    static func decodeAtomicRepresentation(_ storage: consuming WordPair.AtomicRepresentation) -> Self {
        let words = WordPair.decodeAtomicRepresentation(storage)
        return Self(size: Int64(Int(bitPattern: words.first)), modificationTimestamp: Timestamp(Int(bitPattern: words.second)))
    }

    // Regular file sizes are nonnegative, so -1 can represent an empty cache.
    static func encodeAtomicOptionalRepresentation(_ value: consuming Self?) -> WordPair.AtomicRepresentation {
        encodeAtomicRepresentation(value ?? Self(size: -1, modificationTimestamp: Timestamp(0)))
    }

    static func decodeAtomicOptionalRepresentation(_ storage: consuming WordPair.AtomicRepresentation) -> Self? {
        let value = decodeAtomicRepresentation(storage)
        return value.size == -1 ? nil : value
    }
}
