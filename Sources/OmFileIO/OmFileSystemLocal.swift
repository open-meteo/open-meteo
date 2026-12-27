import Dispatch
import Foundation
import Logging
import OmTime

extension OmFileSystem {
    /// Publication is targeted so that unrelated names remain invisible until the next scan.
    package func publishedFile(at path: Substring) {
        var node: any OmDirectory<OmLocalFile> = localRoot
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
        guard let node = try await directory(stale.directory.prefix[...], in: localRoot, refresh: false) else { return nil }
        return try node.reopen(stale)
    }

    package func backgroundTaskLocal(now: Timestamp = .now()) async {
        let start = DispatchTime.now()
        await refreshLocal(localRoot, now: now)
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Local file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }

    private func refreshLocal(_ node: some OmDirectory<OmLocalFile>, now: Timestamp) async {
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
                    if entry.isIdle(at: now) { candidates.append(entry) }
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
        var children = [any OmDirectory<OmLocalFile>]()
        node.eachChild { if $0.state.lastLocalAccess != nil { children.append($0) } }
        for child in children { await refreshLocal(child, now: now) }
    }
}

extension OmDirectory where File == OmLocalFile {
    /// Reuse unchanged files so open descriptors and decoded payloads survive revalidation.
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
                if existing?.inode == inode { return }
                let disk = OmLocalFile(directory: local, name: name, inode: inode)
                setFile(disk, for: key)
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
            guard existing?.inode != inode else { return }
            let disk = OmLocalFile(directory: local, name: name, inode: inode, fd: handle, metadata: .init(info: info))
            setFile(disk, for: key)
            OmFileSystemMetrics.fileLocalModifiedTotal.add(1, ordering: .relaxed)
        } catch {
            // A concurrent rename can race publication. Rediscover it on access.
            state.lastScan = nil
        }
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
        var removed = [FileKey]()
        eachFile { key, _ in
            guard !preserveFiles.contains(key) else { return }
            removed.append(key)
        }
        for key in removed { setFile(nil, for: key) }
        if !removed.isEmpty {
            OmFileSystemMetrics.fileLocalModifiedTotal.add(removed.count, ordering: .relaxed)
        }

        var removedDirectories = 0
        eachChild { child in
            guard child.state.present, !preserveDirectories.contains(child.state.name) else { return }
            child.removeContentsLocal(keepDirectory: false)
            removedDirectories += 1
        }
        if removedDirectories > 0 {
            prune()
            OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.add(removedDirectories, ordering: .relaxed)
        }
    }
}

extension OmLocalFile: OmStoredFile {
    package typealias State = OmLocalState

    package static func refresh<L, R>(_ node: any OmDirectory<OmLocalFile>, in system: isolated OmFileSystem<L, R>, now: Timestamp) async throws {
        try node.scan(now: now, warnings: system.warnings)
    }

    package nonisolated func with<L, R, Payload: OmFilePayload, Result>(in system: OmFileSystem<L, R>, _ fn: (Payload) async throws -> Result) async throws -> Result? {
        try await system.withRetry(self) { try await fn($0.getPayload(ofType: Payload.self)) }
    }

    package nonisolated(nonsending) func appendXML(to listing: inout S3List.Listing, in directory: any OmDirectory<OmLocalFile>) async {
        await listing.appendLocal(self, in: directory)
    }
}
