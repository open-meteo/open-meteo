import Foundation
import OmFileFormat
import Synchronization
@testable import OmFileIO
import Testing

@Suite struct AtomicBlockCacheTests {
    @Test func accessCounterSaturatesAndPreservesFlag() throws {
        let cache = AtomicBlockCache(data: DataAsClass(data: Data(count: 80 * 2)), blockSize: 64)
        cache.set(key: 0, value: Data(repeating: 7, count: 64))
        #expect(cache.accessCount(key: 0) == 0)
        let timestamp = cache.data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            var entry = entries[0].load(ordering: .relaxed)
            let timestamp = entry.second & AtomicBlockCache<DataAsClass>.timestampMask
            entry.second = timestamp | (8388606 << 1) | 1
            entries[0].store(entry, ordering: .relaxed)
            return timestamp
        }
        #expect(cache.get(key: 0, count: 1)?.data == Data(repeating: 7, count: 64))
        #expect(cache.accessCount(key: 0) == 8388607)
        #expect(cache.get(key: 0, count: 1) != nil)
        #expect(cache.accessCount(key: 0) == 8388607)
        cache.data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            var entry = entries[0].load(ordering: .relaxed)
            #expect(entry.second & 0xffffff == 0xffffff)
            #expect(entry.second & AtomicBlockCache<DataAsClass>.timestampMask >= timestamp)
            entry.second &= ~UInt(1)
            entries[0].store(entry, ordering: .relaxed)
        }
        #expect(cache.get(key: 0, count: 1) == nil)
        #expect(cache.accessCount(key: 0) == 0)
        #expect(!cache.contains(key: 0))
        cache.set(key: 0, value: Data(count: 64))
        #expect(cache.accessCount(key: 0) == 0)
        #expect(cache.contains(key: 0))
    }

    @Test func concurrentLookupsDoNotLoseIncrements() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let cache = try AtomicBlockCache(file: path, blockSize: 64, blockCount: 2)
        cache.set(key: 0, value: Data(count: 64))
        cache.set(key: 1, value: Data(count: 64))
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<10 {
                group.addTask {
                    for _ in 0..<1000 {
                        if worker.isMultiple(of: 2) {
                            #expect(cache.get(key: 0, count: 2) != nil)
                        } else {
                            #expect(cache.get(key: 0, count: 1) != nil)
                            #expect(cache.get(key: 1, count: 1) != nil)
                        }
                    }
                }
            }
        }
        #expect(cache.accessCount(key: 0) == 10000)
        #expect(cache.accessCount(key: 1) == 10000)
    }

    @Test func evictionAndAgeIgnoreCounterBits() throws {
        let cache = AtomicBlockCache(data: DataAsClass(data: Data(count: 80 * 2)), blockSize: 64)
        cache.set(key: 0, value: Data(count: 64))
        cache.set(key: 1, value: Data(count: 64))
        let oldTime = UInt((Date().timeIntervalSince1970 - 3600) * 1_000_000_000) & AtomicBlockCache<DataAsClass>.timestampMask
        cache.data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            entries[0].store(WordPair(first: 0, second: oldTime | 0xffffff), ordering: .relaxed)
            entries[1].store(WordPair(first: 1, second: oldTime | 1), ordering: .relaxed)
        }
        #expect(cache.statistics().accessed_15min == 0)
        #expect(cache.statistics().used == 128)
        let cutoff = UInt((Date().timeIntervalSince1970 - 60) * 1_000_000_000)
        #expect(cache.accessCount(key: 0, accessedSince: cutoff) == 0)
        #expect(cache.accessCount(key: 0) == 8388607)
        // Equal timestamps retain probe order, regardless of their access counts.
        cache.set(key: 2, value: Data(count: 64))
        #expect(!cache.contains(key: 0))
        #expect(cache.contains(key: 1))
        #expect(cache.accessCount(key: 2) == 0)
        #expect(cache.delete(key: 1, count: 1, olderThanSeconds: 60) == 1)
        #expect(cache.delete(key: 2, count: 1, olderThanSeconds: 60) == 0)
        #expect(cache.delete(key: 2, count: 1, olderThanSeconds: 0) == 1)
    }
}
