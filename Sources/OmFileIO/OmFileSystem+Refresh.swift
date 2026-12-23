import Dispatch
import Foundation
import Logging
import OmTime

extension OmFileSystem {
    private func mappedChild(_ name: String, in node: any OmDirectory) -> (any OmDirectory)? {
        guard let child = node.child(name, create: true) else {
            let prefix = node.state.prefix
            if warnedUnmappedNames[prefix, default: []].insert(.init(name: name, isDirectory: true)).inserted {
                logger.warning("Ignoring unmapped directory \(prefix)\(name)/")
            }
            return nil
        }
        return child
    }

    private func lookup<D: OmDirectory>(_ name: String, in node: D) -> (key: D.FileKey, entry: OmFileEntry<Void>?)? {
        guard let key = node.fileKey(name) else {
            let prefix = node.state.prefix
            if warnedUnmappedNames[prefix, default: []].insert(.init(name: name, isDirectory: false)).inserted {
                logger.warning("Ignoring unmapped file \(prefix)\(name)")
            }
            return nil
        }
        return (key, node.getFile(for: key))
    }

    /// A scan replaces only the local half of each entry. Reuse unchanged actors
    /// so their open descriptors and decoded payloads survive revalidation.
    func scan(_ node: some OmDirectory, now: Timestamp) throws {
        guard let local = node.state.local, let fd = local.fd else { return }
        OmFileSystemMetrics.fileLocalDirectoryUpdatedTotal.add(1, ordering: .relaxed)
        var files = Set<String>()
        var children = Set<String>()
        defer { node.finishChanges() }
        try fd.scanDirectory { name, inode, isDirectory in
            if isDirectory {
                guard let child = mappedChild(name, in: node) else { return }
                children.insert(name)
                if child.state.local?.inode == inode { return }
                do {
                    let handle = try fd.openRelative(path: name, mode: .pathReadOnly)
                    detachLocal(child)
                    attach(handle, inode: inode, to: child)
                    OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(1, ordering: .relaxed)
                } catch {
                    if !child.state.present { node.prune() }
                    logger.warning("Cannot open \(node.state.prefix)\(name): \(error)")
                }
            } else {
                guard let (key, existing) = lookup(name, in: node) else { return }
                files.insert(name)
                var entry = existing ?? OmFileEntry<Void>()
                if entry.local?.file.inode == inode { return }
                entry.local = (OmLocalFile(name: name, inode: inode), local)
                node.setFile(entry, for: key)
                OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
            }
        }
        removeLocal(node, exceptFiles: files, exceptChildren: children)
        node.state.lastScan = now
    }

    private func removeLocal(_ node: some OmDirectory, exceptFiles files: Set<String>, exceptChildren children: Set<String>) {
        var removed = [String]()
        node.eachFile { file in
            if file.local != nil && !files.contains(file.name) { removed.append(file.name) }
        }
        for name in removed {
            guard let key = node.fileKey(name), var entry = node.getFile(for: key) else { continue }
            entry.local = nil
            node.setFile(entry.remote == nil ? nil : entry, for: key)
            OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
        }
        var prune = false
        node.eachChild { child in
            guard child.state.local != nil, !children.contains(child.state.name) else { return }
            detachLocal(child)
            prune = true
            OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(1, ordering: .relaxed)
        }
        if prune { node.prune() }
    }

