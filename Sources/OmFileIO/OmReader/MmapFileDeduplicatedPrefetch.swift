import Foundation
import OmFileFormat

/**
 Memory mapped file that skips `madvise(MADV_WILLNEED)` for kernel pages that were prefetched recently.

 Large multi-location requests prefetch the same pages many times: neighbouring locations share chunks and derived variables prefetch the same raw
 variable repeatedly. Pages advised a short time ago are still in the page cache, so a repeated `madvise` only costs a syscall.

 Reads are forwarded unchanged. Only `prefetchData(offset:count:)` is deduplicated, through `PrefetchedPages`.
 */
public final class MmapFileDeduplicatedPrefetch: OmFileReaderBackend, Sendable {
    public let file: MmapFile
    let prefetchedPages: PrefetchedPages

    /// Kernel page size, usually 4 KiB on Linux
    static let pageSize = Int(getpagesize())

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
        guard pages.upperBound <= Int(UInt32.max) else {
            // Beyond 2^32 pages, page indices do not fit into 32 bits. Advise without deduplication.
            file.prefetchData(offset: offset, count: count, advice: .willneed)
            return
        }
        let missing = await prefetchedPages.markPrefetched(pages: UInt32(pages.lowerBound)..<UInt32(pages.upperBound))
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
        return offset / pageSize ..< (offset + count - 1) / pageSize + 1
    }
}

/**
 Kernel page indices of one file that were prefetched recently.

 Page indices are stored as `UInt32` in two sets: `current` collects pages advised since `lastSwappedAt`, `previous` holds the pages of the
 interval before. Every `rotationInterval` the sets are swapped and the new `current` is cleared, keeping its capacity. A page is therefore advised
 again after one to two intervals. After two intervals without a prefetch, both sets are released.

 Memory is about 5 bytes per page advised within the last two intervals (4 bytes per entry, load factor 0.75), roughly 0.25 MB per GB prefetched.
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

    /// Mark `pages` as prefetched. Returns the runs of consecutive pages that were not prefetched recently and still need an advice.
    /// Returns an empty array if every page was prefetched recently.
    func markPrefetched(pages: Range<UInt32>, now: ContinuousClock.Instant = .now) -> [Range<UInt32>] {
        rotate(now: now)
        var missing = [Range<UInt32>]()
        var runStart: UInt32? = nil
        for page in pages {
            if previous.contains(page) || !current.insert(page).inserted {
                if let start = runStart {
                    missing.append(start..<page)
                    runStart = nil
                }
            } else if runStart == nil {
                runStart = page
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
        current.removeAll(keepingCapacity: true)
    }
}
