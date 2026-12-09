import Foundation
import OmFileFormat
@testable import OmFileIO
import Testing
import OmTime

@Suite(.serialized) struct FileSystemTests {
    @Test func seriesIndexRangesAndMissingFiles() {
        let index = OmFileSeriesIndex(files: [
            "chunk_-2.om": 1, "chunk_0.om": 2,
            "year_2020.om": 3, "year_2022.om": 4,
            "master_0.om": 5, "rolling.om": 6,
            "chunk_100.om~": 7, "year_invalid.om": 8
        ])
        #expect(index.chunkRange == -2..<1)
        #expect(index.yearRange == 2020..<2023)
        #expect(index.chunks[-2] == 1)
        #expect(index.chunks[-1] == nil)
        #expect(index.years[2021] == nil)
        #expect(index.master == 5)
        #expect(index.rolling == 6)
        #expect(OmFileSeriesIndex<Int>(files: [:]).chunkRange.isEmpty)
    }

    @Test func seriesIndexRefreshAndEviction() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = url.appendingPathComponent("chunk_10.om")
        try Data("old".utf8).write(to: chunk)
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        await directory.updateIfRequired()
        let old = await directory.getSeriesIndex()
        #expect(old.chunkRange == 10..<11)
        try Data("replacement".utf8).write(to: chunk, options: .atomic)
        try Data().write(to: url.appendingPathComponent("year_2024.om"))
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        let updated = await directory.getSeriesIndex()
        #expect(updated.chunks[10] !== old.chunks[10])
        #expect(updated.yearRange == 2024..<2025)
        try FileManager.default.removeItem(at: chunk)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        #expect(await directory.getSeriesIndex().chunkRange.isEmpty)
        #expect(old.chunks[10] != nil)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundEjectInterval + 1))
        #expect(await directory.getSeriesIndex().yearRange.isEmpty)
    }

    @Test func fileSystemCache() async throws {
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nestedDirectoryUrl = directoryUrl.appendingPathComponent("dir1/dir2")
        try FileManager.default.createDirectory(at: nestedDirectoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        FileManager.default.createFile(atPath: nestedDirectoryUrl.appendingPathComponent("file").path, contents: Data("Hello".utf8))
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await directory.updateIfRequired()

        #expect(await directory.getDirectory(name: "dir1")?.getDirectory(name: "dir2")?.getFile(name: "file")?.size == 5)
        #expect(await directory.getDirectory(fullPath: "dir1/dir2/")?.getFile(name: "file")?.size == 5)
        #expect(await directory.getFile(fullPath: "dir1/dir2/file")?.size == 5)
    }

    @Test func fileSystemCacheReloadsAtomicallyReplacedFile() async throws {
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }

        let fileUrl = directoryUrl.appendingPathComponent("file")
        try Data("old".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await directory.updateIfRequired()
        let oldFile = try #require(await directory.getFile(name: "file"))
        let oldInode = await oldFile.inode

        let replacementUrl = directoryUrl.appendingPathComponent("replacement~")
        try Data("replacement".utf8).write(to: replacementUrl)
        try FileManager.default.moveFileOverwrite(from: replacementUrl.path, to: fileUrl.path)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))

        let replacementFile = try #require(await directory.getFile(name: "file"))
        #expect(await replacementFile.inode != oldInode)
        #expect(try await replacementFile.fd?.readToEnd() == Data("replacement".utf8))
    }

    @Test func publicationRefreshesOnlyTheNamedFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = url.appendingPathComponent("chunk_1.om")
        try Data("old".utf8).write(to: chunk)
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        let root = OmFileSystemLocal.Directory(directories: ["data": directory])
        let old = try #require(await root.getFile(fullPath: "data/chunk_1.om"))
        _ = await directory.getSeriesIndex()

        try Data().write(to: url.appendingPathComponent("sibling"))
        try Data("replacement".utf8).write(to: chunk, options: .atomic)
        await root.publishedFile(at: "data/chunk_1.om")
        let published = try #require(await directory.getSeriesIndex().chunks[1])
        let oldHandle = try #require(await old.fd)
        let publishedHandle = try #require(await published.fd)
        #expect(try oldHandle.readToEnd() == Data("old".utf8))
        #expect(try publishedHandle.readToEnd() == Data("replacement".utf8))
        await root.publishedFile(at: "data/chunk_1.om")
        #expect(await directory.getFile(name: "chunk_1.om") === published)
        #expect(await directory.getFile(name: "sibling") == nil)

        try Data().write(to: url.appendingPathComponent("cache.bin"))
        await root.publishedFile(at: "data/cache.bin")
        #expect(await directory.getFile(name: "cache.bin") == nil)
    }

    @Test func publicationInNewDirectoryIsDiscoveredOnAccess() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        let root = OmFileSystemLocal.Directory(directories: ["data": directory])
        await directory.updateIfRequired()
        let nested = url.appendingPathComponent("new")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appendingPathComponent("file"))
        await root.publishedFile(at: "data/new/file")
        #expect(await directory.getDirectory(name: "new") == nil)
        #expect(await root.getFile(fullPath: "data/new/file") != nil)
    }

    @Test func reopenReplacedFileWithoutDirectoryRefresh() async throws {
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        let fileUrl = directoryUrl.appendingPathComponent("file")
        try Data("old".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await directory.updateIfRequired()
        let oldFile = try #require(await directory.getFile(name: "file"))

        let replacementUrl = directoryUrl.appendingPathComponent("replacement~")
        try Data("replacement".utf8).write(to: replacementUrl)
        try FileManager.default.moveFileOverwrite(from: replacementUrl.path, to: fileUrl.path)

        let reopened = try #require(await directory.reopenFile(name: "file", stale: oldFile))
        #expect(try await reopened.fd?.readToEnd() == Data("replacement".utf8))
        #expect(await directory.getFile(name: "file") === reopened)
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
        #expect(OmFileFormatSwiftError.cannotReadFile(errno: ENOENT, error: "").isStaleFileRead == false)
    }

    @Test func openOnFirstReadAndReleaseWhenIdle() async throws {
        struct Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle, size: Int64) async throws { data = try fd.readToEnd() }
        }
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        try Data("data".utf8).write(to: directoryUrl.appendingPathComponent("chunk_1.om"))
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path, openFilesOnFirstRead: true)
        await directory.updateIfRequired()
        let file = try #require(await directory.getSeriesIndex().chunks[1])
        #expect(file.size == 4)
        #expect(await file.fd == nil)
        #expect(try await file.getPayload(ofType: Contents.self, in: directory, name: "chunk_1.om").data == Data("data".utf8))
        #expect(await file.fd != nil)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.releaseIdleFileInterval - 30))
        #expect(await file.fd != nil)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.releaseIdleFileInterval + 61))
        #expect(await file.fd == nil)
        #expect(await directory.getFile(name: "chunk_1.om") === file)
    }

    @Test func failedFirstOpenIsRetriedOnTheNextRead() async throws {
        struct Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle, size: Int64) async throws { data = try fd.readToEnd() }
        }
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        let fileUrl = directoryUrl.appendingPathComponent("chunk_1.om")
        let movedUrl = directoryUrl.appendingPathComponent("moved~")
        try Data("data".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path, openFilesOnFirstRead: true)
        await directory.updateIfRequired()
        let file = try #require(await directory.getFile(name: "chunk_1.om"))
        try FileManager.default.moveItem(at: fileUrl, to: movedUrl)
        await #expect(throws: (any Error).self) { try await file.getPayload(ofType: Contents.self, in: directory, name: "chunk_1.om") }
        try FileManager.default.moveItem(at: movedUrl, to: fileUrl)
        #expect(try await file.getPayload(ofType: Contents.self, in: directory, name: "chunk_1.om").data == Data("data".utf8))
    }

    @Test func fileSystemCacheBackgroundRefreshTraversesSyntheticRoot() async throws {
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }

        let dataDirectory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await dataDirectory.updateIfRequired()
        let root = OmFileSystemLocal.Directory(directories: ["data": dataDirectory])
        try Data("new".utf8).write(to: directoryUrl.appendingPathComponent("new-file"))

        let refreshTime = Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1)
        await root.updateRecursivelyIfRequired(now: refreshTime)
        #expect(await dataDirectory.getFile(name: "new-file") != nil)
    }
}
