import Foundation
@testable import App
import Testing
@testable import OmFileIO
import OmTime

@Suite struct OmFileSystemManagerTests {
    /// Temporary `data` directory with a local-only file system tree on top of it
    private struct LocalTree {
        let url: URL
        let dataDir: OmFileSystemLocal.Directory
        let root: OmFileSystemLocal.Directory

        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            dataDir = try OmFileSystemLocal.Directory(path: url.path)
            root = OmFileSystemLocal.Directory(directories: ["data": dataDir])
        }

        func createChunk(domain: DomainRegistry, directory: String, chunk: Int, contents: String = "local") throws {
            let path = url.appendingPathComponent(domain.rawValue).appendingPathComponent(directory)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: path.appendingPathComponent("chunk_\(chunk).om"), options: .atomic)
        }

        func removeChunk(domain: DomainRegistry, directory: String, chunk: Int) throws {
            try FileManager.default.removeItem(
                at: url.appendingPathComponent(domain.rawValue).appendingPathComponent(directory).appendingPathComponent("chunk_\(chunk).om")
            )
        }

        func removeDirectory(domain: DomainRegistry, directory: String) throws {
            try FileManager.default.removeItem(at: url.appendingPathComponent(domain.rawValue).appendingPathComponent(directory))
        }

        func removeDomain(_ domain: DomainRegistry) throws {
            try FileManager.default.removeItem(at: url.appendingPathComponent(domain.rawValue))
        }

        /// Revalidate all directories now instead of waiting for the background task
        func refresh() async {
            await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        }

        func ignoreIdle() async {
            await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundIgnoreInterval + 1))
        }

        func eject() async {
            await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundEjectInterval + 1))
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @Test func forceUpdateInvalidatesAffectedEntriesOnly() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 3)
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m_previous_day1", chunk: 4)
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m_previous_day2_member03", chunk: 6)
        try tree.createChunk(domain: .dwd_icon, directory: "wind_speed_10m", chunk: 1)
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil)

        let firstTemp = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(firstTemp.chunkRange == 3..<4)
        #expect(firstTemp.remote == nil)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 1)?.chunkRange == 4..<5)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 3, previousDay: 2)?.chunkRange == 6..<7)
        let firstWind = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0) == nil)
        #expect(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)
        #expect(manager.localSeriesCacheCount == 6)

        // Disk change before forceUpdate is served from cache
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 4)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 3..<4)

        // Background forceUpdate invalidates only temperature_2m; siblings stay cached
        await tree.refresh()
        #expect(manager.localSeriesCacheCount == 5)
        let updatedTemp = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(updatedTemp.chunkRange == 3..<5)
        let cachedWind = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        #expect(cachedWind.local?.directory === firstWind.local?.directory)

        // Removing a previous_day + member directory invalidates that exact key
        try tree.removeDirectory(domain: .dwd_icon, directory: "temperature_2m_previous_day2_member03")
        try tree.removeChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 4)
        await tree.refresh()
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 3, previousDay: 2) == nil)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 3..<4)

        // Creating a previously-missing variable and domain invalidates their negative entries
        try tree.createChunk(domain: .dwd_icon, directory: "relative_humidity_2m", chunk: 5)
        try tree.createChunk(domain: .ncep_gfs025, directory: "temperature_2m", chunk: 7)
        await tree.refresh()
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 5..<6)
        #expect(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 7..<8)

        // Removing an entire domain invalidates its entries
        try tree.removeDomain(.ncep_gfs025)
        await tree.refresh()
        #expect(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)
    }

    @Test func publishedFileAndReopenFileInvalidateImmediately() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 1, contents: "old")
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil)

        let first = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        let oldFile = try #require(first.local?.index.chunks[1])
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0) == nil)
        #expect(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)

        // Publishing replaced and new chunks invalidates the variable immediately
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 1, contents: "new")
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 2, contents: "c2")
        await tree.root.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_1.om")
        await tree.root.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_2.om")
        let afterPublish = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(afterPublish.chunkRange == 1..<3)
        #expect(afterPublish.local?.index.chunks[1] !== oldFile)

        // Publishing a non-variable metadata file in the domain directory does not flush variable entries
        try Data("{}".utf8).write(to: tree.url.appendingPathComponent("dwd_icon/meta.json"))
        await tree.root.publishedFile(at: "data/dwd_icon/meta.json")
        #expect(manager.localSeriesCacheCount == 3)

        // Publishing into newly created variable and domain directories invalidates negative entries immediately
        try tree.createChunk(domain: .dwd_icon, directory: "relative_humidity_2m", chunk: 9)
        await tree.root.publishedFile(at: "data/dwd_icon/relative_humidity_2m/chunk_9.om")
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 9..<10)

        try tree.createChunk(domain: .ncep_gfs025, directory: "temperature_2m", chunk: 2)
        await tree.root.publishedFile(at: Substring("data/\(DomainRegistry.ncep_gfs025.rawValue)/temperature_2m/chunk_2.om"))
        #expect(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 2..<3)

        // reopenFile replaces the stale File actor and invalidates the cached index
        let varDir = try #require(afterPublish.local?.directory)
        let stale = try #require(afterPublish.local?.index.chunks[1])
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 1, contents: "reopened")
        let reopened = try #require(try await varDir.reopenFile(stale: stale))
        let afterReopen = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(afterReopen.local?.index.chunks[1] === reopened)
    }

    @Test func idleIgnoreAndTenMinuteEjectInvalidateCache() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 1)
        try tree.createChunk(domain: .dwd_icon, directory: "wind_speed_10m", chunk: 1)
        try tree.createChunk(domain: .ncep_gfs025, directory: "temperature_2m", chunk: 1)
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil)

        let d1v1 = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        let d1v2 = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        let d2v1 = try #require(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(manager.localSeriesCacheCount == 3)

        // Ejecting a single variable drops only that variable
        let ejectTime = Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundEjectInterval + 1)
        await d1v1.local!.directory.updateRecursivelyIfRequired(now: ejectTime)
        #expect(manager.localSeriesCacheCount == 2)

        // Ejecting a domain drops its remaining entries while keeping other domains
        let dwdDomain = try #require(await tree.dataDir.getDirectory(name: DomainRegistry.dwd_icon.rawValue))
        await dwdDomain.updateRecursivelyIfRequired(now: ejectTime)
        #expect(manager.localSeriesCacheCount == 1)
        let stillCached = try #require(try await manager.getSeriesDirectory(domain: .ncep_gfs025, variable: "temperature_2m", ensembleMember: 0, previousDay: 0))
        #expect(stillCached.local?.directory === d2v1.local?.directory)

        // Re-populate and verify 60-second idle ignore evicts entries before background refresh stops
        _ = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        #expect(manager.localSeriesCacheCount == 2)
        await tree.ignoreIdle()
        #expect(manager.localSeriesCacheCount == 0)

        // Re-populate and verify 10-minute root eject clears cache without shrinking capacity
        _ = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        let capacityBefore = manager.localSeriesCacheCapacity
        await tree.eject()
        #expect(manager.localSeriesCacheCount == 0)
        #expect(manager.localSeriesCacheCapacity == capacityBefore)

        let reloaded = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "wind_speed_10m", ensembleMember: 0, previousDay: 0))
        #expect(reloaded.local?.directory !== d1v2.local?.directory)
        #expect(reloaded.chunkRange == 1..<2)
    }

    @Test func preallocatedCapacityNeverReallocates() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        for i in 0..<24 {
            try tree.createChunk(domain: .dwd_icon, directory: "var_\(i)", chunk: i)
        }
        let maxEntries = 8
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheCapacity: maxEntries)
        let initialCapacity = manager.localSeriesCacheCapacity
        #expect(initialCapacity >= maxEntries)

        for i in 0..<24 {
            let result = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "var_\(i)", ensembleMember: 0, previousDay: 0))
            #expect(result.chunkRange == i..<(i + 1))
            #expect(manager.localSeriesCacheCapacity == initialCapacity)
            #expect(manager.localSeriesCacheCount <= maxEntries)
        }
    }

    @Test func concurrentLookupsAndInvalidationsStayConsistent() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        let varNames = ["temperature_2m", "wind_speed_10m", "precipitation", "cloud_cover"]
        for name in varNames {
            try tree.createChunk(domain: .dwd_icon, directory: name, chunk: 0)
        }
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheCapacity: 32)
        let initialCapacity = manager.localSeriesCacheCapacity

        try await withThrowingTaskGroup(of: Void.self) { group in
            for reader in 0..<8 {
                group.addTask {
                    for iter in 0..<60 {
                        let name = varNames[(reader + iter) % varNames.count]
                        if let series = try await manager.getSeriesDirectory(domain: .dwd_icon, variable: name, ensembleMember: 0, previousDay: 0) {
                            #expect(series.chunkRange.lowerBound >= 0)
                        }
                        _ = try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "missing_var", ensembleMember: 0, previousDay: 0)
                    }
                }
            }
            group.addTask {
                for step in 1...15 {
                    let target = varNames[step % varNames.count]
                    try tree.createChunk(domain: .dwd_icon, directory: target, chunk: step, contents: "s\(step)")
                    if step.isMultiple(of: 3) {
                        await tree.root.publishedFile(at: Substring("data/dwd_icon/\(target)/chunk_\(step).om"))
                    } else if step.isMultiple(of: 5) {
                        await tree.eject()
                    } else {
                        await tree.refresh()
                    }
                }
            }
            try await group.waitForAll()
        }

        await tree.refresh()
        #expect(manager.localSeriesCacheCapacity == initialCapacity)
        for (idx, name) in varNames.enumerated() {
            let series = try #require(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: name, ensembleMember: 0, previousDay: 0))
            let expectedMax = (1...15).filter { $0 % varNames.count == idx }.max() ?? 0
            #expect(series.chunkRange == 0..<(expectedMax + 1))
        }
    }
}
