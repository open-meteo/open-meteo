import Logging
import OmTime

package struct OmRemoteFileWithContext: Sendable {
    package let file: OmRemoteFile
    package let context: S3ServerHealth

    package init(file: OmRemoteFile, context: S3ServerHealth) {
        self.file = file
        self.context = context
    }

    /// Execute a closure with the resolved payload, retrying if file-modified errors occur.
    package func with<R, Payload: OmRemotePayload>(fn: (_ value: Payload) async throws -> R) async throws -> R? {
        var version: OmRemoteFile.FileVersion?
        do {
            guard let payload = try await file.resolvePayload(ofType: Payload.self, context: context, preferCached: true) else { return nil }
            version = payload.version
            guard payload.cacheOnly else { return try await fn(payload.value) }
            do {
                return try await fn(payload.value.cachedOnly())
            } catch OmReaderCacheError.cacheMiss {
                // Preload may have finished or been superseded while reading cached blocks.
                version = nil
                guard let fallback = try await file.resolvePayload(ofType: Payload.self, context: context) else { return nil }
                version = fallback.version
                return try await fn(fallback.value)
            }
        } catch CurlError.fileNotFound {
            await file.retire(failedVersion: version)
            return nil
        } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
            let request = version.map(OmRemoteFile.PayloadRequest.retryVersion) ?? .retryInitialization
            guard let payload = try await file.resolvePayload(ofType: Payload.self, context: context, request: request) else {
                return nil
            }
            do {
                return try await fn(payload.value)
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                // The replacement can also become stale while its preload is still pending.
                // Retry once more. Refresh metadata only if the failed revision is still current.
                guard let refreshed = try await file.resolvePayload(ofType: Payload.self, context: context, request: .retryVersion(payload.version)) else { return nil }
                return try await fn(refreshed.value)
            }
        }
    }
}

