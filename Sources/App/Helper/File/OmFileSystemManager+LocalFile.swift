import Foundation
import OmFileFormat
import OmFileIO
import OmTime

extension OmFileSystemManager {
    /// File needs to be in sync with size and modification timestamp.
    actor LocalFile {
        /// Reuses the filename from the directory scan; reads and retries never rebuild it.
        nonisolated let name: String
        /// The open descriptor. A listed file holds none until it is first read
        private(set) var fd: FileHandle?
        nonisolated let inode: UInt64 // Last directory-entry inode, used to invalidate the cache during scans
        private(set) var metadata: Metadata?

        struct Metadata: Sendable {
            let size: Int64
            let modificationTimestamp: Timestamp

            init(info: stat) {
                size = Int64(info.st_size)
                modificationTimestamp = info.modificationTimestamp
            }
        }

        /// Retains the descriptor and the metadata of that same opened file.
        struct OpenedFile: Sendable {
            let fd: FileHandle
            let metadata: Metadata
            var size: Int64 { metadata.size }
            var modificationTimestamp: Timestamp { metadata.modificationTimestamp }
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

        init(name: String, inode: UInt64, fd: FileHandle? = nil) {
            self.name = name
            if fd != nil {
                OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
            }
            self.inode = inode
            self.fd = fd
            self.metadata = nil
            payload = .none(lastRead: 0)
        }

        init(name: String, fd: FileHandle, info: stat) {
            self.name = name
            OmFileSystemMetrics.fileLocalOpen.add(1, ordering: .relaxed)
            self.fd = fd
            self.inode = UInt64(info.st_ino)
            self.metadata = Metadata(info: info)
            payload = .none(lastRead: 0)
        }

        /// Metadata-only lookups do not open or retain a file descriptor.
        func getMetadata(in directory: LocalDirectory) throws -> Metadata {
            if let metadata { return metadata }
            if let fd {
                let metadata = Metadata(info: try fd.fileStats())
                self.metadata = metadata
                return metadata
            }
            let fileName = name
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
        func open(in directory: LocalDirectory) throws -> FileHandle {
            switch payload {
            case .none: payload = .none(lastRead: nowSeconds)
            case .ready(let read, _): payload = .ready(read, lastRead: nowSeconds)
            case .error(let error, _): payload = .error(error, lastRead: nowSeconds)
            case .initialising: break
            }
            if let fd {
                return fd
            }
            let fileName = name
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
        func openWithMetadata(in directory: LocalDirectory) throws -> OpenedFile {
            let fd = try open(in: directory)
            return OpenedFile(fd: fd, metadata: try getMetadata(in: directory))
        }

        /// Drop the descriptor and payload of a file not read for `releaseIdleFileInterval`. Requests still reading keep the payload, and with it the descriptor
        func releaseIfIdle(now: Timestamp) {
            let lastRead: UInt32
            switch payload {
            case .initialising: return
            case .none where fd == nil: return
            case .none(let read), .ready(_, let read), .error(_, let read): lastRead = read
            }
            guard Int(lastRead) <= now.timeIntervalSince1970 - OmFileSystemManager.releaseIdleFileInterval else { return }
            payload = .none(lastRead: 0)
            if fd != nil {
                OmFileSystemMetrics.fileLocalOpen.add(-1, ordering: .relaxed)
                fd = nil
            }
        }

        /// `directory` is only used to open the stored filename when no descriptor is retained.
        func getPayload<T: OmLocalPayload>(ofType: T.Type, in directory: LocalDirectory) async throws -> T {
            switch payload {
            case .none:
                // A failed open is not kept as the payload's error, so the next read opens again
                let opened = try open(in: directory)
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


extension OmFileSystemManager.LocalFile {
    /// Retry the operation once on a freshly opened file after ESTALE/EIO. Missing files
    /// return nil so the caller can try remote storage; other errors propagate.
    /// The callback may run twice. Use it to prepare a stream, never to write its body.
    nonisolated(nonsending) func withRetry<R>(in directory: OmFileSystemManager.LocalDirectory, fn: (OmFileSystemManager.LocalFile) async throws -> R) async throws -> R? {
        do {
            return try await fn(self)
        } catch where error.isStaleFileRead {
            do {
                guard let reopened = try await directory.reopenFile(self) else {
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
