import Logging
import OmTime
import Synchronization

package struct OmRemoteFileWithContext: Sendable {
    package let file: OmRemoteFile
    package let context: S3ServerHealth

    package init(file: OmRemoteFile, context: S3ServerHealth) {
        self.file = file
        self.context = context
    }

    /// Execute a closure with the resolved payload, retrying if file-modified errors occur.
    package func with<R, Payload: OmRemotePayload>(fn: (_ value: Payload) async throws -> R) async throws -> R? {
        var request = OmRemoteFile.PayloadRequest.read
        var retries = 0
        while true {
            var resolved: OmRemoteFile.ResolvedPayload<Payload>?
            do {
                if request.isRead, let ready = file.readyRevision() {
                    resolved = .init(revision: ready)
                } else {
                    resolved = try await file.resolvePayload(ofType: Payload.self, context: context, request: request, preferCached: true)
                }
                if let cached = resolved?.cached {
                    do {
                        return try await fn(cached.value.typed(Payload.self))
                    } catch OmReaderCacheError.cacheMiss {
                        // Preload may have finished or been superseded while reading cached blocks.
                        resolved = nil
                        resolved = try await file.resolvePayload(ofType: Payload.self, context: context)
                    }
                }
                guard let resolved else { return nil }
                return try await fn(resolved.value)
            } catch CurlError.fileNotFound where retries == 0 {
                await file.retire(failedVersion: resolved?.revision.version)
                return nil
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed where retries < 2 {
                // The first replacement can itself become stale during preload.
                request = resolved.map { .retryRevision($0.revision) } ?? .retryInitialization
                retries += 1
            }
        }
    }
}

package actor OmRemoteFile {
    /// Directory prefix and filename are kept separate for endpoint selection.
    package nonisolated let directory: String
    package nonisolated let objectName: String

    nonisolated var currentVersion: FileVersion {
        state.withLock { $0.version }
    }

    struct FileVersion: Hashable, Sendable {
        let contentLength: Int
        let lastModified: Timestamp
        let eTag: String
    }

    /// Only the actor changes state. Cached reads can retain a ready revision
    /// without an actor hop and release the lock before accessing the reader.
    private nonisolated let state: Mutex<RemotePayloadState>
    private var waiters = [CheckedContinuation<Revision, Error>]()
    var waitingReaders: Int { waiters.count }

    private(set) var payload: RemotePayloadState {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    fileprivate nonisolated func readyRevision() -> Revision? {
        state.withLock {
            guard case .ready(let revision) = $0 else { return nil }
            return revision
        }
    }

    enum PayloadRequest: Sendable {
        case read
        /// Metadata construction failed before a revision could be returned.
        case retryInitialization
        case retryRevision(Revision)

        var isRead: Bool {
            if case .read = self { return true }
            return false
        }
    }

    struct ResolvedPayload<T: OmRemotePayload>: Sendable {
        let revision: Revision
        let cached: Task<Revision, Error>?
        var value: T { revision.typed(T.self) }

        init(revision: Revision, cached: Task<Revision, Error>? = nil) {
            self.revision = revision
            self.cached = cached
        }
    }

    /// Keep the file version with the payload. Reference identity distinguishes refreshes of the same version.
    final class Revision: Sendable {
        let value: any OmRemotePayload
        let version: FileVersion

        init(value: any OmRemotePayload, version: FileVersion) {
            self.value = value
            self.version = version
        }

        func typed<T: OmRemotePayload>(_ type: T.Type) -> T {
            guard let value = value as? T else {
                fatalError("Unexpected payload type")
            }
            return value
        }
    }

    enum RemotePayloadState: Sendable {
        /// Payload has not been requested yet by the application
        case none(FileVersion)

        /// One loader owns the state. An old revision permits cached reads during a refresh;
        /// without one, all readers wait for initialization. The owner resumes every waiter.
        /// It is not permitted to overwrite the loading state from a new file modification
        case loading(version: FileVersion, old: Revision?)

        /// Replacement metadata is available and all queued readers have been resumed.
        /// Try the replacement's cached blocks first while its background preload runs.
        case updatingPreloadBackground(old: Revision, new: Revision, cached: Task<Revision, Error>? = nil)

        /// Payload got initialised and should be in sync with remote server
        case ready(Revision)

        /// Received HTTP file not found error, while the directory did not yet update. Returns nil if payload is requested
        case deleted(FileVersion)

        /// An error occurred while initialising the payload. This could also contains unrecoverable network errors, corrupted file errors, file not found, modified errors and others.
        /// Errors are cleared every minute
        case error(Error, Timestamp, FileVersion)

        var version: FileVersion {
            switch self {
            case .loading(let version, _), .none(let version), .deleted(let version), .error(_, _, let version):
                return version
            case .ready(let revision), .updatingPreloadBackground(_, let revision, _):
                return revision.version
            }
        }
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
        state = Mutex(.none(FileVersion(contentLength: contentLength, lastModified: lastModified, eTag: eTag)))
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

    /// Stay on the listing caller's executor for unchanged files. A relisted 404 needs recovery even at the same version.
    package nonisolated(nonsending) func updateFromDirectoryListing(context: S3ServerHealth, contentLength: Int, lastModified: Timestamp, eTag: String) async {
        assert(eTag.hasPrefix("\""))
        assert(eTag.hasSuffix("\""))
        let listedVersion = FileVersion(contentLength: contentLength, lastModified: lastModified, eTag: eTag)
        let unchanged = state.withLock { payload in
            if case .deleted = payload { return false }
            return payload.version == listedVersion
        }
        guard !unchanged else { return }
        await applyListedVersion(listedVersion, context: context)
    }

    /// Recheck after the actor hop because a reader may have refreshed the file meanwhile.
    private func applyListedVersion(_ listedVersion: FileVersion, context: S3ServerHealth) async {
        switch payload {
        case .ready(let old), .updatingPreloadBackground(_, let old, _):
            if old.version == listedVersion { return }
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
            payload = .loading(version: listedVersion, old: old)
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
        guard case .loading(let version, let old) = payload else {
            fatalError("State was not .loading()")
        }
        switch result {
        case .success(let new):
            if let old {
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
                    guard case .updatingPreloadBackground(_, let current, _) = payload, current === new else {
                        return
                    }
                    payload = .ready(new)
                }
            } else {
                payload = .ready(new)
            }
        case .failure(let error):
            payload = Self.shouldResetPayload(after: error) ? .none(version) : .error(error, .now(), version)
        }
        waiters.forEach { $0.resume(with: result) }
        waiters.removeAll()
    }

    #if FORECAST_BENCHMARK
    /// Drop only the reader. Retiring the file would also invalidate its cached blocks.
    package func evictForBenchmark() -> Bool {
        guard case .ready(let revision) = payload else { return false }
        payload = .none(revision.version)
        return true
    }
    #endif

    package func retire() async {
        await retire(failedVersion: nil)
    }

    /// Notify every retained revision before dropping a deleted file's payload.
    /// Finish metadata registration first so its owner can safely release queued readers.
    func retire(failedVersion: FileVersion?) async {
        // Inventory removals are unconditional. A late HTTP 404 only invalidates its file version.
        if let failedVersion {
            switch payload {
            case .ready(let current), .updatingPreloadBackground(_, let current, _):
                guard current.version == failedVersion else { return }
            case .loading(_, let old):
                if let old, old.version != failedVersion { return }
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
        case .updatingPreloadBackground(let old, let new, _):
            retired = [old.value, new.value]
            deletedVersion = new.version
        case .loading(_, let old):
            // Retire the old revision even if metadata construction subsequently fails.
            old?.value.markAsRemoteDeleted()
            let _: Revision? = try? await withCheckedThrowingContinuation { continuation in
                waiters.append(continuation)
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
        switch payload {
        case .error(let error, let issued, _) where !issued.olderThan(seconds: 60, now: .now()):
            throw error
        case .none(var version), .error(_, _, var version):
            payload = .loading(version: version, old: nil)
            do {
                let reader: OmHttpReaderBackend
                if request.isRead {
                    reader = makeCachedClient(context: context, version: version)
                } else {
                    reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                    version = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                    payload = .loading(version: version, old: nil)
                }
                let value = try await T(file: reader)
                let revision = Revision(value: value, version: version)
                finishLoading(.success(revision), context: context)
                return ResolvedPayload(revision: revision)
            } catch {
                finishLoading(.failure(error), context: context)
                throw error
            }
        case .updatingPreloadBackground(let old, let new, let cached) where request.isRead:
            guard preferCached else { return ResolvedPayload(revision: old) }
            if let cached { return ResolvedPayload(revision: new, cached: cached) }
            // Share one cache-only reader across concurrent requests for this preload.
            // Its metadata may be evicted before construction. Allow a later read to retry.
            let task = Task {
                do {
                    return try await Revision(value: new.value.cachedOnly(), version: new.version)
                } catch {
                    if case .updatingPreloadBackground(_, let current, _) = payload, current === new {
                        payload = .updatingPreloadBackground(old: old, new: new)
                    }
                    throw error
                }
            }
            payload = .updatingPreloadBackground(old: old, new: new, cached: task)
            return ResolvedPayload(revision: new, cached: task)
        case .loading(_, let old):
            if request.isRead, let old { return ResolvedPayload(revision: old) }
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
            let revision = try await withCheckedThrowingContinuation { waiters.append($0) }
            return ResolvedPayload(revision: revision)
        case .ready(let current), .updatingPreloadBackground(_, let current, _):
            guard case .retryRevision(let failed) = request, failed === current else { return ResolvedPayload(revision: current) }
            // Take ownership before suspending; superseded preloads cannot publish here.
            payload = .loading(version: current.version, old: current)
            do {
                let reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                let version = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                payload = .loading(version: version, old: current)
                let value = try await current.value.updateMetaData(file: reader)
                let new = Revision(value: value, version: version)
                finishLoading(.success(new), context: context)
                return ResolvedPayload(revision: new)
            } catch {
                finishLoading(.failure(error), context: context)
                throw error
            }
        case .deleted:
            return nil
        }
    }
}
