import Dispatch
import OmFileFormat
import Synchronization

/**
 Remembers which chunks of one open OM file were prefetched recently, so that each chunk is prefetched at most once per `timeToLive`.

 A prefetch walks the file's chunk index and then calls `madvise` (local files) or schedules block downloads (remote files). Large multi-location requests
 prefetch the same chunks many times: neighbouring locations share chunks, and derived variables prefetch the same raw variable repeatedly.
 Data prefetched a few seconds ago is still in the page cache or the block cache, so a repeated prefetch only costs CPU.

 One tracker belongs to one opened file payload (`OmFileLocalRemoteOmReader`). It is shared by all requests that read this file and starts empty when
 the file is replaced or reopened. The check runs before the chunk index is read.

 Memory is bounded: entries older than `timeToLive` are pruned, at most `capacity` chunks are tracked, and ranges covering more than
 `maxChunksPerRange` chunks bypass the tracker and are always prefetched.
 */
final class OmFilePrefetchTracker: Sendable {
    /// Monotonic time in nanoseconds when each chunk was last prefetched. Key is the linear chunk index.
    private struct State {
        var prefetchedAt = [UInt64: UInt64]()
        var nextPruneAt: UInt64 = 0
    }

    private let state = Mutex(State())

    /// A chunk prefetched within this many nanoseconds is not prefetched again
    let timeToLive: UInt64

    /// Maximum number of tracked chunks. Untracked chunks are always prefetched.
    let capacity: Int

    /// Ranges with more chunks are prefetched without tracking. Bulk prefetches are rare and would otherwise fill the tracker.
    let maxChunksPerRange: Int

    init(timeToLiveSeconds: Int = 60, capacity: Int = 4096, maxChunksPerRange: Int = 64) {
        precondition(timeToLiveSeconds > 0 && capacity > 0 && maxChunksPerRange > 0)
        self.timeToLive = UInt64(timeToLiveSeconds) * 1_000_000_000
        self.capacity = capacity
        self.maxChunksPerRange = maxChunksPerRange
    }

    /// Number of currently tracked chunks, including expired chunks that were not yet pruned
    var trackedChunks: Int {
        state.withLock { $0.prefetchedAt.count }
    }

    /// Returns the part of `range` that still needs a prefetch and marks its chunks as prefetched at `now`.
    /// Returns nil if every chunk in `range` was prefetched within `timeToLive`.
    ///
    /// The returned range is narrowed to the bounding box of chunks that were not prefetched recently. Concurrent callers
    /// with the same range get it only once.
    func rangeToPrefetch<let n: Int>(
        range: InlineArray<n, Range<UInt64>>,
        dimensions: InlineArray<n, UInt64>,
        chunks: InlineArray<n, UInt64>,
        now: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) -> InlineArray<n, Range<UInt64>>? {
        var first = InlineArray<n, UInt64>(repeating: 0)
        var last = InlineArray<n, UInt64>(repeating: 0)
        var chunkCount = 1
        for i in 0..<n {
            guard chunks[i] > 0, !range[i].isEmpty, range[i].upperBound <= dimensions[i] else {
                // Let the reader handle empty or invalid ranges as before
                return range
            }
            first[i] = range[i].lowerBound / chunks[i]
            last[i] = (range[i].upperBound - 1) / chunks[i]
            chunkCount = chunkCount.multipliedReportingOverflow(by: Int(last[i] - first[i] + 1)).partialValue
            if chunkCount > maxChunksPerRange || chunkCount <= 0 {
                return range
            }
        }

        // Row-major strides of the chunk grid give each chunk a unique linear index
        var strides = InlineArray<n, UInt64>(repeating: 1)
        var stride: UInt64 = 1
        for i in (0..<n).reversed() {
            strides[i] = stride
            stride &*= (dimensions[i] + chunks[i] - 1) / chunks[i]
        }

        var missingFirst = last
        var missingLast = first
        var hasMissing = false

        state.withLock { state in
            if now >= state.nextPruneAt {
                prune(&state, now: now)
            }
            var coordinate = first
            while true {
                var index: UInt64 = 0
                for i in 0..<n {
                    index &+= coordinate[i] &* strides[i]
                }
                let isFresh = state.prefetchedAt[index].map { now >= $0 && now - $0 < timeToLive } ?? false
                if !isFresh {
                    hasMissing = true
                    for i in 0..<n {
                        missingFirst[i] = min(missingFirst[i], coordinate[i])
                        missingLast[i] = max(missingLast[i], coordinate[i])
                    }
                    if state.prefetchedAt.count < capacity || state.prefetchedAt[index] != nil {
                        state.prefetchedAt[index] = now
                    }
                }
                // Advance to the next chunk coordinate, last dimension fastest
                var dimension = n - 1
                while dimension >= 0 {
                    if coordinate[dimension] < last[dimension] {
                        coordinate[dimension] += 1
                        break
                    }
                    coordinate[dimension] = first[dimension]
                    dimension -= 1
                }
                if dimension < 0 {
                    break
                }
            }
        }

        guard hasMissing else {
            return nil
        }
        var result = range
        for i in 0..<n {
            let lower = max(range[i].lowerBound, missingFirst[i] * chunks[i])
            let upper = min(range[i].upperBound, (missingLast[i] + 1) * chunks[i])
            result[i] = lower..<upper
        }
        return result
    }

    /// Remove expired entries. Runs at most every quarter of `timeToLive`, so entries live at most 1.25 times `timeToLive`.
    private func prune(_ state: inout State, now: UInt64) {
        state.nextPruneAt = now + timeToLive / 4
        guard !state.prefetchedAt.isEmpty else {
            return
        }
        let timeToLive = self.timeToLive
        state.prefetchedAt = state.prefetchedAt.filter { now >= $0.value && now - $0.value < timeToLive }
    }
}

extension OmFileReaderArrayProtocol {
    /// Prefetch `range`, skipping chunks the tracker saw within its time to live. Without a tracker, always prefetch.
    func willNeed<let n: Int>(range: InlineArray<n, Range<UInt64>>, tracker: OmFilePrefetchTracker?) async throws {
        guard let tracker else {
            try await willNeed(range: range)
            return
        }
        guard let pending = tracker.rangeToPrefetch(range: range, dimensions: getDimensionsInline(), chunks: getChunkDimensionsInline()) else {
            return
        }
        try await willNeed(range: pending)
    }
}
