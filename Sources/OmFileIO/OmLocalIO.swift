import Foundation
import OmFileFormat

#if os(Linux)
import Glibc
#else
import Darwin
#endif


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

package extension FileHandle {
    static func isCacheableName(_ name: String) -> Bool {
        !name.hasPrefix(".") && !name.hasSuffix("~") && name != "cache.bin" && name != "cache_file_meta.bin"
    }

    /// Enumerate just this descriptor. The caller owns all directory and file state.
    func scanDirectory(_ visit: (String, UInt64, Bool) -> Void) throws {
        let copy = dup(fileDescriptor)
        guard copy >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard let dir = fdopendir(copy) else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            #if os(Linux)
            _ = Glibc.close(copy)
            #else
            _ = Darwin.close(copy)
            #endif
            throw error
        }
        defer { closedir(dir) }
        // dup() shares the same open file description (and directory offset),
        // so a previous scan may leave this stream at EOF. Always rewind.
        rewinddir(dir)

        while true {
            errno = 0
            guard let entry = readdir(dir) else {
                if errno != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                break
            }
            let name = withUnsafeBytes(of: entry.pointee.d_name) {
                String(cString: $0.assumingMemoryBound(to: CChar.self).baseAddress!)
            }
            guard Self.isCacheableName(name) else { continue }
            var entryInode = UInt64(entry.pointee.d_ino)
            var isDirectory = entry.pointee.d_type == DT_DIR
            if entry.pointee.d_type == DT_LNK || entry.pointee.d_type == DT_UNKNOWN {
                // Resolve the type and track the target inode, including for
                // symlinks reported as unknown, so target replacement invalidates the cache.
                guard let target = self.fileStats(at: &entry.pointee.d_name.0) else { continue }
                isDirectory = (mode_t(target.st_mode) & S_IFMT) == S_IFDIR
                entryInode = UInt64(target.st_ino)
            }
            visit(name, entryInode, isDirectory)
        }
    }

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

    static func openDirectory(path: UnsafePointer<CChar>) throws -> FileHandle {
        var fd: Int32 = -1
        repeat {
            fd = open(path, OFlags.pathReadOnly.flags)
        } while fd == -1 && errno == EINTR
        guard fd != -1 else {
            let error = String(cString: strerror(errno))
            throw FileSystemCacheError.cannotOpenFile(name: String(cString: path), errno: errno, error: error)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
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

public enum FileSystemCacheError: Error {
    case cannotOpenFile(name: String, errno: Int32, error: String)
}
