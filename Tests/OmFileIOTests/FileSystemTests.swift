import Foundation
import OmFileFormat
@testable import OmFileIO
import Testing
import OmTime
import Synchronization

@Suite(.serialized) struct FileSystemTests {
    @Test func descriptorMetadataFailureThrowsWithoutCaching() async throws {
        let handle = FileHandle(fileDescriptor: -1, closeOnDealloc: false)
        let file = OmFileSystemLocal.File(name: "file", inode: 0, fd: handle)
        let directory = OmFileSystemLocal.Directory(directories: [:])
        for _ in 0..<2 {
            do {
                _ = try await file.getMetadata(in: directory)
                Issue.record("Expected invalid descriptor metadata to throw")
            } catch FileHandleError.cannotStatFile(let code, _) {
                #expect(code == EBADF)
            }
            #expect(await file.metadata == nil)
        }
    }

    @Test func seriesReadsAndRetriesUseTheScannedFilename() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let name = "chunk_0001.om"
        let path = url.appendingPathComponent(name)
        try Data("old".utf8).write(to: path)
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        await directory.updateIfRequired()
        let file = try #require(await directory.getSeriesIndex().chunks[1])
        #expect(file.name == name)
        #expect(await directory.getFile(name: "chunk_1.om") == nil)
        let handle = try await file.open(in: directory)
        #expect(try handle.readToEnd() == Data("old".utf8))

