import Foundation
import Synchronization
@testable import OmFileIO
import Testing
import OmFileFormat

@Suite struct OmReaderTests {
    private func cachedBlocks<Storage>(in coordinator: AtomicCacheCoordinator<Storage>, fileKey: UInt64, fileSize: Int) -> [Int] {
        (0..<fileSize.divideRoundedUp(divisor: coordinator.cache.blockSize)).filter {
            coordinator.cache.contains(key: coordinator.calculateCacheKey(fileKey: fileKey, block: $0))
        }
    }

    @Test func preloadAgeFiltersBothThresholdsWithoutRefreshingHistory() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let cache = try AtomicBlockCache(file: path, blockSize: 64, blockCount: 16)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(count: 256)), cache: coordinator, cacheKey: 123)
        let keys = (0..<4).map { coordinator.calculateCacheKey(fileKey: 123, block: $0) }
        for key in keys { cache.set(key: key, value: Data(count: 64)) }
        let now = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        let before = cache.data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for slot in 0..<16 {
                var entry = entries[slot].load(ordering: .relaxed)
                guard let block = keys.firstIndex(of: UInt64(entry.first)) else { continue }
                let time = block < 2 ? now - 1800 * 1_000_000_000 : now
                let reads: UInt = block.isMultiple(of: 2) ? 51 : 10001
                entry.second = (time & AtomicBlockCache<MmapFile>.timestampMask) | (reads << 1) | 1
                entries[slot].store(entry, ordering: .relaxed)
            }
            return (0..<16).map { entries[$0].load(ordering: .relaxed).second }
        }
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 70, unconditionalReads: 10000) == [2..<4])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 100, unconditionalReads: 10000, maxAgeSeconds: .max) == [0..<4])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 70, unconditionalReads: 10000, maxAgeSeconds: 0).isEmpty)
        let after = cache.data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            return (0..<16).map { entries[$0].load(ordering: .relaxed).second }
        }
        #expect(after == before)
    }

    @Test func cachedReadStatistics() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let coordinator = AtomicCacheCoordinator(cache: try AtomicBlockCache(file: path, blockSize: 64, blockCount: 16))
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(count: 129)), cache: coordinator, cacheKey: 123)
        try await reader.preloadBlocks(blocks: [0..<3])
        for block in 0..<3 {
            #expect(coordinator.cache.accessCount(key: coordinator.calculateCacheKey(fileKey: 123, block: block)) == 0)
        }
        // Cached-only and ordinary reads share the cache entry's counter.
        _ = try await reader.getData(offset: 0, count: 1)
        _ = try reader.cachedOnly().getData(offset: 0, count: 1)
        #expect(coordinator.cache.accessCount(key: coordinator.calculateCacheKey(fileKey: 123, block: 0)) == 2)
        #expect(reader.blocksToPreload(minimumReads: 1, maximumFilePercent: 70, unconditionalReads: 10000) == [0..<1])
        #expect(reader.blocksToPreload(minimumReads: 1, maximumFilePercent: 70, unconditionalReads: 10000) == [0..<1])
        #expect(coordinator.cache.accessCount(key: coordinator.calculateCacheKey(fileKey: 123, block: 0)) == 2)
        #expect(reader.deleteCachedBlocks(olderThanSeconds: 0) == 3)
        #expect(reader.blocksToPreload(minimumReads: 0, maximumFilePercent: 100, unconditionalReads: 10000).isEmpty)
    }

    @Test func preloadStatisticsThresholdsAndCap() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let coordinator = AtomicCacheCoordinator(cache: try AtomicBlockCache(file: path, blockSize: 64, blockCount: 16))
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(count: 640)), cache: coordinator, cacheKey: 123)
        for block in 0..<10 {
            coordinator.cache.set(key: coordinator.calculateCacheKey(fileKey: 123, block: block), value: Data(count: 64))
            for _ in 0..<(block == 0 ? 50 : 51 + block) {
                _ = coordinator.cache.get(key: coordinator.calculateCacheKey(fileKey: 123, block: block), count: 1)
            }
        }
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 70, unconditionalReads: 10000) == [3..<10])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 100, unconditionalReads: 10000) == [1..<10])
        for _ in 50..<10000 { _ = coordinator.cache.get(key: coordinator.calculateCacheKey(fileKey: 123, block: 0), count: 1) }
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 0, unconditionalReads: 10000).isEmpty)
        _ = coordinator.cache.get(key: coordinator.calculateCacheKey(fileKey: 123, block: 0), count: 1)
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 0, unconditionalReads: 10000) == [0..<1])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 70, unconditionalReads: 10000) == [0..<1, 4..<10])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 0, unconditionalReads: 10000, scaledToFileSize: 1280) == [0..<2])
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 0, unconditionalReads: 10000, scaledToFileSize: 0).isEmpty)
        #expect(reader.blocksToPreload(minimumReads: 50, maximumFilePercent: 10, unconditionalReads: 55) == [0..<1, 5..<10])
    }

    @Test func rejectsInvalidRangesBeforeReadingOrScheduling() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let cache = AtomicCacheCoordinator(cache: try AtomicBlockCache(file: path, blockSize: 64, blockCount: 2))
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(count: 65)), cache: cache, cacheKey: 123)

        // Warm the partial final block so a cache hit must still respect EOF.
        #expect(try await reader.getData(offset: 64, count: 1) == Data([0]))
        for (offset, count) in [(-1, 1), (0, -1), (64, 2), (66, 0), (1, Int.max), (22_263_659_233_280, 64)] {
            let error = OmReaderCacheError.invalidReadRange(offset: offset, count: count, fileSize: 65)
            await #expect(throws: error) { try await reader.prefetchData(offset: offset, count: count) }
            await #expect(throws: error) { try await reader.getData(offset: offset, count: count) }
            #expect(throws: error) { try reader.cachedOnly().getData(offset: offset, count: count) }
        }
        try await reader.prefetchData(offset: 65, count: 0)
        #expect(try await reader.getData(offset: 65, count: 0).isEmpty)
    }

    @Test func cacheOnlyReadsNeverFetchMissingBlocks() async throws {
        let blockSize = 64 * 1024
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let cache = try AtomicBlockCache(file: path, blockSize: blockSize, blockCount: 256)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        // A modified HTTP backend throws a different error if any fetch reaches it.
        let context = S3ServerHealth(client: .shared, logger: .init(label: "test"), servers: [], checksHealth: false)
        let backend = OmHttpReaderBackend(context: context, directory: "", objectName: "test.om", count: 130 * blockSize, eTag: "\"new\"", lastModified: .init(0))
        backend.markModified()
        let reader = OmReaderBlockCache(backend: backend, cache: coordinator, cacheKey: 123).cachedOnly()
        for block in [127, 129] {
            cache.set(key: coordinator.calculateCacheKey(fileKey: 123, block: block), value: Data(repeating: UInt8(block), count: blockSize))
        }
        #expect(try await reader.getData(offset: 127 * blockSize + 17, count: 31) == Data(repeating: 127, count: 31))
        do {
            _ = try await reader.getData(offset: 127 * blockSize, count: 3 * blockSize)
            Issue.record("Missing blocks must fail locally")
        } catch OmReaderCacheError.cacheMiss {}
        cache.set(key: coordinator.calculateCacheKey(fileKey: 123, block: 128), value: Data(repeating: 128, count: blockSize))
        let expected = Data(repeating: 127, count: blockSize - 17) + Data(repeating: 128, count: blockSize) + Data(repeating: 129, count: blockSize - 17)
        #expect(try await reader.getData(offset: 127 * blockSize + 17, count: expected.count) == expected)
        #expect(try await reader.getData(offset: 130 * blockSize, count: 0).isEmpty)
    }

    private func waitForPrefetch(sourceLocation: SourceLocation = #_sourceLocation, _ ready: () -> Bool) async throws {
        // Allow for executor contention from unrelated tests in the full Linux CI suite.
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready(), "Timed out waiting for background prefetch", sourceLocation: sourceLocation)
    }

    @Test(arguments: [
        (640, 1280, [2..<4, 9..<10], [4..<8, 18..<20]),
        (640, 320, [2..<4, 9..<10], [1..<2, 4..<5]),
        (640, 640, [2..<4, 9..<10], [2..<4, 9..<10]),
        (640, 100, [2..<3, 4..<5, 9..<10], [0..<2]),
        (100, 150, [1..<2], [1..<3]),
        (640, 0, [2..<4], []),
        (0, 640, [], [])
    ])
    func scalePreloadBlocks(oldSize: Int, newSize: Int, active: [Range<Int>], expected: [Range<Int>]) async throws {
        let blockSize = 64
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        // Backend fetches require storage that supports concurrent access.
        let cache = AtomicCacheCoordinator(cache: try AtomicBlockCache(file: path, blockSize: blockSize, blockCount: 128))
        let old = OmReaderBlockCache(backend: DataAsClass(data: Data(repeating: 1, count: oldSize)), cache: cache, cacheKey: 123)
        try await old.preloadBlocks(blocks: active)
        // Preloading alone does not count as access. Read each selected range before
        // exercising the production counter-based selection and scaling path.
        for range in active {
            let offset = range.lowerBound * blockSize
            _ = try await old.getData(offset: offset, count: min(range.upperBound * blockSize, oldSize) - offset)
        }
        #expect(old.blocksToPreload(minimumReads: 0, maximumFilePercent: 100, unconditionalReads: .max) == active)
        let scaled = old.blocksToPreload(minimumReads: 0, maximumFilePercent: 100, unconditionalReads: .max, scaledToFileSize: newSize)
        #expect(scaled == expected)

        let replacement = OmReaderBlockCache(backend: DataAsClass(data: Data(repeating: 2, count: newSize)), cache: cache, cacheKey: 456)
        try await replacement.preloadBlocks(blocks: scaled)
        #expect(cachedBlocks(in: cache, fileKey: replacement.cacheKey, fileSize: newSize) == expected.flatMap { $0 })
        for range in expected {
            let offset = range.lowerBound * blockSize
            let count = min(range.upperBound * blockSize, newSize) - offset
            #expect(try await replacement.getData(offset: offset, count: count) == Data(repeating: 2, count: count))
        }
    }

    @Test(arguments: ["read", "preload", "prefetch", "existing"])
    func blockCacheAcrossSuperBlockBoundary(path: String) async throws {
        let blockSize = 64 * 1024
        let blocks = 127..<130 // Straddles the 8 MB boundary at block 128.
        var contents = Data()
        for block in 0..<130 {
            contents.append(Data(repeating: UInt8(block), count: blockSize))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("block-cache-\(UUID().uuidString).bin").path
        defer { try? FileManager.default.removeItem(atPath: file) }
        let cache = try AtomicBlockCache(file: file, blockSize: blockSize, blockCount: 256)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        let reader = OmReaderBlockCache(backend: DataAsClass(data: contents), cache: coordinator, cacheKey: 123)
        let offset = blocks.lowerBound * blockSize + 17
        let count = blocks.count * blockSize - 34
        let expected = contents.subdata(in: offset..<offset + count)

        switch path {
        case "read":
            #expect(try await reader.getData(offset: offset, count: count) == expected)
        case "preload":
            try await reader.preloadBlocks(blocks: [blocks])
        case "existing":
            // Seed entries using main's original fetch/prefetch placement.
            for block in blocks {
                let key = UInt64(123).addFnv1aHash(UInt64(block / 128)) &+ UInt64(block)
                cache.set(key: key, value: Data(repeating: UInt8(block), count: blockSize))
            }
        default:
            try await reader.prefetchData(offset: offset, count: count)
        }
        if path == "prefetch" {
            try await waitForPrefetch { cachedBlocks(in: coordinator, fileKey: reader.cacheKey, fileSize: reader.count) == Array(blocks) }
        }

        #expect(cachedBlocks(in: coordinator, fileKey: reader.cacheKey, fileSize: reader.count) == Array(blocks))
        for block in blocks {
            let cached = try #require(cache.get(key: coordinator.calculateCacheKey(fileKey: reader.cacheKey, block: block), count: 1))
            let cachedAddress = UInt(bitPattern: cached.baseAddress!)
            // A single-block hit must borrow the cache buffer, including after 8 MB.
            try await reader.withData(offset: block * blockSize + 17, count: 31) { data in
                #expect(UInt(bitPattern: data.baseAddress!) == cachedAddress + 17)
                #expect(Data(data) == Data(repeating: UInt8(block), count: 31))
            }
        }
        #expect(try await reader.getData(offset: offset, count: count) == expected)
        #expect(reader.deleteCachedBlocks(olderThanSeconds: 0) == blocks.count)
        #expect(reader.countCachedBlocks() == 0)
    }

    @Test func httpRead() async throws {
        let directory = "data/dwd_icon_d2_eps/static/"
        let objectName = "HSURF.om"
        let context = S3ServerHealth(client: .shared, logger: .init(label: "logger"), servers: [.init(rawEndpoint: "https://openmeteo.s3.amazonaws.com/", profile: nil)])
        let readFn = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
        let read = try await OmFileReader(fn: readFn).expectArray(of: Float.self)
        let value = try await read.read(range: [250..<251, 420..<421])
        #expect(value.first == 214)
    }

    @Test func blockCache() async throws {
        let directory = "data/dwd_icon_d2_eps/static/"
        let objectName = "HSURF.om"
        let context = S3ServerHealth(client: .shared, logger: .init(label: "logger"), servers: [.init(rawEndpoint: "https://openmeteo.s3.amazonaws.com/", profile: nil)])
        let readFn = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
        let file = "cache64k50.bin"
        try? FileManager.default.removeItem(atPath: file)
        defer { try! FileManager.default.removeItem(atPath: file) }
        let cache = try AtomicBlockCache(file: file, blockSize: 65536, blockCount: 50)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        let cacheFn = OmReaderBlockCache(backend: readFn, cache: coordinator, cacheKey: readFn.cacheKey)
        let read = try! await OmFileReader(fn: cacheFn).expectArray(of: Float.self)
        let value = try await read.read(range: [250..<251, 420..<421])
        #expect(value.first == 214)
        
        let cached = cachedBlocks(in: coordinator, fileKey: readFn.cacheKey, fileSize: readFn.count)
        #expect(cached == [3, 8])
        
        let value2 = try await read.read(range: [250..<251, 420..<421])
        #expect(value2.first == 214)

        let value3 = try await read.read(range: [120..<121, 420..<421])
        #expect(value3.first == 743)
        let cachedAfterReads = cachedBlocks(in: coordinator, fileKey: readFn.cacheKey, fileSize: readFn.count)
        #expect(cachedAfterReads == [1, 3, 8])
    }
    
    /// Consecutive reads that are not cached should be merged
    @Test func consecutiveBlockReads() async throws {
        let file = "cache64k50_consecutive.bin"
        try? FileManager.default.removeItem(atPath: file)
        defer { try! FileManager.default.removeItem(atPath: file) }
        let cache = try AtomicBlockCache(file: file, blockSize: 20, blockCount: 10)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        // Read 2 blocks, both not cached
        try await coordinator.checkRead(key: 123, count: 2, allowedWait: .zero, fileKey: 0, provider: { key,count in
            #expect(key == 123)
            #expect(count == 2)
            return (0..<count * cache.blockSize).map{UInt8(truncatingIfNeeded: $0)}
        }, check: { key, data in
            switch key {
            case 123:
                #expect(data[4] == 4)
            case 124:
                #expect(data[4] == 24)
            default:
                #expect(Bool(false))
            }
        })
        // First block cached, second missing
        try await coordinator.checkRead(key: 124, count: 2, allowedWait: .zero, fileKey: 0, provider: { key,count in
            #expect(key == 125)
            #expect(count == 1)
            return (0..<count * cache.blockSize).map{UInt8(truncatingIfNeeded: $0)}
        }, check: { key, data in
            switch key {
            case 124:
                #expect(data[4] == 24)
            case 125:
                #expect(data[4] == 4)
            default:
                #expect(Bool(false))
            }
        })
        // Both blocks cached
        try await coordinator.checkRead(key: 123, count: 3, allowedWait: .zero, fileKey: 0, provider: { key,count in
            #expect(Bool(false))
            return (0..<count * cache.blockSize).map{UInt8(truncatingIfNeeded: $0)}
        }, check: { key, data in
            switch key {
            case 123:
                #expect(data[4] == 4)
            case 124:
                #expect(data[4] == 24)
            case 125:
                #expect(data[4] == 4)
            default:
                #expect(Bool(false))
            }
        })
    }

    @Test func blockCacheConcurrent() async throws {
        let directory = "data/dwd_icon_d2_eps/static/"
        let objectName = "HSURF.om"
        let context = S3ServerHealth(client: .shared, logger: .init(label: "logger"), servers: [.init(rawEndpoint: "https://openmeteo.s3.amazonaws.com/", profile: nil)])
        let readFn = try await OmHttpReaderBackend(context: context, directory: directory, objectName: objectName)
        let file = "cache64k50_2.bin"
        try? FileManager.default.removeItem(atPath: file)
        defer { try! FileManager.default.removeItem(atPath: file) }
        let cache = try AtomicBlockCache(file: file, blockSize: 65536, blockCount: 50)
        let coordinator = AtomicCacheCoordinator(cache: cache)
        let cacheFn = OmReaderBlockCache(backend: readFn, cache: coordinator, cacheKey: readFn.cacheKey)
        let read = try await OmFileReader(fn: cacheFn).expectArray(of: Float.self, io_size_max: 4096)
        #expect(cachedBlocks(in: coordinator, fileKey: readFn.cacheKey, fileSize: readFn.count) == [8])
        
        let value = try await read.readConcurrent(range: [0..<257, 511..<513])
        #expect(value[123] == 1218)
        #expect(cachedBlocks(in: coordinator, fileKey: readFn.cacheKey, fileSize: readFn.count) == [0, 1, 2, 3, 8])

        let value2 = try await read.readConcurrent(range: [0..<257, 511..<513])
        #expect(value2[123] == 1218)
        #expect(cachedBlocks(in: coordinator, fileKey: readFn.cacheKey, fileSize: readFn.count) == [0, 1, 2, 3, 8])
    }

    /*func testRemoteFileManager() async throws {
        let value = try await RemoteFileManager.instance.with(file: .staticFile(domain: .dwd_icon_d2_eps, variable: "HSURF", chunk: nil), client: .shared, logger: .init(label: "")) { reader in
            try await reader.asArray(of: Float.self)!.read(range: [250..<251, 420..<421])
        }
        #expect(value?.first == 214)
    }*/

    @Test func keyValueCache() async throws {
        let data = DataAsClass(data: Data(repeating: 0, count: (64 + 16)*50))
        let cache = AtomicBlockCache(data: data, blockSize: 64)
        cache.set(key: 234923, value: Data(repeating: 123, count: 64))
        cache.set(key: 234923+50, value: Data(repeating: 142, count: 64))
        #expect(cache.get(key: 234923, count: 1)!.data == Data(repeating: 123, count: 64))
        #expect(cache.get(key: 234923+50, count: 1)!.data == Data(repeating: 142, count: 64))
        #expect(cache.blockCount == 50)

        // Make the two old entries distinctly older than the replacements. Writes can
        // otherwise share a timestamp at the packed format's 16.777216 ms resolution.
        let oldTime = UInt((Date().timeIntervalSince1970 - 1) * 1_000_000_000) & AtomicBlockCache<DataAsClass>.timestampMask
        let blockCount = cache.blockCount
        data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for slot in 0..<blockCount {
                var entry = entries[slot].load(ordering: .relaxed)
                if entry.second != 0 {
                    entry.second = oldTime | (entry.second & 0xffffff)
                    entries[slot].store(entry, ordering: .relaxed)
                }
            }
        }

        for i in 0..<50 {
            cache.set(key: UInt64(1000+i), value: Data(repeating: UInt8(123+i), count: 64))
        }
        for i in 0..<50 {
            #expect(cache.get(key: UInt64(1000+i), count: 1)!.data == Data(repeating: UInt8(123+i), count: 64))
        }
        // Cache got overwritten
        #expect(cache.get(key: 234923, count: 1) == nil)
        #expect(cache.get(key: 234923+50, count: 1) == nil)

        // First 23 keys are sequentially in cache
        #expect(cache.get(key: 1000, count: 23) != nil)
        #expect(cache.get(key: 1022, count: 2) == nil)
        // Key 1023 is offset by 2 slots
        #expect(cache.get(key: 1023, count: 25) != nil)
        // Keys 1048 until 1050 are sequentially in cache again, but offset by 2 and wraps at the end of the cache
        #expect(cache.get(key: 1048, count: 2) != nil)

        #expect(cache.delete(key: 1000, count: 2, olderThanSeconds: 10) == 0)
        #expect(cache.delete(key: 1000, count: 2, olderThanSeconds: 0) == 2)
        #expect(cache.get(key: 1000, count: 2) == nil)
        
        // Test key delete across last cached block
        #expect(cache.get(key: 1047, count: 2) == nil)
        #expect(cache.get(key: 1047, count: 1) != nil)
        #expect(cache.get(key: 1048, count: 1) != nil)
        #expect(cache.delete(key: 1047, count: 2, olderThanSeconds: 0) == 2)
        #expect(cache.get(key: 1047, count: 1) == nil)
        #expect(cache.get(key: 1048, count: 1) == nil)
        
        cache.set(key: .max, value: Data(repeating: 123, count: 64))
        #expect(cache.get(key: .max, count: 1)!.data == Data(repeating: 123, count: 64))
    }
}
