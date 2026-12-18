import Foundation
import OmFileFormat
import Synchronization
#if os(Linux)
import OmFileIOC
import Glibc
#elseif os(macOS)
import Darwin
#endif

/**
 Needs to be some kind of writeable memory region
 */
public protocol AtomicBlockCacheStorable: Sendable {
    var count: Int { get }
    func withMutableUnsafeBytes<R>(_ body: (UnsafeMutableRawBufferPointer) throws -> R) rethrows -> R
    func prefetchData(offset: Int, count: Int)
    func requestWriteback(offset: Int, count: Int) throws
    func adviseData(offset: Int, count: Int, advice: MmapFile.MAdvice)
}

extension MmapFile: AtomicBlockCacheStorable {
    /// Request payload writeback on Linux and macOS without waiting for disk completion.
    /// Offset is relative to the start of the file, including the cache index.
    public func requestWriteback(offset: Int, count: Int) throws {
        precondition(offset >= 0 && count >= 0 && offset <= data.count && count <= data.count - offset)
        guard count > 0 else { return }
        #if os(Linux)
        // Submit only this range, retaining cached pages. Queue pressure may still block.
        let result = om_request_writeback(file.fileDescriptor, Int64(offset), Int64(count))
        #else
        // msync flushes whole pages, potentially including index bytes sharing a payload page.
        let pageSize = Int(getpagesize())
        let pageStart = offset / pageSize * pageSize
        let address = UnsafeMutableRawPointer(mutating: data.baseAddress!.advanced(by: pageStart))
        let result = msync(address, offset - pageStart + count, MS_ASYNC)
        #endif
        guard result == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    public func prefetchData(offset: Int, count: Int) {
        self.prefetchData(offset: offset, count: count, advice: .willneed)
    }
    
    public func withMutableUnsafeBytes<R>(_ body: (UnsafeMutableRawBufferPointer) throws -> R) rethrows -> R {
        return try data.withUnsafeBytes {
            return try body(.init(mutating: $0))
        }
    }
}

extension DataAsClass: AtomicBlockCacheStorable {
    public func requestWriteback(offset: Int, count: Int) throws {
        // In-memory storage needs no writeback.
    }

    public func prefetchData(offset: Int, count: Int) {
        // Not necessary
    }
    
    public func withMutableUnsafeBytes<R>(_ body: (UnsafeMutableRawBufferPointer) throws -> R) rethrows -> R {
        try data.withUnsafeMutableBytes(body)
    }
}

extension AtomicBlockCache where Backend == MmapFile {
    public init(file: String, blockSize: Int, blockCount: Int) throws {
        let size = (MemoryLayout<WordPair>.size + blockSize) * blockCount
        if FileManager.default.fileExists(atPath: file) {
            let fn = try FileHandle.openFileReadWrite(file: file)
            if try fn.seekToEnd() == size {
                try self.init(file: fn, blockSize: blockSize, blockCount: blockCount)
                return
            }
        }
        let fn = try FileHandle.createNewFile(file: file, size: size, overwrite: true)
        try self.init(file: fn, blockSize: blockSize, blockCount: blockCount)
    }

    private init(file: FileHandle, blockSize: Int, blockCount: Int) throws {
        // Use MADV_RANDOM for om-files data sections
        let mapping = try MmapFile(fn: file, mode: .readWrite, advice: .random)
        let indexSize = MemoryLayout<WordPair>.size * blockCount
        let pageSize = Int(getpagesize())
        let indexPagesSize = indexSize / pageSize * pageSize
        // Prefetch index pages. A page shared with data keeps random advice.
        if indexPagesSize > 0 {
            mapping.prefetchData(offset: 0, count: indexPagesSize, advice: .willneed)
        }
        self = .init(data: mapping, blockSize: blockSize)
    }
}


/**
 Key-value cache for fixed block sizes and a fixed amount of blocks. Uses a hash map with LRU strategy.
 The entire cache size is preallocated. Due to the fixed number of elements, the hash map does not need rebalancing

 See `docs/remote-data.md` at the repository root for cache storage and block-size settings.

 Returned pointers borrow cache storage; they do not pin entries against eviction. A later write
 can overwrite the bytes before or during a read. Copies are independent once taken, but the source
 is not pinned while copying.
 This risk is accepted to avoid copying or pinning blocks. The production cache is very large, so
 such reuse is not expected under normal real-world load, but is possible under eviction pressure.
 
 Uses Atomics for thread safety. The beginning of the cache contains N key entries. Each key entry is a 64-bit key and a packed 64-bit access word: bits 16...63
 hold the nanosecond timestamp (65.536 microsecond resolution), bits 1...15 hold a
 saturating access counter, and bit 0 is 0 while being modified and 1 when committed.
 
 The data block contains than N block of `blockSize` length. Key entries and data blocks are allocated as a file and mmaped
 
 Basic principle here https://gist.github.com/glampert/2c462bcc77d326526787708c0f2cceff
 
 N * 128 bit for keys and timestamps. Timestamp of 0 means empty
 N * M for data
 */
public struct AtomicBlockCache<Backend: AtomicBlockCacheStorable>: Sendable {
    /// Low 16 bits contain a 15-bit counter and the existing committed flag.
    static var timestampMask: UInt { ~UInt(0xffff) }
    static var accessCountMask: UInt { 0xfffe }
    public static var maximumAccessCount: UInt16 { UInt16(accessCountMask >> 1) }

