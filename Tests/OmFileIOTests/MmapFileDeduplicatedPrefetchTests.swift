import Foundation
import OmFileFormat
import Synchronization
@testable import OmFileIO
import Testing

extension AtomicBlockCache {
    /// Move the LUT access timestamp of a committed block into the past, keeping its access counter
    func setLastAccess(key: UInt64, secondsAgo: UInt) {
        let time = (UInt(Date().timeIntervalSince1970 * 1_000_000_000) - secondsAgo * 1_000_000_000) & Self.timestampMask
        let blockCount = blockCount
        data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for lookAhead: UInt64 in 0..<1024 {
                let slot = Int((key &+ lookAhead) % UInt64(blockCount))
                let entry = entries[slot].load(ordering: .relaxed)
                if entry.first == key && entry.second & 1 == 1 {
                    entries[slot].store(WordPair(first: entry.first, second: time | (entry.second & 0xffff)), ordering: .relaxed)
                    return
                }
            }
            Issue.record("Key \(key) is not cached")
        }
    }
}

@Suite struct MmapFileDeduplicatedPrefetchTests {
    @Test func pageIndexMath() {
        let pageSize = 4096
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 0, count: 1, pageSize: pageSize) == 0..<1)
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 0, count: 4096, pageSize: pageSize) == 0..<1)
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 0, count: 4097, pageSize: pageSize) == 0..<2)
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 4095, count: 2, pageSize: pageSize) == 0..<2)
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 4096, count: 4096, pageSize: pageSize) == 1..<2)
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 3 * 4096 + 5, count: 2 * 4096, pageSize: pageSize) == 3..<6)
        // The largest page index that fits into 32 bits: 4 KiB * 2^32 = 16 TiB
        let last = Int(UInt32.max - 1) * pageSize
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: last, count: pageSize, pageSize: pageSize) == Int(UInt32.max - 1)..<Int(UInt32.max))
    }

    @Test func deduplicatesWithinInterval() async {
        let start = ContinuousClock.now
        let pages = PrefetchedPages(rotationInterval: .seconds(60), now: start)
        #expect(await pages.markPrefetched(pages: 0..<4, now: start) == [0..<4])
        #expect(await pages.markPrefetched(pages: 0..<4, now: start + .seconds(30)) == [])
        // Only the new pages of an overlapping range are returned
        #expect(await pages.markPrefetched(pages: 2..<8, now: start + .seconds(59)) == [4..<8])
        #expect(await pages.trackedPages == 8)
    }

    @Test func returnsEachRunOfMissingPages() async {
        let start = ContinuousClock.now
        let pages = PrefetchedPages(rotationInterval: .seconds(60), now: start)
        #expect(await pages.markPrefetched(pages: 2..<3, now: start) == [2..<3])
        #expect(await pages.markPrefetched(pages: 5..<6, now: start) == [5..<6])
        #expect(await pages.markPrefetched(pages: 0..<8, now: start) == [0..<2, 3..<5, 6..<8])
        #expect(await pages.markPrefetched(pages: 0..<8, now: start) == [])
    }

    @Test func rotatesEveryInterval() async {
        let start = ContinuousClock.now
        let pages = PrefetchedPages(rotationInterval: .seconds(60), now: start)
        #expect(await pages.markPrefetched(pages: 0..<4, now: start) == [0..<4])
        // First rotation: pages move to `previous` and are still deduplicated
        #expect(await pages.markPrefetched(pages: 4..<6, now: start + .seconds(61)) == [4..<6])
        #expect(await pages.markPrefetched(pages: 0..<6, now: start + .seconds(62)) == [])
        #expect(await pages.trackedPages == 6)
        // Second rotation: pages 0..<4 are dropped, 4..<6 move to `previous`
        #expect(await pages.markPrefetched(pages: 0..<6, now: start + .seconds(122)) == [0..<4])
        #expect(await pages.trackedPages == 6)
        // Idle for more than two intervals: both sets are cleared
        #expect(await pages.markPrefetched(pages: 0..<1, now: start + .seconds(300)) == [0..<1])
        #expect(await pages.trackedPages == 1)
    }

    @Test func releasesCapacityAfterBurst() async {
        let start = ContinuousClock.now
        let pages = PrefetchedPages(rotationInterval: .seconds(60), now: start)
        #expect(await pages.markPrefetched(pages: 0..<100_000, now: start) == [0..<100_000])
        #expect(await pages.capacity >= 100_000)
        // Light traffic afterwards: the burst moves to `previous`, then is dropped instead of kept as spare capacity
        _ = await pages.markPrefetched(pages: 200_000..<200_001, now: start + .seconds(61))
        _ = await pages.markPrefetched(pages: 200_001..<200_002, now: start + .seconds(122))
        #expect(await pages.trackedPages == 2)
        #expect(await pages.capacity < 10_000)
    }

    @Test func concurrentCallersAdviseEachPageOnce() async {
        let pages = PrefetchedPages(rotationInterval: .seconds(60))
        let advised = await withTaskGroup(of: [Range<UInt32>].self) { group in
            for task in 0..<64 {
                group.addTask {
                    // Overlapping ranges in different orders
                    let start = UInt32(task % 8) * 100
                    return await pages.markPrefetched(pages: start..<(start + 300))
                }
            }
            var all = [Range<UInt32>]()
            for await runs in group {
                all.append(contentsOf: runs)
            }
            return all
        }
        var seen = Set<UInt32>()
        for run in advised {
            for page in run {
                #expect(seen.insert(page).inserted, "page \(page) advised twice")
            }
        }
        #expect(seen == Set(0..<1000))
        #expect(await pages.trackedPages == 1000)
    }

    @Test func fileForwardsReadsAndTracksPrefetchedPages() async throws {
        let pageSize = MmapFileDeduplicatedPrefetch.pageSize
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let contents = Data((0..<(8 * pageSize + 100)).map { UInt8(truncatingIfNeeded: $0 / 7) })
        try contents.write(to: URL(fileURLWithPath: path))
        let file = MmapFileDeduplicatedPrefetch(file: try MmapFile(fn: FileHandle.openFileReading(file: path)))
        #expect(file.count == contents.count)

        try await file.prefetchData(offset: pageSize - 10, count: 20)
        #expect(await file.prefetchedPages.trackedPages == 2)
        try await file.prefetchData(offset: 0, count: 2 * pageSize)
        #expect(await file.prefetchedPages.trackedPages == 2)
        // The partial last page counts as one page
        try await file.prefetchData(offset: 0, count: contents.count)
        #expect(await file.prefetchedPages.trackedPages == 9)
        try await file.prefetchData(offset: 5, count: 0)
        #expect(await file.prefetchedPages.trackedPages == 9)
        // Bulk ranges are advised without tracking
        let large = MmapFileDeduplicatedPrefetch.maxTrackedPagesPerCall
        #expect(MmapFileDeduplicatedPrefetch.pageRange(offset: 0, count: (large + 1) * pageSize, pageSize: pageSize).count > large)

        #expect(Data(try file.getData(offset: 3, count: 2 * pageSize)) == contents.subdata(in: 3..<(3 + 2 * pageSize)))
        let tail = try file.withData(offset: contents.count - 50, count: 50) { Data($0) }
        #expect(tail == contents.suffix(50))
    }

    @Test func omFileReadsMatchPlainMmap() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let values = (0..<(40 * 30 * 12)).map { Float($0 % 977) / 10 }
        let fn = try FileHandle.createNewFile(file: path)
        let writer = OmFileWriter(fn: fn, initialCapacity: 1024)
        let array = try writer.prepareArray(type: Float.self, dimensions: [40, 30, 12], chunkDimensions: [7, 6, 5], compression: .pfor_delta2d_int16, scale_factor: 10, add_offset: 0)
        try array.writeData(array: values)
        let root = try writer.write(array: try array.finalise(), name: "", children: [])
        try writer.writeTrailer(rootVariable: root)
        try fn.close()

        let plain = try await OmFileReader(fn: try MmapFile(fn: FileHandle.openFileReading(file: path))).expectArray(of: Float.self)
        let deduplicated = try await OmFileReader(fn: MmapFileDeduplicatedPrefetch(file: try MmapFile(fn: FileHandle.openFileReading(file: path)))).expectArray(of: Float.self)
        let range: InlineArray<3, Range<UInt64>> = [3..<29, 5..<17, 0..<12]
        try await deduplicated.willNeed(range: range)
        try await deduplicated.willNeed(range: range)
        #expect(try await deduplicated.read(range: range) == (try await plain.read(range: range)))
        #expect(try await deduplicated.read() == values)
    }
}

