import OmFileFormat
import Foundation
import AsyncHTTPClient
import Logging
import OmFileIO

struct OmFileLocalRemoteOmReader {
    let reader: any OmFileReaderArrayProtocol<Float>
    let timestamps: [Timestamp]?
    let timeRangeDt: TimerangeDt?
    /// Chunks of this opened file that were prefetched recently. Shared by all requests; a replaced or reopened file starts with an empty tracker.
    let prefetchTracker: OmFilePrefetchTracker
    
    init<Backend: OmFileReaderBackend>(remoteFile: Backend) async throws {
        let readerRaw = try await OmFileReader(fn: remoteFile)
        self.reader = try readerRaw.expectArray(of: Float.self)
        self.timestamps = try await readerRaw.getChild(name: "time")?.asArray(of: Int.self)?.read().map(Timestamp.init)
        self.timeRangeDt = try await readerRaw.getTimeRangeDt()
        self.prefetchTracker = OmFilePrefetchTracker()
    }

    /// Prefetch data for the given locations and time range. Each chunk is prefetched at most once per `prefetchTracker.timeToLive`.
    func willNeed3D(ny: Int, nx: Int, nTime: Int, nMembers: Int, location: Range<Int>, level: Int, timeOffsets: (file: CountableRange<Int>, array: CountableRange<Int>)) async throws {
        try await reader.willNeed3D(ny: ny, nx: nx, nTime: nTime, nMembers: nMembers, location: location, level: level, timeOffsets: timeOffsets, prefetchTracker: prefetchTracker)
    }
}

extension OmFileLocalRemoteOmReader: OmFilePayload {
    init(fd: FileHandle) async throws {
        // On a network file system, a mapped file that another machine replaces raises SIGBUS on the next page fault and ends the process. pread only fails the read
        if OpenMeteo.dataReadBackendPread {
            try await self.init(localFile: FileHandleWithCount(fd))
        } else {
            try await self.init(localFile: MmapFile(fn: fd, advice: .random))
        }
    }

    private init<Backend: OmFileReaderBackend>(localFile: Backend) async throws {
        let readerRaw = try await OmFileReader(fn: localFile)
        self.reader = try readerRaw.expectArray(of: Float.self)
        self.timestamps = try await readerRaw.getChild(name: "time")?.asArray(of: Int.self)?.read().map(Timestamp.init)
        self.timeRangeDt = try await readerRaw.getTimeRangeDt()
        self.prefetchTracker = OmFilePrefetchTracker()
    }
    
    init(file: OmHttpReaderBackend) async throws {
        let file = OmReaderBlockCache(backend: file, cache: OpenMeteo.dataBlockCache, cacheKey: file.cacheKey)
        try await self.init(remoteFile: file)
    }
    
    func cachedOnly() async throws -> Self {
        guard let reader = reader as? OmFileReaderArray<OmReaderBlockCache<OmHttpReaderBackend, MmapFile>, Float> else {
            return self
        }
        return try await Self(remoteFile: reader.fn.cachedOnly())
    }

    func updateMetaData(file: OmHttpReaderBackend) async throws -> OmFileLocalRemoteOmReader {
        guard let reader = self.reader as? OmFileReaderArray<OmReaderBlockCache<OmHttpReaderBackend, MmapFile>, Float> else {
            fatalError("updateMetaData requires a remote OM reader")
        }
        // The inventory already identified a replacement. Cached blocks remain usable,
        // but cache misses must fail locally instead of sending requests with the old ETag.
        reader.fn.backend.markModified()
        return try await Self(file: file)
    }

    func preloadBackground(from previous: any OmRemotePayload) async throws {
        guard let previous = previous as? Self,
              let reader = previous.reader as? OmFileReaderArray<OmReaderBlockCache<OmHttpReaderBackend, MmapFile>, Float>,
              let updatedReader = self.reader as? OmFileReaderArray<OmReaderBlockCache<OmHttpReaderBackend, MmapFile>, Float> else {
            fatalError("preloadBackground requires remote OM readers")
        }
        // Reopening the same cache key already gives the replacement access to all cached blocks.
        guard reader.fn.cacheKey != updatedReader.fn.cacheKey else { return }
        // Retire old blocks even if optional preloading is disabled or fails. Live readers and backend
        // jobs retain this reader, so deletion still waits for their final reference.
        reader.fn.deleteCachedBlocksOnDeinit()
        guard OpenMeteo.remoteDataPreloadMaxAgeSeconds > 0 else { return }

        let file = updatedReader.fn
        let logger = reader.fn.backend.server.logger
        let activeBlocks = reader.fn.blocksToPreload(
            minimumReads: OpenMeteo.remoteDataPreloadMinimumReads,
            maxAgeSeconds: OpenMeteo.remoteDataPreloadMaxAgeSeconds,
            scaledToFileSize: file.count
        )
        // Relative block positions are an estimate when the replacement file's internal layout changes.
        let preloadStart = DispatchTime.now()
        let preloaded = try await file.preloadBlocks(blocks: activeBlocks, allowedWait: .seconds(OpenMeteo.remoteDataPreloadDeadlineSeconds))
        let preloadDuration = preloadStart.timeElapsedSeconds()
        let blocksToFree = reader.fn.countCachedBlocks()
        logger.warning("OmFileRemoteOmReader: Free on deinit=\((blocksToFree * reader.fn.blockSize).bytesHumanReadable) preloaded=\(((preloaded ? activeBlocks.reduce(0) { $0 + $1.count } : 0) * file.blockSize).bytesHumanReadable) preloadTime=\(preloadDuration.asSecondsPrettyPrint) ranges=\(activeBlocks.count). Updated file \(file.backend.object) (old size=\(reader.fn.count.bytesHumanReadable) new size=\(file.count.bytesHumanReadable)). ")
    }
    
    func markAsRemoteDeleted() {
        guard let reader = self.reader as? OmFileReaderArray<OmReaderBlockCache<OmHttpReaderBackend, MmapFile>, Float> else {
            fatalError("markAsRemoteDeleted cannot be called on a non-OmFileRemoteOmReader")
        }
        let logger = reader.fn.backend.server.logger
        reader.fn.deleteCachedBlocksOnDeinit()
        let blocksToFree = reader.fn.countCachedBlocks()
        logger.warning("OmFileRemoteOmReader: File deleted from server. Blocks to free on deinit=\((blocksToFree * reader.fn.blockSize).bytesHumanReadable). Cached blocks will be deleted when the last reader is released.")
    }
}
