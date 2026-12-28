import Testing
@testable import App

@Suite struct SolidPrecipitationTests {
    @Test func aromeFranceCombinesOnlySnowAndGraupel() {
        typealias Component = MeteoFranceDownload.MfVariablePrecipTemporary
        #expect(Component.getVariable(domain: .arome_france, shortName: "tsnowp", levelStr: "0", typeOfLevel: "surface") == .tsnowp)
        #expect(Component.getVariable(domain: .arome_france, shortName: "tgrp", levelStr: "0", typeOfLevel: "surface") == .tgrp)
        #expect(Component.getVariable(domain: .arome_france, shortName: "tirf", levelStr: "0", typeOfLevel: "surface") == nil)
        #expect(Component.getVariable(domain: .arome_france, shortName: "tp", levelStr: "0", typeOfLevel: "surface") == nil)
        #expect(Component.getVariable(domain: .arome_france_hd, shortName: "tirf", levelStr: "0", typeOfLevel: "surface") == .tirf)
        #expect(Component.getVariable(domain: .arome_france_15min, shortName: "tsnowp", levelStr: "0", typeOfLevel: "surface") == nil)
    }

    @Test func dmiUsesAccumulatedSolidPrecipitationOnly() {
        let download = DmiDownload()
        let solid = download.getVariable(shortName: "titspf", levelStr: "0", parameterName: "Time integral of total solid precipitation flux", typeOfLevel: "surface", stepType: "accum")
        #expect((solid as? DmiSurfaceVariable) == .snowfall_water_equivalent)
        let snow = download.getVariable(shortName: "tsrwe", levelStr: "0", parameterName: "Total snowfall rate water equivalent", typeOfLevel: "heightAboveGround", stepType: "accum")
        #expect(snow == nil)
        let rate = download.getVariable(shortName: "tsprate", levelStr: "0", parameterName: "Total solid precipitation rate", typeOfLevel: "surface", stepType: "instant")
        #expect(rate == nil)
    }
}
