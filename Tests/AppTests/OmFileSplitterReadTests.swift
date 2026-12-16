import Foundation
import Testing
@testable import App

@Suite struct OmFileSplitterReadTests {
    /// 15 columns with 6 locations per chunk: two full chunks and one partial chunk per row
    private let domain = SplitterTestDomain()

    @Test func absentVariableReturnsNil() async throws {
        let splitter = OmFileSplitter(domain)
        let variable = SplitterTestVariable(file: "__splitter_absent_\(UUID().uuidString)")
        let time = TimerangeDt(start: Timestamp(2026, 11, 17), nTime: 5, dtSeconds: 3600).toSettings()
        #expect(try await splitter.readIfPresent(variable: variable, location: 3..<4, level: 0, time: time) == nil)
        let data = try await splitter.read(variable: variable, location: 3..<5, level: 0, time: time)
        #expect(data.count == 10 && data.allSatisfy { $0.isNaN })
    }

    @Test func timeOutsideOfStoredChunksReturnsNil() async throws {
        let written = try await writeTestData()
        defer { written.remove() }
        let splitter = OmFileSplitter(domain)
        let before = TimerangeDt(start: written.time.range.lowerBound.add(days: -100), nTime: 5, dtSeconds: 3600).toSettings()
        let after = TimerangeDt(start: written.time.range.lowerBound.add(days: 100), nTime: 5, dtSeconds: 3600).toSettings()
        #expect(try await splitter.readIfPresent(variable: written.variable, location: 3..<4, level: 0, time: before) == nil)
        #expect(try await splitter.readIfPresent(variable: written.variable, location: 3..<4, level: 0, time: after) == nil)
        let stored = try #require(try await splitter.readIfPresent(variable: written.variable, location: 3..<4, level: 0, time: written.time.toSettings()))
        #expect(stored == written.expected(location: 3, time: written.time))
    }

    /// Missing data must give the same result as interpolating, aggregating and scaling NaN
    @Test(arguments: [900, 3600, 3 * 3600])
    func readerReturnsNaNForAbsentData(dtSeconds: Int) async throws {
        let reader = try await GenericReader<SplitterTestDomain, SplitterTestVariable>(domain: domain, position: 4, options: GenericReaderOptions())
        let time = TimerangeDt(start: Timestamp(2026, 11, 17), nTime: 8, dtSeconds: dtSeconds).toSettings()
        let interpolations: [ReaderInterpolation] = [.linear, .hermite(bounds: 0...100), .backwards_sum, .solar_backwards_averaged]
        for interpolation in interpolations {
            let pressure = SplitterTestVariable(file: "__splitter_absent_\(UUID().uuidString)", unit: .pascal, interpolation: interpolation)
            let result = try await reader.get(variable: pressure, time: time)
            #expect(result.unit == .hectopascal)
            #expect(result.data.count == 8 && result.data.allSatisfy { $0.isNaN })

            let temperature = SplitterTestVariable(file: "__splitter_absent_\(UUID().uuidString)", unit: .celsius, interpolation: interpolation)
            let celsius = try await reader.get(variable: temperature, time: time)
            #expect(celsius.unit == .celsius)
            #expect(celsius.data.count == 8 && celsius.data.allSatisfy { $0.isNaN })
        }
    }

