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
