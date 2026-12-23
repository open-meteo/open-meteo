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
package struct OmFileEntry<Payload>: Sendable {
    package internal(set) var local: OmLocalFile?
    package internal(set) var remote: OmRemoteFileWithContext?

    package var name: String { local?.name ?? remote?.file.objectName ?? "" }

    package func typed<T>() -> OmFileEntry<T> { OmFileEntry<T>(local: local, remote: remote) }
}

/// Nodes retain their identity across asynchronous listings. Each layout
/// owns its typed entries and shares the same traversal API with path lookups.
package protocol OmDirectory: AnyObject, SendableMetatype {
    init(prefix: String)
    var state: OmDirectoryState { get set }
    func child(_ name: String, create: Bool) -> (any OmDirectory)?
    func eachChild(_ visit: (any OmDirectory) -> Void)
    func prune()
    /// Parse once per lookup. A nil key rejects the name, a nil entry is a valid empty slot.
    associatedtype FileKey = Never
    func fileKey(_ name: String) -> FileKey?
    func getFile(for key: FileKey) -> OmFileEntry<Void>?
    func setFile(_ file: OmFileEntry<Void>?, for key: FileKey)
    func eachFile(_ visit: (OmFileEntry<Void>) -> Void)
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
    package mutating func ready(_ now: Timestamp, remote includeRemote: Bool) -> Bool {
        if local != nil {
            lastLocalAccess = now
            guard let scan = lastScan, !scan.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) else { return false }
        }
        if includeRemote, let remote = remote {
            remote.lastAccess = now
            guard let scan = remote.lastValidated, !scan.olderThan(seconds: 600, now: now) else { return false }
        }
        return true
    }

    package var present: Bool { local != nil || remote != nil }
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
    nonisolated(nonsending) func contents(localOnly: Bool, logger: Logger) async -> (directories: Set<String>, files: [String: (lastModified: Timestamp, size: Int64)]) {
        var directories = Set<String>()
        eachChild { child in
            if child.state.local != nil || (!localOnly && child.state.remote != nil) {
                directories.insert(child.state.name)
            }
        }
        var files = [String: (lastModified: Timestamp, size: Int64)]()
        // Only entries that need an actor call must survive a suspension.
        var pending = [OmFileEntry<Void>]()
        eachFile { entry in
            if let disk = entry.local, let metadata = disk.metadata {
                files[disk.name] = (metadata.modificationTimestamp, metadata.size)
            } else if entry.local != nil || (!localOnly && entry.remote != nil) {
                pending.append(entry)
            }
        }
        files.reserveCapacity(files.count + pending.count)
        for entry in pending {
            if let disk = entry.local {
                do {
                    if let metadata = try await withRetry(disk, { try await $0.getMetadata() }) {
                        files[entry.name] = (metadata.modificationTimestamp, metadata.size)
                        continue
                    }
                } catch {
                    logger.warning("Could not stat \(state.prefix)\(entry.name): \(error)")
                }
            }
            if !localOnly, let cloud = entry.remote {
                files[entry.name] = await cloud.file.listingMetadata
            }
        }
        return (directories, files)
    }

    /// A listing already holds its directory. Recheck the current entry here
    /// after a stale read without walking the tree from the root.
    nonisolated(nonsending) func withRetry<R>(_ file: OmLocalFile, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        try await file.withRetry(reopen: { try self.reopen(file) }, fn)
    }

    func reopen(_ stale: OmLocalFile) throws -> OmLocalFile? {
        guard let key = fileKey(stale.name), var entry = getFile(for: key), let disk = entry.local else { return nil }
        guard disk === stale else { return disk }
        let handle = try stale.directory.fd.openRelative(path: stale.name, mode: .fileReadOnly)
        entry.local = OmLocalFile(directory: stale.directory, name: stale.name, inode: stale.inode, fd: handle)
        setFile(entry, for: key)
        return entry.local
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

    func eachFile(_ visit: (OmFileEntry<Void>) -> Void) {}
}

package extension OmDirectory where FileKey == Never {
    func fileKey(_ name: String) -> Never? { nil }
    func getFile(for key: Never) -> OmFileEntry<Void>? {}
    func setFile(_ file: OmFileEntry<Void>?, for key: Never) {}
}
