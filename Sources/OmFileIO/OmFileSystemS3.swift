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
        
        /// Execute a closure with the resolved payload. May retries if file modified errors occur
        public func with<R, Payload: OmRemotePayload>(fn: (_ value: Payload) async throws -> R) async throws -> R? {
            var revision: UUID?
            do {
                if let new = await file.getPreloadingPayload(ofType: Payload.self) {
                    revision = new.id
                    do {
                        return try await fn(new.value.cachedOnly())
                    } catch OmReaderCacheError.cacheMiss {
                        // Retry the operation with the old revision below.
                    }
                }
                revision = nil
                guard let payload = try await file.resolvePayload(ofType: Payload.self, context: context) else {
                    return nil
                }
                revision = payload.id
                return try await fn(payload.value)
            } catch CurlError.fileNotFound {
                await file.receivedObjectDeletedError(context: context)
                return nil
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                guard let payload = try await file.resolvePayload(ofType: Payload.self, context: context, modified: true, failedRevision: revision) else {
                    return nil
                }
                do {
                    return try await fn(payload.value)
                } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                    // The replacement can also become stale while its preload is still pending.
                    // Retry once more. Refresh metadata only if the failed revision is still current.
                    guard let refreshed = try await file.resolvePayload(ofType: Payload.self, context: context, modified: true, failedRevision: payload.id) else { return nil }
                    return try await fn(refreshed.value)
                }
            }
        }
    }

    public actor File {
        /// Directory prefix and filename are kept separate for endpoint selection.
        public nonisolated let directory: String
        public nonisolated let objectName: String
        var contentLength: Int
        var lastModified: Timestamp
        var eTag: String
        
        /// Reference to the open-meteo file or json file
        private var payload: RemotePayloadState
        
        /// Keep the identity with the payload, including when a waiting caller resumes after a later update.
        private struct Revision: Sendable {
            let value: any OmRemotePayload
            let id = UUID()

            func typed<T: OmRemotePayload>(_ type: T.Type) -> (value: T, id: UUID) {
                guard let value = value as? T else {
                    fatalError("Unexpected payload type")
                }
                return (value, id)
            }
        }

        private enum RemotePayloadState {
            /// Payload has not been requested yet by the application
            case none
            
            /// Payload is currently initialising. Consecutive requets are queued
            case initialising([CheckedContinuation<Revision, Error>])
            
            /// Payload got initialised and should be in sync with remote server
            case ready(Revision)
            
            /// The S3 directory listing detected a modification or a HTTP request threw a file modified error. Start reloading the new payload meta data, but no preloaded data yet
            /// The old payload remains available for reads that can still use its cached blocks.
            case updatingMetaData(old: Revision, [CheckedContinuation<Revision, Error>])

            /// The new file is preloading. Try its cached blocks first, falling back to the old payload on a miss.
            case updatingPreloadBackground(old: Revision, new: Revision)
            
            /// Received HTTP file not found error, while the directory did not yet update. Returns nil if payload is requested
            case deleted
            
            /// An error occurred while initialising the payload. This could also contains unrecoverable network errors, corrupted file errors, file not found, modified errors and others.
            /// Errors are cleared every minute
            case error(Error, Timestamp)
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
            self.contentLength = contentLength
            self.lastModified = lastModified
            assert(eTag.hasPrefix("\""))
            assert(eTag.hasSuffix("\""))
            self.eTag = eTag
            payload = .none
        }
        
        deinit {
            OmFileSystemMetrics.fileRemoteOpen.add(-1, ordering: .relaxed)
        }
        
        /// Initiate cached HTTP reader
        public func makeCachedClient(context: S3ServerHealth) -> OmHttpReaderBackend{
            return OmHttpReaderBackend(context: context, directory: directory, objectName: objectName, count: contentLength, eTag: eTag, lastModified: lastModified)
        }

        /// Called from directory listing updates. Most of the times, content length and last modified did not change
        func updateFromDirectoryListing(context: S3ServerHealth, objectKey: String, contentLength: Int, lastModified: Timestamp, eTag: String) async {
            if self.contentLength == contentLength && self.lastModified == lastModified && eTag == self.eTag {
                return
            }
            OmFileSystemMetrics.fileRemoteModifiedTotal.add(1, ordering: .relaxed)
            self.contentLength = contentLength
            self.lastModified = lastModified
            assert(eTag.hasPrefix("\""))
            assert(eTag.hasSuffix("\""))
            self.eTag = eTag
            switch payload {
            case .ready(let old), .updatingPreloadBackground(_, let old):
                payload = .updatingMetaData(old: old, [])
                do {
                    let file = makeCachedClient(context: context)
                    let new = try await Revision(value: old.value.updateMetaData(file: file))
                    guard case .updatingMetaData(_, let queued) = payload else {
                        fatalError("State was not .updatingMetaData()")
                    }
                    queued.forEach {
                        $0.resume(with: .success(new))
                    }
                    startBackgroundPreload(old: old, new: new, context: context)
                } catch {
                    guard case .updatingMetaData(_, let queued) = payload else {
                        fatalError("State was not .updatingMetaData()")
                    }
                    if Self.shouldResetPayload(after: error) {
                        self.payload = .none
                    } else {
                        self.payload = .error(error, .now())
                    }
                    queued.forEach({
                        $0.resume(throwing: error)
                    })
                }
            case .error(_, _), .deleted:
                /// Old payload had an error. Just reset state
                payload = .none
            case .none:
                break
            case .initialising(_):
                break
            case .updatingMetaData(old: _, _):
                // most likely the new file is already being fetched
                break
            }
        }
        
        /// Publish metadata immediately; warming the data cache must not delay waiting readers.
        private func startBackgroundPreload(old: Revision, new: Revision, context: S3ServerHealth) {
            payload = .updatingPreloadBackground(old: old, new: new)
            Task {
                do {
                    try await new.value.preloadBackground(from: old.value)
                } catch {
                    // Preload is optional. The new payload can still fetch data on demand.
                    context.logger.warning("Background preload failed for \(directory)\(objectName): \(error)")
                }
                // Another update or deletion may have occurred while preload was suspended.
                // Even if the state is still preloading, a different identity belongs to a newer update.
                guard case .updatingPreloadBackground(_, let current) = payload, current.id == new.id else {
                    return
                }
                payload = .ready(new)
            }
        }

        /// Notify every retained revision before dropping a deleted file's payload.
        /// Finish metadata registration first so its owner can safely release queued readers.
        func receivedObjectDeletedError(context: S3ServerHealth) async {
            let retired: [any OmRemotePayload]
            switch payload {
            case .ready(let value):
                retired = [value.value]
            case .updatingPreloadBackground(let old, let new):
                retired = [old.value, new.value]
            case .initialising(let queue):
                let _: Revision? = try? await withCheckedThrowingContinuation { continuation in
                    payload = .initialising(queue + [continuation])
                }
                await receivedObjectDeletedError(context: context)
                return
            case .updatingMetaData(let old, _):
                // Retire the old revision even if metadata construction subsequently fails.
                do { try await old.value.remoteDeleted() } catch {
                    context.logger.warning("Payload retirement failed for \(directory)\(objectName): \(error)")
                }
                // Retirement suspended; inspect the current state again before registering.
                guard case .updatingMetaData(let current, let currentQueue) = payload else {
                    await receivedObjectDeletedError(context: context)
                    return
                }
                let _: Revision? = try? await withCheckedThrowingContinuation { continuation in
                    payload = .updatingMetaData(old: current, currentQueue + [continuation])
                }
                await receivedObjectDeletedError(context: context)
                return
            case .none, .error:
                retired = []
            case .deleted:
                return
            }
            // Invalidate the preload identity before invoking hooks that can suspend.
            payload = .deleted
            for value in retired {
                do { try await value.remoteDeleted() } catch {
                    context.logger.warning("Payload retirement failed for \(directory)\(objectName): \(error)")
                }
            }
        }

        /// During preloading, callers may try the replacement without fetching missing blocks.
        func getPreloadingPayload<T: OmRemotePayload>(ofType: T.Type) -> (value: T, id: UUID)? {
            guard case .updatingPreloadBackground(_, let new) = payload else { return nil }
            return (new.value as? T).map { ($0, new.id) }
        }

        /// Resolve payload
        func resolvePayload<T: OmRemotePayload>(ofType: T.Type, context: S3ServerHealth, modified: Bool = false, failedRevision: UUID? = nil) async throws -> (value: T, id: UUID)? {
            // Reset errors if they are older than one minute
            if case .error(_, let issueDate) = payload, issueDate.olderThan(seconds: 60, now: .now()) {
                payload = .none
            }
            switch payload {
            case .none:
                self.payload = .initialising([])
                do {
                    let p: T
                    if modified {
                        // File modified errors can happen if the S3 listing is already outdated the first time the file is retrieved
                        let newReader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                        context.logger.warning("Initial s3 file open but received file modified error for \(directory)\(objectName) [Old size: \(self.contentLength), new size: \(newReader.count), old etag: \(self.eTag), new etag: \(newReader.eTag), old lastModified: \(self.lastModified.iso8601_YYYY_MM_dd_HH_mm_ss), new lastModified: \(newReader.lastModified.iso8601_YYYY_MM_dd_HH_mm_ss), delta: \(Double(newReader.lastModified.timeIntervalSince1970 - lastModified.timeIntervalSince1970).asSecondsPrettyPrint)]")
                        self.contentLength = newReader.count
                        self.lastModified = newReader.lastModified
                        self.eTag = newReader.eTag
                        p = try await T(file: newReader)
                    } else {
                        p = try await T(file: makeCachedClient(context: context))
                    }
                    guard case .initialising(let queued) = payload else {
                        fatalError("State was not .initialising()")
                    }
                    let revision = Revision(value: p)
                    self.payload = .ready(revision)
                    queued.forEach {
                        $0.resume(with: .success(revision))
                    }
                    return (p, revision.id)
                } catch {
                    guard case .initialising(let queued) = payload else {
                        fatalError("State was not .initialising()")
                    }
                    // Do not cache the cancellation as terminal error.
                    if Self.shouldResetPayload(after: error) {
                        self.payload = .none
                    } else {
                        self.payload = .error(error, .now())
                    }
                    queued.forEach({
                        $0.resume(throwing: error)
                    })
                    throw error
                }
            case .initialising(let queue):
                OmFileSystemMetrics.fileRemotePayloadWaiting.add(1, ordering: .relaxed)
                defer { OmFileSystemMetrics.fileRemotePayloadWaiting.add(-1, ordering: .relaxed) }
                let revision = try await withCheckedThrowingContinuation { continuation in
                    payload = .initialising(queue + [continuation])
                }
                return (revision.value as? T).map { ($0, revision.id) }
            case .updatingMetaData(let old, let queue):
                // If the file is actively being updated, allow access to the old file, because cached responses still work
                if modified {
                    // If the access fails, enqueue to get the new file
                    OmFileSystemMetrics.fileRemotePayloadUpdateWaiting.add(1, ordering: .relaxed)
                    defer { OmFileSystemMetrics.fileRemotePayloadUpdateWaiting.add(-1, ordering: .relaxed) }
                    let payload = try await withCheckedThrowingContinuation { continuation in
                        self.payload = .updatingMetaData(old: old, queue + [continuation])
                    }
                    return payload.typed(T.self)
                }
                return old.typed(T.self)
            case .updatingPreloadBackground(let old, let new):
                guard modified else {
                    return old.typed(T.self)
                }
                guard failedRevision == new.id else {
                    return new.typed(T.self)
                }
                // The replacement itself failed. Its preload must not republish it after refresh.
                payload = .ready(new)
                return try await resolvePayload(ofType: T.self, context: context, modified: true, failedRevision: new.id)
            case .ready(let payload):
                guard modified, failedRevision == payload.id else { return payload.typed(T.self) }
                // Old file got modified, we have to download it from the remote server again
                // At this stage there could be dozens of failing calls coming in
                self.payload = .updatingMetaData(old: payload, [])
                do {
                    let newReader = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
                    self.contentLength = newReader.count
                    self.lastModified = newReader.lastModified
                    self.eTag = newReader.eTag
                    let new = try await Revision(value: payload.value.updateMetaData(file: newReader))
                    guard case .updatingMetaData(old: _, let queued) = self.payload else {
                        fatalError("State was not .updatingMetaData()")
                    }
                    queued.forEach({
                        $0.resume(returning: new)
                    })
                    startBackgroundPreload(old: payload, new: new, context: context)
                    return new.typed(T.self)
                } catch {
                    guard case .updatingMetaData(old: _, let queued) = self.payload else {
                        fatalError("State was not .updatingMetaData()")
                    }
                    if Self.shouldResetPayload(after: error) {
                        self.payload = .none
                    } else {
                        self.payload = .error(error, .now())
                    }
                    queued.forEach({
                        $0.resume(throwing: error)
                    })
                    throw error
                }
            case .deleted:
                return nil
            case .error(let error, _):
                throw error
            }
        }
    }

    public struct DirectoryWithContext: OmFileSystemDirectory {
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
                files[name] = await (attr.lastModified, Int64(attr.contentLength))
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
