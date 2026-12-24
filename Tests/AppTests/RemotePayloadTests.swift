@testable import App
import Testing
import Vapor
import Synchronization
@testable import OmFileIO
import OmTime

private enum MetadataTestError: Error { case failed }

private actor PreloadGate {
    private var metadata: (gate: PreloadGate, fails: Bool)?
    private(set) var cachedOnlyAttempts = 0

    func buildCachedView(missFirst: Bool) throws {
        cachedOnlyAttempts += 1
        if missFirst && cachedOnlyAttempts == 1 { throw OmReaderCacheError.cacheMiss }
    }

    func holdMetadata(on gate: PreloadGate, fails: Bool = false) {
        metadata = (gate, fails)
    }

    func waitForMetadata() async throws {
        guard let pending = metadata else { return }
        metadata = nil
        await pending.gate.run()
        if pending.fails { throw MetadataTestError.failed }
    }

    private nonisolated let completionState = Mutex((deletions: 0, continuation: Optional<CheckedContinuation<Void, Never>>.none))

    nonisolated var deletions: Int { completionState.withLock { $0.deletions } }

    nonisolated func deleted() {
        let continuation = completionState.withLock { state in
            state.deletions += 1
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume()
    }

    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func run() async {
        await withCheckedContinuation { continuation in
            let deleted = completionState.withLock { state in
                guard state.deletions == 0 else { return true }
                state.continuation = continuation
                return false
            }
            started = true
            startWaiters.forEach { $0.resume() }
            startWaiters.removeAll()
            if deleted { continuation.resume() }
        }
    }

    func finish() {
        let continuation = completionState.withLock { state in
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume()
    }
}

private struct TestRemotePayload: OmRemotePayload {
    static let initializationGates = Mutex([String: PreloadGate]())
    let version: String
    let gate: PreloadGate
    var cacheOnly = false

    init(file: OmHttpReaderBackend) async throws {
        if let gate = Self.initializationGates.withLock({ $0.removeValue(forKey: file.object) }) {
            await gate.run()
        }
        version = file.eTag
        gate = PreloadGate()
    }

    func cachedOnly() async throws -> Self {
        try await gate.buildCachedView(missFirst: version == "\"miss-first\"")
        var copy = self
        copy.cacheOnly = true
        return copy
    }

    func updateMetaData(file: OmHttpReaderBackend) async throws -> Self {
        try await gate.waitForMetadata()
        return try await Self(file: file)
    }

    func preloadBackground(from previous: any OmRemotePayload) async throws {
        await gate.run()
        if version == "\"failure\"" { throw CancellationError() }
    }

    func markAsRemoteDeleted() { gate.deleted() }
}

// Test-only inspection of the replacement while its preload is held by a gate.
private extension OmRemoteFile {
    func hasVersion(eTag: String, contentLength: Int? = nil) -> Bool {
        let version: FileVersion
        switch payload {
        case .loading(let current, _), .none(let current), .deleted(let current), .error(_, _, let current):
            version = current
        case .ready(let revision), .updatingPreloadBackground(_, let revision, _):
            version = revision.version
        }
        return version.eTag == eTag && (contentLength == nil || version.contentLength == contentLength)
    }

    func preloadingPayload() -> ResolvedPayload<TestRemotePayload>? {
        guard case .updatingPreloadBackground(_, let new, _) = payload else { return nil }
        return ResolvedPayload(revision: new)
    }
}

struct RemotePayloadTests {
    @Test(arguments: [false, true])
    func concurrentReadersShareCachedView(missFirst: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let remote = OmRemoteFileWithContext(file: file, context: context)
        _ = try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)
        let version = missFirst ? "\"miss-first\"" : "\"new\""
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: version)
        let new = try #require(await file.preloadingPayload()?.value)
        await new.gate.waitUntilStarted()
        if missFirst {
            let fallback = try await remote.with { (value: TestRemotePayload) in value.version }
            #expect(fallback == "\"old\"")
        }
        try await (0..<16).foreachConcurrent(nConcurrent: 16) { _ in
            let result = try await remote.with { (value: TestRemotePayload) in value.cacheOnly && value.version == version }
            #expect(result == true)
        }
        #expect(await new.gate.cachedOnlyAttempts == (missFirst ? 2 : 1))
        await new.gate.finish()
    }

    @Test(arguments: ["hit", "miss", "bothMiss"])
    func triesCachedReplacementBeforeOldPayload(scenario: String) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        _ = try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        let new = try #require(await file.preloadingPayload()?.value)
        await new.gate.waitUntilStarted()
        var attempts = [String]()
        let result = try await OmRemoteFileWithContext(file: file, context: context).with { (payload: TestRemotePayload) in
            attempts.append(payload.cacheOnly ? "cached" : payload.version)
            if payload.cacheOnly && scenario != "hit" { throw OmReaderCacheError.cacheMiss }
            if payload.version == "\"old\"" && scenario == "bothMiss" {
                throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
            }
            return payload.version
        }
        #expect(result == (scenario == "miss" ? "\"old\"" : "\"new\""))
        let expected = scenario == "hit" ? ["cached"] : scenario == "miss" ? ["cached", "\"old\""] : ["cached", "\"old\"", "\"new\""]
        #expect(attempts == expected)
        await new.gate.finish()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while await file.preloadingPayload() != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        let ready = try await OmRemoteFileWithContext(file: file, context: context).with { (payload: TestRemotePayload) in
            #expect(!payload.cacheOnly)
            return payload.version
        }
        #expect(ready == "\"new\"")
    }

    @Test func lateModificationFromOldReaderReusesReadyReplacement() async throws {
        // No endpoint is configured: a redundant HEAD would fail the request.
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let inFlight = PreloadGate()
        let read = Task {
            try await OmRemoteFileWithContext(file: file, context: context).with { (payload: TestRemotePayload) in
                if payload.version == "\"old\"" {
                    await inFlight.run()
                    throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
                }
                return payload.gate
            }
        }
        await inFlight.waitUntilStarted()
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        let replacement = try #require(await file.preloadingPayload())
        await replacement.value.gate.waitUntilStarted()
        await replacement.value.gate.finish()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while await file.preloadingPayload() != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await inFlight.finish()
        #expect(try await read.value === replacement.value.gate)
    }

    @Test(arguments: [false, true])
    func lateDeletionFromOldReaderPreservesReplacement(preloading: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let inFlight = PreloadGate()
        let read = Task {
            try await OmRemoteFileWithContext(file: file, context: context).with { (_: TestRemotePayload) -> Int in
                await inFlight.run()
                throw CurlError.fileNotFound
            }
        }
        await inFlight.waitUntilStarted()
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        let new = try #require(await file.preloadingPayload())
        await new.value.gate.waitUntilStarted()
        if !preloading {
            await new.value.gate.finish()
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while await file.preloadingPayload() != nil {
                try #require(ContinuousClock.now < deadline)
                await Task.yield()
            }
        }
        await inFlight.finish()
        #expect(try await read.value == nil)
        #expect(new.value.gate.deletions == 0)
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context, request: .retryInitialization)?.revision === new.revision)
        await new.value.gate.finish()
    }

    @Test func supersededPreloadCannotPublishMatchingVersion() async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        _ = try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"a\"")
        let first = try #require(await file.preloadingPayload())
        await first.value.gate.waitUntilStarted()
        await file.updateFromDirectoryListing(context: context, contentLength: 3, lastModified: Timestamp(2), eTag: "\"b\"")
        let middle = try #require(await file.preloadingPayload())
        await middle.value.gate.waitUntilStarted()
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"a\"")
        let latest = try #require(await file.preloadingPayload())
        await latest.value.gate.waitUntilStarted()
        #expect(first.revision.version == latest.revision.version)
        #expect(first.value.gate !== latest.value.gate)

        // A -> B -> A has equal versions but distinct preload owners.
        await first.value.gate.finish()
        await middle.value.gate.finish()
        for _ in 0..<100 {
            await Task.yield()
            #expect(await file.preloadingPayload()?.value.gate === latest.value.gate)
        }
        await latest.value.gate.finish()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while await file.preloadingPayload() != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value.gate === latest.value.gate)
    }

    @Test func listingIgnoredDuringInitialization() async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let object = UUID().uuidString
        let gate = PreloadGate()
        TestRemotePayload.initializationGates.withLock { $0[object] = gate }
        let file = OmRemoteFile(directory: "", objectName: object, contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let initializing = Task { try await file.resolvePayload(ofType: TestRemotePayload.self, context: context) }
        await gate.waitUntilStarted()
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        #expect(await file.hasVersion(eTag: "\"old\""))
        await gate.finish()
        let original = try #require(await initializing.value)
        #expect(original.value.version == "\"old\"")
        // A later periodic listing can apply the update once initialization has finished.
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        let replacement = try #require(await file.preloadingPayload())
        #expect(replacement.value.version == "\"new\"")
        await replacement.value.gate.waitUntilStarted()
        await replacement.value.gate.finish()
    }

    @Test(arguments: [false, true])
    func listingIgnoredDuringMetadataLoad(metadataFails: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        _ = try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"first\"")
        let first = try #require(await file.preloadingPayload())
        await first.value.gate.waitUntilStarted()
        let metadata = PreloadGate()
        await first.value.gate.holdMetadata(on: metadata, fails: metadataFails)
        let updating = Task {
            await file.updateFromDirectoryListing(context: context, contentLength: 3, lastModified: Timestamp(2), eTag: "\"second\"")
        }
        await metadata.waitUntilStarted()
        // The superseded preload must not publish while the next metadata build is suspended.
        await first.value.gate.finish()
        let readers = (0..<8).map { _ in
            Task { try await file.resolvePayload(ofType: TestRemotePayload.self, context: context, request: .retryRevision(first.revision)) }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while await file.waitingReaders < readers.count {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await file.updateFromDirectoryListing(context: context, contentLength: 4, lastModified: Timestamp(3), eTag: "\"latest\"")
        #expect(await file.hasVersion(eTag: "\"second\""))
        await metadata.finish()
        await updating.value
        for reader in readers {
            do {
                let loaded = try await reader.value
                #expect(!metadataFails)
                #expect(loaded?.value.version == "\"second\"")
            } catch MetadataTestError.failed {
                #expect(metadataFails)
            }
        }
        if let replacement = await file.preloadingPayload() {
            await replacement.value.gate.waitUntilStarted()
            await replacement.value.gate.finish()
        }
        #expect(await file.hasVersion(eTag: "\"second\""))
        await file.updateFromDirectoryListing(context: context, contentLength: 4, lastModified: Timestamp(3), eTag: "\"latest\"")
        let latest = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context, request: metadataFails ? .read : .retryInitialization))
        #expect(latest.value.version == "\"latest\"")
        if let preloading = await file.preloadingPayload() {
            await preloading.value.gate.waitUntilStarted()
            await preloading.value.gate.finish()
        }
    }

    @Test(arguments: [false, true])
    func deletionDuringMetadataLoadDoesNotOverwriteOwner(metadataFails: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let old = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context))
        let metadata = PreloadGate()
        await old.value.gate.holdMetadata(on: metadata, fails: metadataFails)
        let updating = Task {
            await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
        }
        await metadata.waitUntilStarted()
        let deleting = Task { await file.retire() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while old.value.gate.deletions == 0 {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await file.updateFromDirectoryListing(context: context, contentLength: 3, lastModified: Timestamp(2), eTag: "\"latest\"")
        #expect(await file.hasVersion(eTag: "\"new\""))
        await metadata.finish()
        await updating.value
        // Capture any replacement before deletion drops it so its optional preload can finish.
        let replacement = await file.preloadingPayload()
        await deleting.value
        if let replacement {
            await replacement.value.gate.waitUntilStarted()
            await replacement.value.gate.finish()
        }
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context) == nil)
    }

    @Test func modifiedBackendRejectsReadsWithoutContactingServer() async throws {
        // With no endpoints, attempting network access would fail with a server selection error.
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let backend = OmHttpReaderBackend(context: context, directory: "", objectName: "test.om", count: 1, eTag: "\"old\"", lastModified: Timestamp(0))
        backend.markModified()

        for _ in 0..<2 {
            do {
                _ = try await backend.getData(offset: 0, count: 1)
                Issue.record("A modified backend must reject reads")
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {}
        }
        do {
            _ = try await backend.withData(offset: 0, count: 1) { $0.count }
            Issue.record("A modified backend must reject reads")
        } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {}
    }

    @Test(arguments: [false, true])
    func metadataAvailableBeforePreloadFinishes(preloadFails: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let old = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context))
        let version = preloadFails ? "\"failure\"" : "\"new\""
        await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: version)
        let new = try #require(await file.preloadingPayload()?.value)
        await new.gate.waitUntilStarted()

        // Cached requests keep using the old version while retries can use the new metadata.
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value.version == "\"old\"")
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context, request: .retryRevision(old.revision))?.value.version == version)
        await new.gate.finish()

        // Failed optional preload must also publish the new payload for on-demand reads.
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value.version != version {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }

    @Test(arguments: [false, true])
    func deletionRetiresRetainedPayloads(preloading: Bool) async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let old = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value)
        var new: TestRemotePayload?
        if preloading {
            await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
            new = await file.preloadingPayload()?.value
            await new?.gate.waitUntilStarted()
        }
        let result: Int? = try await OmRemoteFileWithContext(file: file, context: context).with { (_: TestRemotePayload) in
            throw CurlError.fileNotFound
        }
        #expect(result == nil)
        await file.retire()
        #expect(old.gate.deletions == 1)
        if let new {
            #expect(new.gate.deletions == 1)
            await new.gate.finish()
        }
        #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context) == nil)
    }

    @Test func relistedVersionRecoversAfterNotFound() async throws {
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let remote = OmRemoteFileWithContext(file: file, context: context)
        let original = try #require(try await remote.with { (payload: TestRemotePayload) in payload.gate })
        let missing: Int? = try await remote.with { (_: TestRemotePayload) in throw CurlError.fileNotFound }
        #expect(missing == nil)
        #expect(try await remote.with { (payload: TestRemotePayload) in payload.version } == nil)
        await file.updateFromDirectoryListing(context: context, contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
        let restored = try #require(try await remote.with { (payload: TestRemotePayload) in payload })
        #expect(restored.version == "\"old\"")
        #expect(restored.gate !== original)
    }

    @Test func inventoryRemovalNotifiesPayload() async throws {
        let app = try await Application.make(.testing)
        let deleted = Mutex(false)
        do {
            app.get { request -> String in
                let prefix = request.query[String.self, at: "prefix"] ?? ""
                if prefix != "data_run/dwd_icon/" {
                    let child = prefix.isEmpty ? "data_run/" : "data_run/dwd_icon/"
                    return "<ListBucketResult><CommonPrefixes><Prefix>\(child)</Prefix></CommonPrefixes></ListBucketResult>"
                }
                if deleted.withLock({ $0 }) { return "<ListBucketResult/>" }
                return """
                <ListBucketResult><Contents><Key>data_run/dwd_icon/latest.json</Key><Size>1</Size>
                <LastModified>2026-11-11T12:00:00.000Z</LastModified>
                <ETag>&quot;old&quot;</ETag></Contents></ListBucketResult>
                """
            }
            try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [
                .init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)
            ], checksHealth: false)
            let fs = try OmFileSystemManager(paths: [:], server: context)
            try await fs.refreshListing("")
            let file = try #require(try await fs.file(at: "data_run/dwd_icon/latest.json", remote: true)?.remote?.file)
            let payload = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value)
            deleted.withLock { $0 = true }
            try await fs.refreshListing("data_run/dwd_icon/")
            #expect(try await fs.file(at: "data_run/dwd_icon/latest.json", remote: true)?.remote?.file == nil)
            #expect(payload.gate.deletions == 1)
            #expect(try await file.resolvePayload(ofType: TestRemotePayload.self, context: context) == nil)
        } catch {
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
            throw error
        }
        await app.http.server.shared.shutdown()
        try await app.asyncShutdown()
    }

    @Test func retiredDirectoryDiscardsInFlightListing() async throws {
        let app = try await Application.make(.testing)
        let state = Mutex((removed: false, hold: false))
        let gate = PreloadGate()
        do {
            app.get { request async -> String in
                if (request.query[String.self, at: "prefix"] ?? "").isEmpty {
                    return "<ListBucketResult><CommonPrefixes><Prefix>data_run/</Prefix></CommonPrefixes></ListBucketResult>"
                }
                let current = state.withLock { $0 }
                if request.query[String.self, at: "prefix"] == "data_run/dwd_icon/" {
                    if current.hold { await gate.run() }
                    return """
                    <ListBucketResult><Contents><Key>data_run/dwd_icon/latest.json</Key><Size>1</Size>
                    <LastModified>2026-11-11T12:00:00.000Z</LastModified>
                    <ETag>&quot;old&quot;</ETag></Contents>
                    <CommonPrefixes><Prefix>data_run/dwd_icon/2026/</Prefix></CommonPrefixes></ListBucketResult>
                    """
                }
                return current.removed ? "<ListBucketResult/>" : "<ListBucketResult><CommonPrefixes><Prefix>data_run/dwd_icon/</Prefix></CommonPrefixes></ListBucketResult>"
            }
            try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [
                .init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)
            ], checksHealth: false)
            let fs = try OmFileSystemManager(paths: [:], server: context)
            try await fs.refreshListing("")
            let file = try #require(try await fs.file(at: "data_run/dwd_icon/latest.json", remote: true)?.remote?.file)
            let payload = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value)
            state.withLock { $0 = (removed: true, hold: true) }
            let updating = Task { try await fs.refreshListing("data_run/dwd_icon/") }
            await gate.waitUntilStarted()
            try await fs.refreshListing("data_run/")
            await gate.finish()
            try await updating.value
            #expect(payload.gate.deletions == 1)
            #expect(try await fs.file(at: "data_run/dwd_icon/latest.json", remote: true)?.remote?.file == nil)
            #expect(try await fs.listObjectsXML(path: "data_run/dwd_icon/", localOnly: false).xmlFirst("KeyCount") == "0")
            // A retired actor must not issue another listing, which would block on the gate.
            try await fs.refreshListing("data_run/dwd_icon/")
            #expect(try await fs.file(at: "data_run/dwd_icon/latest.json", remote: true)?.remote?.file == nil)
        } catch {
            await gate.finish()
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
            throw error
        }
        await app.http.server.shared.shutdown()
        try await app.asyncShutdown()
    }

    @Test func listingIgnoredDuringHeadRefresh() async throws {
        let app = try await Application.make(.testing)
        let head = PreloadGate()
        do {
            app.on(.HEAD, "test.om") { _ async -> Response in
                await head.run()
                return Response(status: .ok, headers: [
                    "Content-Length": "2", "ETag": "\"head\"",
                    "Last-Modified": "Wed, 11 Nov 2026 12:00:00 GMT"
                ])
            }
            try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [
                .init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)
            ], checksHealth: false)
            let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
            let old = try #require(await file.resolvePayload(ofType: TestRemotePayload.self, context: context))
            let refreshing = Task {
                try await file.resolvePayload(ofType: TestRemotePayload.self, context: context, request: .retryRevision(old.revision))
            }
            await head.waitUntilStarted()
            await file.updateFromDirectoryListing(context: context, contentLength: 3, lastModified: Timestamp(2), eTag: "\"latest\"")
            #expect(await file.hasVersion(eTag: "\"old\""))
            await head.finish()
            let refreshed = try #require(await refreshing.value)
            #expect(refreshed.value.version == "\"head\"")
            await refreshed.value.gate.waitUntilStarted()
            await refreshed.value.gate.finish()
            #expect(await file.hasVersion(eTag: "\"head\""))
            await file.updateFromDirectoryListing(context: context, contentLength: 3, lastModified: Timestamp(2), eTag: "\"latest\"")
            let latest = try #require(await file.preloadingPayload())
            #expect(latest.value.version == "\"latest\"")
            #expect(await file.hasVersion(eTag: "\"latest\""))
            #expect(latest.revision.version.contentLength == 3)
            await latest.value.gate.waitUntilStarted()
            await latest.value.gate.finish()
        } catch {
            await head.finish()
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
            throw error
        }
        await app.http.server.shared.shutdown()
        try await app.asyncShutdown()
    }

    @Test(arguments: [true, false])
    func staleReplacementRefreshes(preloading: Bool) async throws {
        let app = try await Application.make(.testing)
        do {
            app.on(.HEAD, "test.om") { _ -> Response in
                Response(status: .ok, headers: [
                    "Content-Length": "3", "ETag": "\"latest\"",
                    "Last-Modified": "Wed, 11 Nov 2026 12:00:00 GMT"
                ])
            }
            try await app.http.server.shared.start(address: .hostname("127.0.0.1", port: 0))
            let port = try #require(app.http.server.shared.localAddress?.port)
            let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [
                .init(rawEndpoint: "http://127.0.0.1:\(port)/", profile: nil)
            ], checksHealth: false)
            let file = OmRemoteFile(directory: "", objectName: "test.om", contentLength: 1, lastModified: Timestamp(0), eTag: "\"old\"")
            _ = try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value
            await file.updateFromDirectoryListing(context: context, contentLength: 2, lastModified: Timestamp(1), eTag: "\"new\"")
            let pending = try #require(await file.preloadingPayload()?.value)
            await pending.gate.waitUntilStarted()
            if !preloading {
                await pending.gate.finish()
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                while await file.preloadingPayload() != nil {
                    try #require(ContinuousClock.now < deadline)
                    await Task.yield()
                }
            }

            let latest = try #require(await OmRemoteFileWithContext(file: file, context: context).with { (payload: TestRemotePayload) in
                guard payload.version == "\"latest\"" else {
                    throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
                }
                return payload
            })
            await latest.gate.waitUntilStarted()
            #expect(latest.version == "\"latest\"")
            // Finishing the superseded task must not publish its stale replacement.
            await pending.gate.finish()
            await latest.gate.finish()
            let deadline = ContinuousClock.now.advanced(by: .seconds(60))
            while try await file.resolvePayload(ofType: TestRemotePayload.self, context: context)?.value.version != latest.version {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(1))
            }
        } catch {
            await app.http.server.shared.shutdown()
            try await app.asyncShutdown()
            throw error
        }
        await app.http.server.shared.shutdown()
        try await app.asyncShutdown()
    }
}

private extension OmFileSystemManager {
    func refreshListing(_ prefix: Substring) async throws {
        if let node = try await directory(prefix, remote: true, refresh: false) {
            try await updateRemote(node)
        }
    }
}