        try Data("replacement".utf8).write(to: path, options: .atomic)
        let contents = try await file.withRetry(in: directory) { candidate in
            if candidate === file {
                throw OmFileFormatSwiftError.cannotReadFile(errno: ESTALE, error: "test")
            }
            #expect(candidate.name == name)
            return try await candidate.open(in: directory).readToEnd()
        }
        #expect(contents == Data("replacement".utf8))
    }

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

        let nested = try #require(await directory.getDirectory(fullPath: "dir1/dir2/"))
        let file = try #require(await nested.getFile(name: "file"))
        #expect(await directory.getDirectory(name: "dir1")?.getDirectory(name: "dir2")?.getFile(name: "file") === file)
        #expect(await directory.getFile(fullPath: "dir1/dir2/file") === file)
        #expect(await file.metadata == nil)
        #expect(try await file.getMetadata(in: nested).size == 5)
        #expect(await file.fd == nil)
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
        let replacementHandle = try await replacementFile.open(in: directory)
        #expect(try replacementHandle.readToEnd() == Data("replacement".utf8))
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
        let oldHandle = try await old.open(in: directory)
        _ = await directory.getSeriesIndex()

        try Data().write(to: url.appendingPathComponent("sibling"))
        try Data("replacement".utf8).write(to: chunk, options: .atomic)
        await root.publishedFile(at: "data/chunk_1.om")
        let published = try #require(await directory.getSeriesIndex().chunks[1])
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

        let reopened = try #require(try await directory.reopenFile(stale: oldFile))
        #expect(await reopened.metadata == nil)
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
        #expect(FileHandleError.cannotStatFile(errno: ESTALE, error: "").isStaleFileRead)
        #expect(FileHandleError.cannotStatFile(errno: EIO, error: "").isStaleFileRead)
        #expect(FileHandleError.cannotStatFile(errno: EBADF, error: "").isStaleFileRead == false)
        #expect(FileSystemCacheError.cannotOpenFile(name: "file", errno: ESTALE, error: "").isStaleFileRead)
        #expect(FileSystemCacheError.cannotOpenFile(name: "file", errno: ENOENT, error: "").isStaleFileRead == false)
        #expect(OmFileFormatSwiftError.cannotReadFile(errno: ENOENT, error: "").isStaleFileRead == false)
    }

    @Test func openOnFirstReadAndReleaseWhenIdle() async throws {
        struct Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle) async throws { data = try fd.readToEnd() }
        }
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        try Data("data".utf8).write(to: directoryUrl.appendingPathComponent("chunk_1.om"))
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await directory.updateIfRequired()
        let file = try #require(await directory.getSeriesIndex().chunks[1])
        #expect(await file.metadata == nil)
        #expect(await file.fd == nil)
        #expect(try await file.getPayload(ofType: Contents.self, in: directory).data == Data("data".utf8))
        #expect(await file.metadata == nil)
        #expect(await file.fd != nil)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.releaseIdleFileInterval - 30))
        #expect(await file.fd != nil)
        await directory.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.releaseIdleFileInterval + 61))
        #expect(await file.fd == nil)
        #expect(await directory.getFile(name: "chunk_1.om") === file)
    }

    @Test func metadataIsLoadedOnlyWhenRequested() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let fileUrl = url.appendingPathComponent("file")
        try Data("old".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        await directory.updateIfRequired()
        let file = try #require(await directory.getFile(name: "file"))
        #expect(await file.metadata == nil)

        // Change the same inode after listing: metadata must come from the later lookup.
        try Data("updated contents".utf8).write(to: fileUrl)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: fileUrl.path)
        let metadata = try await file.getMetadata(in: directory)
        #expect(metadata.size == 16)
        #expect(metadata.modificationTimestamp == Timestamp(1_700_000_000))
        #expect(await file.fd == nil)

        // Cached metadata remains available without another path lookup.
        try FileManager.default.removeItem(at: fileUrl)
        #expect(try await file.getMetadata(in: directory).size == 16)
    }

    @Test func metadataListingHandlesRemovedAndReplacedFiles() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        for name in ["unchanged", "removed", "replaced"] {
            try Data("old".utf8).write(to: url.appendingPathComponent(name))
        }
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        await directory.updateIfRequired()
        let unchanged = try #require(await directory.getFile(name: "unchanged"))
        try FileManager.default.removeItem(at: url.appendingPathComponent("removed"))
        try Data("replacement".utf8).write(to: url.appendingPathComponent("replaced"), options: .atomic)
        var directories = Set<String>()
        var files = [String: (lastModified: Timestamp, size: Int64)]()
        await directory.exportDirectories(directories: &directories, files: &files)
        #expect(files["unchanged"]?.size == 3)
        #expect(files["replaced"]?.size == 11)
        #expect(files["removed"] == nil)
        #expect(await unchanged.fd == nil)
    }

    @Test func openedSnapshotSurvivesIdleRelease() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let fileUrl = url.appendingPathComponent("file")
        try Data("old".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: url.path)
        await directory.updateIfRequired()
        let file = try #require(await directory.getFile(name: "file"))
        let opened = try await file.openWithMetadata(in: directory)
        await file.releaseIfIdle(now: Timestamp.now().add(OmFileSystemLocal.releaseIdleFileInterval + 1))
        #expect(await file.fd == nil)
        try Data("replacement".utf8).write(to: fileUrl, options: .atomic)
        #expect(opened.size == 3)
        #expect(try opened.fd.readToEnd() == Data("old".utf8))
        let replacement = try await file.open(in: directory)
        #expect(await file.metadata == nil)
        #expect(try replacement.readToEnd() == Data("replacement".utf8))
        #expect(try await file.getMetadata(in: directory).size == 11)
    }

    @Test func failedFirstOpenIsRetriedOnTheNextRead() async throws {
        struct Contents: OmLocalPayload {
            let data: Data?
            init(fd: FileHandle) async throws { data = try fd.readToEnd() }
        }
        let directoryUrl = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryUrl, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryUrl) }
        let fileUrl = directoryUrl.appendingPathComponent("chunk_1.om")
        let movedUrl = directoryUrl.appendingPathComponent("moved~")
        try Data("data".utf8).write(to: fileUrl)
        let directory = try OmFileSystemLocal.Directory(path: directoryUrl.path)
        await directory.updateIfRequired()
        let file = try #require(await directory.getFile(name: "chunk_1.om"))
        try FileManager.default.moveItem(at: fileUrl, to: movedUrl)
        await #expect(throws: (any Error).self) { try await file.getPayload(ofType: Contents.self, in: directory) }
        try FileManager.default.moveItem(at: movedUrl, to: fileUrl)
        #expect(try await file.getPayload(ofType: Contents.self, in: directory).data == Data("data".utf8))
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

    @Test func seriesInvalidationHandlerCoversAllMutationsAndAccessPropagation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }

        let tempDir = url.appendingPathComponent("dwd_icon/temperature_2m")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let chunk1 = tempDir.appendingPathComponent("chunk_1.om")
        try Data("v1".utf8).write(to: chunk1)

        let dataDir = try OmFileSystemLocal.Directory(path: url.path)
        let root = OmFileSystemLocal.Directory(directories: ["data": dataDir])
        let events = Mutex<[OmFileSystemLocal.SeriesInvalidation]>([])
        root.setSeriesInvalidationHandler { invalidation in
            events.withLock { $0.append(invalidation) }
        }

        // Initial cold walk does not emit spurious invalidations
        let domainDir = try #require(await root.getDirectory(name: "data")?.getDirectory(name: "dwd_icon"))
        let varDir = try #require(await domainDir.getDirectory(name: "temperature_2m"))
        #expect(events.withLock { $0.isEmpty })

        // markAccessedIfNeeded propagates access timestamp up through domain and data directories
        let oldTime = Timestamp.now().add(-(OmFileSystemLocal.revalidateBackgroundIgnoreInterval + 20))
        await {
            await dataDir.updateRecursivelyIfRequired(now: oldTime)
        }()
        varDir.markAccessedIfNeeded()
        await root.updateRecursivelyIfRequired(now: Timestamp.now())
        #expect(await varDir.lastAccessed.timeIntervalSince1970 > oldTime.timeIntervalSince1970)
        #expect(await domainDir.lastAccessed.timeIntervalSince1970 > oldTime.timeIntervalSince1970)
        #expect(await dataDir.lastAccessed.timeIntervalSince1970 > oldTime.timeIntervalSince1970)

        // forceUpdate file change emits .variable
        try Data("v2".utf8).write(to: tempDir.appendingPathComponent("chunk_2.om"))
        await root.updateRecursivelyIfRequired(now: Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundInterval + 1))
        let afterForceUpdate = events.withLock { let copy = $0; $0.removeAll(); return copy }
        #expect(afterForceUpdate.count == 1)
        if case .variable(domain: "dwd_icon", name: "temperature_2m") = afterForceUpdate.first {
            // expected
        } else {
            Issue.record("Expected .variable invalidation, got \(afterForceUpdate)")
        }

        // publishedFile emits .variable
        try Data("v3".utf8).write(to: chunk1, options: .atomic)
        await root.publishedFile(at: "data/dwd_icon/temperature_2m/chunk_1.om")
        let afterPublish = events.withLock { let copy = $0; $0.removeAll(); return copy }
        #expect(afterPublish.count == 1)

        // reopenFile emits .variable
        let stale = try #require(await varDir.getFile(name: "chunk_1.om"))
        try Data("v4".utf8).write(to: chunk1, options: .atomic)
        _ = try await varDir.reopenFile(stale: stale)
        let afterReopen = events.withLock { let copy = $0; $0.removeAll(); return copy }
        #expect(afterReopen.count == 1)

        // 10-minute eject on data emits .all once (not repeatedly)
        let ejectTime = Timestamp.now().add(OmFileSystemLocal.revalidateBackgroundEjectInterval + 1)
        await root.updateRecursivelyIfRequired(now: ejectTime)
        await root.updateRecursivelyIfRequired(now: ejectTime)
        let afterEject = events.withLock { let copy = $0; $0.removeAll(); return copy }
        #expect(afterEject.count == 1)
        if case .all = afterEject.first {
            // expected
        } else {
            Issue.record("Expected .all invalidation, got \(afterEject)")
        }
    }
}