package actor OmRemoteFile {
    /// Directory prefix and filename are kept separate for endpoint selection.
    package nonisolated let directory: String
    package nonisolated let objectName: String

    private var currentVersion: FileVersion {
        switch payload {
        case .loading(let load): return load.version
        case .none(let version), .deleted(let version), .error(_, _, let version):
            return version
        case .ready(let revision), .updatingPreloadBackground(_, let revision):
            return revision.version
        }
    }

    package var listingMetadata: (lastModified: Timestamp, size: Int64) {
        let version = currentVersion
        return (version.lastModified, Int64(version.contentLength))
    }

    struct FileVersion: Hashable, Sendable {
        let contentLength: Int
        let lastModified: Timestamp
        let eTag: String
    }


    /// Reference to the open-meteo file or json file
    private(set) var payload: RemotePayloadState

    enum PayloadRequest: Equatable, Sendable {
        case read
        /// Metadata construction failed before a revision could be returned.
        case retryInitialization
        case retryVersion(FileVersion)
    }

    struct ResolvedPayload<T: OmRemotePayload>: Sendable {
        let value: T
        let version: FileVersion
        let cacheOnly: Bool
    }

    /// Keep the file version with the payload. Reference identity distinguishes refreshes of the same version.
    final class Revision: Sendable {
        let value: any OmRemotePayload
        let version: FileVersion

        init(value: any OmRemotePayload, version: FileVersion) {
            self.value = value
            self.version = version
        }

        func typed<T: OmRemotePayload>(_ type: T.Type, cacheOnly: Bool = false) -> ResolvedPayload<T> {
            guard let value = value as? T else {
                fatalError("Unexpected payload type")
            }
            return ResolvedPayload(value: value, version: version, cacheOnly: cacheOnly)
        }
    }

    /// Confined to this actor. HEAD can update the version in place without
    /// copying the continuations queued while the request was suspended.
    final class Loading {
        var version: FileVersion
        let old: Revision?
        var waiters = [CheckedContinuation<Revision, Error>]()

        init(version: FileVersion, old: Revision?) {
            self.version = version
            self.old = old
        }
    }

    enum RemotePayloadState {
        /// Payload has not been requested yet by the application
        case none(FileVersion)

        /// One loader owns the state. An old revision permits cached reads during a refresh;
        /// without one, all readers wait for initialization. The owner resumes every waiter.
        /// It is not permitted to overwrite the loading state from a new file modification
        case loading(Loading)

        /// Replacement metadata is available and all queued readers have been resumed.
        /// Try the replacement's cached blocks first while its background preload runs.
        case updatingPreloadBackground(old: Revision, new: Revision)

        /// Payload got initialised and should be in sync with remote server
        case ready(Revision)

        /// Received HTTP file not found error, while the directory did not yet update. Returns nil if payload is requested
        case deleted(FileVersion)

        /// An error occurred while initialising the payload. This could also contains unrecoverable network errors, corrupted file errors, file not found, modified errors and others.
        /// Errors are cleared every minute
        case error(Error, Timestamp, FileVersion)
    }

    /// Cancellation and stale remote metadata are not terminal payload
    /// initialisation errors. In particular, caching a 412 here would make
    /// every request replay it for a minute without attempting another
    /// HEAD revalidation.
    private static func shouldResetPayload(after error: Error) -> Bool {
        if error is CancellationError {
            return true
        }
        guard let error = error as? CurlErrorNonRetry else {
            return false
        }
        if case .fileModifiedOrPrevalidationFailed = error {
            return true
        }
        return false
    }

    package init(directory: String, objectName: String, contentLength: Int, lastModified: Timestamp, eTag: String) {
        OmFileSystemMetrics.fileRemoteOpen.add(1, ordering: .relaxed)
        self.directory = directory
        self.objectName = objectName
        assert(eTag.hasPrefix("\""))
        assert(eTag.hasSuffix("\""))
        payload = .none(FileVersion(contentLength: contentLength, lastModified: lastModified, eTag: eTag))
    }

    deinit {
        OmFileSystemMetrics.fileRemoteOpen.add(-1, ordering: .relaxed)
    }

    /// Initiate cached HTTP reader
    package func makeCachedClient(context: S3ServerHealth) -> OmHttpReaderBackend {
        makeCachedClient(context: context, version: currentVersion)
    }

    private func makeCachedClient(context: S3ServerHealth, version: FileVersion) -> OmHttpReaderBackend {
        return OmHttpReaderBackend(context: context, directory: directory, objectName: objectName, count: version.contentLength, eTag: version.eTag, lastModified: version.lastModified)
    }

    /// Called from directory listing updates. Most of the times, content length and last modified did not change
    package func updateFromDirectoryListing(context: S3ServerHealth, contentLength: Int, lastModified: Timestamp, eTag: String) async {
        assert(eTag.hasPrefix("\""))
        assert(eTag.hasSuffix("\""))
        let listedVersion = FileVersion(contentLength: contentLength, lastModified: lastModified, eTag: eTag)
        switch payload {
        case .ready(let old), .updatingPreloadBackground(_, let old):
            if old.version == listedVersion { return }
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
            payload = .loading(Loading(version: listedVersion, old: old))
            do {
                let value = try await old.value.updateMetaData(file: makeCachedClient(context: context, version: listedVersion))
                let new = Revision(value: value, version: listedVersion)
                finishLoading(.success(new), context: context)
            } catch {
                finishLoading(.failure(error), context: context)
            }
        case .deleted:
            // A replica may have returned a transient 404 for the same revision.
            payload = .none(listedVersion)
        case .none(let version), .error(_, _, let version):
            guard version != listedVersion else { return }
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
            payload = .none(listedVersion)
        case .loading:
            // The active loader owns the metadata; a later listing will retry this update.
            return
        }
    }

    /// Publish the result and release every waiter before the actor can suspend again.
    private func finishLoading(_ result: Result<Revision, Error>, context: S3ServerHealth) {
        guard case .loading(let load) = payload else {
            fatalError("State was not .loading()")
        }
        switch result {
        case .success(let new):
            if let old = load.old {
                // Publish metadata immediately; preloading must not delay waiting readers.
                payload = .updatingPreloadBackground(old: old, new: new)
                Task {
                    do {
                        try await new.value.preloadBackground(from: old.value)
                    } catch {
                        // Preload is optional. The new payload can still fetch data on demand.
                        context.logger.warning("Background preload failed for \(directory)\(objectName): \(error)")
                    }
                    // Another update or deletion may have occurred while preload was suspended.
                    // Equal file versions may belong to different refreshes; only this preload may publish.
                    guard case .updatingPreloadBackground(_, let current) = payload, current === new else {
                        return
                    }
                    payload = .ready(new)
                }
            } else {
                payload = .ready(new)
            }
        case .failure(let error):
            payload = Self.shouldResetPayload(after: error) ? .none(load.version) : .error(error, .now(), load.version)
        }
        load.waiters.forEach { $0.resume(with: result) }
    }

    package func retire() async {
        await retire(failedVersion: nil)
    }

    /// Notify every retained revision before dropping a deleted file's payload.
    /// Finish metadata registration first so its owner can safely release queued readers.
    func retire(failedVersion: FileVersion?) async {
        // Inventory removals are unconditional. A late HTTP 404 only invalidates its file version.
        if let failedVersion {
            switch payload {
            case .ready(let current), .updatingPreloadBackground(_, let current):
                guard current.version == failedVersion else { return }
            case .loading(let load):
                if let old = load.old, old.version != failedVersion { return }
            case .none, .error, .deleted:
                return
            }
        }
        let retired: [any OmRemotePayload]
        let deletedVersion: FileVersion
        switch payload {
        case .ready(let value):
            retired = [value.value]
            deletedVersion = value.version
        case .updatingPreloadBackground(let old, let new):
            retired = [old.value, new.value]
            deletedVersion = new.version
        case .loading(let load):
            // Retire the old revision even if metadata construction subsequently fails.
            load.old?.value.markAsRemoteDeleted()
            let _: Revision? = try? await withCheckedThrowingContinuation { continuation in
                load.waiters.append(continuation)
            }
            await retire(failedVersion: failedVersion)
            return
        case .none(let version), .error(_, _, let version):
            retired = []
            deletedVersion = version
        case .deleted:
            return
        }
        // Prevent pending preloads from publishing the deleted payload.
        payload = .deleted(deletedVersion)
        for value in retired {
            value.markAsRemoteDeleted()
        }
    }

    /// Resolve payload
    func resolvePayload<T: OmRemotePayload>(ofType: T.Type, context: S3ServerHealth, request: PayloadRequest = .read, preferCached: Bool = false) async throws -> ResolvedPayload<T>? {
        // Reset errors if they are older than one minute
        if case .error(_, let issueDate, let version) = payload, issueDate.olderThan(seconds: 60, now: .now()) {
            payload = .none(version)
        }
        switch payload {
        case .none(let version):
            let load = Loading(version: version, old: nil)
            payload = .loading(load)
            do {
                let reader: OmHttpReaderBackend
                if request == .read {
                    reader = makeCachedClient(context: context, version: version)
                } else {
                    reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                    load.version = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                }
                let value = try await T(file: reader)
                let revision = Revision(value: value, version: load.version)
                finishLoading(.success(revision), context: context)
                return revision.typed(T.self)
            } catch {
                finishLoading(.failure(error), context: context)
                throw error
            }
        case .updatingPreloadBackground(let old, let new) where request == .read:
            return preferCached ? new.typed(T.self, cacheOnly: true) : old.typed(T.self)
        case .loading(let load):
            let old = load.old
            if request == .read, let old { return old.typed(T.self) }
            if old == nil {
                OmFileSystemMetrics.fileRemotePayloadWaiting.add(1, ordering: .relaxed)
            } else {
                OmFileSystemMetrics.fileRemotePayloadUpdateWaiting.add(1, ordering: .relaxed)
            }
            defer {
                if old == nil {
                    OmFileSystemMetrics.fileRemotePayloadWaiting.add(-1, ordering: .relaxed)
                } else {
                    OmFileSystemMetrics.fileRemotePayloadUpdateWaiting.add(-1, ordering: .relaxed)
                }
            }
            let revision = try await withCheckedThrowingContinuation { load.waiters.append($0) }
            return revision.typed(T.self)
        case .ready(let current), .updatingPreloadBackground(_, let current):
            guard request == .retryVersion(current.version) else { return current.typed(T.self) }
            // Take ownership before suspending; superseded preloads cannot publish here.
            let load = Loading(version: current.version, old: current)
            payload = .loading(load)
            do {
                let reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                load.version = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                let value = try await current.value.updateMetaData(file: reader)
                let new = Revision(value: value, version: load.version)
                finishLoading(.success(new), context: context)
                return new.typed(T.self)
            } catch {
                finishLoading(.failure(error), context: context)
                throw error
            }
        case .deleted:
            return nil
        case .error(let error, _, _):
            throw error
        }
    }
}
