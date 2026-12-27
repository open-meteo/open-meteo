import Dispatch
import Foundation
import Logging
import OmTime

extension OmFileSystem {
    package func backgroundTaskRemote(now: Timestamp = .now()) async {
        let start = DispatchTime.now()
        guard let remoteRoot else { return }
        await refreshRemote(remoteRoot, now: now)
        let duration = start.timeElapsedSeconds()
        if duration > 5 {
            logger.warning("Remote S3 file system background update took \(duration.asSecondsPrettyPrint)")
        }
    }

    private func refreshRemote(_ node: any OmDirectory<OmRemoteFile>, now: Timestamp) async {
        guard let state = node.state.remote, let access = state.lastAccess,
              !access.olderThan(seconds: 30 * 60, now: now) else { return }
        if state.lastValidated?.olderThan(seconds: 120, now: now) != false {
            do { try await updateRemote(node) }
            catch { logger.warning("Cannot refresh \(node.state.prefix): \(error)") }
        }
        var children = [any OmDirectory<OmRemoteFile>]()
        node.eachChild { if $0.state.remote?.lastAccess != nil { children.append($0) } }
        for child in children { await refreshRemote(child, now: now) }
    }

    /// Serialize listings for one prefix. Retiring a prefix severs its state before
    /// awaiting file retirement, so a late response cannot resurrect removed files.
    func updateRemote(_ node: any OmDirectory<OmRemoteFile>) async throws {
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

extension OmDirectory where File == OmRemoteFile {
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
            if let existing = entry {
                await existing.updateFromDirectoryListing(context: server, contentLength: object.fileSize,
                                                              lastModified: object.modificationTime, eTag: object.eTag)
                guard state.remote === remote else { return [] }
            } else {
                let file = OmRemoteFile(directory: prefix, objectName: name, contentLength: object.fileSize,
                                        lastModified: object.modificationTime, eTag: object.eTag)
                additions.append((key, file))
            }
        }
        for (key, file) in additions {
            setFile(file, for: key)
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
        var removed = [FileKey]()
        eachFile { key, file in
            guard !preserveFiles.contains(key) else { return }
            retired.append(file)
            removed.append(key)
        }
        for key in removed { setFile(nil, for: key) }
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

extension OmRemoteFile: OmStoredFile {
    package typealias State = OmRemoteState

    package static func refresh<L, R>(_ node: any OmDirectory<OmRemoteFile>, in system: isolated OmFileSystem<L, R>, now: Timestamp) async throws {
        try await system.updateRemote(node)
    }

    package nonisolated func with<L, R, Payload: OmFilePayload, Result>(in system: OmFileSystem<L, R>, _ fn: (Payload) async throws -> Result) async throws -> Result? {
        guard let server = system.server else { return nil }
        return try await OmRemoteFileWithContext(file: self, context: server).with(fn: fn)
    }

    package nonisolated(nonsending) func appendXML(to listing: inout S3List.Listing, in directory: any OmDirectory<OmRemoteFile>) async {
        listing.appendRemote(self)
    }
}