    let data: Backend
    let blockSize: Int
    
    var blockCount: Int {
        return data.count / (blockSize + MemoryLayout<WordPair>.size)
    }
    
    @discardableResult
    func set<DataIn: ContiguousBytes>(key: UInt64, value: DataIn) -> UnsafeRawBufferPointer {
        let time = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        /// For in-flight requests set bit 0 to zero
        let inFlightKey = WordPair(first: UInt(key), second: time & Self.timestampMask)
        /// For committed requests set bit 0 to one; a new payload starts with zero accesses
        let committedKey = WordPair(first: UInt(key), second: (time & Self.timestampMask) | 0x1)
        /// The maximum number of slots to check for an empty space. Afterwards overwrite LRU value
        let lookAheadCount: UInt64 = 1024
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for lookAhead in 0..<lookAheadCount {
                let slot = Int((key &+ lookAhead) % UInt64(blockCount))
                while true {
                    let entry = entries[slot].load(ordering: .relaxed)
                    guard entry.second == 0 || entry.first == key else {
                        break
                    }
                    guard entries[slot].compareExchange(expected: entry, desired: inFlightKey, ordering: .relaxed).exchanged else {
                        continue // another thread stole the slot
                    }
                    let dest = bytes.baseAddress?.advanced(by: blockCount * MemoryLayout<WordPair>.size + blockSize * slot)
                    value.withUnsafeBytes {
                        let destBuffer = UnsafeMutableRawBufferPointer(start: UnsafeMutableRawPointer(mutating: dest), count: $0.count)
                        $0.copyBytes(to: destBuffer)
                    }
                    // Publish the completed payload. Readers use acquire ordering before
                    // accessing the corresponding data block.
                    guard entries[slot].compareExchange(expected: inFlightKey, desired: committedKey, ordering: .releasing).exchanged else {
                        continue // another thread stole the slot
                    }
                    return UnsafeRawBufferPointer(start: dest, count: blockSize)
                }
            }
            // If we are here, no slots were free. Search lowest timestamp and overwrite this slot
            // Remember that other threads might do the same at the same time
            while true {
                let (slot, entry) = (0..<lookAheadCount).reduce((0, WordPair(first: 0, second: UInt.max)), { (compare, lookAhead) in
                    let slot = Int((key &+ lookAhead) % UInt64(blockCount))
                    let entry = entries[slot].load(ordering: .relaxed)
                    return (entry.second & Self.timestampMask) < (compare.1.second & Self.timestampMask) ? (slot,entry) : compare
                })
                guard entries[slot].compareExchange(expected: entry, desired: inFlightKey, ordering: .relaxed).exchanged else {
                    continue // another thread stole the slot
                }
                let dest = bytes.baseAddress?.advanced(by: blockCount * MemoryLayout<WordPair>.size + blockSize * slot)
                value.withUnsafeBytes {
                    let destBuffer = UnsafeMutableRawBufferPointer(start: UnsafeMutableRawPointer(mutating: dest), count: $0.count)
                    $0.copyBytes(to: destBuffer)
                }
                // Publish the completed payload. Readers use acquire ordering before
                // accessing the corresponding data block.
                guard entries[slot].compareExchange(expected: inFlightKey, desired: committedKey, ordering: .releasing).exchanged else {
                    continue // another thread stole the slot
                }
                return UnsafeRawBufferPointer(start: dest, count: blockSize)
            }
        }
    }
    
