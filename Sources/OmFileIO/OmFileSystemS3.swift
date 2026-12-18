import AsyncHTTPClient
import Foundation
import Logging
import OmFileFormat
import OmTime

enum OmFileSystemS3Error: Error {
    case invalidObjectName
}

/**
 Caches metadata for objects and directories of an S3 server
 It is used concurrently to get meta data from objects or return if a object does not exist.

 Performs S3 List operations on demand recursively.

 See `docs/remote-data.md` at the repository root for endpoint configuration and file-update behavior.
 
 Each file can be bound to a "payload" type. E.g. an open OM-File which maintains meta data about timestamps and arrays available
 
 Data from object is read using HTTP `If-Match` (eTag) and HTTP ranges. If a file got modified, perform a HEAD request to quickly get the new etag and size and restart execution
 
 TODO:
 - Serialise entries to disk for fast boot (option to store in KV cache? Need to prefix size)
 - Use different update times per directory. E.g. recent data_run needs to be validated more often
 - Consider back propagation of file-updated to directory. E.g. flag "should_do_background_update" for directory
 - Consider dynamic update strategy using meta JSON files... or implement some sort of WAL or transaction log
 
 Transaction log:
 - Log each individual model update operation to data, data_run, data_spatial... data spatial might be updated every couple of seconds
 - S3 path: logs/2026/09/14/dwd_icon_eps-00z-spatial.json  logs/2026/09/14/dwd_icon_eps-00z.json logs/2026/09/14/dwd_icon_eps-00z-data-run.json
 - could also do data/log/YYYYMMDD/dwd_icon_eps-00zjson
 - could also do data/log/YYYYMMDD/dwd_icon_eps-00zjson
 - Each contains a list of modified files
 */
public struct OmFileSystemS3: Sendable {
    public let server: S3ServerHealth
    let root = Directory(prefix: "")
    
    public init(server: S3ServerHealth) {
        self.server = server
    }
    
    /// Access the root directory using the filesystem context. Refreshes root if required
    public func getRoot() async throws -> DirectoryWithContext {
        try await root.updateIfRequired(context: server)
        return DirectoryWithContext.init(directory: root, context: server)
    }

    public func updateRecursivelyIfRequired() async {
        await self.root.updateRecursivelyIfRequired(
            context: server,
            now: .now()
        )
    }
    
    public struct FileWithContext: OmFileSystemFile {
        public let file: File
        public let context: S3ServerHealth
        