@Suite struct AtomicBlockCachePrefetchAdviceTests {
    @Test func lookupReportsAccessWithinLastMinute() {
        let cache = AtomicBlockCache(data: DataAsClass(data: Data(count: 80 * 4)), blockSize: 64)
        cache.set(key: 0, value: Data(repeating: 1, count: 64))
        cache.set(key: 1, value: Data(repeating: 2, count: 64))
        // A block written just now counts as accessed
        #expect(cache.getForPrefetch(key: 0, count: 2)?.recentlyAccessed == true)
        cache.setLastAccess(key: 1, secondsAgo: 61)
        // A partial hit (key 2 is missing) does not refresh the blocks it found
        #expect(cache.getForPrefetch(key: 1, count: 2)?.recentlyAccessed == nil)
        // The oldest block decides; the lookup refreshes the LUT, so the next lookup sees a recent access
        #expect(cache.getForPrefetch(key: 0, count: 2)?.recentlyAccessed == false)
        #expect(cache.getForPrefetch(key: 0, count: 2)?.recentlyAccessed == true)
        cache.setLastAccess(key: 0, secondsAgo: 59)
        #expect(cache.getForPrefetch(key: 0, count: 1)?.recentlyAccessed == true)
        #expect(cache.getForPrefetch(key: 2, count: 1)?.recentlyAccessed == nil)
        // Only the stale block counted as an access; recent blocks and partial lookups do not write the LUT
        #expect(cache.accessCount(key: 0) == 0)
        #expect(cache.accessCount(key: 1) == 1)
    }

