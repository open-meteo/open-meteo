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

    // Readers retain the payload and refresh its idle deadline in the same critical section.
    // Only the actor opens descriptors, publishes results and clears the cache.
    private struct Cache {
        var result: Result<any OmLocalPayload, Error>?
        var lastRead: UInt32? // nil when the descriptor is closed

        func isIdle(at now: Timestamp) -> Bool {
            guard let lastRead else { return false }
            return Int(lastRead) <= now.timeIntervalSince1970 - OmFileSystemIntervals.releaseIdleFileInterval
        }
    }
    private nonisolated let cache: Mutex<Cache>
    private nonisolated var nowSeconds: UInt32 { UInt32(clamping: Timestamp.now().timeIntervalSince1970) }

    /// Non-nil only while one caller is loading. An empty array needs no allocation.
    private var waiters: [CheckedContinuation<any OmLocalPayload, Error>]?

    init(directory: OmLocalDirectory, name: String, inode: UInt64, fd: FileHandle? = nil, metadata: Metadata? = nil) {
        self.directory = directory
        self.name = name
        if fd != nil {
            OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
        }
        self.inode = inode
        self.fd = fd
        self.cachedMetadata = Atomic(metadata)
        self.cache = Mutex(Cache(lastRead: fd == nil ? nil : 0))
    }

    /// Retry the operation once on a freshly opened file after ESTALE/EIO. Missing files
    /// return nil so the caller can try remote storage; other errors propagate.
    /// The callback may run twice. Use it to prepare a stream, never to write its body.
    // Let the caller invoke the read callback directly on the common success path.
    @inline(__always)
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
        let opened = try openDescriptor()
        cache.withLock { $0.lastRead = nowSeconds }
        return opened
    }

    private func openDescriptor() throws -> FileHandle {
        if let fd { return fd }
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

    nonisolated func isIdle(at now: Timestamp) -> Bool {
        cache.withLock { $0.isIdle(at: now) }
    }

    #if FORECAST_BENCHMARK
    package func evictForBenchmark() -> Bool {
        guard fd != nil else { return false }
        releaseIfIdle(now: Timestamp.now().add(OmFileSystemIntervals.releaseIdleFileInterval))
        return fd == nil
    }
    #endif

    func releaseIfIdle(now: Timestamp) {
        guard waiters == nil else { return }
        // A read may have arrived since the directory scan. Detach the payload
        // under the lock but let its resources go after unlocking.
        var retired = Cache()
        cache.withLock { state in
            if state.isIdle(at: now) { swap(&state, &retired) }
        }
        guard retired.lastRead != nil else { return }
        OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
        fd = nil
    }

    private nonisolated func cachedPayload() throws -> (any OmLocalPayload)? {
        try cache.withLock { state in
            switch state.result {
            case .success(let payload):
                state.lastRead = nowSeconds
                return payload
            case .failure(let error):
                throw error
            case nil:
                return nil
            }
        }
    }

    // Inline the synchronous cache hit into the retry callback. Only misses enter the actor.
    @inline(__always)
    nonisolated func getPayload<T: OmLocalPayload>(ofType: T.Type) async throws -> T {
        let value: any OmLocalPayload
        if let cached = try cachedPayload() {
            value = cached
        } else {
            value = try await loadPayload(ofType: T.self)
        }
        guard let payload = (consume value) as? T else {
            fatalError("Payload was not of correct type \(T.self)")
        }
        return payload
    }

    private func loadPayload<T: OmLocalPayload>(ofType: T.Type) async throws -> any OmLocalPayload {
        // Another caller may have finished while we waited for the actor.
        if let cached = try cachedPayload() { return cached }
        if waiters != nil {
            return try await withCheckedThrowingContinuation { waiters?.append($0) }
        }
        // Open failures are transient. Leave the cache empty so the next read retries.
        // Waiters prevent eviction until the result and its idle deadline are published together.
        let opened = try openDescriptor()
        waiters = []
        let result: Result<any OmLocalPayload, Error>
        do {
            result = .success(try await T(fd: opened))
        } catch {
            result = .failure(error)
        }
        cache.withLock { state in
            state.lastRead = nowSeconds
            if case .failure(let error) = result, error is CancellationError { return }
            state.result = result
        }
        waiters?.forEach { $0.resume(with: result) }
        waiters = nil
        return try result.get()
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
