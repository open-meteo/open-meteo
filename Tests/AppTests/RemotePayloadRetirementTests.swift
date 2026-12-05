import Foundation
import Testing
import OmFileFormat
@testable import App
@testable import OmFileIO

struct RemotePayloadRetirementTests {
    @Test(arguments: [true, false])
    func replacementRetiresOnlyDistinctCacheKeys(sameRevision: Bool) async throws {
        let fixture = try await makeElevationFile([1, 2, 3, 4])
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: fixture.path))
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let cache = AtomicCacheCoordinator(cache: try AtomicBlockCache(file: path, blockSize: 4096, blockCount: 16))
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let oldBackend = OmHttpReaderBackend(context: context, directory: "", objectName: "test.om", count: bytes.count, eTag: "\"old\"", lastModified: .init(0))
        let oldKey = cache.calculateCacheKey(fileKey: oldBackend.cacheKey, block: 0)

        // Keep reader references in this scope so returning exercises their actual deinitializers.
        func replace() async throws {
            let newBackend = OmHttpReaderBackend(context: context, directory: "", objectName: "test.om", count: bytes.count, eTag: "\"new\"", lastModified: .init(sameRevision ? 0 : 1))
            let oldReader = OmReaderBlockCache(backend: oldBackend, cache: cache, cacheKey: oldBackend.cacheKey)
            let newReader = OmReaderBlockCache(backend: newBackend, cache: cache, cacheKey: newBackend.cacheKey)
            // Metadata construction reads only cached bytes; no network is involved.
            bytes.withUnsafeBytes {
                _ = cache.cache.set(key: oldKey, value: $0)
                if !sameRevision {
                    _ = cache.cache.set(key: cache.calculateCacheKey(fileKey: newBackend.cacheKey, block: 0), value: $0)
                }
            }
            let old = try await OmFileLocalRemoteOmReader(remoteFile: oldReader)
            let new = try await OmFileLocalRemoteOmReader(remoteFile: newReader)
            if sameRevision {
                try await new.preloadBackground(from: old)
                return
            }
            #expect(newReader.deleteCachedBlocks(olderThanSeconds: 0) == 1)
            newBackend.markModified()
            do {
                try await new.preloadBackground(from: old)
                Issue.record("Expected preloading the modified replacement to fail")
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {}
            // Failure marks retirement but must not remove blocks from a still-live reader.
            #expect(oldReader.countCachedBlocks() == 1)
        }
        try await replace()
        #expect(cache.cache.contains(key: oldKey) == sameRevision)
    }
}
