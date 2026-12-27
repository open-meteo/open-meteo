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
///       remoteRoot -> directories -> OmRemoteFile
///       server     -> S3ServerHealth (shared by remote files)
///
/// Readers retain snapshots outside the actor. Each local file pins its directory
/// descriptor across replacement. Neither kind of file retains the tree.
package actor OmFileSystem<LocalRoot: OmDirectory<OmLocalFile>, RemoteRoot: OmDirectory<OmRemoteFile>> {
    package nonisolated let server: S3ServerHealth?
    let logger = Logger(label: "OmFileSystemManager")
    lazy var warnings = OmDirectoryWarnings(logger: logger)
    package let localRoot: LocalRoot
    package private(set) lazy var remoteRoot: RemoteRoot? = {
        guard server != nil else { return nil }
        let root = RemoteRoot(prefix: "")
        root.state.remote = OmRemoteListing()
        return root
    }()

    package init(paths: [String: String], server: S3ServerHealth? = nil) throws {
        let root = LocalRoot(prefix: "")
        for (name, path) in paths {
            let fd = try FileHandle.openDirectory(path: path)
            guard let node: (any OmDirectory<OmLocalFile>) = name.isEmpty ? root : root.child(name, create: true) else {
                logger.warning("Ignoring unmapped mount \(name)/")
                continue
            }
            node.attachLocal(fd, inode: 0)
        }
        self.localRoot = root
        self.server = server
    }

    package func refresh<File: OmStoredFile>(_ node: any OmDirectory<File>, _ now: Timestamp) async throws {
        if !node.state.ready(now) {
            try await File.refresh(node, in: self, now: now)
        }
    }

    /// HTTP listing and streaming use the same child and file slots as typed reads.
    func directory<File: OmStoredFile>(_ prefix: Substring, in root: (any OmDirectory<File>)?, refresh: Bool = true) async throws -> (any OmDirectory<File>)? {
        let now = Timestamp.now()
        guard var node = root else { return nil }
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

    func localFile(at path: String, refresh: Bool = true) async throws -> OmLocalFile? {
        try await file(at: path, in: localRoot, refresh: refresh)
    }

    func remoteFile(at path: String, refresh: Bool = true) async throws -> OmRemoteFile? {
        try await file(at: path, in: remoteRoot, refresh: refresh)
    }

    private func file<File: OmStoredFile>(at path: String, in root: (any OmDirectory<File>)?, refresh: Bool) async throws -> File? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasSuffix("/") else { return nil }
        let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        return try await directory(path[..<start], in: root, refresh: refresh)?.getFile(String(path[start...]))
    }

    // Avoid a forwarding async frame on every local read.
    @inline(__always)
    nonisolated(nonsending) func withRetry<R>(_ file: OmLocalFile?, _ fn: (OmLocalFile) async throws -> R) async throws -> R? {
        guard let file else { return nil }
        return try await file.withRetry(reopen: { try await self.reopen(file) }, fn)
    }

    /// Resolve the remote path only if the local open or retry missed.
    package nonisolated func withFile<Payload: OmFilePayload, R>(
        local: (isolated OmFileSystem) async throws -> OmLocalFile?,
        remote: (isolated OmFileSystem) async throws -> OmRemoteFile?,
        _ fn: (Payload) async throws -> R
    ) async throws -> R? {
        if let result = try await local(self)?.with(in: self, fn) { return result }
        guard server != nil else { return nil }
        return try await remote(self)?.with(in: self, fn)
    }

    /// Only fall back to S3 after a local miss. Optional nil from a successful
    /// callback is still a successful result.
    package nonisolated func withFile<R>(at path: String, localOnly: Bool = false,
                                 local: (OmLocalFile) async throws -> R,
                                 remote: (OmRemoteFileWithContext) async throws -> R?) async throws -> R? {
        if let result = try await withRetry(localFile(at: path), local) {
            return result
        }
        guard !localOnly, let server, let cloud = try await remoteFile(at: path) else { return nil }
        return try await remote(OmRemoteFileWithContext(file: cloud, context: server))
    }

    package func listObjectsXML(path: String, localOnly: Bool) async throws -> String {
        let local = try await directory(path[...], in: localRoot)
        let cloud = localOnly || server == nil ? nil : try await directory(path[...], in: remoteRoot)
        if let local { return await local.listObjectsXML(merging: cloud, logger: logger) }
        if let cloud { return await cloud.listObjectsXML(merging: nil, logger: logger) }
        return S3List.Listing(prefix: path, fileCount: 0, merging: nil, logger: logger).finish()
    }

    package nonisolated func with<R, Key: OmFileManagable>(file: Key, fn: (Key.Payload) async throws -> R) async throws -> R? {
        let path = file.getRelativeFilePathWithData()
        return try await withFile(local: { try await $0.localFile(at: path) },
                                  remote: { try await $0.remoteFile(at: path) }, fn)
    }

    package nonisolated func get<Key: OmFileManagable>(file: Key) async throws -> Key.Payload? {
        try await with(file: file) { $0 }
    }
}
