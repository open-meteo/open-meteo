import Foundation
import Testing
@testable import App

struct EcmwfEnsembleDownloadTests {

    @Test func downloadDomainsPreserveOrderAndSelectDomainVariables() throws {
        let chain = try DownloadEcmwfCommand.downloadDomains(domains: "ifs01, wam01,ifs01_pressure_levels,ifs01_ensemble,wam01_ensemble,ifs01_ensemble_pressure_levels", onlyVariables: nil)
        #expect(chain.map(\.domain) == [.ifs01, .wam01, .ifs01_pressure_levels, .ifs01_ensemble, .wam01_ensemble, .ifs01_ensemble_pressure_levels])
        for offset in [0, 3] {
            #expect(chain[offset].variables.contains(.temperature_2m))
            #expect(!chain[offset].variables.contains(.temperature_500hPa))
            #expect(chain[offset + 1].waveVariables.contains(.wave_height))
            #expect(chain[offset + 2].variables.contains(.temperature_500hPa))
            #expect(!chain[offset + 2].variables.contains(.temperature_2m))
        }
    }

    @Test(arguments: ["", "ifs01,", "ifs01,,wam01", "ifs01,unknown", "ifs01,ifs01", "ifs01,wam01_ensemble_mean", "aifs025_wave_ensemble_mean", "ifs01,ifs04"])
    func invalidDownloadDomains(domains: String) {
        #expect(throws: (any Error).self) {
            try DownloadEcmwfCommand.downloadDomains(domains: domains, onlyVariables: nil)
        }
    }

    @Test func quarterDegreeDomainsIncludePressureLevelsAndAllWaveBands() throws {
        let downloads = try DownloadEcmwfCommand.downloadDomains(domains: "ifs025,ifs025_ensemble,aifs025_single,aifs025_ensemble,wam025,wam025_ensemble", onlyVariables: nil)
        for download in downloads.prefix(4) {
            #expect(download.variables.contains(.temperature_500hPa))
            #expect(download.variables.contains(.cloud_cover_high))
        }
        for download in downloads.suffix(2) {
            #expect(download.waveVariables == EcmwfWaveVariable.allCases)
        }
    }

    @Test func aifsWaveControlAndEnsemble() throws {
        let chain = try DownloadEcmwfCommand.downloadDomains(domains: "aifs025_wave,aifs025_wave_ensemble", onlyVariables: "wave_height")
        let control = EcmwfDomain.aifs025_wave
        let ensemble = EcmwfDomain.aifs025_wave_ensemble
        #expect(chain.map(\.domain) == [control, ensemble])
        #expect(chain.allSatisfy { $0.waveVariables == [.wave_height] && $0.variables.isEmpty })
        #expect(ensemble.controlDomain == control)
        #expect(ensemble.countEnsembleMember == 51)
        #expect(ensemble.ensembleMeanDomain == .aifs025_wave_ensemble_mean)
        let run = Timestamp(2026, 12, 30, 6)
        let prefix = "https://example.org/20261230/06z/aifs-ens/0p25/waef/20261230060000-360h-waef"
        #expect(control.getUrl(base: "https://example.org/", run: run, hour: 360) == [prefix + "-cf.grib2"])
        #expect(ensemble.getUrl(base: "https://example.org/", run: run, hour: 360) == [prefix + "-cf.grib2", prefix + "-pf.grib2"])
        for domain in [control, ensemble] {
            #expect(domain.getDownloadForecastSteps(run: run.hour) == Array(stride(from: 0, through: 360, by: 6)))
        }
    }

    @Test func ensembleControlSources() {
        #expect(EcmwfDomain.ifs01_ensemble.controlDomain == .ifs01)
        #expect(EcmwfDomain.ifs01_ensemble_pressure_levels.controlDomain == .ifs01_pressure_levels)
        #expect(EcmwfDomain.ifs025_ensemble.controlDomain == .ifs025)
        #expect(EcmwfDomain.wam01_ensemble.controlDomain == .wam01)
        #expect(EcmwfDomain.wam025_ensemble.controlDomain == .wam025)
        #expect(EcmwfDomain.aifs025_ensemble.controlDomain == .aifs025_ensemble)
    }

    @Test func spatialProbabilityUsesTheNativeForecastInterval() {
        var probability = DownloadEcmwfCommand.SpatialPrecipitation()
        probability.add(hour: 144, durationHours: 3, data: [0.4, 0.2, 1])
        probability.add(hour: 150, durationHours: 6, data: [0.4, 0.6, 1])
        probability.add(hour: 150, durationHours: 6, data: [0, 0.7, 0])
        probability.add(hour: 144, durationHours: 3, data: [0.5, 0.3, 0])
        #expect(probability.probability(hour: 144, members: 2) == [100, 50, 50])
        #expect(probability.probability(hour: 150, members: 2) == [0, 100, 50])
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
        #expect(EcmwfDomain.wam01_ensemble.getUrl(base: base, run: run, hour: 3) == [root + "wave/\(prefix)-wave-fc-sfc.grib2", root + "waef/\(prefix)-waef-ef-sfc.grib2"])
    }

    @Test func pressureAliasesResolveAtTheSameLevel() throws {
        var bytes = try #require(Data(base64Encoded: "AAAAIgQAAAAAAAAC/6EAAAABAAAAA2QAAADqYP///////w=="))
        bytes[9] = 3
        for number: UInt8 in [4, 5] {
            bytes[10] = number
            let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: 0, section: $0) }
            let variable = try #require(EcmwfVariable.fromGribMeta(meta))
            #expect(variable == .geopotential_height_600hPa)
            #expect(variable.isAlias(meta) == (number == 4))
        }
        bytes[27] += 1 // 60001 Pa must not round to 600 hPa.
        let unsupported = try bytes.withUnsafeBytes { try GribMeta(discipline: 0, section: $0) }
        #expect(EcmwfVariable.fromGribMeta(unsupported) == nil)
    }

    @Test func gustIntervalsResolveFromBinaryHeaders() throws {
        var bytes = try #require(Data(base64Encoded: "AAAAOgQAAAAIAAAC/6EAAAABAAAAkGcAAAAAAv///////wfrAQUGAAABAAAAAAICAQAAAAYNAAAA4Q=="))
        bytes[9] = 2
        bytes[10] = 22
        bytes[27] = 10
        for duration: UInt8 in [3, 6] {
            bytes[52] = duration
            let meta = try bytes.withUnsafeBytes { try GribMeta(discipline: 0, section: $0) }
            #expect(meta.forecastTime.hours == 144)
            #expect(meta.endHour == 144 + Int(duration))
            #expect(EcmwfVariable.fromGribMeta(meta) == .wind_gusts_10m)
        }
    }

    @Test func negativeDeaccumulatedAmountsAreZero() async {
        // Cumulative precipitation in mm. The second value drops by 0.1 due to GRIB packing
        let deaverager = GribDeaverager()
        var first = Array2D(data: [5.5, 5.5, 5.5], nx: 3, ny: 1)
        var second = Array2D(data: [5.4, 7.5, .nan], nx: 3, ny: 1)
        _ = await deaverager.deaccumulateIfRequired(variable: "tp", member: 0, isAverage: false, startStep: 0, currentStep: 3, array2d: &first)
        _ = await deaverager.deaccumulateIfRequired(variable: "tp", member: 0, isAverage: false, startStep: 0, currentStep: 6, array2d: &second)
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
