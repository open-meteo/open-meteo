import Foundation
import OmFileFormat
import Synchronization
import Testing
@testable import App

struct OmFilePrefetchTrackerTests {
    /// File layout [ny, nx, nTime] with chunks of 2 locations and 24 time steps
    let dimensions: InlineArray<3, UInt64> = [1, 8, 48]
    let chunks: InlineArray<3, UInt64> = [1, 2, 24]
    let second: UInt64 = 1_000_000_000

    func location(_ x: UInt64, time: Range<UInt64> = 0..<48) -> InlineArray<3, Range<UInt64>> {
        [0..<1, x..<x + 1, time]
    }

    func prefetch(_ tracker: OmFilePrefetchTracker, _ range: InlineArray<3, Range<UInt64>>, at seconds: UInt64) -> [Range<UInt64>]? {
        tracker.rangeToPrefetch(range: range, dimensions: dimensions, chunks: chunks, now: seconds * second).map { r in (0..<3).map { r[$0] } }
    }

    @Test func prefetchesEachChunkOncePerTimeToLive() {
        let tracker = OmFilePrefetchTracker(timeToLiveSeconds: 60)
        #expect(prefetch(tracker, location(0), at: 100) == [0..<1, 0..<1, 0..<48])
        #expect(tracker.trackedChunks == 2)
        #expect(prefetch(tracker, location(0), at: 100) == nil)
        #expect(prefetch(tracker, location(0), at: 159) == nil)
        // Expired after 60 seconds
        #expect(prefetch(tracker, location(0), at: 160) == [0..<1, 0..<1, 0..<48])
        #expect(prefetch(tracker, location(0), at: 161) == nil)
    }

    @Test func neighbouringLocationsShareChunks() {
        let tracker = OmFilePrefetchTracker()
        #expect(prefetch(tracker, location(0), at: 0) != nil)
        // Location 1 is in the same chunk as location 0
        #expect(prefetch(tracker, location(1), at: 1) == nil)
        // Location 2 starts the next chunk
        #expect(prefetch(tracker, location(2), at: 1) == [0..<1, 2..<3, 0..<48])
        #expect(tracker.trackedChunks == 4)
    }

    @Test func narrowsRangeToChunksNotPrefetched() {
        let tracker = OmFilePrefetchTracker()
        #expect(prefetch(tracker, location(0, time: 5..<20), at: 0) == [0..<1, 0..<1, 5..<20])
        // The first time chunk is fresh, only the second one is prefetched
        #expect(prefetch(tracker, location(0, time: 5..<40), at: 1) == [0..<1, 0..<1, 24..<40])
        #expect(prefetch(tracker, location(0, time: 0..<48), at: 2) == nil)
    }

    @Test func largeRangesAreNotTracked() {
        let tracker = OmFilePrefetchTracker(maxChunksPerRange: 4)
        let all: InlineArray<3, Range<UInt64>> = [0..<1, 0..<8, 0..<48]
        #expect(prefetch(tracker, all, at: 0) == [0..<1, 0..<8, 0..<48])
        #expect(prefetch(tracker, all, at: 0) == [0..<1, 0..<8, 0..<48])
        #expect(tracker.trackedChunks == 0)
    }

    @Test func invalidRangesArePassedThrough() {
        let tracker = OmFilePrefetchTracker()
        #expect(prefetch(tracker, location(0, time: 10..<10), at: 0) == [0..<1, 0..<1, 10..<10])
        #expect(prefetch(tracker, location(0, time: 0..<100), at: 0) == [0..<1, 0..<1, 0..<100])
        #expect(tracker.trackedChunks == 0)
    }

    @Test func memoryIsBounded() {
        let tracker = OmFilePrefetchTracker(timeToLiveSeconds: 60, capacity: 2)
        #expect(prefetch(tracker, location(0, time: 0..<24), at: 0) != nil)
        #expect(prefetch(tracker, location(2, time: 0..<24), at: 0) != nil)
        // Capacity reached: the third chunk is prefetched every time, the tracked ones are still deduplicated
        #expect(prefetch(tracker, location(4, time: 0..<24), at: 1) != nil)
        #expect(prefetch(tracker, location(4, time: 0..<24), at: 1) != nil)
        #expect(prefetch(tracker, location(0, time: 0..<24), at: 1) == nil)
        #expect(tracker.trackedChunks == 2)
        // Expired entries are pruned on the next call
        #expect(prefetch(tracker, location(4, time: 0..<24), at: 61) != nil)
        #expect(tracker.trackedChunks == 1)
        #expect(prefetch(tracker, location(4, time: 0..<24), at: 62) == nil)
    }

    @Test func concurrentCallersPrefetchOnce() async {
        let tracker = OmFilePrefetchTracker()
        let range = location(3)
        let dimensions = self.dimensions
        let chunks = self.chunks
        let prefetched = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<64 {
                group.addTask {
                    tracker.rangeToPrefetch(range: range, dimensions: dimensions, chunks: chunks) != nil
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(prefetched == 1)
    }

    @Test func fileReaderSkipsRecentPrefetches() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("prefetch-\(UUID().uuidString).om").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let handle = try FileHandle.createNewFile(file: path)
        try (0..<8 * 48).map(Float.init).writeOmFile(fn: handle, dimensions: [1, 8, 48], chunks: [1, 2, 24], compression: .pfor_delta2d_int16, scalefactor: 1)
        try handle.close()
        let backend = CountingBackend(data: try Data(contentsOf: URL(fileURLWithPath: path)))

        func willNeed(_ file: OmFileLocalRemoteOmReader, location: Int) async throws {
            try await file.willNeed3D(ny: 1, nx: 8, nTime: 48, nMembers: 1, location: location..<location + 1, level: 0, timeOffsets: (file: 0..<48, array: 0..<48))
        }

        let file = try await OmFileLocalRemoteOmReader(remoteFile: backend)
        let afterOpen = backend.prefetches.load(ordering: .relaxed)
        try await willNeed(file, location: 0)
        let afterFirst = backend.prefetches.load(ordering: .relaxed)
        #expect(afterFirst > afterOpen)
        try await willNeed(file, location: 0)
        try await willNeed(file, location: 1)
        #expect(backend.prefetches.load(ordering: .relaxed) == afterFirst)
        try await willNeed(file, location: 2)
        let afterNextChunk = backend.prefetches.load(ordering: .relaxed)
        #expect(afterNextChunk > afterFirst)

        // A reopened or replaced file starts with an empty tracker
        let reopened = try await OmFileLocalRemoteOmReader(remoteFile: backend)
        let afterReopen = backend.prefetches.load(ordering: .relaxed)
        try await willNeed(reopened, location: 0)
        #expect(backend.prefetches.load(ordering: .relaxed) > afterReopen)

        // Reads are unaffected
        let values = try await file.reader.read(range: [0..<1, 2..<3, 0..<4])
        #expect(values == [96, 97, 98, 99])
    }
}

/// In-memory backend that counts prefetch calls
private final class CountingBackend: OmFileReaderBackend {
    let data: Data
    let prefetches = Atomic<Int>(0)

    init(data: Data) {
        self.data = data
    }

    var count: Int { data.count }

    func prefetchData(offset: Int, count: Int) async throws {
        prefetches.add(1, ordering: .relaxed)
    }

    func getData(offset: Int, count: Int) async throws -> Data {
        data.subdata(in: offset..<offset + count)
    }

    func withData<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) async throws -> T {
        try data[offset..<offset + count].withUnsafeBytes(fn)
    }
}
