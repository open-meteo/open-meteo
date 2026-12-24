import Foundation
import Logging
import OmTime

/// All mutable directory nodes are confined to the file system actor. A handle pins the
/// original descriptor for in-flight reads without retaining the inventory.
final class OmLocalDirectory: Sendable {
    let fd: FileHandle
    let inode: UInt64
    let prefix: String

    init(fd: FileHandle, inode: UInt64, prefix: String) {
        self.fd = fd
        self.inode = inode
        self.prefix = prefix
        OmFileSystemMetrics.fileLocalDirectoriesOpen.add(1, ordering: .relaxed)
    }

    deinit {
        OmFileSystemMetrics.fileLocalDirectoriesOpen.add(-1, ordering: .relaxed)
    }
}

/// A payload type describes the contents. Listing a directory does not load them.
package enum OmFileEntry<Payload>: Sendable {
    case local(OmLocalFile)
    case remote(OmRemoteFileWithContext)

    package var local: OmLocalFile? {
        guard case .local(let file) = self else { return nil }
        return file
    }

    package var remote: OmRemoteFileWithContext? {
        guard case .remote(let file) = self else { return nil }
        return file
    }

    package var name: String {
        switch self {
        case .local(let file): file.name
        case .remote(let cloud): cloud.file.objectName
        }
    }

    package func typed<T>() -> OmFileEntry<T> {
        switch self {
        case .local(let file): .local(file)
        case .remote(let file): .remote(file)
        }
    }
}

/// Nodes retain their identity across asynchronous listings. Each layout
/// owns its typed entries and shares the same traversal API with path lookups.
package protocol OmDirectory: AnyObject, SendableMetatype {
    init(prefix: String)
    var state: OmDirectoryState { get set }
    func child(_ name: String, create: Bool) -> (any OmDirectory)?
    func eachChild(_ visit: (any OmDirectory) -> Void)
    func prune()
    /// Serialize the current directory without refreshing or resolving its path again.
    nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory)?, logger: Logger) async -> String
    /// Parse once per lookup. A nil key rejects the name, a nil entry is a valid empty slot.
    associatedtype FileKey: Hashable, Sendable
    func fileKey(_ name: String) -> FileKey?
    func getFile(for key: FileKey) -> OmFileEntry<Void>?
    func setFile(_ file: OmFileEntry<Void>?, for key: FileKey)
    func eachFile(_ visit: (FileKey, OmFileEntry<Void>) -> Void)
}

/// Refresh state shared by all typed directory layouts.
package struct OmDirectoryState {
    package let prefix: String
    let name: String
    var local: OmLocalDirectory?
    var lastScan: Timestamp?
    var lastLocalAccess: Timestamp?
    var lastRelease = Timestamp(0)
    var remote: OmRemoteListing?

    package init(prefix: String) {
        self.prefix = prefix
        let path = prefix.dropLast()
        self.name = String(path.suffix(from: path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex))
    }

    /// Check and touch the directory in place so a cache hit never copies the full state.
    package mutating func ready(_ now: Timestamp) -> Bool {
        if local != nil {
            lastLocalAccess = now
            guard let scan = lastScan, !scan.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) else { return false }
        }
        if let remote {
            remote.lastAccess = now
            guard let scan = remote.lastValidated, !scan.olderThan(seconds: 600, now: now) else { return false }
        }
        return true
    }

    package var hasLocal: Bool { local != nil }
    package var present: Bool { hasLocal || remote != nil }
}

/// Replacing this state detaches an in-flight listing from its old S3 prefix.
final class OmRemoteListing {
    var lastValidated: Timestamp?
    var lastAccess: Timestamp?
    var waiters: [CheckedContinuation<Void, Error>]?

    init() { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(1, ordering: .relaxed) }
    deinit { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(-1, ordering: .relaxed) }
}

extension OmDirectory {
    func attachLocal(_ fd: FileHandle, inode: UInt64) {
        if state.hasLocal {
            removeContentsLocal(keepDirectory: false)
        }
        state.local = OmLocalDirectory(fd: fd, inode: inode, prefix: state.prefix)
    }

    /// A listing already holds its directory. Recheck the current entry here
    /// after a stale read without walking the tree from the root.
    nonisolated(nonsending) func withRetry<R>(_ file: OmLocalFile, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        try await file.withRetry(reopen: { try self.reopen(file) }, fn)
    }

    func reopen(_ stale: OmLocalFile) throws -> OmLocalFile? {
        guard let key = fileKey(stale.name), let entry = getFile(for: key), let disk = entry.local else { return nil }
        guard disk === stale else { return disk }
        let handle = try stale.directory.fd.openRelative(path: stale.name, mode: .fileReadOnly)
        let fresh = OmLocalFile(directory: stale.directory, name: stale.name, inode: stale.inode, fd: handle)
        setFile(.local(fresh), for: key)
        return fresh
    }

}

package extension OmDirectory {
    func child(_ name: String) -> (any OmDirectory)? {
        child(name, create: false)
    }

    func child(_ name: String, create: Bool) -> (any OmDirectory)? {
        nil
    }

    func eachChild(_ visit: (any OmDirectory) -> Void) {}

    func prune() {}

    func getFile(_ name: String) -> OmFileEntry<Void>? {
        guard let key = fileKey(name) else { return nil }
        return getFile(for: key)
    }
}
