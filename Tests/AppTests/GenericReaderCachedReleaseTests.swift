import Foundation
import Synchronization
import Testing
@testable import App

@Suite(.serialized) struct GenericReaderCachedReleaseTests {
    @Test func releaseCacheForgetsReads() async throws {
        ReleaseCountingVariable.supportsCalls.store(0, ordering: .relaxed)
        let raw = try await GenericReader<ReleaseFixtureDomain, ReleaseCountingVariable>(
            domain: ReleaseFixtureDomain(),
            position: 0,
            options: try GenericReaderOptions()
        )
        let cached = GenericReaderCached(reader: raw)
        let time = TimerangeDt(start: Timestamp(2026, 12, 15, 0), nTime: 6, dtSeconds: 3600).toSettings()

        let first = try await cached.get(variable: .wind_u_component_10m, time: time)
        let callsAfterFirstRead = ReleaseCountingVariable.supportsCalls.load(ordering: .relaxed)
        _ = try await cached.get(variable: .wind_u_component_10m, time: time)
        #expect(ReleaseCountingVariable.supportsCalls.load(ordering: .relaxed) == callsAfterFirstRead)

        // After a release the series is read from the underlying reader again, with the same result
        cached.releaseCache()
        let second = try await cached.get(variable: .wind_u_component_10m, time: time)
        #expect(ReleaseCountingVariable.supportsCalls.load(ordering: .relaxed) == 2 * callsAfterFirstRead)
        #expect(first.unit == second.unit)
        #expect(first.data.count == second.data.count)
    }
}

private struct ReleaseFixtureDomain: GenericDomain {
    let domainRegistry = DomainRegistry.cmc_gem_rdps
    let domainRegistryStatic: DomainRegistry? = nil
    let grid: any Gridable = RegularGrid(nx: 1, ny: 1, latMin: 45, lonMin: -75, dx: 1, dy: 1)
    let dtSeconds = 3600
    let updateIntervalSeconds = 21600
    let masterTimeRange: Range<Timestamp>? = nil
    let omFileLength = 4
    let countEnsembleMember = 1
}

private enum ReleaseCountingVariable: String, GenericVariable {
    case wind_u_component_10m

    static let supportsCalls = Atomic<Int>(0)

    var omFileName: (file: String, level: Int) { (rawValue, 0) }
    var scalefactor: Float { 10 }
    var interpolation: ReaderInterpolation { .linear }
    var unit: SiUnit { .metrePerSecond }
    var isElevationCorrectable: Bool { false }
    var storePreviousForecast: Bool { false }

    func supportsTimeRange(_ time: TimerangeDt) -> Bool {
        Self.supportsCalls.add(1, ordering: .relaxed)
        return false
    }
}