    private func detachLocal(_ node: any OmDirectory) {
        guard node.state.local != nil else { return }
        removeLocal(node, exceptFiles: [], exceptChildren: [])
        node.finishChanges()
        node.state.local = nil
        node.state.lastScan = nil
        node.state.lastLocalAccess = nil
    }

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
        publish(String(remaining), in: node)
    }

    private func publish(_ name: String, in node: some OmDirectory) {
        guard node.state.lastScan != nil, let local = node.state.local, let fd = local.fd,
              FileHandle.isCacheableName(name), let (key, existing) = lookup(name, in: node) else { return }
        do {
            let handle = try fd.openRelative(path: name, mode: .fileReadOnly)
            let info = try handle.fileStats()
            var entry = existing ?? OmFileEntry<Void>()
            guard entry.local?.file.inode != UInt64(info.st_ino) else { return }
            entry.local = (OmLocalFile(name: name, fd: handle, info: info), local)
            node.setFile(entry, for: key)
            node.finishChanges()
            OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
        } catch {
            // A concurrent rename can race publication. Rediscover it on access.
            node.state.lastScan = nil
        }
    }

    func reopen(_ stale: OmLocalFile, prefix: String) async throws -> OmLocalFile? {
        guard let node = try await directory(prefix[...], remote: false, refresh: false) else { return nil }
        return try reopen(stale, in: node)
    }

    private func reopen(_ stale: OmLocalFile, in node: some OmDirectory) throws -> OmLocalFile? {
        guard let key = node.fileKey(stale.name), var entry = node.getFile(for: key), let disk = entry.local else { return nil }
        guard disk.file === stale else { return disk.file }
        guard let handle = try disk.directory.fd?.openRelative(path: stale.name, mode: .fileReadOnly) else { return nil }
        let replacement = OmLocalFile(name: stale.name, inode: stale.inode, fd: handle)
        entry.local = (replacement, disk.directory)
        node.setFile(entry, for: key)
        node.finishChanges()
        return replacement
    }

    package func backgroundTaskLocal(now: Timestamp = .now()) async {
        let start = DispatchTime.now()
        await refreshLocal(root, now: now)
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Local file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }

    private func refreshLocal(_ node: any OmDirectory, now: Timestamp) async {
        if let local = node.state.local {
            guard let accessed = node.state.lastLocalAccess else { return }
            if accessed.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundEjectInterval, now: now) {
                removeLocal(node, exceptFiles: [], exceptChildren: [])
                node.finishChanges()
                node.state.lastLocalAccess = nil
                node.state.lastScan = nil
                return
            }
            let checkIdleFiles = node.state.lastRelease.olderThan(seconds: OmFileSystemIntervals.releaseCheckInterval, now: now)
            if checkIdleFiles {
                node.state.lastRelease = now
                var candidates = [OmLocalFile]()
                node.eachFile { if let disk = $0.local { candidates.append(disk.file) } }
                for file in candidates { await file.releaseIfIdle(now: now) }
            }
            guard node.state.local === local else { return }
            if accessed.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundIgnoreInterval, now: now) {
                // Idle parents still need to reach open files in their descendants.
                guard checkIdleFiles else { return }
            } else if node.state.lastScan?.olderThan(seconds: OmFileSystemIntervals.revalidateBackgroundInterval, now: now) != false {
                do { try scan(node, now: now) }
                catch { logger.warning("Cannot scan \(node.state.prefix): \(error)") }
            }
        }
        var children = [any OmDirectory]()
        node.eachChild { if $0.state.lastLocalAccess != nil { children.append($0) } }
        for child in children { await refreshLocal(child, now: now) }
    }

    /// Serialize listings for one prefix. Retiring a prefix severs its state before
    /// awaiting file retirement, so a late response cannot resurrect removed files.
    func updateRemote<D: OmDirectory>(_ node: D) async throws {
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
            var files = Set<String>(minimumCapacity: listing.files.count)
            var children = Set<String>(minimumCapacity: listing.directories.count)
            // Keep the previous membership and ranges consistent across actor hops.
            let prefixLength = prefix.count
            var additions = [(D.FileKey, OmRemoteFile)]()
            for object in listing.files {
                guard object.name.hasPrefix(prefix) else { continue }
                let name = String(object.name.dropFirst(prefixLength))
                guard !name.isEmpty, !name.contains("/") else { continue }
                guard let (key, entry) = lookup(name, in: node) else { continue }
                files.insert(name)
                if let existing = entry?.remote {
                    await existing.file.updateFromDirectoryListing(context: server, contentLength: object.fileSize,
                                                                  lastModified: object.modificationTime, eTag: object.eTag)
                    guard node.state.remote === state else { return }
                } else {
                    let file = OmRemoteFile(directory: prefix, objectName: name, contentLength: object.fileSize,
                                            lastModified: object.modificationTime, eTag: object.eTag)
                    additions.append((key, file))
                }
            }
            // Local entries may have changed while updating existing remote files.
            for (key, file) in additions {
                var entry = node.getFile(for: key) ?? OmFileEntry<Void>()
                entry.remote = OmRemoteFileWithContext(file: file, context: server)
                node.setFile(entry, for: key)
                OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
            }
            for path in listing.directories {
                guard path.hasPrefix(prefix), path.hasSuffix("/") else { continue }
                let name = String(path.dropFirst(prefixLength).dropLast())
                guard !name.isEmpty, !name.contains("/"), let child = mappedChild(name, in: node) else { continue }
                children.insert(name)
                if child.state.remote == nil {
                    child.state.remote = OmRemoteListing()
                    OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(1, ordering: .relaxed)
                }
            }
            var retired = [OmRemoteFile]()
            removeRemote(node, exceptFiles: files, exceptChildren: children, retired: &retired)
            state.lastValidated = .now()
            for file in retired { await file.retire() }
        } catch {
            result = .failure(error)
            throw error
        }
    }

    private func removeRemote(_ node: some OmDirectory, exceptFiles files: Set<String>, exceptChildren children: Set<String>, retired: inout [OmRemoteFile]) {
        var removed = [String]()
        node.eachFile { file in
            if file.remote != nil && !files.contains(file.name) { removed.append(file.name) }
        }
        for name in removed {
            guard let key = node.fileKey(name), var entry = node.getFile(for: key), let cloud = entry.remote else { continue }
            retired.append(cloud.file)
            entry.remote = nil
            node.setFile(entry.local == nil ? nil : entry, for: key)
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
        }
        node.finishChanges()
        var prune = false
        node.eachChild { child in
            guard child.state.remote != nil, !children.contains(child.state.name) else { return }
            child.state.remote = nil
            removeRemote(child, exceptFiles: [], exceptChildren: [], retired: &retired)
            prune = true
            OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(1, ordering: .relaxed)
        }
        if prune { node.prune() }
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
}