    @Test func concurrentStaleLookupsAdviseOnce() async {
        let cache = AtomicBlockCache(data: DataAsClass(data: Data(count: 80 * 4)), blockSize: 64)
        cache.set(key: 0, value: Data(repeating: 1, count: 64))
        cache.setLastAccess(key: 0, secondsAgo: 120)
        let stale = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<32 {
                group.addTask { cache.getForPrefetch(key: 0, count: 1)?.recentlyAccessed == false }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(stale == 1)
        #expect(cache.accessCount(key: 0) == 1)
    }

    @Test func prefetchSkipsAdviceForRecentlyAccessedBlocks() async throws {
        let blockSize = 64
        let storage = CountingStorage(data: DataAsClass(data: Data(count: (16 + blockSize) * 8)))
        let cache = AtomicCacheCoordinator(cache: AtomicBlockCache(data: storage, blockSize: blockSize))
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(repeating: 7, count: 3 * blockSize)), cache: cache, cacheKey: 123)
        let keys = (0..<3).map { cache.calculateCacheKey(fileKey: reader.cacheKey, block: $0) }
        for key in keys {
            cache.cache.set(key: key, value: Data(repeating: 7, count: blockSize))
            cache.cache.setLastAccess(key: key, secondsAgo: 120)
        }
        // Advised once (one call on the linear fast path, one per block otherwise), then skipped for a minute
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        let advised = storage.advised.load(ordering: .relaxed)
        #expect(advised >= 1)
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        try await reader.prefetchData(offset: 10, count: 20)
        #expect(storage.advised.load(ordering: .relaxed) == advised)
        // A read refreshes the LUT as well
        cache.cache.setLastAccess(key: keys[0], secondsAgo: 120)
        _ = try await reader.getData(offset: 0, count: blockSize)
        try await reader.prefetchData(offset: 0, count: blockSize)
        #expect(storage.advised.load(ordering: .relaxed) == advised)
        // One stale block: the range is advised again
        cache.cache.setLastAccess(key: keys[2], secondsAgo: 120)
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        #expect(storage.advised.load(ordering: .relaxed) == advised + 1)
    }

    @Test func mixedRangeAdvisesStaleEdgesOnce() async throws {
        let blockSize = 64
        let storage = CountingStorage(data: DataAsClass(data: Data(count: (16 + blockSize) * 16)))
        let cache = AtomicCacheCoordinator(cache: AtomicBlockCache(data: storage, blockSize: blockSize))
        let reader = OmReaderBlockCache(backend: DataAsClass(data: Data(repeating: 7, count: 3 * blockSize)), cache: cache, cacheKey: 9)
        let keys = (0..<3).map { cache.calculateCacheKey(fileKey: reader.cacheKey, block: $0) }
        for key in [keys[0], keys[2]] {
            cache.cache.set(key: key, value: Data(repeating: 7, count: blockSize))
            cache.cache.setLastAccess(key: key, secondsAgo: 120)
        }
        // Stale, missing, stale: both cached edges are advised, the missing block is fetched in the background
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        #expect(storage.advised.load(ordering: .relaxed) == 2)
        for _ in 0..<1000 where !cache.cache.contains(key: keys[1]) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(cache.cache.contains(key: keys[1]))
        // Within a minute, nothing is advised again and the LUT counters stay unchanged
        let counts = keys.map { cache.cache.accessCount(key: $0) }
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        try await reader.prefetchData(offset: 0, count: 3 * blockSize)
        #expect(storage.advised.load(ordering: .relaxed) == 2)
        #expect(keys.map { cache.cache.accessCount(key: $0) } == counts)
    }
}

/// Cache storage that counts page advice calls
private final class CountingStorage: AtomicBlockCacheStorable {
    let data: DataAsClass
    let advised = Atomic<Int>(0)

    init(data: DataAsClass) { self.data = data }
    var count: Int { data.count }

    func withMutableUnsafeBytes<R>(_ body: (UnsafeMutableRawBufferPointer) throws -> R) rethrows -> R {
        try data.withMutableUnsafeBytes(body)
    }

    func prefetchData(offset: Int, count: Int) {
        advised.add(1, ordering: .relaxed)
    }

    func requestWriteback(offset: Int, count: Int) throws {}

    func adviseData(offset: Int, count: Int, advice: MmapFile.MAdvice) {
        advised.add(1, ordering: .relaxed)
    }
}
