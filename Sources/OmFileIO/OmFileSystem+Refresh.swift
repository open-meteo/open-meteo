import Dispatch
import Foundation
import Logging
import OmTime

extension OmFileSystem {
    /// Publication is targeted so that unrelated names remain invisible until the next scan.
    package func publishedFile(at path: Substring) {
        var node: any OmDirectory = root
        var remaining = path
        while let slash = remaining.firstIndex(of: "/") {
            guard let child = node.child(String(remaining[..<slash])), child.state.local != nil else {
                node.state.lastScan = nil
                return
            }
            node = child
            remaining = remaining[remaining.index(after: slash)...]
        }
        node.publish(String(remaining), warnings: warnings)
    }

    func reopen(_ stale: OmLocalFile) async throws -> OmLocalFile? {
        guard let node = try await directory(stale.directory.prefix[...], remote: false, refresh: false) else { return nil }
        return try node.reopen(stale)
    }

    package func backgroundTaskLocal(now: Timestamp = .now()) async {
        let start = DispatchTime.now()
        await refreshLocal(root, now: now)
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Local file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }

    private func refreshLocal(_ node: some OmDirectory, now: Timestamp) async {
        if let local = node.state.local {
            guard let accessed = node.state.lastLocalAccess else { return }
            if accessed.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundEjectInterval, now: now) {
                node.removeContentsLocal(keepDirectory: true)
                return
            }
            let checkIdleFiles = node.state.lastRelease.olderThan(seconds: OmFileSystemIntervals.releaseCheckInterval, now: now)
            if checkIdleFiles {
                node.state.lastRelease = now
                var candidates = [OmLocalFile]()
                node.eachFile { _, entry in
                    if let disk = entry.local, disk.isIdle(at: now) { candidates.append(disk) }
                }
                for file in candidates { await file.releaseIfIdle(now: now) }
            }
            guard node.state.local === local else { return }
            if accessed.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundIgnoreInterval, now: now) {
                // Idle parents still need to reach open files in their descendants.
                guard checkIdleFiles else { return }
            } else if node.state.lastScan?.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundInterval, now: now) != false {
                do { try node.scan(now: now, warnings: warnings) }
                catch { logger.warning("Cannot scan \(node.state.prefix): \(error)") }
            }
        }
        var children = [any OmDirectory]()
        node.eachChild { if $0.state.lastLocalAccess != nil { children.append($0) } }
        for child in children { await refreshLocal(child, now: now) }
    }

    package func backgroundTaskRemote(now: Timestamp = .now()) async {
        let start = DispatchTime.now()
        await refreshRemote(root, now: now)
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Remote S3 file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }

    private func refreshRemote(_ node: any OmDirectory, now: Timestamp) async {
        guard let state = node.state.remote, let access = state.lastAccess,
              !access.olderThan(seconds: 30 * 60, now: now) else { return }
        if state.lastValidated?.olderThan(seconds: 120, now: now) != false {
            do { try await updateRemote(node) }
            catch { logger.warning("Cannot refresh \(node.state.prefix): \(error)") }
        }
        var children = [any OmDirectory]()
        node.eachChild { if $0.state.remote?.lastAccess != nil { children.append($0) } }
        for child in children { await refreshRemote(child, now: now) }
    }

    /// Serialize listings for one prefix. Retiring a prefix severs its state before
    /// awaiting file retirement, so a late response cannot resurrect removed files.
    func updateRemote(_ node: any OmDirectory) async throws {
        guard let server, let state = node.state.remote else { return }
        if state.waiters != nil {
            OmFileSystemMetrics.fileRemoteDirectoryUpdateWaiting.add(1, ordering: .relaxed)
            defer { OmFileSystemMetrics.fileRemoteDirectoryUpdateWaiting.add(-1, ordering: .relaxed) }
            try await withCheckedThrowingContinuation { state.waiters?.append($0) }
            return
        }
        state.waiters = []
        OmFileSystemMetrics.fileRemoteDirectoryUpdatedTotal.add(1, ordering: .relaxed)
        OmFileSystemMetrics.fileRemoteDirectoryUpdateRunning.add(1, ordering: .relaxed)
        var result: Result<Void, Error> = .success(())
        defer {
            OmFileSystemMetrics.fileRemoteDirectoryUpdateRunning.add(-1, ordering: .relaxed)
            let waiting = state.waiters
            state.waiters = nil
            waiting?.forEach { $0.resume(with: result) }
        }
        do {
            let prefix = node.state.prefix
            let endpoint = try await server.getServerFor(hash: prefix.fnv1aHash64)
            // Foreground readers may be queued behind this listing.
            let listing = try await S3List.s3list(server: endpoint.uploadServer, client: server.client, logger: server.logger,
                                                  prefix: prefix, apikey: nil, deadLineHours: 30.0 / 3600, timeoutPerRequest: .seconds(10))
            guard node.state.remote === state else { return }
            let retired = await node.applyRemoteListing(listing, server: server, remote: state, warnings: warnings)
            for file in retired { await file.retire() }
        } catch {
            result = .failure(error)
            throw error
        }
    }
}