    /// Advise only pages intersecting the requested bytes within a cached block.
    /// The mmap backend aligns the physical offset to the platform's page size.
    func advise(key: UInt64, byteRange: Range<Int>? = nil, advice: MmapFile.MAdvice) {
        let byteRange = byteRange ?? 0..<blockSize
        precondition(byteRange.lowerBound >= 0 && byteRange.upperBound <= blockSize)
        guard !byteRange.isEmpty else { return }
        let lookAheadCount: UInt64 = 1024
        let blockCount = blockCount
        data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for lookAhead in 0..<lookAheadCount {
                let slot = (key &+ lookAhead) % UInt64(blockCount)
                let entry = entries[Int(slot)].load(ordering: .acquiring)
                // Ignore entries with another key or an in-progress modification.
                guard entry.first == key && entry.second & 0x1 == 1 else { continue }
                let offset = blockCount * MemoryLayout<WordPair>.size + blockSize * Int(slot)
                data.adviseData(offset: offset + byteRange.lowerBound, count: byteRange.count, advice: advice)
                return
            }
        }
    }
    
    /// Check for a committed block regardless of age, without reading its data or refreshing LRU.
    /// Examines at most 1,024 candidate slots and allocates no storage.
    func contains(key: UInt64) -> Bool {
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for lookAhead: UInt64 in 0..<1024 {
                let entry = entries[Int((key &+ lookAhead) % UInt64(blockCount))].load(ordering: .relaxed)
                if entry.first == key && entry.second & 0x1 == 1 { return true }
            }
            return false
        }
    }

    /// Snapshot the access counter without refreshing its timestamp or incrementing it.
    /// Missing, currently modified, and older entries have no usable history.
    func accessCount(key: UInt64, accessedSince: UInt = 0) -> UInt16 {
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for lookAhead: UInt64 in 0..<1024 {
                let entry = entries[Int((key &+ lookAhead) % UInt64(blockCount))].load(ordering: .relaxed)
                if entry.first == key && entry.second & 1 == 1 {
                    guard (entry.second & Self.timestampMask) >= (accessedSince & Self.timestampMask) else { return 0 }
                    return UInt16((entry.second & Self.accessCountMask) >> 1)
                }
            }
            return 0
        }
    }

    /// A prefetch skips page advice for cached blocks that were accessed within this many seconds: their pages were advised or read recently.
    static var prefetchAdviceIntervalSeconds: UInt { 60 }

    /// Look up blocks for a prefetch. Returns nil unless all keys are available sequentially, and whether every block was accessed within
    /// `prefetchAdviceIntervalSeconds`. Recently accessed blocks are returned without updating the LUT, so repeated prefetches neither
    /// write the LUT nor count as accesses, and they are advised again one interval after the last real access. Stale blocks are refreshed
    /// like a read. A partial hit does not refresh the blocks it found.
    func getForPrefetch(key: UInt64, count: UInt64) -> (buffer: UnsafeRawBufferPointer, recentlyAccessed: Bool)? {
        let time = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        let recentSince = (time &- Self.prefetchAdviceIntervalSeconds * 1_000_000_000) & Self.timestampMask
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes -> (buffer: UnsafeRawBufferPointer, recentlyAccessed: Bool)? in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            // Same probing as `get`, but read-only until all blocks are found
            outer: for lookAhead: UInt64 in 0..<1024 {
                let slot = Int((key &+ lookAhead) % UInt64(blockCount))
                if slot + Int(count) > blockCount {
                    continue
                }
                var isRecent = true
                for i in 0..<Int(count) {
                    let entry = entries[slot + i].load(ordering: .acquiring)
                    guard entry.first == UInt(key &+ UInt64(i)) && entry.second & 0x1 == 1 else {
                        continue outer
                    }
                    isRecent = isRecent && (entry.second & Self.timestampMask) >= recentSince
                }
                let dest = bytes.baseAddress?.advanced(by: blockCount * MemoryLayout<WordPair>.size + blockSize * slot)
                let buffer = UnsafeRawBufferPointer(start: dest, count: blockSize * Int(count))
                guard !isRecent else {
                    return (buffer, true)
                }
                // Refresh like a read. Of concurrent callers, only those that move a block from stale to fresh advise it.
                var refreshedStale = false
                for i in 0..<Int(count) {
                    while true {
                        let entry = entries[slot + i].load(ordering: .acquiring)
                        guard entry.first == UInt(key &+ UInt64(i)) && entry.second & 0x1 == 1 else {
                            return nil // Replaced meanwhile
                        }
                        guard (entry.second & Self.timestampMask) < recentSince else {
                            break // Already fresh, possibly refreshed by a concurrent caller
                        }
                        let counter = min((entry.second & Self.accessCountMask) + 2, Self.accessCountMask)
                        let refreshed = WordPair(first: entry.first, second: (time & Self.timestampMask) | counter | 1)
                        guard entries[slot + i].compareExchange(expected: entry, desired: refreshed, ordering: .acquiring).exchanged else {
                            continue
                        }
                        refreshedStale = true
                        break
                    }
                }
                return (buffer, !refreshedStale)
            }
            return nil
        }
    }

    /// Return if all keys are available sequentially in the cache
    func get(key: UInt64, count: UInt64) -> UnsafeRawBufferPointer? {
        let time = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        let lookAheadCount: UInt64 = 1024
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            outer: for lookAhead in 0..<lookAheadCount {
                let slot = UInt64(key &+ lookAhead) % UInt64(blockCount)
                if slot + count > blockCount {
                    continue // Key range would hit the end of the cache block
                }
                for i in 0..<count {
                    let slot = Int((slot &+ i) % UInt64(blockCount))
                    let key = (key &+ UInt64(i))
                    while true {
                        let entry = entries[slot].load(ordering: .acquiring)
                        // check if keys match
                        // ignore any entries that are being modified right now
                        guard entry.first == key && entry.second & 0x1 == 1 else {
                            continue outer
                        }
                        // Refresh timestamp and saturating access count atomically
                        let counter = min((entry.second & Self.accessCountMask) + 2, Self.accessCountMask)
                        let updateTimestamp = WordPair(first: UInt(key), second: (time & Self.timestampMask) | counter | 1)
                        let updated = entries[slot].compareExchange(expected: entry, desired: updateTimestamp, ordering: .acquiring)
                        guard updated.exchanged else {
                            // Retry concurrent accesses as well, so no counter increments are lost.
                            continue
                        }
                        // Slot ok
                        break
                    }
                }
                // Get data pointer and execute closure on data
                // There is a slight chance, that data is modified while reading, but it should practically never happen
                let dest = bytes.baseAddress?.advanced(by: blockCount * MemoryLayout<WordPair>.size + blockSize * Int(slot))
                return UnsafeRawBufferPointer(start: dest, count: blockSize * Int(count))
            }
            return nil
        }
    }
    
    /// Delete a key (or range) if it older than a specified number of seconds
    @discardableResult
    func delete(key: UInt64, count: UInt64, olderThanSeconds: UInt) -> Int {
        let time = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        let olderThan = (time - (olderThanSeconds * 1_000_000_000)) & Self.timestampMask
        let lookAheadCount: UInt64 = 1024
        let blockCount = blockCount
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            var deleted = 0
            for lookAhead in 0..<count + lookAheadCount {
                let slot = Int((key &+ lookAhead) % UInt64(blockCount))
                let entry = entries[slot].load(ordering: .relaxed)
                // check if key matches from key..<key+count
                let keyDistance = entry.first &- UInt(key)
                guard keyDistance >= 0 && keyDistance < count else {
                    continue
                }
                guard (entry.second & Self.timestampMask) <= olderThan else {
                    continue
                }
                // A concurrent writer or reader may have replaced/refreshed this entry since the load.
                if entries[slot].compareExchange(expected: entry, desired: .init(first: 0, second: 0), ordering: .relaxed).exchanged {
                    deleted += 1
                }
            }
            return deleted
        }
    }
    
    public func statistics() -> AtomicBlockCacheStatistics {
        var used = 0,
            free = 0,
            accessed_15min = 0,
            accessed_30min = 0,
            accessed_60min = 0,
            accessed_3hours = 0,
            accessed_24hours = 0
        
        let now = UInt(Date().timeIntervalSince1970 * 1_000_000_000)
        let blockCount = blockCount
        
        return data.withMutableUnsafeBytes { bytes in
            let entries = bytes.assumingMemoryBound(to: Atomic<WordPair>.self)
            for block in 0..<blockCount {
                let metadata = entries[block].load(ordering: .relaxed).second
                let time = metadata & Self.timestampMask
                if metadata == 0 {
                    free += blockSize
                    continue
                }
                used += blockSize
                if time > now - 900 * 1_000_000_000 {
                    accessed_15min += blockSize
                }
                if time > now - 1800 * 1_000_000_000 {
                    accessed_30min += blockSize
                }
                if time > now - 3_600 * 1_000_000_000 {
                    accessed_60min += blockSize
                }
                if time > now - 10_800 * 1_000_000_000 {
                    accessed_3hours += blockSize
                }
                if time > now - 86_400 * 1_000_000_000 {
                    accessed_24hours += blockSize
                }
            }
            return AtomicBlockCacheStatistics(
                used: used,
                free: free,
                accessed_15min: accessed_15min,
                accessed_30min: accessed_30min,
                accessed_60min: accessed_60min,
                accessed_3hours: accessed_3hours,
                accessed_24hours: accessed_24hours
            )
        }
    }
}

public struct AtomicBlockCacheStatistics: Sendable {
    public static let zero = AtomicBlockCacheStatistics(used: 0, free: 0, accessed_15min: 0, accessed_30min: 0, accessed_60min: 0, accessed_3hours: 0, accessed_24hours: 0)

    public let used, free, accessed_15min, accessed_30min, accessed_60min, accessed_3hours, accessed_24hours: Int
}

extension UnsafeRawBufferPointer {
    /// Copy pointer to new Data
    var data: Data {
        return Data(self)
    }
}
