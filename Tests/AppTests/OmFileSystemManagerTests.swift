import Foundation
@testable import App
import Testing
@testable import OmFileIO
import OmFileFormat
import OmTime

@Suite struct OmFileSystemManagerTests {
    /// Temporary `data` directory with a local-only file system tree on top of it
    private struct LocalTree {
        let url: URL
        let root: OmFileSystemLocal.Directory

        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            root = OmFileSystemLocal.Directory(directories: ["data": try OmFileSystemLocal.Directory(path: url.path)])
        }

        func createChunk(domain: DomainRegistry, directory: String, chunk: Int) throws {
            let path = url.appendingPathComponent(domain.rawValue).appendingPathComponent(directory)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try Data("local".utf8).write(to: path.appendingPathComponent("chunk_\(chunk).om"))
        }

        func createStaticFile(domain: DomainRegistry, variable: String, values: [Float]) throws {
            let path = url.appendingPathComponent(domain.rawValue).appendingPathComponent("static")
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let file = path.appendingPathComponent("\(variable).om").path
            try? FileManager.default.removeItem(atPath: file)
            let handle = try FileHandle.createNewFile(file: file)
            defer { try? handle.close() }
            try values.writeOmFile(fn: handle, dimensions: [1, values.count], chunks: [1, values.count], compression: .pfor_delta2d_int16, scalefactor: 1)
        }

        func removeDirectory(domain: DomainRegistry, directory: String) throws {
            try FileManager.default.removeItem(at: url.appendingPathComponent(domain.rawValue).appendingPathComponent(directory))
        }

        /// Revalidate all directories now instead of waiting for the background task
        func refresh() async {
            await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @Test func localSeriesLookupIsReused() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 3)
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m_previous_day1", chunk: 4)
        let cached = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheNanoseconds: 3600_000_000_000)
        let uncached = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheNanoseconds: 0)

        let first = try await cached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)
        #expect(first?.chunkRange == 3..<4)
        #expect(first?.remote == nil)
        let previousDay = try await cached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 1)
        #expect(previousDay?.chunkRange == 4..<5)

        try tree.removeDirectory(domain: .dwd_icon, directory: "temperature_2m")
        await tree.refresh()
        #expect(try await uncached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)

        // Until it expires, the previous lookup is returned
        let hit = try await cached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)
        #expect(hit?.chunkRange == 3..<4)
        #expect(try await cached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 1)?.chunkRange == 4..<5)

        // The background task drops expired lookups
        cached.removeExpiredLocalSeries(now: .max)
        #expect(try await cached.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)
    }

    @Test func missingLocalSeriesIsReusedUntilExpiry() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 3)
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheNanoseconds: 200_000_000)
        let uncached = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheNanoseconds: 0)

        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0) == nil)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 3..<4)

        // A new series is visible to an uncached lookup, but the missing result is reused until it expires
        try tree.createChunk(domain: .dwd_icon, directory: "relative_humidity_2m", chunk: 5)
        await tree.refresh()
        #expect(try await uncached.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 5..<6)
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0) == nil)

        try await Task.sleep(for: .milliseconds(300))
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "relative_humidity_2m", ensembleMember: 0, previousDay: 0)?.chunkRange == 5..<6)

        // An expired lookup of a removed series is resolved again
        try tree.removeDirectory(domain: .dwd_icon, directory: "temperature_2m")
        await tree.refresh()
        #expect(try await manager.getSeriesDirectory(domain: .dwd_icon, variable: "temperature_2m", ensembleMember: 0, previousDay: 0) == nil)
    }

    @Test func staticFileIsReusedUntilExpiry() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createStaticFile(domain: .dwd_icon_d2, variable: "HSURF", values: [100, 200, 300])
        await tree.refresh()
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localSeriesCacheNanoseconds: 200_000_000)

        let elevation = try #require(await manager.getStaticFile(domain: .dwd_icon_d2, type: .elevation))
        #expect(try await elevation.read(range: [0..<1, 0..<3]) == [100, 200, 300])
        #expect(await manager.getStaticFile(domain: .dwd_icon_d2, type: .soilType) == nil)
        #expect(await manager.getStaticFile(domain: .dwd_icon_eu, type: .elevation) == nil)

        // A missing file is reused as missing until it expires
        try tree.createStaticFile(domain: .dwd_icon_d2, variable: "soil_type", values: [1, 2, 3])
        await tree.refresh()
        #expect(await manager.getStaticFile(domain: .dwd_icon_d2, type: .soilType) == nil)
        try await Task.sleep(for: .milliseconds(300))
        let soilType = try #require(await manager.getStaticFile(domain: .dwd_icon_d2, type: .soilType))
        #expect(try await soilType.read(range: [0..<1, 0..<3]) == [1, 2, 3])

        // The background task drops expired files
        manager.removeExpiredLocalSeries(now: .max)
        #expect(try await manager.getStaticFile(domain: .dwd_icon_d2, type: .elevation)?.read(range: [0..<1, 0..<3]) == [100, 200, 300])
    }
}