/// Confined to the filesystem actor and shared across scans, listings and directory evictions.
final class OmDirectoryWarnings {
    private enum UnmappedName: Hashable {
        case file(String)
        case directory(String)
    }

    private var names = [String: Set<UnmappedName>]()
    fileprivate let logger: Logger

    init(logger: Logger) {
        self.logger = logger
    }

    fileprivate func unmappedFile(_ name: String, prefix: String) {
        guard names[prefix, default: []].insert(.file(name)).inserted else { return }
        logger.warning("Ignoring unmapped file \(prefix)\(name)")
    }

    fileprivate func unmappedDirectory(_ name: String, prefix: String) {
        guard names[prefix, default: []].insert(.directory(name)).inserted else { return }
        logger.warning("Ignoring unmapped directory \(prefix)\(name)/")
    }
}

extension OmDirectory {
    private func mappedChild(_ name: String, warnings: OmDirectoryWarnings) -> (any OmDirectory)? {
        guard let child = child(name, create: true) else {
            warnings.unmappedDirectory(name, prefix: state.prefix)
            return nil
        }
        return child
    }

    private func lookup(_ name: String, warnings: OmDirectoryWarnings) -> (key: FileKey, entry: OmFileEntry<Void>?)? {
        guard let key = fileKey(name) else {
            warnings.unmappedFile(name, prefix: state.prefix)
            return nil
        }
        return (key, getFile(for: key))
    }

    /// A scan replaces only the local half of each entry. Reuse unchanged actors
    /// so their open descriptors and decoded payloads survive revalidation.
    func scan(now: Timestamp, warnings: OmDirectoryWarnings) throws {
        guard let local = state.local else { return }
        OmFileSystemMetrics.fileLocalDirectoryUpdatedTotal.add(1, ordering: .relaxed)
        var files = Set<FileKey>()
        var children = Set<String>()
        try local.fd.scanDirectory { name, inode, isDirectory in
            if isDirectory {
                guard let child = mappedChild(name, warnings: warnings) else { return }
                children.insert(name)
                if child.state.local?.inode == inode { return }
                do {
                    let handle = try local.fd.openRelative(path: name, mode: .pathReadOnly)
                    child.attachLocal(handle, inode: inode)
                    OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(1, ordering: .relaxed)
                } catch {
                    if !child.state.present { prune() }
                    warnings.logger.warning("Cannot open \(state.prefix)\(name): \(error)")
                }
            } else {
                guard let (key, existing) = lookup(name, warnings: warnings) else { return }
                files.insert(key)
                if existing?.local?.inode == inode { return }
                let disk = OmLocalFile(directory: local, name: name, inode: inode)
                setFile(.init(local: disk, remote: existing?.remote), for: key)
                OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
            }
        }
        removeContentsLocal(preserveFiles: files, preserveDirectories: children)
        state.lastScan = now
    }

    fileprivate func publish(_ name: String, warnings: OmDirectoryWarnings) {
        guard state.lastScan != nil, let local = state.local,
              FileHandle.isCacheableName(name), let (key, existing) = lookup(name, warnings: warnings) else { return }
        do {
            let handle = try local.fd.openRelative(path: name, mode: .fileReadOnly)
            let info = try handle.fileStats()
            let inode = UInt64(info.st_ino)
            guard existing?.local?.inode != inode else { return }
            let disk = OmLocalFile(directory: local, name: name, inode: inode, fd: handle, metadata: .init(info: info))
            setFile(.init(local: disk, remote: existing?.remote), for: key)
            OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
        } catch {
            // A concurrent rename can race publication. Rediscover it on access.
            state.lastScan = nil
        }
    }

