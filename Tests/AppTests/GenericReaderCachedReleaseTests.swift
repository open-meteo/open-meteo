import Foundation
import Testing
@testable import App

@Suite(.serialized) struct GenericReaderCachedReleaseTests {
    @Test func releaseCacheForgetsReads() async throws {
        let raw = try await GenericReader(
            domain: ReleaseFixtureDomain(), schema: .weatherNext3Surface,
            position: 0,
            options: try GenericReaderOptions()
        )
        let cached = GenericReaderCached(reader: raw)
        let time = TimerangeDt(start: Timestamp(2026, 12, 15, 0), nTime: 6, dtSeconds: 3600).toSettings()

        let first = try await cached.get(variable: .surface(.precipitation_p90), time: time)
        #expect(cached.cachedSeriesCount == 1)
        _ = try await cached.get(variable: .surface(.precipitation_p90), time: time)
        #expect(cached.cachedSeriesCount == 1)

        // After a release the series is read from the underlying reader again, with the same result
        cached.releaseCache()
        #expect(cached.cachedSeriesCount == 0)
        let second = try await cached.get(variable: .surface(.precipitation_p90), time: time)
        #expect(cached.cachedSeriesCount == 1)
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
