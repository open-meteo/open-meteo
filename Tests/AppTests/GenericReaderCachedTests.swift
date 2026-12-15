import Foundation
import Synchronization
import Testing
@testable import App

@Suite(.serialized) struct GenericReaderCachedTests {
    @Test func deduplicatesRepeatedPrefetchCalls() async throws {
        CountingVariable.supportsCalls.store(0, ordering: .relaxed)
        let raw = try await GenericReader<PrefetchFixtureDomain, CountingVariable>(
            domain: PrefetchFixtureDomain(),
            position: 0,
            options: try GenericReaderOptions()
        )
        let cached = GenericReaderCached(reader: raw)
        let base = TimerangeDt(start: Timestamp(2026, 12, 15, 0), nTime: 24, dtSeconds: 3600).toSettings()

        // Same variable and time range prefetches once (e.g. wind_speed + wind_direction sharing u/v)
        try await cached.prefetchData(variable: .wind_u_component_10m, time: base)
        try await cached.prefetchData(variable: .wind_u_component_10m, time: base)
        #expect(CountingVariable.supportsCalls.load(ordering: .relaxed) == 1)

        // Distinct variable prefetches independently
        try await cached.prefetchData(variable: .wind_v_component_10m, time: base)
        try await cached.prefetchData(variable: .wind_v_component_10m, time: base)
        #expect(CountingVariable.supportsCalls.load(ordering: .relaxed) == 2)

        // Distinct time settings (previousDay / ensembleMember) prefetch independently
        let prevDay = TimerangeDt(start: Timestamp(2026, 12, 15, 0), nTime: 24, dtSeconds: 3600).toSettings(previousDay: 1)
        try await cached.prefetchData(variable: .wind_u_component_10m, time: prevDay)
        try await cached.prefetchData(variable: .wind_u_component_10m, time: prevDay)
        #expect(CountingVariable.supportsCalls.load(ordering: .relaxed) == 3)
    }

    @Test func skipsPrefetchWhenVariableIsAlreadyCached() async throws {
        CountingVariable.supportsCalls.store(0, ordering: .relaxed)
        let raw = try await GenericReader<PrefetchFixtureDomain, CountingVariable>(
            domain: PrefetchFixtureDomain(),
            position: 0,
            options: try GenericReaderOptions()
        )
        let cached = GenericReaderCached(reader: raw)
        let time = TimerangeDt(start: Timestamp(2026, 12, 15, 0), nTime: 6, dtSeconds: 3600).toSettings()

        _ = try await cached.get(variable: .wind_u_component_10m, time: time)
        let callsAfterGet = CountingVariable.supportsCalls.load(ordering: .relaxed)

        try await cached.prefetchData(variable: .wind_u_component_10m, time: time)
        #expect(CountingVariable.supportsCalls.load(ordering: .relaxed) == callsAfterGet)
    }
}

private struct PrefetchFixtureDomain: GenericDomain {
    let domainRegistry = DomainRegistry.cmc_gem_rdps
    let domainRegistryStatic: DomainRegistry? = nil
    let grid: any Gridable = RegularGrid(nx: 1, ny: 1, latMin: 45, lonMin: -75, dx: 1, dy: 1)
    let dtSeconds = 3600
    let updateIntervalSeconds = 21600
    let masterTimeRange: Range<Timestamp>? = nil
    let omFileLength = 4
    let countEnsembleMember = 1
}

private enum CountingVariable: String, GenericVariable {
    case wind_u_component_10m
    case wind_v_component_10m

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