    /// Reads through the decoded chunk cache must match single reads: at chunk borders, in the last partial chunk of a row,
    /// across two time chunks and for time steps outside of the stored data
    @Test func cachedReadsMatchSingleReads() async throws {
        let written = try await writeTestData()
        defer { written.remove() }
        let cache = DecodedChunkCache()
        let cached = OmFileSplitter(domain, decodedChunks: cache)
        let single = OmFileSplitter(domain)
        let start = written.time.range.lowerBound
        let windows = [
            TimerangeDt(start: start.add(hours: -2), nTime: 16, dtSeconds: 3600), // both time chunks and missing steps
            TimerangeDt(start: start.add(hours: 1), nTime: 4, dtSeconds: 3600), // first time chunk only
            TimerangeDt(start: start.add(hours: 6), nTime: 6, dtSeconds: 3600) // second time chunk only
        ]
        let nLocations = domain.grid.count
        // Second pass in reverse order reads everything from the cache
        for location in Array(0..<nLocations) + (0..<nLocations).reversed() {
            for window in windows {
                let a = try await cached.read(variable: written.variable, location: location..<location + 1, level: 0, time: window.toSettings())
                let b = try await single.read(variable: written.variable, location: location..<location + 1, level: 0, time: window.toSettings())
                #expect(a.map(\.bitPattern) == b.map(\.bitPattern), "location \(location) time \(window.prettyString())")
                #expect(a.map(\.bitPattern) == written.expected(location: location, time: window).map(\.bitPattern))
            }
        }
        #expect(cache.bytes > 0)
        // Multiple locations are not cached
        let row = try await cached.read(variable: written.variable, location: 4..<9, level: 0, time: windows[0].toSettings())
        let rowSingle = try await single.read(variable: written.variable, location: 4..<9, level: 0, time: windows[0].toSettings())
        #expect(row.map(\.bitPattern) == rowSingle.map(\.bitPattern))
        // A missing file is not cached
        let absent = SplitterTestVariable(file: "__splitter_absent_\(UUID().uuidString)")
        let bytes = cache.bytes
        #expect(try await cached.readIfPresent(variable: absent, location: 3..<4, level: 0, time: windows[0].toSettings()) == nil)
        #expect(cache.bytes == bytes)
    }

    /// A request resolves the directory of a variable once, also for missing series and prefetches
    @Test func seriesIsResolvedOncePerRequest() async throws {
        let written = try await writeTestData()
        defer { written.remove() }
        let cache = DecodedChunkCache()
        let cached = OmFileSplitter(domain, decodedChunks: cache)
        let time = written.time.toSettings()
        let key = DecodedChunkCache.SeriesKey(domain: domain.domainRegistry, variable: written.variable, ensembleMember: 0, previousDay: 0)
        #expect(cache.series(key) == nil)

        try await cached.willNeed(variable: written.variable, location: 3..<4, level: 0, time: time)
        let resolved = try #require(cache.series(key))
        #expect(resolved.file == written.variable.omFileName.file)
        #expect(resolved.directory?.chunkRange.count == 2)
        let stored = try await cached.read(variable: written.variable, location: 3..<4, level: 0, time: time)
        #expect(stored == written.expected(location: 3, time: written.time))

        // Other members and previous days are separate series
        let member = DecodedChunkCache.SeriesKey(domain: domain.domainRegistry, variable: written.variable, ensembleMember: 1, previousDay: 0)
        #expect(cache.series(member) == nil)
        #expect(try await cached.readIfPresent(variable: written.variable, location: 3..<4, level: 0, time: time.with(ensembleMember: 1)) == nil)
        #expect(try #require(cache.series(member)).directory == nil)

        // The first resolved series of a key is kept
        let replaced = cache.insert(key, .init(file: "other", directory: nil))
        #expect(replaced.file == written.variable.omFileName.file)
        #expect(try await cached.resolveSeries(variable: written.variable, time: time).directory?.chunkRange.count == 2)
    }

    /// Readers created with the same options share the cache and return the same values as readers without it
    @Test func readersShareDecodedChunks() async throws {
        let written = try await writeTestData()
        defer { written.remove() }
        var options = try GenericReaderOptions()
        options.decodedChunks = DecodedChunkCache()
        let time = TimerangeDt(start: written.time.range.lowerBound, nTime: 24, dtSeconds: 900).toSettings()
        for position in [0, 5, 6, 11, 12, 14, 15, 44] {
            let cached = try await GenericReader<SplitterTestDomain, SplitterTestVariable>(domain: domain, position: position, options: options)
            let single = try await GenericReader<SplitterTestDomain, SplitterTestVariable>(domain: domain, position: position, options: GenericReaderOptions())
            let a = try await cached.get(variable: written.variable, time: time)
            let b = try await single.get(variable: written.variable, time: time)
            #expect(a.data.map(\.bitPattern) == b.data.map(\.bitPattern))
            #expect(a.unit == b.unit)
        }
        #expect(try #require(options.decodedChunks).bytes > 0)
    }

