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

/// A tree stores only handles from its own backend. Payloads are resolved on demand.
package protocol OmStoredFile: AnyObject, Sendable {
    associatedtype State: OmDirectoryState
    static func refresh<L, R>(_ node: any OmDirectory<Self>, in system: isolated OmFileSystem<L, R>, now: Timestamp) async throws
    nonisolated func with<L, R, Payload: OmFilePayload, Result>(in system: OmFileSystem<L, R>, _ fn: (Payload) async throws -> Result) async throws -> Result?
    nonisolated(nonsending) func appendXML(to listing: inout S3List.Listing, in directory: any OmDirectory<Self>) async
}

/// Nodes retain their identity across asynchronous listings. Each layout
/// owns its typed entries and shares the same traversal API with path lookups.
package protocol OmDirectory<File>: AnyObject, SendableMetatype {
    init(prefix: String)
    associatedtype File: OmStoredFile
    var state: File.State { get set }
    func child(_ name: String, create: Bool) -> (any OmDirectory<File>)?
    func eachChild(_ visit: (any OmDirectory<File>) -> Void)
    func prune()
    /// Serialize the current directory without refreshing or resolving its path again.
    nonisolated(nonsending) func listObjectsXML(merging remote: (any OmDirectory<OmRemoteFile>)?, logger: Logger) async -> String
    /// Parse once per lookup. A nil key rejects the name, a nil entry is a valid empty slot.
    associatedtype FileKey: Hashable, Sendable
    func fileKey(_ name: String) -> FileKey?
    func getFile(for key: FileKey) -> File?
    func setFile(_ file: File?, for key: FileKey)
    func eachFile(_ visit: (FileKey, File) -> Void)
}

package protocol OmDirectoryState {
    init(prefix: String)
    var prefix: String { get }
    var name: String { get }
    var present: Bool { get }
    mutating func ready(_ now: Timestamp) -> Bool
}

private func directoryName(_ prefix: String) -> String {
    let path = prefix.dropLast()
    return String(path.suffix(from: path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex))
}

package struct OmLocalState: OmDirectoryState {
    package let prefix: String
    package let name: String
    var local: OmLocalDirectory?
    var lastScan: Timestamp?
    var lastLocalAccess: Timestamp?
    var lastRelease = Timestamp(0)

    package init(prefix: String) {
        self.prefix = prefix
        name = directoryName(prefix)
    }

    package var present: Bool { local != nil }

    package mutating func ready(_ now: Timestamp) -> Bool {
        guard present else { return true }
        lastLocalAccess = now
        return lastScan?.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) == false
    }
}

package struct OmRemoteState: OmDirectoryState {
    package let prefix: String
    package let name: String
    var remote: OmRemoteListing?

    package init(prefix: String) {
        self.prefix = prefix
        name = directoryName(prefix)
    }

    package var present: Bool { remote != nil }

    package func ready(_ now: Timestamp) -> Bool {
        guard let remote else { return true }
        remote.lastAccess = now
        return remote.lastValidated?.olderThan(seconds: 600, now: now) == false
    }
}

/// Replacing this state detaches an in-flight listing from its old S3 prefix.
final class OmRemoteListing {
    var lastValidated: Timestamp?
    var lastAccess: Timestamp?
    var waiters: [CheckedContinuation<Void, Error>]?

    init() { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(1, ordering: .relaxed) }
    deinit { OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(-1, ordering: .relaxed) }
}

extension OmDirectory where File == OmLocalFile {
    func attachLocal(_ fd: FileHandle, inode: UInt64) {
        if state.present {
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
        guard let key = fileKey(stale.name), let disk = getFile(for: key) else { return nil }
        guard disk === stale else { return disk }
        let handle = try stale.directory.fd.openRelative(path: stale.name, mode: .fileReadOnly)
        let fresh = OmLocalFile(directory: stale.directory, name: stale.name, inode: stale.inode, fd: handle)
        setFile(fresh, for: key)
        return fresh
    }

}

package extension OmDirectory {
    func child(_ name: String) -> (any OmDirectory<File>)? {
        child(name, create: false)
    }

    func child(_ name: String, create: Bool) -> (any OmDirectory<File>)? {
        nil
    }

    func eachChild(_ visit: (any OmDirectory<File>) -> Void) {}

    func prune() {}

    func getFile(_ name: String) -> File? {
        guard let key = fileKey(name) else { return nil }
        return getFile(for: key)
    }
}
