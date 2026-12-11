import Testing
@testable import App

@Suite struct MeteoFranceCoverageIdTests {
    @Test func cloudCoverLayersUseMatchingCoverage() {
        let domain = MeteoFranceDomain.arome_france
        #expect(MeteoFranceSurfaceVariable.cloud_cover_low.getCoverageId(domain: domain).variable == "LOW_CLOUD_COVER__GROUND_OR_WATER_SURFACE")
        #expect(MeteoFranceSurfaceVariable.cloud_cover_mid.getCoverageId(domain: domain).variable == "MEDIUM_CLOUD_COVER__GROUND_OR_WATER_SURFACE")
        #expect(MeteoFranceSurfaceVariable.cloud_cover_high.getCoverageId(domain: domain).variable == "HIGH_CLOUD_COVER__GROUND_OR_WATER_SURFACE")
    }
}
