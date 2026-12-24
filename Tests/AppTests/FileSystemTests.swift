@testable import App
import Foundation
import OmFileFormat
@testable import OmFileIO
import Testing
import OmTime

@Suite(.serialized) struct FileSystemTests {
    @Test func staticOmFilesUseDedicatedEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let elevation = try await makeElevationFile([42])
        defer { elevation.remove() }
        let soil = try await makeElevationFile([3])
        defer { soil.remove() }
        try FileManager.default.copyItem(atPath: elevation.path, toPath: folder.appendingPathComponent("HSURF.om").path)
        try FileManager.default.copyItem(atPath: soil.path, toPath: folder.appendingPathComponent("soil_type.om").path)
        for name in ["coordinates.om", "nn_weights.om"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let heights = try await fs.getStaticFile(domain: .dwd_icon, variable: .elevation)
        let types = try await fs.getStaticFile(domain: .dwd_icon, variable: .soilType)
        #expect(try await fs.getStaticFile(domain: .dwd_icon, variable: .elevation) === heights)
        #expect(try await heights?.reader.read() == [42])
        #expect(try await types?.reader.read() == [3])
        let listing = try await fs.listObjectsXML(path: "data/dwd_icon/static/", localOnly: true)
        #expect(Set(listing.xmlSection("Key").compactMap { $0.split(separator: "/").last }) == ["HSURF.om", "soil_type.om", "coordinates.om", "nn_weights.om"])
        let weights = try #require(try await fs.file(at: "data/dwd_icon/static/nn_weights.om", remote: false)?.local)
        #expect(await weights.fd == nil)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("HSURF.om"))
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        #expect(try await fs.getStaticFile(domain: .dwd_icon, variable: .elevation) == nil)
        // Evicting the directory entry must leave an in-flight reader usable.
        #expect(try await heights?.reader.read() == [42])
    }

    @Test func demLatitudeLinesSharePathEntries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("copernicus_dem90/static")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try await makeElevationFile([42])
        defer { fixture.remove() }
        let line = folder.appendingPathComponent("lat_-1.om")
        try FileManager.default.copyItem(atPath: fixture.path, toPath: line.path)
        for name in ["lat_-90.om", "lat_0.om", "lat_89.om", "lat_90.om", "lat_91.om", "lat_-01.om", "HSURF.om"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        #expect(try await Dem90.read(lat: -1, lon: -180, fileSystem: fs) == 42)
        #expect(try await Dem90.read(lat: 1, lon: -180, fileSystem: fs).isNaN)
        let file = try #require(try await fs.latitudeLine(-1, remote: false)?.local)
        let path = "data/copernicus_dem90/static/lat_-1.om"
        #expect(try await fs.file(at: path, remote: false)?.local === file)
        let listing = try await fs.listObjectsXML(path: "data/copernicus_dem90/static/", localOnly: true)
        #expect(Set(listing.xmlSection("Key").compactMap { $0.split(separator: "/").last }) == ["lat_-90.om", "lat_-1.om", "lat_0.om", "lat_89.om", "lat_90.om", "HSURF.om"])
        #expect(try await fs.latitudeLine(90, remote: false)?.name == "lat_90.om")
        try Data().write(to: line, options: .atomic)
        await fs.publishedFile(at: path[...])
        let replacement = try #require(try await fs.latitudeLine(-1, remote: false)?.local)
        #expect(replacement !== file)
        try FileManager.default.removeItem(at: line)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        #expect(try await fs.latitudeLine(-1, remote: false) == nil)
    }

    @Test func descriptorMetadataFailureThrowsWithoutCaching() async throws {
        let handle = FileHandle(fileDescriptor: -1, closeOnDealloc: false)
        let directory = OmLocalDirectory(fd: .nullDevice, inode: 0, prefix: "")
        let file = OmLocalFile(directory: directory, name: "file", inode: 0, fd: handle)
        for _ in 0..<2 {
            do {
                _ = try await file.getMetadata()
                Issue.record("Expected invalid descriptor metadata to throw")
            } catch FileHandleError.cannotStatFile(let code, _) {
                #expect(code == EBADF)
            }
            #expect(file.metadata == nil)
        }
    }

