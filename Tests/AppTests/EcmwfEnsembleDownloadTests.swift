import Testing
@testable import App

struct EcmwfEnsembleDownloadTests {

    @Test func downloadDomainsPreserveOrderAndSelectDomainVariables() throws {
        let chain = try DownloadEcmwfCommand.downloadDomains(domains: "ifs01, wam01,ifs01_pressure_levels,ifs01_ensemble,wam01_ensemble,ifs01_ensemble_pressure_levels", onlyVariables: nil)
        #expect(chain.map(\.domain) == [.ifs01, .wam01, .ifs01_pressure_levels, .ifs01_ensemble, .wam01_ensemble, .ifs01_ensemble_pressure_levels])
        #expect(chain.allSatisfy { $0.usesEnsembleDownloader })
        for offset in [0, 3] {
            #expect(chain[offset].variables.contains(.temperature_2m))
            #expect(!chain[offset].variables.contains(.temperature_500hPa))
            #expect(chain[offset + 1].waveVariables.contains(.wave_height))
            #expect(chain[offset + 2].variables.contains(.temperature_500hPa))
            #expect(!chain[offset + 2].variables.contains(.temperature_2m))
        }
    }

    @Test(arguments: ["", "ifs01,", "ifs01,,wam01", "ifs01,unknown", "ifs01,ifs01", "ifs01,wam01_ensemble_mean", "ifs01,ifs04"])
    func invalidDownloadDomains(domains: String) {
        #expect(throws: (any Error).self) {
            try DownloadEcmwfCommand.downloadDomains(domains: domains, onlyVariables: nil)
        }
    }

    @Test func highResolutionFilesSeparateAtmosphereAndWaves() {
        let run = Timestamp(2026, 11, 24)
        let base = "https://example.com/"
        let root = base + "20261124/00z/ifs/0p1/"
        let prefix = "20261124000000-3h"
        let control = root + "oper/\(prefix)-oper-fc-sfc.grib2"
        #expect(EcmwfDomain.ifs01.getUrl(base: base, run: run, hour: 3) == [control])
        #expect(EcmwfDomain.ifs01_ensemble.getUrl(base: base, run: run, hour: 3) == [control, root + "enfo/\(prefix)-enfo-ef-sfc.grib2"])
        #expect(EcmwfDomain.ifs01_pressure_levels.getUrl(base: base, run: run, hour: 3) == [root + "oper/\(prefix)-oper-fc-pl.grib2"])
        #expect(EcmwfDomain.wam01.getUrl(base: base, run: run, hour: 3) == [root + "wave/\(prefix)-wave-fc-sfc.grib2"])
        // Wave ensembles include the control in the waef file.
        #expect(EcmwfDomain.wam01_ensemble.getUrl(base: base, run: run, hour: 3) == [root + "waef/\(prefix)-waef-ef-sfc.grib2"])
    }

    private func entry(_ param: String, level: Int = 0, type: String = "surface") -> EcmwfLocalGribFile.Field {
        .init(range: 0..<20, submessage: 0, shortName: param, level: level, typeOfLevel: type, member: 0)
    }

    @Test func matchingDistinguishesPressureAndSoilLevelsFromSurfaceHeights() {
        #expect(EcmwfVariable.soil_temperature_7_to_28cm.matches(entry("sot", level: 2, type: "depthBelowLandLayer")))
        #expect(!EcmwfVariable.soil_temperature_7_to_28cm.matches(entry("sot", level: 1, type: "depthBelowLandLayer")))
        #expect(EcmwfVariable.vertical_velocity_500hPa.matches(entry("w", level: 500, type: "isobaricInhPa")))
        #expect(!EcmwfVariable.vertical_velocity_500hPa.matches(entry("w", level: 700, type: "isobaricInhPa")))
        #expect(!EcmwfVariable.temperature_500hPa.matches(entry("t", level: 500)))
        #expect(EcmwfVariable.geopotential_height_500hPa.matches(entry("z", level: 500, type: "isobaricInhPa")))
    }

    @Test func gustMatchingIncludesIntervalSpecificNames() {
        for parameter in ["10fg", "10fg3", "10fg6", "max_i10fg"] {
            #expect(EcmwfVariable.wind_gusts_10m.matches(entry(parameter)))
            #expect(EcmwfVariable.wind_gusts_10m.matches(shortName: parameter, level: 10))
        }
        #expect(!EcmwfVariable.wind_gusts_10m.matches(entry("10u")))
    }

    @Test func negativeDeaccumulatedAmountsAreZero() async {
        // Cumulative precipitation in mm. The second value drops by 0.1 due to GRIB packing
        let deaverager = GribDeaverager()
        var first = Array2D(data: [5.5, 5.5, 5.5], nx: 3, ny: 1)
        var second = Array2D(data: [5.4, 7.5, .nan], nx: 3, ny: 1)
        _ = await deaverager.deaccumulateIfRequired(variable: "tp", member: 0, stepType: "accum", startStep: 0, currentStep: 3, array2d: &first)
        _ = await deaverager.deaccumulateIfRequired(variable: "tp", member: 0, stepType: "accum", startStep: 0, currentStep: 6, array2d: &second)
        for variable in [EcmwfVariable.precipitation, .showers, .snowfall_water_equivalent] {
            var data = second.data
            variable.clampNegativeAmounts(&data)
            #expect(Array(data[0..<2]) == [0, 2])
            #expect(data[2].isNaN)
        }
        var temperature: [Float] = [-3]
        EcmwfVariable.temperature_2m.clampNegativeAmounts(&temperature)
        #expect(temperature == [-3])
    }
}
