import Foundation
import NIOCore
import OmTime
#if os(Linux)
import Glibc
import OmFileIOC
#else
import Darwin
#endif

extension FileHandle {
    private enum FileWriteError: NonRetryError {
        case failed(errno: Int32)
    }

    /// Write all bytes at the given offset without changing the file position.
    public func write(_ bytes: UnsafeRawBufferPointer, atOffset offset: Int) throws {
        var written = 0
        while written < bytes.count {
            let count = pwrite(fileDescriptor, bytes.baseAddress!.advanced(by: written), bytes.count - written, off_t(offset + written))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw FileWriteError.failed(errno: count < 0 ? errno : EIO) }
            written += count
        }
    }

    /// Write the readable bytes without changing the buffer indices or file position.
    public func write(_ buffer: ByteBuffer, atOffset offset: Int) throws {
        try buffer.withUnsafeReadableBytes { bytes in
            try write(bytes, atOffset: offset)
        }
    }

    /// Request range writeback without waiting for completion on Linux.
    /// Other platforms fall back to synchronizing the file.
    public func requestWriteback(offset: Int, count: Int) throws {
        precondition(offset >= 0 && count >= 0)
        guard count > 0 else { return }
        #if os(Linux)
        guard om_request_writeback(fileDescriptor, Int64(offset), Int64(count)) == 0 else {
            throw FileWriteError.failed(errno: errno)
        }
        #else
        try synchronize()
        #endif
    }

    /// Best-effort prefetch advice. Call from a file I/O pool, as issuing the hint may block.
    func willNeed(offset: Int, count: Int) {
        guard count > 0 else { return }
        #if os(Linux)
        _ = posix_fadvise(fileDescriptor, off_t(offset), off_t(count), POSIX_FADV_WILLNEED)
        #else
        var advice = radvisory(ra_offset: off_t(offset), ra_count: Int32(clamping: count))
        _ = fcntl(fileDescriptor, F_RDADVISE, &advice)
        #endif
    }

    /// Check if the file was deleted on the file system. Linux keep the file alive, as long as some processes have it open.
    public func wasDeleted() throws -> Bool {
        // This field contains the number of hard links to the file.
        return try fileStats().st_nlink == 0
    }

    public func fileSize() throws -> Int {
        return Int(try fileStats().st_size)
    }

    public func fileSizeAndModificationTime() throws -> (size: Int, modificationTime: Date, creationTime: Date) {
        let stats = try fileStats()
        return (Int(stats.st_size), stats.modificationTime, stats.creationTime)
    }

    /// Return file `stat` structure
    public func fileStats() throws -> stat {
        var stats = stat()
        var ret: Int32
        repeat {
            ret = fstat(fileDescriptor, &stats)
        } while ret == -1 && errno == EINTR
        guard ret != -1 else {
            let failureErrno = errno
            let error = String(cString: strerror(failureErrno))
            throw FileHandleError.cannotStatFile(errno: failureErrno, error: error)
        }
        return stats
    }

    /// Return the `stat` structure for a path relative to this open directory.
    public func fileStats(at path: UnsafePointer<CChar>) -> stat? {
        var stats = stat()
        var ret: Int32
        repeat {
            ret = fstatat(fileDescriptor, path, &stats, 0)
        } while ret == -1 && errno == EINTR
        guard ret != -1 else {
            return nil
        }
        return stats
    }
}

public enum FileHandleError: Error {
    case cannotStatFile(errno: Int32, error: String)
    case cannotMoveFile(from: String, to: String, errno: Int32, error: String)
}

extension FileManager {
    /// Rename file and replace if `to` already exists. https://www.gnu.org/software/libc/manual/html_node/Renaming-Files.html
    public func moveFileOverwrite(from: String, to: String) throws {
        var ret: Int32
        repeat {
            ret = rename(from, to)
        } while ret == -1 && errno == EINTR
        guard ret != -1 else {
            let failureErrno = errno
            let error = String(cString: strerror(failureErrno))
            throw FileHandleError.cannotMoveFile(from: from, to: to, errno: failureErrno, error: error)
        }
    }

    public func removeItemIfExists(at: String) throws {
        if fileExists(atPath: at) {
            try removeItem(atPath: at)
        }
    }

    /// Return file `stat` structure
    public func fileStats(at: String) -> stat? {
        var stats = stat()
        var ret: Int32
        repeat {
            ret = stat(at, &stats)
        } while ret == -1 && errno == EINTR
        guard ret != -1 else {
            let failureErrno = errno
            if failureErrno == ENOENT {
                // No such file or directory
                return nil
            }
            let error = String(cString: strerror(failureErrno))
            fatalError("stat failed for path \(at). Error \(failureErrno) \(error), ret=\(ret)")
        }
        return stats
    }

    /// Get modification and creation time
    public func fileSizeAndModificationTime(at: String) -> (size: Int, modificationTime: Date, creationTime: Date)? {
        guard let stats = fileStats(at: at) else {
            return nil
        }
        return (Int(stats.st_size), stats.modificationTime, stats.creationTime)
    }

    /// Wait until the file was not updated for at least 60 seconds. If the file does not exist, do nothing
    public func waitIfFileWasRecentlyModified(at: String, waitTimeMinutes: Int = 15) {
        // Wait up to 15 minutes
        for _ in 0 ..< (waitTimeMinutes * 6) {
            guard let mTime = FileManager.default.fileStats(at: at)?.modificationTime,
                    mTime > Date().addingTimeInterval(-60) else {
                break
            }
            print("Another process is writing to \(at). Check in 10s. Waiting up to \(waitTimeMinutes) minutes.")
            sleep(10)
        }
    }
}

extension stat {
    /// Last modification time of the file
    public var modificationTime: Date {
        #if os(Linux)
            let seconds = Double(st_mtim.tv_sec)
            let nanosends = Double(st_mtim.tv_nsec)
        #else
            let seconds = Double(st_mtimespec.tv_sec)
            let nanosends = Double(st_mtimespec.tv_nsec)
        #endif
        return Date(timeIntervalSince1970: seconds + nanosends / 1_000_000_000)
    }
    
    /// Last modification time of the file
    public var modificationTimestamp: Timestamp {
        #if os(Linux)
            let seconds = Int(st_mtim.tv_sec)
        #else
            let seconds = Int(st_mtimespec.tv_sec)
        #endif
        return Timestamp(seconds)
    }

    /// Creation time of the file / inode
    public var creationTime: Date {
        #if os(Linux)
            let seconds = Double(st_ctim.tv_sec)
            let nanosends = Double(st_ctim.tv_nsec)
        #else
            let seconds = Double(st_ctimespec.tv_sec)
            let nanosends = Double(st_ctimespec.tv_nsec)
        #endif
        return Date(timeIntervalSince1970: seconds + nanosends / 1_000_000)
    }
}
