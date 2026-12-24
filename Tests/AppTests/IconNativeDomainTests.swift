import Foundation
@testable import App
import Testing
import Logging
@testable import ReducedLatLon

@Suite struct IconNativeDomainTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ICON_NATIVE_DOMAIN_TESTS"] == "1"))
    func concurrentNativeLoadsShareResources() async throws {
        let cache = IconNativeDomainCache()
        let domains = try await withThrowingTaskGroup(of: IconNativeDomain.self) { group in
            for index in 0..<20 {
                group.addTask {
                    try await cache.load(index.isMultiple(of: 2) ? .iconD2Native : .iconD2Native15min)
                }
            }
            var domains = [IconNativeDomain]()
            for try await domain in group { domains.append(domain) }
            return domains
        }
        let first = try #require(domains.first)
        let elevations = try #require(first.nativeGrid.elevations)
        for domain in domains {
            #expect(domain.nativeGrid.storage === first.nativeGrid.storage)
            #expect(domain.nativeGrid.elevations === elevations)
            #expect(domain.dtSeconds == (domain.definition == .iconD2Native ? 3600 : 900))
        }
        let reused = try await cache.load(.iconD2Native)
        #expect(reused.nativeGrid.storage === first.nativeGrid.storage)
        #expect(reused.nativeGrid.elevations === elevations)
        #expect(elevations.count == first.nativeGrid.nx)
    }

    @Test func nativeMetadataDoesNotRequireStaticFiles() throws {
        let metadata = try #require(DomainRegistry.dwd_icon_d2_native_15min.timeSeriesMetadata)
        #expect(metadata.dtSeconds == 900)
        #expect(metadata.omFileLength == IconDomains.iconD2_15min.omFileLength)
        #expect(metadata.updateIntervalSeconds == IconDomains.iconD2_15min.updateIntervalSeconds)
    }

    @Test(arguments: [IconNativeDomains.iconNative, .iconEuNative, .iconD2Native, .iconD2RucNative])
    func modelLevelDomainsShareStaticResourcesOnly(parent: IconNativeDomains) throws {
        let modelLevel = try #require(parent.modelLevelDomain)
        #expect(modelLevel.modelLevelParent == parent)
        #expect(modelLevel.domainRegistry != parent.domainRegistry)
        #expect(modelLevel.domainRegistryStatic == parent.domainRegistryStatic)
        #expect(modelLevel.nativeGridFile.getFilePath() == parent.nativeGridFile.getFilePath())
        #expect(modelLevel.domainRegistry.nativeDefinition == modelLevel)
        let metadata = try #require(modelLevel.domainRegistry.timeSeriesMetadata)
        #expect(metadata.dtSeconds == parent.dtSeconds)
        #expect(metadata.omFileLength == parent.omFileLength)
        for variable in IconSurfaceVariable.allCases {
            #expect((IconModelLevelVariable(rawValue: variable.rawValue) != nil)
                    == (parent.downloadDomain.getVarAndLevel(variable)?.cat == "model-level"))
        }
        #expect(IconModelLevelVariable(rawValue: "temperature_850hPa") == nil)
        #expect(IconModelLevelVariable(rawValue: "temperature_2m") == nil)
    }

    @Test func downloadOutputs() async throws {
        let fixture = try makeFixture(centers: [.init(latitudeDegrees: 0, longitudeDegrees: 0)])
        defer { fixture.remove() }
        let grid = IconNativeGrid(storage: fixture.index, resolutionMeters: 2_000,
            maximumChordDistanceSquared: 1, nearbyMaximumChordDistanceSquared: 1)
        let deterministic = IconDownloadOutputs(.iconD2Native, grid: grid)
        #expect(deterministic.fifteenMinute?.domainRegistry == .dwd_icon_d2_native_15min)
        #expect(deterministic.ensembleMean == nil)

        let ensemble = IconDownloadOutputs(.iconD2EpsNative, grid: grid)
        #expect(ensemble.ensembleMean?.domainRegistry == .dwd_icon_d2_eps_native_ensemble_mean)
        #expect(ensemble.fifteenMinute == nil)

        let ruc = IconDownloadOutputs(.iconD2RucNative, grid: grid)
        #expect(ruc.primary.domainRegistry == .dwd_icon_d2_ruc_native)
        #expect(ruc.fifteenMinute?.domainRegistry == .dwd_icon_d2_ruc_native_15min)
        #expect(ruc.remapped == nil)
        #expect(deterministic.remapped == nil)
        #expect(ensemble.remapped == nil)
        #expect(ensemble.primary.countEnsembleMember == 20)
        #expect(ensemble.ensembleMean?.countEnsembleMember == 1)
        #expect(ensemble.ensembleMean?.generateFullRun == true)
        #expect(IconDownloadOutputs(.iconNative, grid: grid).remapped == .icon)
        #expect(IconDownloadOutputs(.iconNative, grid: grid, skipRegridding: true).remapped == nil)

        let run = Timestamp(2026, 10, 7, 0)
        #expect(deterministic.downloadDomain.getGribUrl(field: ("T", "pressure-level", 850), run: run, leadSeconds: 3600)
            .hasSuffix("icon-d2/p/T/lvt1/100/lv1/85000/r/2026-10-07T00:00/s/PT001H00M.grib2"))
        #expect(ensemble.downloadDomain.getGribUrl(field: ("T_2M", "single-level", nil), run: run, leadSeconds: 0, member: 2)
            .hasSuffix("icon-d2-eps/p/T_2M/r/2026-10-07T00:00/e/03/s/PT000H00M.grib2"))
    }

    @Test func downloadAvailability() {
        let run = Timestamp(2026, 10, 7, 6)
        #expect(IconDownloadDomains.iconD2Ruc.getVarAndLevel(IconSurfaceVariable.hail)?.variable == "HAIL_GSP")
        for feed in IconDownloadDomains.allCases where feed != .iconD2Ruc {
            #expect(feed.getVarAndLevel(IconSurfaceVariable.hail) == nil)
        }
        #expect(IconDownloadDomains.iconD2Ruc.downloadBatch(variable: IconSurfaceVariable.hail, hour: 1)
            == IconDownloadDomains.iconD2Ruc.downloadBatch(variable: IconSurfaceVariable.snowfall_water_equivalent, hour: 1))
        #expect(IconDownloadDomains.iconD2.downloadBatch(variable: IconSurfaceVariable.showers, hour: 1).output == .quarterHourly)
        #expect(IconDownloadDomains.iconD2Ruc.downloadBatch(variable: IconSurfaceVariable.showers, hour: 1).output == .hourly)
        #expect(IconDownloadDomains.icon.downloadBatch(variable: IconSurfaceVariable.precipitation, hour: 1).output == .hourly)
        #expect(IconDownloadDomains.iconD2Eps.downloadBatch(variable: IconSurfaceVariable.precipitation, hour: 1).output == .hourly)

        for feed in [IconDownloadDomains.iconD2, .iconD2Ruc] {
            #expect(!feed.skipHour(IconSurfaceVariable.precipitation, hour: 0, forDownload: true, run: run))
            #expect(feed.skipHour(IconSurfaceVariable.precipitation, hour: 0, forDownload: false, run: run))
        }
        #expect(IconDownloadDomains.iconEuEps.skipHour(IconSurfaceVariable.cape, hour: 3, forDownload: true, run: run))
        #expect(!IconDownloadDomains.iconEuEps.skipHour(IconSurfaceVariable.cape, hour: 6, forDownload: true, run: run))
        #expect(IconDownloadDomains.iconEps.getVarAndLevel(IconSurfaceVariable.relative_humidity_2m)?.variable == "td_2m")
        #expect(IconDownloadDomains.iconEuEps.getVarAndLevel(IconSurfaceVariable.relative_humidity_2m) == nil)
        #expect(IconDownloadDomains.iconD2.getVarAndLevel(IconSurfaceVariable.relative_humidity_2m)?.variable == "relhum_2m")
    }

    @Test func cloudCeiling() {
        let run = Timestamp(2026, 10, 7, 6)
        for feed in IconDownloadDomains.allCases {
            let field = feed.getVarAndLevel(IconSurfaceVariable.cloud_ceiling)
            #expect((field != nil) == [.iconEu, .iconD2, .iconD2Ruc].contains(feed))
        }
        let field = IconDownloadDomains.iconEu.getVarAndLevel(IconSurfaceVariable.cloud_ceiling)!
        #expect(IconDownloadDomains.iconEu.getGribUrl(field: field, run: run, leadSeconds: 3600)
            == "https://opendata.dwd.de/weather/nwp/v1/m/icon-eu/p/CEILING/r/2026-10-07T06:00/s/PT001H00M.grib2")
        #expect(!IconDownloadDomains.iconEu.skipHour(IconSurfaceVariable.cloud_ceiling, hour: 0, forDownload: false, run: run))
        #expect(IconDownloadDomains.iconD2.downloadBatch(variable: IconSurfaceVariable.cloud_ceiling, hour: 1).output == .hourly)

        var heights: [Float] = [1500, 300, 50, 14_400, .nan, 1000, 16_000, 19_678]
        IconSurfaceVariable.cloud_ceiling.convertCloudHeightToAboveGround(data: &heights, elevation: [500, -999, 100, 400, 0, .nan, 0, 2500])
        #expect(Array(heights.prefix(4)) == [1000, 300, 0, 14_000])
        #expect(heights.suffix(4).allSatisfy { $0.isNaN })
        #expect(ForecastSurfaceVariable(rawValue: IconSurfaceVariable.cloud_ceiling.rawValue) != nil)
    }
}