    @Test func decodedChunkCacheIsBounded() {
        let cache = DecodedChunkCache(maxBytes: 4000)
        func key(_ i: Int) -> DecodedChunkCache.Key {
            .init(domain: .ecmwf_ifs01_ensemble, variable: "v", ensembleMember: 0, previousDay: 0, timeChunk: 0, segmentStart: i, fileTime: 0..<100)
        }
        for i in 0..<3000 {
            cache.insert(key(i), [Float](repeating: Float(i), count: 100))
            #expect(cache.bytes <= 4000)
        }
        #expect(cache.get(key(0)) == nil)
        #expect(cache.get(key(2999)) == [Float](repeating: 2999, count: 100))
        #expect(cache.get(key(2990)) != nil)
        // Inserting an existing key keeps the first value
        cache.insert(key(2999), [1])
        #expect(cache.get(key(2999))?.count == 100)
    }

    /// Write 12 hourly steps for every location, crossing the border between two time chunks
    private func writeTestData() async throws -> WrittenTestData {
        let splitter = OmFileSplitter(domain)
        let hour = Timestamp(2026, 11, 17).timeIntervalSince1970 / 3600
        let chunkBorder = Timestamp((hour / domain.omFileLength + 1) * domain.omFileLength * 3600)
        let time = TimerangeDt(start: chunkBorder.add(hours: -6), nTime: 12, dtSeconds: 3600)
        let variable = SplitterTestVariable(file: "__splitter_read_\(UUID().uuidString)")
        let nx = domain.grid.nx
        try await splitter.updateFromTimeOrientedStreaming3D(variable: variable.omFileName.file, run: time.range.lowerBound, time: time, scalefactor: 1, onlyGeneratePreviousDays: false) { y, x, _ in
            var data = [Float]()
            for row in y {
                for column in x {
                    for t in 0..<time.count {
                        data.append(Float((Int(row) * nx + Int(column)) * 100 + t))
                    }
                }
            }
            return ArraySlice(data)
        }
        let written = WrittenTestData(domain: domain, variable: variable, time: time)
        // Directory listings are cached for a few seconds. Wait until both time chunks are visible.
        for _ in 0..<30 {
            if let directory = try await OmFileSystemManager.instance.getSeriesDirectory(domain: domain.domainRegistry, variable: variable.omFileName.file, ensembleMember: 0, previousDay: 0), directory.chunkRange.count == 2 {
                return written
            }
            try await Task.sleep(for: .seconds(1))
        }
        written.remove()
        Issue.record("Written test data did not become visible")
        throw CancellationError()
    }
}

struct WrittenTestData {
    let domain: SplitterTestDomain
    let variable: SplitterTestVariable
    /// Stored time steps
    let time: TimerangeDt

    /// Values stored for one location. NaN outside of the stored time steps
    func expected(location: Int, time read: TimerangeDt) -> [Float] {
        read.map { t in
            guard let index = time.index(of: t) else {
                return .nan
            }
            return Float(location * 100 + index)
        }
    }

    func remove() {
        let path = OmFileType.domainChunk(domain: domain.domainRegistry, variable: variable.omFileName.file, type: .chunk, chunk: 0, ensembleMember: 0, previousDay: 0).getFilePath()
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent())
    }
}

struct SplitterTestDomain: GenericDomain {
    var grid: any Gridable { RegularGrid(nx: 15, ny: 3, latMin: 0, lonMin: 0, dx: 0.1, dy: 0.1) }
    var domainRegistry: DomainRegistry { .ecmwf_ifs01_ensemble }
    var domainRegistryStatic: DomainRegistry? { nil }
    var countEnsembleMember: Int { 1 }
    var dtSeconds: Int { 3600 }
    var updateIntervalSeconds: Int { 3600 }
    var masterTimeRange: Range<Timestamp>? { nil }
    /// Gives 6 locations per chunk
    var omFileLength: Int { 1024 }
}

struct SplitterTestVariable: GenericVariable {
    let file: String
    var unit: SiUnit = .celsius
    var interpolation: ReaderInterpolation = .linear

    init(file: String, unit: SiUnit = .celsius, interpolation: ReaderInterpolation = .linear) {
        self.file = file
        self.unit = unit
        self.interpolation = interpolation
    }

    init?(rawValue: String) {
        self.file = rawValue
    }

    var rawValue: String { file }
    var omFileName: (file: String, level: Int) { (file, 0) }
    var scalefactor: Float { 1 }
    var isElevationCorrectable: Bool { false }
    var storePreviousForecast: Bool { false }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.file == rhs.file }
    func hash(into hasher: inout Hasher) { hasher.combine(file) }
}
