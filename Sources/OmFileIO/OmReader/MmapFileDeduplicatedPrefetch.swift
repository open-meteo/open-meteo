import Foundation
import OmFileFormat

/**
 Memory mapped file that skips `madvise(MADV_WILLNEED)` for kernel pages that were prefetched recently.

 Large multi-location requests prefetch the same pages many times: neighbouring locations share chunks and derived variables prefetch the same raw
 variable repeatedly. Pages advised a short time ago are still in the page cache, so a repeated `madvise` only costs a syscall.

 Reads are forwarded unchanged. Only `prefetchData(offset:count:)` is deduplicated, through `PrefetchedPages`.
 */
public struct MmapFileDeduplicatedPrefetch: OmFileReaderBackend, Sendable {
    public let file: MmapFile
    let prefetchedPages: PrefetchedPages

    /// Kernel page size, usually 4 KiB on Linux
    static let pageSize = Int(getpagesize())

    /// Larger prefetches are advised directly (16 MiB with 4 KiB pages)
    static var maxTrackedPagesPerCall: Int { 4096 }

    public typealias DataType = UnsafeRawBufferPointer

    /// Pages are advised at most once per `rotationInterval` (at least once per two intervals)
    public init(file: MmapFile, rotationInterval: Duration = .seconds(60)) {
        self.file = file
        self.prefetchedPages = PrefetchedPages(rotationInterval: rotationInterval)
    }

    @inlinable public var count: Int {
        file.count
    }

    /// Advise `MADV_WILLNEED` only for pages that were not prefetched recently
    public func prefetchData(offset: Int, count: Int) async throws {
        precondition(offset >= 0 && count >= 0 && offset <= file.count && count <= file.count - offset)
        guard count > 0 else {
            return
        }
        let pageSize = Self.pageSize
        let pages = Self.pageRange(offset: offset, count: count, pageSize: pageSize)
        guard let upperPage = UInt32(exactly: pages.upperBound), pages.count <= Self.maxTrackedPagesPerCall else {
            // Page indices beyond 32 bits (16 TiB with 4 KiB pages), or a bulk range that would hold the actor for long. Advise without deduplication.
            file.prefetchData(offset: offset, count: count, advice: .willneed)
            return
        }
        let missing = await prefetchedPages.markPrefetched(pages: UInt32(pages.lowerBound)..<upperPage)
        for run in missing {
            let start = max(offset, Int(run.lowerBound) * pageSize)
            let end = min(offset + count, Int(run.upperBound) * pageSize)
            file.prefetchData(offset: start, count: end - start, advice: .willneed)
        }
    }

    public func adviseData(offset: Int, count: Int, advice: MmapFile.MAdvice) {
        file.adviseData(offset: offset, count: count, advice: advice)
    }

    @inlinable public func getData(offset: Int, count: Int) throws -> UnsafeRawBufferPointer {
        try file.getData(offset: offset, count: count)
    }

    @inlinable public func withData<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) throws -> T {
        try fn(file.getData(offset: offset, count: count))
    }

    /// Indices of all kernel pages that intersect the byte range. `count` must be greater than 0.
    static func pageRange(offset: Int, count: Int, pageSize: Int) -> Range<Int> {
        precondition(offset >= 0 && count > 0 && pageSize > 0)
        return offset / pageSize ..< (offset + (count - 1)) / pageSize + 1
    }
}

/**
 Kernel page indices of one file that were prefetched recently.

 Page indices are stored as `UInt32` in two sets: `current` collects pages advised since `lastSwappedAt`, `previous` holds the pages of the
 interval before. Every `rotationInterval` the sets are swapped and the new `current` is cleared, keeping its capacity. A page is therefore advised
 again after one to two intervals. After two intervals without a prefetch, both sets are released.

 Memory is 5 to 11 bytes per page advised within the last two intervals (4 bytes per entry, load factor 0.75, power of two capacity),
 1.3 to 2.7 MB per GB prefetched. A set whose capacity is far above the recent working set is released at rotation instead of kept.
 */
actor PrefetchedPages {
    private var previous = Set<UInt32>()
    private var current = Set<UInt32>()
    private var lastSwappedAt: ContinuousClock.Instant
    let rotationInterval: Duration

    init(rotationInterval: Duration, now: ContinuousClock.Instant = .now) {
        precondition(rotationInterval > .zero)
        self.rotationInterval = rotationInterval
        self.lastSwappedAt = now
    }

    /// Number of tracked pages in both sets
    var trackedPages: Int {
        previous.count + current.count
    }

    /// Allocated capacity of both sets, in pages
    var capacity: Int {
        previous.capacity + current.capacity
    }

    /// Mark `pages` as prefetched. Returns the runs of consecutive pages that were not prefetched recently and still need an advice.
    /// Returns an empty array if every page was prefetched recently.
    func markPrefetched(pages: Range<UInt32>, now: ContinuousClock.Instant = .now) -> [Range<UInt32>] {
        rotate(now: now)
        var missing = [Range<UInt32>]()
        var runStart: UInt32? = nil
        for page in pages {
            // Hot pages are usually in `current`, so one lookup suffices for them. Without `previous`, insert directly.
            let isRecent = previous.isEmpty ? !current.insert(page).inserted : current.contains(page) || previous.contains(page)
            if isRecent {
                if let start = runStart {
                    missing.append(start..<page)
                    runStart = nil
                }
            } else {
                if !previous.isEmpty {
                    current.insert(page)
                }
                if runStart == nil {
                    runStart = page
                }
            }
        }
        if let start = runStart {
            missing.append(start..<pages.upperBound)
        }
        return missing
    }

    private func rotate(now: ContinuousClock.Instant) {
        let elapsed = lastSwappedAt.duration(to: now)
        guard elapsed >= rotationInterval else {
            return
        }
        lastSwappedAt = now
        if elapsed >= rotationInterval * 2 {
            // Both sets are stale. The file was not prefetched for a while, so release memory as well.
            previous = []
            current = []
            return
        }
        swap(&previous, &current)
        if current.capacity > 8 * max(previous.count, 1024) {
            // Capacity left from a burst, far above the recent working set
            current = []
        } else {
            current.removeAll(keepingCapacity: true)
        }
    }
}