    fileprivate nonisolated(nonsending) func applyRemoteListing(
        _ listing: (files: [S3List.ListV2File], directories: [String]),
        server: S3ServerHealth, remote: OmRemoteListing, warnings: OmDirectoryWarnings
    ) async -> [OmRemoteFile] {
        let prefix = state.prefix
        var files = Set<FileKey>(minimumCapacity: listing.files.count)
        var children = Set<String>(minimumCapacity: listing.directories.count)
        // Keep the previous membership and ranges consistent across actor hops.
        let prefixLength = prefix.count
        var additions = [(FileKey, OmRemoteFile)]()
        for object in listing.files {
            guard object.name.hasPrefix(prefix) else { continue }
            let name = String(object.name.dropFirst(prefixLength))
            guard !name.isEmpty, !name.contains("/") else { continue }
            guard let (key, entry) = lookup(name, warnings: warnings) else { continue }
            files.insert(key)
            if let existing = entry?.remote {
                await existing.file.updateFromDirectoryListing(context: server, contentLength: object.fileSize,
                                                              lastModified: object.modificationTime, eTag: object.eTag)
                guard state.remote === remote else { return [] }
            } else {
                let file = OmRemoteFile(directory: prefix, objectName: name, contentLength: object.fileSize,
                                        lastModified: object.modificationTime, eTag: object.eTag)
                additions.append((key, file))
            }
        }
        // Local entries may have changed while updating existing remote files.
        for (key, file) in additions {
            let cloud = OmRemoteFileWithContext(file: file, context: server)
            setFile(.init(local: getFile(for: key)?.local, remote: cloud), for: key)
        }
        if !additions.isEmpty {
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(additions.count, ordering: .relaxed)
        }
        for path in listing.directories {
            guard path.hasPrefix(prefix), path.hasSuffix("/") else { continue }
            let name = String(path.dropFirst(prefixLength).dropLast())
            guard !name.isEmpty, !name.contains("/"), let child = mappedChild(name, warnings: warnings) else { continue }
            children.insert(name)
            if child.state.remote == nil {
                child.state.remote = OmRemoteListing()
                OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(1, ordering: .relaxed)
            }
        }
        let retired = removeContentsRemote(preserveFiles: files, preserveDirectories: children)
        remote.lastValidated = .now()
        return retired
    }

    /// Idle eviction keeps the directory handle so the next access can rescan it.
    func removeContentsLocal(keepDirectory: Bool) {
        removeContentsLocal(preserveFiles: [], preserveDirectories: [])
        if !keepDirectory { state.local = nil }
        state.lastScan = nil
        state.lastLocalAccess = nil
    }

    func removeContentsLocal(preserveFiles: Set<FileKey>, preserveDirectories: Set<String>) {
        // Mutating during eachFile would copy the dictionary held by its iterator.
        var removed = [(FileKey, OmRemoteFileWithContext?)]()
        eachFile { key, file in
            guard file.local != nil, !preserveFiles.contains(key) else { return }
            removed.append((key, file.remote))
        }
        for (key, remote) in removed {
            setFile(remote.map { OmFileEntry(local: nil, remote: $0) }, for: key)
        }
        if !removed.isEmpty {
            OmFileSystemMetrics.fileLocalModifiedTotal.add(removed.count, ordering: .relaxed)
        }

        var removedDirectories = 0
        eachChild { child in
            guard child.state.hasLocal, !preserveDirectories.contains(child.state.name) else { return }
            child.removeContentsLocal(keepDirectory: false)
            removedDirectories += 1
        }
        if removedDirectories > 0 {
            prune()
            OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(removedDirectories, ordering: .relaxed)
        }
    }

    /// Detach the entire subtree before awaiting retirement of its remote files.
    func removeContentsRemote(preserveFiles: Set<FileKey>, preserveDirectories: Set<String>) -> [OmRemoteFile] {
        var retired = [OmRemoteFile]()
        removeContentsRemote(preserveFiles: preserveFiles, preserveDirectories: preserveDirectories, retired: &retired)
        return retired
    }

    private func detachRemote(retired: inout [OmRemoteFile]) {
        state.remote = nil
        removeContentsRemote(preserveFiles: [], preserveDirectories: [], retired: &retired)
    }

    private func removeContentsRemote(preserveFiles: Set<FileKey>, preserveDirectories: Set<String>, retired: inout [OmRemoteFile]) {
        var removed = [(FileKey, OmLocalFile?)]()
        eachFile { key, file in
            guard let cloud = file.remote?.file, !preserveFiles.contains(key) else { return }
            retired.append(cloud)
            removed.append((key, file.local))
        }
        for (key, local) in removed {
            setFile(local.map { OmFileEntry(local: $0, remote: nil) }, for: key)
        }
        if !removed.isEmpty {
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(removed.count, ordering: .relaxed)
        }

        var removedDirectories = 0
        eachChild { child in
            guard child.state.remote != nil, !preserveDirectories.contains(child.state.name) else { return }
            child.detachRemote(retired: &retired)
            removedDirectories += 1
        }
        if removedDirectories > 0 {
            prune()
            OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(removedDirectories, ordering: .relaxed)
        }
    }
}
