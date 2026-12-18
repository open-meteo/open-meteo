import Foundation
@testable import App
import Testing
@testable import OmFileIO
import OmFileFormat
import OmTime

@Suite struct StoresSeriesTests {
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

        /// Revalidate all directories now instead of waiting for the background task
        func refresh() async {
            await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        }

        func remove() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    @Test func domainWithOnlyStaticFilesStoresNoSeries() async throws {
        let tree = try LocalTree()
        defer { tree.remove() }
        try tree.createStaticFile(domain: .dwd_icon_d2, variable: "HSURF", values: [1, 2, 3])
        try tree.createChunk(domain: .dwd_icon, directory: "temperature_2m", chunk: 3)
        await tree.refresh()
        let manager = OmFileSystemManager(localFileSystem: tree.root, remoteFileSystem: nil, localDomainCacheNanoseconds: 200_000_000)

        #expect(await manager.storesSeries(domain: .dwd_icon))
        #expect(await manager.storesSeries(domain: .dwd_icon_d2) == false)
        #expect(await manager.storesSeries(domain: .dwd_icon_eu) == false)

        // A new series is seen once the previous answer expires
        try tree.createChunk(domain: .dwd_icon_d2, directory: "temperature_2m", chunk: 3)
        await tree.refresh()
        #expect(await manager.storesSeries(domain: .dwd_icon_d2) == false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await manager.storesSeries(domain: .dwd_icon_d2))
    }
}
