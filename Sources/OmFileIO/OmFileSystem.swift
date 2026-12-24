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

/// One actor confines two independent inventories. They share a typed layout,
/// but no directory, file, refresh deadline, or eviction state.
///
///     OmFileSystem
///       localRoot  -> directories -> OmLocalFile -> descriptor and payload
///       remoteRoot -> directories -> OmRemoteFileWithContext -> OmRemoteFile
///       server     -> S3ServerHealth (shared by remote files)
///
/// Readers retain snapshots outside the actor. Each local file pins its directory
/// descriptor across replacement. Neither kind of file retains the tree.
package actor OmFileSystem<Root: OmDirectory> {
    package nonisolated let server: S3ServerHealth?
    let logger = Logger(label: "OmFileSystemManager")
    lazy var warnings = OmDirectoryWarnings(logger: logger)
    package let localRoot: Root
    package private(set) lazy var remoteRoot: Root? = {
        guard server != nil else { return nil }
        let root = Root(prefix: "")
        root.state.remote = OmRemoteListing()
        return root
    }()

    package init(paths: [String: String], server: S3ServerHealth? = nil) throws {
        let root = Root(prefix: "")
        for (name, path) in paths {
            let fd = try FileHandle.openDirectory(path: path)
            guard let node: (any OmDirectory) = name.isEmpty ? root : root.child(name, create: true) else {
                logger.warning("Ignoring unmapped mount \(name)/")
                continue
            }
            node.attachLocal(fd, inode: 0)
        }
        self.localRoot = root
        self.server = server
    }

    package func refresh(_ node: any OmDirectory, _ now: Timestamp) async throws {
        if node.state.local != nil {
            node.state.lastLocalAccess = now
            if node.state.lastScan?.olderThan(seconds: OmFileSystemIntervals.revalidateOnAccessInterval, now: now) != false {
                try node.scan(now: now, warnings: warnings)
            }
        }
        if let remote = node.state.remote {
            remote.lastAccess = now
            if remote.lastValidated?.olderThan(seconds: 600, now: now) != false {
                try await updateRemote(node)
            }
        }
    }

    /// HTTP listing and streaming use the same child and file slots as typed reads.
    func directory(_ prefix: Substring, remote: Bool, refresh: Bool = true) async throws -> (any OmDirectory)? {
        let now = Timestamp.now()
        guard let root = remote ? remoteRoot : localRoot else { return nil }
        var node: any OmDirectory = root
        var path = prefix
        if refresh { try await self.refresh(node, now) }
        while !path.isEmpty {
            guard let slash = path.firstIndex(of: "/"), slash != path.startIndex,
                  let child = node.child(String(path[..<slash])), child.state.present else { return nil }
            node = child
            if refresh { try await self.refresh(node, now) }
            path = path[path.index(after: slash)...]
        }
        return node
    }

    func file(at path: String, remote: Bool, refresh: Bool = true) async throws -> OmFileEntry<Void>? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        return try await directory(path[..<start], remote: remote, refresh: refresh)?.getFile(String(path[start...]))
    }

    // Avoid a forwarding async frame on every local read.
    @inline(__always)
    nonisolated(nonsending) func withRetry<R>(_ file: OmLocalFile?, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        guard let file else { return nil }
        return try await file.withRetry(reopen: { try await self.reopen(file) }, fn)
    }

    package nonisolated func with<Payload: OmFilePayload, R>(_ entry: OmFileEntry<Payload>?, _ fn: (Payload) async throws -> R) async throws -> R? {
        switch entry {
        case .local(let file):
            return try await withRetry(file) { try await fn($0.getPayload(ofType: Payload.self)) }
        case .remote(let cloud):
            return try await cloud.with(fn: fn)
        case nil:
            return nil
        }
    }

    /// Resolve the remote path only if the local open or retry missed.
    package nonisolated func withFile<Payload: OmFilePayload, R>(lookup: (_ remote: Bool) async throws -> OmFileEntry<Payload>?,
                                                               _ fn: (Payload) async throws -> R) async throws -> R? {
        if let result = try await with(lookup(false), fn) { return result }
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

    package func listObjectsXML(path: String, localOnly: Bool) async throws -> String {
        let local = try await directory(path[...], remote: false)
        let cloud = localOnly || server == nil ? nil : try await directory(path[...], remote: true)
        if let local { return await local.listObjectsXML(merging: cloud, logger: logger) }
        if let cloud { return await cloud.listObjectsXML(merging: nil, logger: logger) }
        return S3List.Listing(prefix: path, fileCount: 0, merging: nil, logger: logger).finish()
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
