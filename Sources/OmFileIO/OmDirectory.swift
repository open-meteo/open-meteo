import Foundation
import OmTime

/// All mutable directory nodes are confined to the file system actor. A handle pins the
/// original descriptor for in-flight reads without retaining the inventory.
package final class OmLocalDirectory: Sendable {
    let fd: FileHandle?
    let inode: UInt64
    let reopenFile: @Sendable (OmLocalFile) async throws -> OmLocalFile?

    init(fd: FileHandle?, inode: UInt64, reopen: @escaping @Sendable (OmLocalFile) async throws -> OmLocalFile?) {
        self.fd = fd
        self.inode = inode
        self.reopenFile = reopen
        if fd != nil { OmFileSystemMetrics.fileLocalDirectoriesOpen.add(1, ordering: .relaxed) }
    }

    deinit {
        if fd != nil { OmFileSystemMetrics.fileLocalDirectoriesOpen.add(-1, ordering: .relaxed) }
    }
}

/// A payload type describes the contents. Listing a directory does not load them.
package struct OmFileEntry<Payload>: Sendable {
    package internal(set) var local: (file: OmLocalFile, directory: OmLocalDirectory)?
    package internal(set) var remote: OmRemoteFileWithContext?

    package var name: String { local?.file.name ?? remote?.file.objectName ?? "" }

    package func typed<T>() -> OmFileEntry<T> { OmFileEntry<T>(local: local, remote: remote) }

    package func withLocal<R>(_ fn: (Payload) async throws -> R) async throws -> R? where Payload: OmFilePayload {
        guard let local else { return nil }
        return try await local.file.withRetry(in: local.directory) { file in
            try await fn(file.getPayload(ofType: Payload.self, in: local.directory))
        }
    }

    package func with<R>(_ fn: (Payload) async throws -> R) async throws -> R? where Payload: OmFilePayload {
        if let result = try await withLocal(fn) { return result }
        return try await remote?.with(fn: fn)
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
    /// Parse once per lookup. A nil key rejects the name, a nil entry is a valid empty slot.
    associatedtype FileKey = Never
    func fileKey(_ name: String) -> FileKey?
    func getFile(for key: FileKey) -> OmFileEntry<Void>?
    func setFile(_ file: OmFileEntry<Void>?, for key: FileKey)
    func eachFile(_ visit: (OmFileEntry<Void>) -> Void)
    func finishChanges()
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

    func finishChanges() {}
}

package extension OmDirectory where FileKey == Never {
    func fileKey(_ name: String) -> Never? { nil }
    func getFile(for key: Never) -> OmFileEntry<Void>? {}
    func setFile(_ file: OmFileEntry<Void>?, for key: Never) {}
}
