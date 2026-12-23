import Foundation
import Logging
import OmTime

enum OmFileSystemIntervals {
    static let revalidateOnAccessInterval = 10
    static let revalidateBackgroundInterval = 5
    static let revalidateBackgroundIgnoreInterval = 60
    static let revalidateBackgroundEjectInterval = 600
    static let releaseIdleFileInterval = 300
    static let releaseCheckInterval = 60
}

/// Owns one tree for all local mounts and S3 listings. Refreshes reconcile
/// both sources in place while readers retain snapshots of individual entries.
///
/// ```text
/// OmFileSystem
/// ├── server: S3ServerHealth?
/// └── root: Root
///     ├── child directories (same structure recursively)
///     ├── state: OmDirectoryState
///     │   ├── local: OmLocalDirectory?       (directory descriptor, inode, prefix)
///     │   └── remote: OmRemoteListing?       (refresh timestamps and waiters)
///     └── file entries: OmFileEntry<Payload>
///         ├── local: OmLocalFile?
///         │   ├── directory: OmLocalDirectory (shared with the directory state)
///         │   └── file descriptor, metadata and payload when loaded
///         └── remote: OmRemoteFileWithContext?
///             ├── file: OmRemoteFile          (S3 key, version and cached payload)
///             └── context: S3ServerHealth     (shared with the filesystem)
/// ```
///
/// Copying an entry retains its file actors without loading the payload. A local
/// file keeps its original directory descriptor alive across replacement or
/// eviction. Neither the directory handle nor the file actors retain the tree.
package actor OmFileSystem<Root: OmDirectory> {
    package nonisolated let server: S3ServerHealth?
    let logger = Logger(label: "OmFileSystemManager")
    private var mounts: [String: FileHandle]
    /// Share warnings across local and S3 scans, even after directory eviction.
    var warnedUnmappedNames = [String: Set<UnmappedName>]()

    struct UnmappedName: Hashable {
        let name: String
        let isDirectory: Bool
    }
    package private(set) lazy var root: Root = makeRoot()

    package init(paths: [String: String], server: S3ServerHealth? = nil) throws {
        mounts = try paths.mapValues { try FileHandle.openDirectory(path: $0) }
        self.server = server
    }

    private func makeRoot() -> Root {
        let root = Root(prefix: "")
        if server != nil { root.state.remote = OmRemoteListing() }
        for (name, fd) in mounts {
            guard let node: (any OmDirectory) = name.isEmpty ? root : root.child(name, create: true) else {
                logger.warning("Ignoring unmapped mount \(name)/")
                continue
            }
            attach(fd, inode: 0, to: node)
        }
        mounts.removeAll()
        return root
    }

    func attach(_ fd: FileHandle, inode: UInt64, to node: any OmDirectory) {
        node.state.local = OmLocalDirectory(fd: fd, inode: inode, prefix: node.state.prefix)
    }

    package func ready(_ node: some OmDirectory, _ now: Timestamp, remote includeRemote: Bool) -> Bool {
        if node.state.local != nil {
            node.state.lastLocalAccess = now
            guard let scan = node.state.lastScan, !scan.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) else { return false }
        }
        if includeRemote, let remote = node.state.remote {
            remote.lastAccess = now
            guard let scan = remote.lastValidated, !scan.olderThan(seconds: 600, now: now) else { return false }
        }
        return true
    }

    package func refresh(_ node: any OmDirectory, _ now: Timestamp, remote includeRemote: Bool) async throws {
        if node.state.local != nil {
            node.state.lastLocalAccess = now
            if node.state.lastScan?.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) != false {
                try scan(node, now: now)
            }
        }
        if includeRemote, let remote = node.state.remote {
            remote.lastAccess = now
            if remote.lastValidated?.olderThan(seconds: 600, now: now) != false {
                try await updateRemote(node)
            }
        }
    }

    /// HTTP listing and streaming use the same child and file slots as typed reads.
    func directory(_ prefix: Substring, remote: Bool, refresh: Bool = true) async throws -> (any OmDirectory)? {
        let now = Timestamp.now()
        var node: any OmDirectory = root
        var path = prefix
        if refresh { try await self.refresh(node, now, remote: remote) }
        while !path.isEmpty {
            guard let slash = path.firstIndex(of: "/"), slash != path.startIndex,
                  let child = node.child(String(path[..<slash])), child.state.present else { return nil }
            node = child
            if refresh { try await self.refresh(node, now, remote: remote) }
            path = path[path.index(after: slash)...]
        }
        return node
    }

    func file(at path: String, remote: Bool, refresh: Bool = true) async throws -> OmFileEntry<Void>? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        return try await directory(path[..<start], remote: remote, refresh: refresh)?.getFile(String(path[start...]))
    }

    /// Retry the operation once on a freshly opened file after ESTALE/EIO. Missing files
    /// return nil so the caller can try remote storage; other errors propagate.
    /// The callback may run twice. Use it to prepare a stream, never to write its body.
    nonisolated(nonsending) func withRetry<R>(_ file: OmLocalFile?, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        guard let file else { return nil }
        do {
            do {
                return try await fn(file)
            } catch where error.isStaleFileRead {
                guard let fresh = try await reopen(file) else { return nil }
                return try await fn(fresh)
            }
        } catch FileSystemCacheError.cannotOpenFile(_, ENOENT, _) {
            return nil
        }
    }

    package nonisolated func with<Payload: OmFilePayload, R>(_ entry: OmFileEntry<Payload>?, localOnly: Bool = false, _ fn: (Payload) async throws -> R) async throws -> R? {
        if let result = try await withRetry(entry?.local, { file in
            try await fn(file.getPayload(ofType: Payload.self))
        }) { return result }
        guard !localOnly else { return nil }
        return try await entry?.remote?.with(fn: fn)
    }

    /// A local lookup can contain cached S3 entries. Resolve them only after a
    /// local miss and a second lookup that validates the remote listing.
    package nonisolated func withFile<Payload: OmFilePayload, R>(lookup: (_ remote: Bool) async throws -> OmFileEntry<Payload>?,
                                                               _ fn: (Payload) async throws -> R) async throws -> R? {
        if let result = try await with(lookup(false), localOnly: true, fn) { return result }
        guard server != nil else { return nil }
        return try await lookup(true)?.remote?.with(fn: fn)
    }

    /// Only fall back to S3 after a local miss. Optional nil from a successful
    /// callback is still a successful result.
    package nonisolated func withFile<R>(at path: String, localOnly: Bool = false,
                                 local: (OmLocalFile) async throws -> R,
                                 remote: (OmRemoteFileWithContext) async throws -> R?) async throws -> R? {
        if let result = try await withRetry(file(at: path, remote: false)?.local, local) {
            return result
        }
        guard !localOnly, server != nil, let cloud = try await file(at: path, remote: true)?.remote else { return nil }
        return try await remote(cloud)
    }

    package func getDirectoryContents(path: String, localOnly: Bool) async throws -> (directories: Set<String>, files: [String: (lastModified: Timestamp, size: Int64)]) {
        guard let node = try await directory(path[...], remote: !localOnly) else { return ([], [:]) }
        var directories = Set<String>()
        node.eachChild { child in
            if child.state.local != nil || (!localOnly && child.state.remote != nil) {
                directories.insert(child.state.name)
            }
        }
        // Pin only this response's candidates while metadata reads suspend.
        var entries = [OmFileEntry<Void>]()
        node.eachFile { entries.append($0) }
        var files = [String: (lastModified: Timestamp, size: Int64)](minimumCapacity: entries.count)
        for entry in entries {
            if let disk = entry.local {
                do {
                    if let metadata = try await withRetry(disk, { try await $0.getMetadata() }) {
                        files[entry.name] = (metadata.modificationTimestamp, metadata.size)
                        continue
                    }
                } catch {
                    logger.warning("Could not stat \(path)\(entry.name): \(error)")
                }
            }
            if !localOnly, let cloud = entry.remote {
                files[entry.name] = await cloud.file.listingMetadata
            }
        }
        return (directories, files)
    }

    package nonisolated func with<R, Key: OmFileManagable>(file: Key, fn: (Key.Payload) async throws -> R) async throws -> R? {
        let path = file.getRelativeFilePathWithData()
        return try await withFile(lookup: { remote in
            try await self.file(at: path, remote: remote)?.typed()
        }, fn)
    }

    package nonisolated func get<Key: OmFileManagable>(file: Key) async throws -> Key.Payload? {
        try await with(file: file) { $0 }
    }
}