        /// Execute a closure with the resolved payload, retrying if file-modified errors occur.
        public func with<R, Payload: OmRemotePayload>(fn: (_ value: Payload) async throws -> R) async throws -> R? {
            var version: File.FileVersion?
            do {
                if case .updatingPreloadBackground(_, let replacement) = await file.payload {
                    let new = replacement.typed(Payload.self)
                    version = new.version
                    do {
                        return try await fn(new.value.cachedOnly())
                    } catch OmReaderCacheError.cacheMiss {
                        // Retry the operation with the old revision below.
                    }
                }
                version = nil
                guard let payload = try await file.resolvePayload(ofType: Payload.self, context: context) else {
                    return nil
                }
                version = payload.version
                return try await fn(payload.value)
            } catch CurlError.fileNotFound {
                await file.receivedObjectDeletedError(context: context, failedVersion: version)
                return nil
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                let request = version.map(File.PayloadRequest.retryVersion) ?? .retryInitialization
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

    public actor File {
        /// Directory prefix and filename are kept separate for endpoint selection.
        public nonisolated let directory: String
        public nonisolated let objectName: String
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
        }

        /// Keep the file version with the payload. Reference identity distinguishes refreshes of the same version.
        final class Revision: Sendable {
            let value: any OmRemotePayload
            let version: FileVersion

            init(value: any OmRemotePayload, version: FileVersion) {
                self.value = value
                self.version = version
            }

            func typed<T: OmRemotePayload>(_ type: T.Type) -> ResolvedPayload<T> {
                guard let value = value as? T else {
                    fatalError("Unexpected payload type")
                }
                return ResolvedPayload(value: value, version: version)
            }
        }

        /// States are in the order of execution
        enum RemotePayloadState: Sendable {
            /// Payload has not been requested yet by the application
            case none(FileVersion)
            
            /// One loader owns the state. An old revision permits cached reads during a refresh;
            /// without one, all readers wait for initialization. The owner resumes every waiter.
            /// It is not permitted to overwrite the loading state from a new file modification
            case loading(version: FileVersion, old: Revision?, waiters: [CheckedContinuation<Revision, Error>])
            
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

        init(directory: String, objectName: String, contentLength: Int, lastModified: Timestamp, eTag: String) {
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
        public func makeCachedClient(context: S3ServerHealth) -> OmHttpReaderBackend {
            switch payload {
            case .none(let version), .loading(let version, _, _), .deleted(let version), .error(_, _, let version):
                return makeCachedClient(context: context, version: version)
            case .ready(let revision), .updatingPreloadBackground(_, let revision):
                return makeCachedClient(context: context, version: revision.version)
            }
        }

        private func makeCachedClient(context: S3ServerHealth, version: FileVersion) -> OmHttpReaderBackend{
            return OmHttpReaderBackend(context: context, directory: directory, objectName: objectName, count: version.contentLength, eTag: version.eTag, lastModified: version.lastModified)
        }

        /// Called from directory listing updates. Most of the times, content length and last modified did not change
        func updateFromDirectoryListing(context: S3ServerHealth, objectKey: String, contentLength: Int, lastModified: Timestamp, eTag: String) async {
            assert(eTag.hasPrefix("\""))
            assert(eTag.hasSuffix("\""))
            let listedVersion = FileVersion(contentLength: contentLength, lastModified: lastModified, eTag: eTag)
            switch payload {
            case .ready(let old), .updatingPreloadBackground(_, let old):
                if old.version == listedVersion { return }
                OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
                payload = .loading(version: listedVersion, old: old, waiters: [])
                do {
                    let value = try await old.value.updateMetaData(file: makeCachedClient(context: context, version: listedVersion))
                    let new = Revision(value: value, version: listedVersion)
                    finishLoading(.success(new), context: context)
                } catch {
                    finishLoading(.failure(error), context: context)
                }
            case .none(let version), .error(_, _, let version), .deleted(let version):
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
            guard case .loading(let loadingVersion, let old, let waiters) = payload else {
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
                        guard case .updatingPreloadBackground(_, let current) = payload, current === new else {
                            return
                        }
                        payload = .ready(new)
                    }
                } else {
                    payload = .ready(new)
                }
            case .failure(let error):
                payload = Self.shouldResetPayload(after: error) ? .none(loadingVersion) : .error(error, .now(), loadingVersion)
            }
            waiters.forEach { $0.resume(with: result) }
        }

        /// Notify every retained revision before dropping a deleted file's payload.
        /// Finish metadata registration first so its owner can safely release queued readers.
        func receivedObjectDeletedError(context: S3ServerHealth, failedVersion: FileVersion? = nil) async {
            // Inventory removals are unconditional. A late HTTP 404 only invalidates its file version.
            if let failedVersion {
                switch payload {
                case .ready(let current), .loading(_, .some(let current), _), .updatingPreloadBackground(_, let current):
                    guard current.version == failedVersion else { return }
                case .loading(_, nil, _):
                    break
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
            case .loading(let loadingVersion, let old, let queue):
                // Retire the old revision even if metadata construction subsequently fails.
                old?.value.markAsRemoteDeleted()
                let _: Revision? = try? await withCheckedThrowingContinuation { continuation in
                    payload = .loading(version: loadingVersion, old: old, waiters: queue + [continuation])
                }
                await receivedObjectDeletedError(context: context, failedVersion: failedVersion)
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
        func resolvePayload<T: OmRemotePayload>(ofType: T.Type, context: S3ServerHealth, request: PayloadRequest = .read) async throws -> ResolvedPayload<T>? {
            // Reset errors if they are older than one minute
            if case .error(_, let issueDate, let version) = payload, issueDate.olderThan(seconds: 60, now: .now()) {
                payload = .none(version)
            }
            switch payload {
            case .none(let version):
                self.payload = .loading(version: version, old: nil, waiters: [])
                do {
                    let reader: OmHttpReaderBackend
                    let loadedVersion: FileVersion
                    if request != .read {
                        reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                        // HEAD may have suspended while readers joined the queue. Preserve all of them.
                        guard case .loading(_, let old, let waiters) = payload else {
                            fatalError("State was not .loading()")
                        }
                        loadedVersion = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                        payload = .loading(version: loadedVersion, old: old, waiters: waiters)
                    } else {
                        loadedVersion = version
                        reader = makeCachedClient(context: context, version: version)
                    }
                    let value = try await T(file: reader)
                    let revision = Revision(value: value, version: loadedVersion)
                    finishLoading(.success(revision), context: context)
                    return revision.typed(T.self)
                } catch {
                    finishLoading(.failure(error), context: context)
                    throw error
                }
            case .loading(_, .some(let old), _) where request == .read,
                 .updatingPreloadBackground(let old, _) where request == .read:
                // Cached reads can keep using the old revision throughout an update.
                return old.typed(T.self)
            case .loading(let loadingVersion, let old, let waiters):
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
                let revision = try await withCheckedThrowingContinuation { continuation in
                    payload = .loading(version: loadingVersion, old: old, waiters: waiters + [continuation])
                }
                return revision.typed(T.self)
            case .ready(let current), .updatingPreloadBackground(_, let current):
                guard request == .retryVersion(current.version) else { return current.typed(T.self) }
                // Take ownership before suspending; superseded preloads cannot publish here.
                self.payload = .loading(version: current.version, old: current, waiters: [])
                do {
                    let reader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                    // HEAD may have suspended while readers joined the queue. Preserve all of them.
                    guard case .loading(_, let old, let waiters) = payload else {
                        fatalError("State was not .loading()")
                    }
                    let loadedVersion = FileVersion(contentLength: reader.count, lastModified: reader.lastModified, eTag: reader.eTag)
                    payload = .loading(version: loadedVersion, old: old, waiters: waiters)
                    let value = try await current.value.updateMetaData(file: reader)
                    let new = Revision(value: value, version: loadedVersion)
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

    public struct DirectoryWithContext: OmFileSystemDirectory, Sendable {
        public let directory: Directory
        let context: S3ServerHealth
        
        /// Find a directory for a path
        public func getDirectory(fullPath: String) async throws -> DirectoryWithContext? {
            guard !fullPath.isEmpty else {
                return .init(directory: directory, context: context)
            }
            guard fullPath.hasPrefix("/") == false, fullPath.hasSuffix("/") else {
                throw OmFileSystemS3Error.invalidObjectName
            }
            let trimmedPath = fullPath.dropLast()
            var directory = directory
            var componentStart = trimmedPath.startIndex
            while componentStart < trimmedPath.endIndex {
                let nextSlash = trimmedPath[componentStart..<trimmedPath.endIndex].firstIndex(of: "/") ?? trimmedPath.endIndex
                let component = trimmedPath[componentStart..<nextSlash]
                guard let next = try await directory.getDirectory(name: String(component), context: context) else {
                    return nil
                }
                directory = next

                guard nextSlash < trimmedPath.endIndex else {
                    break
                }
                componentStart = trimmedPath.index(after: nextSlash)
            }
            return .init(directory: directory, context: context)
        }
        
        /// Find an object for a path
        public func getFile(fullPath: String) async throws -> FileWithContext? {
            guard fullPath.hasPrefix("/") == false, fullPath.hasSuffix("/") == false else {
                throw OmFileSystemS3Error.invalidObjectName
            }
            let objectStart = fullPath.lastIndex(of: "/").map { fullPath.index(after: $0) } ?? fullPath.startIndex
            let object = fullPath[objectStart..<fullPath.endIndex]

            var directory = directory
            var componentStart = fullPath.startIndex
            while componentStart < objectStart {
                let nextSlash = fullPath[componentStart..<objectStart].firstIndex(of: "/") ?? objectStart
                let component = fullPath[componentStart..<nextSlash]
                guard let next = try await directory.getDirectory(name: String(component), context: context) else {
                    return nil
                }
                directory = next
                componentStart = fullPath.index(after: nextSlash)
            }
            guard let f = await directory.getFile(name: String(object)) else {
                return nil
            }
            return .init(file: f, context: context)
        }
        
        public func getDirectory(name: String) async throws -> DirectoryWithContext? {
            guard let directory = try await directory.getDirectory(name: name, context: context) else {
                return nil
            }
            return .init(directory: directory, context: context)
        }
        
        public func withContext(file: File) -> FileWithContext {
            .init(file: file, context: context)
        }

        public func getFile(name: String) async -> FileWithContext? {
            guard let file = await directory.getFile(name: name) else {
                return nil
            }
            return .init(file: file, context: context)
        }
    }

    /// Represents the content of a remote S3 directory with files and sub directories.
    /// At initialisation the directory does not fetch contents, but waits until the first request arrives
    public actor Directory {
        let prefix: String
        private var files = [String: File]() {
            didSet { seriesIndex = nil }
        }
        private var seriesIndex: OmFileSeriesIndex<File>?

        public func getSeriesIndex() -> OmFileSeriesIndex<File> {
            if let seriesIndex { return seriesIndex }
            let index = OmFileSeriesIndex(files: files)
            seriesIndex = index
            return index
        }
        private var directories = [String: Directory]()
        private var lastValidated = Timestamp(0)
        private var lastAccessed = Timestamp(0)
        private var isRetired = false
        
        /// If set to an array, a revalidation is running in the background
        var revalidationQueue: [CheckedContinuation<Void, Error>]? = nil
        
        init(prefix: String) {
            OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(1, ordering: .relaxed)
            self.prefix = prefix
        }
        
        deinit {
            OmFileSystemMetrics.fileRemoteDirectoriesOpen.add(-1, ordering: .relaxed)
        }
        
        /// Revalidate the current directory using a S3 list operation. If a revalidation is already running, queue in.
        func update(context: S3ServerHealth) async throws {
            guard !isRetired else { return }
            let logger = context.logger
            guard revalidationQueue == nil else {
                OmFileSystemMetrics.fileRemoteDirectoryUpdateWaiting.add(1, ordering: .relaxed)
                defer {
                    OmFileSystemMetrics.fileRemoteDirectoryUpdateWaiting.add(-1, ordering: .relaxed)
                }
                try await withCheckedThrowingContinuation { continuation in
                    revalidationQueue?.append(continuation)
                }
                return
            }
            logger.debug("Revalidating remote directory: \(prefix)")
            revalidationQueue = []
            OmFileSystemMetrics.fileRemoteDirectoryUpdateRunning.add(1, ordering: .relaxed)
            defer {
                OmFileSystemMetrics.fileRemoteDirectoryUpdateRunning.add(-1, ordering: .relaxed)
                // Also release waiters when retirement discards an in-flight listing.
                let waiters = revalidationQueue
                revalidationQueue = nil
                waiters?.forEach { $0.resume() }
            }
            OmFileSystemMetrics.fileRemoteDirectoryUpdatedTotal.add(1, ordering: .relaxed)
            do {
                // Directory readers wait for this refresh, so use a short retry budget.
                let listed = try await S3List.s3list(server: context.getServerFor(hash: prefix.fnv1aHash64).uploadServer, client: context.client, logger: context.logger, prefix: prefix, apikey: nil, deadLineHours: 30.0 / 3600, timeoutPerRequest: .seconds(10))
                guard !isRetired else { return }
                var listedFiles = Set<String>()
                for file in listed.files {
                    let name = String(file.name.dropFirst(prefix.count))
                    listedFiles.insert(name)
                    // Keep existing object actors and directory actors alive whenever possible.
                    assert(file.eTag.hasPrefix("\""))
                    assert(file.eTag.hasSuffix("\""))
                    if let existing = files[name] {
                        await existing.updateFromDirectoryListing(context: context, objectKey: file.name, contentLength: file.fileSize, lastModified: file.modificationTime, eTag: file.eTag)
                        guard !isRetired else { return }
                    } else {
                        OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
                        files[name] = File(directory: prefix, objectName: name, contentLength: file.fileSize, lastModified: file.modificationTime, eTag: file.eTag)
                    }
                }

                var listedDirectories = Set<String>()
                for directory in listed.directories {
                    let name = String(directory.dropFirst(prefix.count).dropLast())
                    listedDirectories.insert(name)
                    if directories[name] == nil {
                        OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(1, ordering: .relaxed)
                        directories[name] = Directory(prefix: "\(prefix)\(name)/")
                    }
                }

                for name in Array(files.keys) where !listedFiles.contains(name) {
                    OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
                    if let removed = files.removeValue(forKey: name) {
                        await removed.receivedObjectDeletedError(context: context)
                    }
                }

                for name in Array(directories.keys) where !listedDirectories.contains(name) {
                    OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.add(1, ordering: .relaxed)
                    if let removed = directories.removeValue(forKey: name) {
                        await removed.retireContents(context: context)
                    }
                }

                lastValidated = .now()
            } catch {
                let waiters = revalidationQueue
                revalidationQueue = nil
                waiters?.forEach({
                    $0.resume(throwing: error)
                })
                throw error
            }
        }

        /// Retire already-loaded descendants when their directory disappears from inventory.
        private func retireContents(context: S3ServerHealth) async {
            // Set before any suspension so both pending and future listings are discarded.
            guard !isRetired else { return }
            isRetired = true
            let removedFiles = Array(files.values)
            let removedDirectories = Array(directories.values)
            files.removeAll()
            directories.removeAll()
            for file in removedFiles { await file.receivedObjectDeletedError(context: context) }
            for directory in removedDirectories { await directory.retireContents(context: context) }
        }

        /// Periodic lifecycle callback.
        /// - Revalidates directories every `revalidateIntervalSeconds` if they were revalidated at least once before.
        /// - Skips revalidation for directories that were not accessed for more than `inactiveSkipSeconds`.
        func updateRecursivelyIfRequired(
            context: S3ServerHealth,
            now: Timestamp
        ) async {
            if lastAccessed.olderThan(seconds: 30 * 60, now: now) {
                return
            }
            if lastValidated.olderThan(seconds: 120, now: now) {
                do {
                    try await update(context: context)
                } catch {
                    context.logger.warning("S3Inventory lifecycle revalidation failed for prefix '\(prefix)': \(error)")
                }
            }

            for directory in directories.values {
                await directory.updateRecursivelyIfRequired(
                    context: context,
                    now: now
                )
            }
        }
        
        func updateIfRequired(context: S3ServerHealth) async throws {
            let now = Timestamp.now()
            if lastValidated.olderThan(seconds: 10*60, now: now) {
                try await update(context: context)
            }
            lastAccessed = now
        }
        
        public func exportDirectories(directories: inout Set<String>, files: inout [String: (lastModified: Timestamp, size: Int64)]) async {
            for name in self.directories.keys {
                directories.insert(name)
            }
            for (name, attr) in self.files {
                guard files[name] == nil else {
                    continue
                }
                let version: File.FileVersion
                switch await attr.payload {
                case .none(let current), .loading(let current, _, _), .deleted(let current), .error(_, _, let current):
                    version = current
                case .ready(let revision), .updatingPreloadBackground(_, let revision):
                    version = revision.version
                }
                files[name] = (version.lastModified, Int64(version.contentLength))
            }
        }
        
        /// Get directory inside this directory and update its contents
        func getDirectory(name: String, context: S3ServerHealth) async throws -> Directory? {
            let directory = directories[name]
            try await directory?.updateIfRequired(context: context)
            return directory
        }

        /// Get a file from this directory. Does not update its contents, because directory access already refreshed it
        func getFile(name: String) -> File? {
            return files[name]
        }
    }
}