    @Test func seriesReadsAndRetriesUseTheScannedFilename() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "chunk_0001.om"
        let path = url.appendingPathComponent(name)
        try Data("old".utf8).write(to: path)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/" + name, remote: false)?.local)
        #expect(file.name == name)
        #expect(try await fs.file(at: "data/dwd_icon/static/chunk_1.om", remote: false, refresh: false)?.local == nil)
        let handle = try await file.open()
        #expect(try handle.readToEnd() == Data("old".utf8))

        try Data("replacement".utf8).write(to: path, options: .atomic)
        let contents = try await fs.withRetry(file) { candidate in
            if candidate === file {
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "test")
            }
            #expect(candidate.name == name)
            return try await candidate.open().readToEnd()
        }
        #expect(contents == Data("replacement".utf8))
    }

    @Test func seriesIndexRangesAndMissingFiles() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = url.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        for name in ["chunk_-2.om", "chunk_0.om", "year_2020.om", "year_2022.om", "master_0.om",
                     "chunk_01.om", "year_02023.om", "master_1.om", "rolling.om", "linear_bias_seasonal.om", "chunk_100.om~", "year_invalid.om"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let fs = try OmFileSystemManager(paths: ["data": url.path])
        let key = OmFileSystemManager.Variable(name: "temperature_2m", ensembleMember: 0, previousDay: 0)
        let index = try #require(try await fs.files(domain: .dwd_icon, variable: key, remote: false))
        #expect(index.chunkRange == -2..<1)
        #expect(index.yearRange == 2020..<2023)
        #expect(index.chunk(-2)?.name == "chunk_-2.om")
        #expect(index.chunk(-1) == nil)
        for name in ["chunk_01.om", "chunk_00.om", "chunk_-0.om", "chunk_+0.om", "chunk_-02.om", "year_02020.om"] {
            #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/" + name, remote: false) == nil)
        }
        #expect(index.year(2021) == nil)
        #expect(index.master?.name == "master_0.om")
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/master_1.om", remote: false) == nil)
        #expect(index.rolling?.name == "rolling.om")
        #expect(index.seasonalBias?.name == "linear_bias_seasonal.om")
        let xml = try await fs.listObjectsXML(path: "data/dwd_icon/temperature_2m/", localOnly: true)
        #expect(xml.xmlFirst("KeyCount") == "7")
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/year_invalid.om", remote: false) == nil)
    }

    @Test func unmappedLocalEntriesAreIgnored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("unknown_model"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("dwd_icon/temperature_2m"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("HSURF.om"))
        try Data().write(to: folder.appendingPathComponent("a&b.om"))
        try Data().write(to: folder.appendingPathComponent("notes.txt"))
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let mounts = try await fs.listObjectsXML(path: "", localOnly: true)
        #expect(mounts.xmlSection("CommonPrefixes").compactMap { $0.xmlFirst("Prefix") } == ["data/"])
        let models = try await fs.listObjectsXML(path: "data/", localOnly: true)
        #expect(models.xmlSection("CommonPrefixes").compactMap { $0.xmlFirst("Prefix") } == ["data/dwd_icon/"])
        let model = try await fs.listObjectsXML(path: "data/dwd_icon/", localOnly: true)
        #expect(Set(model.xmlSection("CommonPrefixes").compactMap { $0.xmlFirst("Prefix") }) == ["data/dwd_icon/static/", "data/dwd_icon/temperature_2m/"])
        let listing = try await fs.listObjectsXML(path: "data/dwd_icon/static/", localOnly: true)
        #expect(listing.xmlFirst("CommonPrefixes") == nil)
        #expect(listing.xmlFirst("KeyCount") == "2")
        #expect(Set(listing.xmlSection("Key")) == ["data/dwd_icon/static/HSURF.om", "data/dwd_icon/static/a&amp;b.om"])
        let empty = try await fs.listObjectsXML(path: "data/unknown_model/", localOnly: true)
        #expect(empty.xmlFirst("Prefix") == "data/unknown_model/")
        #expect(empty.xmlFirst("KeyCount") == "0")
        await fs.publishedFile(at: "data/dwd_icon/static/notes.txt")
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        #expect(try await fs.file(at: "data/dwd_icon/static/notes.txt", remote: false) == nil)
        #expect(try await fs.localDirectory(at: "data/dwd_icon/static/nested/") == nil)
    }

    @Test func seriesIndexRefreshAndEviction() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = url.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = folder.appendingPathComponent("chunk_10.om")
        try Data("old".utf8).write(to: chunk)
        let fs = try OmFileSystemManager(paths: ["data": url.path])
        let key = OmFileSystemManager.Variable(name: "temperature_2m", ensembleMember: 0, previousDay: 0)
        let old = try #require(try await fs.files(domain: .dwd_icon, variable: key, remote: false))
        #expect(old.chunkRange == 10..<11)
        try Data("replacement".utf8).write(to: chunk, options: .atomic)
        try Data().write(to: folder.appendingPathComponent("year_2024.om"))
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        let updated = try #require(try await fs.files(domain: .dwd_icon, variable: key, remote: false))
        #expect(updated.chunk(10)?.local !== old.chunk(10)?.local)
        #expect(updated.yearRange == 2024..<2025)
        try FileManager.default.removeItem(at: chunk)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(2 * OmFileSystemIntervals.revalidateBackgroundInterval + 2))
        #expect(try await fs.files(domain: .dwd_icon, variable: key, remote: false)?.chunkRange.isEmpty == true)
        #expect(old.chunk(10) != nil)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundEjectInterval + 1))
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/year_2024.om", remote: false, refresh: false) == nil)
    }

    @Test func fileSystemCache() async throws {
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nestedDirectoryUrl = directoryUrl.appendingPathComponent("data/dwd_icon/static")
        try FileManager.default.createDirectory(at: nestedDirectoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        FileManager.default.createFile(atPath: nestedDirectoryUrl.appendingPathComponent("file.om").path, contents: Data("Hello".utf8))
        let fs = try OmFileSystemManager(paths: ["": directoryUrl.path])

        let file = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)
        #expect(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local === file)
        #expect(file.metadata == nil)
        #expect(try await file.getMetadata().size == 5)
        #expect(await file.fd == nil)
    }

    @Test func fileSystemCacheReloadsAtomicallyReplacedFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directoryUrl = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileUrl = directoryUrl.appendingPathComponent("file.om")
        try Data("old".utf8).write(to: fileUrl)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let oldFile = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)
        let oldInode = oldFile.inode

        let replacementUrl = directoryUrl.appendingPathComponent("replacement~")
        try Data("replacement".utf8).write(to: replacementUrl)
        try FileManager.default.moveFileOverwrite(from: replacementUrl.path, to: fileUrl.path)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))

        let replacementFile = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false, refresh: false)?.local)
        #expect(replacementFile.inode != oldInode)
        let replacementHandle = try await replacementFile.open()
        #expect(try replacementHandle.readToEnd() == Data("replacement".utf8))
    }

    @Test func publicationRefreshesOnlyTheNamedFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let chunk = url.appendingPathComponent("chunk_1.om")
        try Data("old".utf8).write(to: chunk)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let old = try #require(try await fs.file(at: "data/dwd_icon/temperature_2m/chunk_1.om", remote: false)?.local)
        let oldHandle = try await old.open()

        try Data().write(to: url.appendingPathComponent("chunk_2.om"))
        try Data("replacement".utf8).write(to: chunk, options: .atomic)
        await fs.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_1.om")
        let published = try #require(try await fs.file(at: "data/dwd_icon/temperature_2m/chunk_1.om", remote: false, refresh: false)?.local)
        #expect(published.metadata?.size == 11)
        let publishedHandle = try #require(await published.fd)
        #expect(try oldHandle.readToEnd() == Data("old".utf8))
        #expect(try publishedHandle.readToEnd() == Data("replacement".utf8))
        await fs.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_1.om")
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/chunk_1.om", remote: false, refresh: false)?.local === published)
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/chunk_2.om", remote: false, refresh: false)?.local == nil)

        try Data().write(to: url.appendingPathComponent("cache.bin"))
        await fs.publishedFile(at: "data/dwd_icon/temperature_2m/cache.bin")
        #expect(try await fs.file(at: "data/dwd_icon/temperature_2m/cache.bin", remote: false, refresh: false)?.local == nil)
    }

    @Test func publicationInNewDirectoryIsDiscoveredOnAccess() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let fs = try OmFileSystemManager(paths: ["data": url.path])
        _ = try #require(try await fs.localDirectory(at: "data/"))
        let nested = url.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appendingPathComponent("file.om"))
        await fs.publishedFile(at: "data/dwd_icon/static/file.om")
        #expect(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false, refresh: false) == nil)
        #expect(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false) != nil)
    }

    @Test func reopenReplacedFileWithoutDirectoryRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directoryUrl = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileUrl = directoryUrl.appendingPathComponent("file.om")
        try Data("old".utf8).write(to: fileUrl)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let old = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)

        let replacementUrl = directoryUrl.appendingPathComponent("replacement~")
        try Data("replacement".utf8).write(to: replacementUrl)
        try FileManager.default.moveFileOverwrite(from: replacementUrl.path, to: fileUrl.path)

        let reopened = try #require(try await fs.reopen(old))
        #expect(reopened.metadata == nil)
        #expect(try await reopened.fd?.readToEnd() == Data("replacement".utf8))
        #expect(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false, refresh: false)?.local === reopened)
    }

    @Test func staleReadRetriesInReplacementDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("data/dwd_icon/static")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = folder.appendingPathComponent("file.om")
        try Data("old".utf8).write(to: path)
        let fs = try OmFileSystemManager(paths: ["data": root.appendingPathComponent("data").path])
        let old = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)

        try FileManager.default.moveItem(at: folder, to: root.appendingPathComponent("retired"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: path)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1))
        _ = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)

        #expect(try await old.open().readToEnd() == Data("old".utf8))
        let contents = try await fs.withRetry(old) { file in
            if file === old {
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "test")
            }
            return try await file.open().readToEnd()
        }
        #expect(contents == Data("new".utf8))
    }

    @Test func staleFirstReadIsRecognised() throws {
        // A pipe cannot seek, which shows where `FileHandle` puts the errno
        let seekError = #expect(throws: (any Error).self) { try Pipe().fileHandleForReading.seekToEnd() }
        let error = try #require(seekError)
        let posix = try #require((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)
        #expect(posix.domain == NSPOSIXErrorDomain && posix.code == Int(ESPIPE))
        #expect(error.isStaleFileRead == false)

        let stale = NSError(domain: NSPOSIXErrorDomain, code: Int(ESTALE))
        #expect(NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [NSUnderlyingErrorKey: stale]).isStaleFileRead)
        #expect(OmFileFormatSwiftError.cannotReadFile(errno: EIO, error: "").isStaleFileRead)
        #expect(FileHandleError.cannotStatFile(errno: ESTALE, error: "").isStaleFileRead)
        #expect(FileHandleError.cannotStatFile(errno: EIO, error: "").isStaleFileRead)
        #expect(FileHandleError.cannotStatFile(errno: EBADF, error: "").isStaleFileRead == false)
        #expect(FileSystemCacheError.cannotOpenFile(name: "file", errno: ESTALE, error: "").isStaleFileRead)
        #expect(FileSystemCacheError.cannotOpenFile(name: "file", errno: ENOENT, error: "").isStaleFileRead == false)
        #expect(OmFileFormatSwiftError.cannotReadFile(errno: ENOENT, error: "").isStaleFileRead == false)
    }

    @Test func openOnFirstReadAndReleaseWhenIdle() async throws {
        final class Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle) async throws {
                await Task.yield()
                data = try fd.readToEnd()
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directoryUrl = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("data".utf8).write(to: directoryUrl.appendingPathComponent("chunk_1.om"))
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/chunk_1.om", remote: false)?.local)
        #expect(file.metadata == nil)
        #expect(await file.fd == nil)
        let idleTime = Timestamp.now().add(OmFileSystemIntervals.releaseIdleFileInterval + 61)
        #expect(!file.isIdle(at: idleTime))
        let readers = try await (0..<16).mapConcurrent(nConcurrent: 16) { _ in
            try await file.getPayload(ofType: Contents.self)
        }
        let first = try #require(readers.first)
        #expect(readers.allSatisfy { $0 === first })
        #expect(first.data == Data("data".utf8))
        #expect(file.metadata == nil)
        #expect(await file.fd != nil)
        await fs.backgroundTaskLocal(now: Timestamp.now().add(OmFileSystemIntervals.releaseIdleFileInterval - 30))
        #expect(await file.fd != nil)
        #expect(file.isIdle(at: idleTime))
        await fs.backgroundTaskLocal(now: idleTime)
        #expect(await file.fd == nil)
        #expect(!file.isIdle(at: idleTime))
        #expect(try await fs.file(at: "data/dwd_icon/static/chunk_1.om", remote: false, refresh: false)?.local === file)
        let reopened = try await file.getPayload(ofType: Contents.self)
        #expect(reopened !== first)
        #expect(reopened.data == first.data)
    }

    @Test func cancelledPayloadRetriesButReadErrorsStayCachedUntilEviction() async throws {
        enum ReadError: Error { case invalid }
        struct Contents: OmLocalPayload {
            init(fd: FileHandle) async throws {
                switch try fd.read(upToCount: 1)?.first {
                case 1: throw CancellationError()
                case 2: throw ReadError.invalid
                default: break
                }
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = folder.appendingPathComponent("file.om")
        try Data([1, 2, 3]).write(to: url)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)
        await #expect(throws: CancellationError.self) { try await file.getPayload(ofType: Contents.self) }
        for _ in 0..<2 {
            await #expect(throws: ReadError.invalid) { try await file.getPayload(ofType: Contents.self) }
        }
        await file.releaseIfIdle(now: Timestamp.now().add(OmFileSystemIntervals.releaseIdleFileInterval + 1))
        try Data([3]).write(to: url)
        _ = try await file.getPayload(ofType: Contents.self)
    }

    @Test func metadataIsLoadedOnlyWhenRequested() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileUrl = url.appendingPathComponent("file.om")
        try Data("old".utf8).write(to: fileUrl)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)
        #expect(file.metadata == nil)

        // Change the same inode after listing: metadata must come from the later lookup.
        try Data("updated contents".utf8).write(to: fileUrl)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: fileUrl.path)
        let metadata = try await file.getMetadata()
        #expect(metadata.size == 16)
        #expect(metadata.modificationTimestamp == Timestamp(1_700_000_000))
        #expect(await file.fd == nil)

        let listing = try await fs.listObjectsXML(path: "data/dwd_icon/static/", localOnly: true)
        #expect(listing.xmlFirst("Size") == "16")
        #expect(listing.xmlFirst("LastModified") == "2023-11-14T22:13:20.000Z")
        #expect(listing.xmlFirst("ETag") == "&quot;1700000000-16&quot;")

        // Cached metadata remains available without another path lookup.
        try FileManager.default.removeItem(at: fileUrl)
        #expect(try await file.getMetadata().size == 16)
    }

    @Test func metadataListingHandlesRemovedAndReplacedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["unchanged.om", "removed.om", "replaced.om"] {
            try Data("old".utf8).write(to: url.appendingPathComponent(name))
        }
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        _ = try #require(try await fs.localDirectory(at: "data/dwd_icon/static/"))
        let unchanged = try #require(try await fs.file(at: "data/dwd_icon/static/unchanged.om", remote: false, refresh: false)?.local)
        _ = try await unchanged.getMetadata()
        try FileManager.default.removeItem(at: url.appendingPathComponent("removed.om"))
        try Data("replacement".utf8).write(to: url.appendingPathComponent("replaced.om"), options: .atomic)
        let xml = try await fs.listObjectsXML(path: "data/dwd_icon/static/", localOnly: true)
        #expect(xml.xmlFirst("KeyCount") == "2")
        var files = [Substring: Substring]()
        for entry in xml.xmlSection("Contents") {
            let key = try #require(entry.xmlFirst("Key"))
            files[key] = try #require(entry.xmlFirst("Size"))
        }
        #expect(files["data/dwd_icon/static/unchanged.om"] == "3")
        #expect(files["data/dwd_icon/static/replaced.om"] == "11")
        #expect(files["data/dwd_icon/static/removed.om"] == nil)
        #expect(await unchanged.fd == nil)
    }

    @Test func openedSnapshotSurvivesIdleRelease() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileUrl = url.appendingPathComponent("file.om")
        try Data("old".utf8).write(to: fileUrl)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/file.om", remote: false)?.local)
        let opened = try await file.openWithMetadata()
        await file.releaseIfIdle(now: Timestamp.now().add(OmFileSystemIntervals.releaseIdleFileInterval + 1))
        #expect(await file.fd == nil)
        try Data("replacement".utf8).write(to: fileUrl, options: .atomic)
        #expect(opened.size == 3)
        #expect(try opened.fd.readToEnd() == Data("old".utf8))
        let replacement = try await file.open()
        #expect(file.metadata == nil)
        #expect(try replacement.readToEnd() == Data("replacement".utf8))
        #expect(try await file.getMetadata().size == 11)
    }

    @Test func failedFirstOpenIsRetriedOnTheNextRead() async throws {
        struct Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle) async throws { data = try fd.readToEnd() }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directoryUrl = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileUrl = directoryUrl.appendingPathComponent("chunk_1.om")
        let movedUrl = directoryUrl.appendingPathComponent("moved~")
        try Data("data".utf8).write(to: fileUrl)
        let fs = try OmFileSystemManager(paths: ["data": root.path])
        let file = try #require(try await fs.file(at: "data/dwd_icon/static/chunk_1.om", remote: false)?.local)
        try FileManager.default.moveItem(at: fileUrl, to: movedUrl)
        await #expect(throws: (any Error).self) { try await file.getPayload(ofType: Contents.self) }
        try FileManager.default.moveItem(at: movedUrl, to: fileUrl)
        #expect(try await file.getPayload(ofType: Contents.self).data == Data("data".utf8))
    }

    @Test func fileSystemCacheBackgroundRefreshTraversesSyntheticRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directoryUrl = root.appendingPathComponent("dwd_icon/static")
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fs = try OmFileSystemManager(paths: ["data": root.path])
        _ = try await fs.localDirectory(at: "data/dwd_icon/static/")
        try Data("new".utf8).write(to: directoryUrl.appendingPathComponent("new-file.om"))

        let refreshTime = Timestamp.now().add(OmFileSystemIntervals.revalidateBackgroundInterval + 1)
        await fs.backgroundTaskLocal(now: refreshTime)
        #expect(try await fs.file(at: "data/dwd_icon/static/new-file.om", remote: false, refresh: false) != nil)
    }
}

extension OmFileSystemManager {
    func localDirectory(at prefix: Substring) async throws -> OmLocalDirectory? {
        try await directory(prefix, remote: false)?.state.local
    }
}
