import Foundation
import Testing
@testable import App

@Suite struct NbmPrecipitationTests {
    @Test func downloadElevationOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("static/HSURF.om").path
        try await NbmDownload.downloadElevationIfMissing(domain: .nbm_conus, destination: destination) { url, path in
            #expect(url == "https://openmeteo.s3.amazonaws.com/data/ncep_nbm_conus/static/HSURF.om")
            try Data([1]).write(to: URL(fileURLWithPath: path))
        }
        try await NbmDownload.downloadElevationIfMissing(domain: .nbm_conus, destination: destination) { _, _ in
            Issue.record("Existing elevation should be reused")
        }
    }

    @Test func conusCyclesRemainAlignedToUTC() {
        for run in 0..<24 {
            let hours = NbmDomain.nbm_conus.forecastHours(run: run)
            if [1, 7, 13, 19].contains(run) {
                #expect(hours == Array(1...264))
                continue
            }
            #expect(Array(hours.prefix(48)) == Array(1...48))
            #expect(hours.last == 264 - run % 6)
            #expect(zip(hours, hours.dropFirst()).allSatisfy { $0 < $1 })
            #expect(hours.dropFirst(48).allSatisfy { ($0 + run) % 3 == 0 })
        }
        #expect(Array(NbmDomain.nbm_conus.forecastHours(run: 1, includePrecipitation: false).dropFirst(48).prefix(3)) == [50, 53, 56])
        #expect(Array(NbmDomain.nbm_alaska.forecastHours(run: 0, includeSnowDepth: false).dropFirst(35).prefix(3)) == [36, 39, 42])
    }

    @Test func extendedPrecipitationOnlySteps() {
        for hour in [49, 192, 194, 264] {
            let fields = NbmGribField.select(variables: NbmSurfaceVariable.allCases, domain: .nbm_conus, timestep: hour, run: 1)
            #expect(fields.count == 1)
            #expect(fields.first?.gribIndexName == ":APCP:surface:\(hour - 1)-\(hour) hour acc fcst:")
            #expect(fields.first?.writeOutput == true)
            #expect(fields.first?.useForSnow == false)
        }
        #expect(NbmDomain.nbm_alaska.forecastHours(run: 1).last == 263)
    }

    @Test func snowDepthUsesInstantaneousSurfaceField() throws {
        let depth = NbmSurfaceVariable.snow_depth
        let fields = NbmGribField.select(variables: NbmSurfaceVariable.allCases, domain: .nbm_conus, timestep: 48, run: 0)
        let field = try #require(fields.first { $0.variable as? NbmSurfaceVariable == depth })
        #expect(field.matches(indexLine: "151:130095223:d=2026122800:SNOD:surface:48 hour fcst:"))
        #expect(!field.matches(indexLine: "152:131353935:d=2026122800:SNOD:surface:48 hour fcst:prob >0.00254:prob fcst 255/255"))
        #expect(field.writeOutput && !field.useForSnow)
        #expect(depth.unit == .metre)
        #expect(depth.multiplyAdd(domain: .nbm_conus) == nil)
        #expect(depth.gribIndexName(for: .nbm_conus, timestep: 51, run: 0) == nil)
        for run in [1, 7, 13, 19] {
            #expect(depth.gribIndexName(for: .nbm_conus, timestep: 49, run: run) == nil)
            #expect(depth.gribIndexName(for: .nbm_conus, timestep: 263, run: run) == ":SNOD:surface:263 hour fcst:")
        }
    }

    @Test func alaskaHourlySnowDepth() {
        #expect(NbmDomain.nbm_alaska.forecastHours(run: 0).prefix(48).elementsEqual(1...48))
        let fields = NbmGribField.select(variables: NbmSurfaceVariable.allCases, domain: .nbm_alaska, timestep: 37, run: 0)
        #expect(fields.map(\.gribIndexName) == [":SNOD:surface:37 hour fcst:"])
    }

    @Test func hourlyPrecipitationAndSixHourSnow() {
        let fields = NbmGribField.select(variables: NbmSurfaceVariable.allCases, domain: .nbm_conus, timestep: 53, run: 7)
        let amounts = fields.filter { $0.variable as? NbmSurfaceVariable == .precipitation }
        #expect(amounts.filter(\.writeOutput).map(\.gribIndexName) == [":APCP:surface:52-53 hour acc fcst:"])
        #expect(amounts.filter(\.useForSnow).map(\.gribIndexName) == [":APCP:surface:47-53 hour acc fcst:"])
        #expect(fields.contains { $0.gribIndexName == ":ASNOW:surface:47-53 hour acc fcst:" && $0.useForSnow })
        #expect(fields.contains { $0.gribIndexName == ":APCP:surface:47-53 hour acc fcst:prob >0.254:prob fcst 255/255" })
    }

    @Test func hourlySnowFollowsPrecipitation() async throws {
        // NBM 2026-12-31 01 UTC at 37.9 N, 107.2 W. The grid cell is above
        // the snow line. Uniform interpolation reports rain for f062–065.
        let time = Timestamp(2026, 12, 31, 1).add(hours: 65)
        let storage = VariablePerMemberStorage<NbmSurfaceVariable>()
        let inputs: [NbmSurfaceVariable: Float] = [
            .snowfall: 6.2, .snowfall_water_equivalent: 14.1, .snowfall_height: 1968, .precipitation: 6.858
        ]
        for (variable, value) in inputs {
            await storage.set(variable: variable, timestamp: time, member: 0, data: Array2D(data: [value], nx: 1, ny: 1))
        }
        let result = await storage.takeSnowfallWaterEquivalent(
            snowfall: .snowfall, liquidRatio: .snowfall_water_equivalent, precipitation: .precipitation,
            snowfallHeight: .snowfall_height, domainElevation: [3299], timestamp: time
        )
        let snow = try #require(result)
        let amounts: [Float] = [0.254, 0.508, 1.27, 1.27, 1.524, 2.032]
        var window = NbmSnowWindow(precipitation: amounts.map { [$0] }, previousSnow: [0])
        let water = window.distribute(snow: snow.water, total: snow.precipitation, hours: 6)
        #expect(water.map { $0[0] } == amounts)
    }

    @Test func mixedSnowAtHourlyTransition() {
        // f048 already accounted for 2 mm of the 5 mm of snow water.
        // Split the remaining 3 mm over 6 mm of precipitation at f049–053.
        var window = NbmSnowWindow(precipitation: [[0], [2], [1], [3], [0]], previousSnow: [2])
        let water = window.distribute(snow: [5], total: [8], hours: 5)
        #expect(water == [[0], [1], [0.5], [1.5], [0]])
    }

    @Test func dryAndMissingSnowCells() {
        var window = NbmSnowWindow(precipitation: Array(repeating: [0, 1, 2, 1], count: 6), previousSnow: [0, 0, 0, 0])
        let water = window.distribute(snow: [0, 0, 6, .nan], total: [0, 6, 12, 6], hours: 6)
        for hour in water {
            #expect(hour.prefix(3).elementsEqual([0, 0, 1]))
            #expect(hour[3].isNaN)
        }
    }

    @Test func missingHourlyPrecipitationAtTransition() {
        var window = NbmSnowWindow(precipitation: Array(repeating: [1, 1], count: 4), previousSnow: [2, 3])
        let water = window.distribute(snow: [5, 2], total: [8, 5], hours: 5)
        #expect(water == [[3, 0]])
    }

    @Test func missingSnowEndpointRetainsAccumulation() {
        var window = NbmSnowWindow(precipitation: Array(repeating: [1], count: 6))
        let water = window.distribute(snow: [6], total: [6], hours: 6)
        #expect(water == [[6]])
        var values = [Float](repeating: .nan, count: 13)
        values[0] = 0
        values[12] = water[0][0]
        values.interpolateInplaceBackwards(nTime: values.count, isSummation: true)
        #expect(values.dropFirst().elementsEqual(Array(repeating: Float(0.5), count: 12)))
    }

    @Test func useHourlyAmountsUntilHour48() {
        let precipitation = NbmSurfaceVariable.precipitation
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 37, run: 0) == ":APCP:surface:36-37 hour acc fcst:")
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 48, run: 0) == ":APCP:surface:47-48 hour acc fcst:")
        #expect(NbmSurfaceVariable.snowfall.gribIndexName(for: .nbm_conus, timestep: 48, run: 0) == ":ASNOW:surface:47-48 hour acc fcst:")
        #expect(NbmSurfaceVariable.precipitation_probability.gribIndexName(for: .nbm_conus, timestep: 46, run: 0) == ":APCP:surface:45-46 hour acc fcst:prob >0.254:prob fcst 255/255")
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 51, run: 0) == nil)
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 54, run: 0) == ":APCP:surface:48-54 hour acc fcst:")
        #expect(precipitation.gribIndexName(for: .nbm_alaska, timestep: 42, run: 0) == ":APCP:surface:36-42 hour acc fcst:")
        #expect(NbmSurfaceVariable.precipitation_probability.gribIndexName(for: .nbm_conus, timestep: 51, run: 0) == nil)
        #expect(NbmSurfaceVariable.precipitation_probability.gribIndexName(for: .nbm_conus, timestep: 54, run: 0) == ":APCP:surface:48-54 hour acc fcst:prob >0.254:prob fcst 255/255")
    }

    @Test func thunderstormProbabilityWindows() {
        let thunder = NbmSurfaceVariable.thunderstorm_probability
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 36, run: 0) == ":TSTM:surface:35-36 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 37, run: 0) == nil)
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 39, run: 0) == ":TSTM:surface:36-39 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_alaska, timestep: 84, run: 0) == ":TSTM:surface:81-84 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 87, run: 0) == nil)
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 83, run: 4) == ":TSTM:surface:80-83 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 86, run: 4) == ":TSTM:surface:80-86 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 188, run: 4) == ":TSTM:surface:182-188 hour acc fcst:probability forecast")
        #expect(thunder.gribIndexName(for: .nbm_conus, timestep: 194, run: 4) == nil)
    }

    @Test(arguments: [NbmSurfaceVariable.cape, .visibility, .surface_temperature])
    func skipExtraHourlySteps(_ variable: NbmSurfaceVariable) {
        #expect(variable.gribIndexName(for: .nbm_conus, timestep: 36, run: 1) != nil)
        for hour in [37, 38, 40, 41, 43, 44, 46, 47] {
            #expect(variable.gribIndexName(for: .nbm_conus, timestep: hour, run: 0) == nil)
        }
        for hour in [39, 42, 45, 48] {
            #expect(variable.gribIndexName(for: .nbm_conus, timestep: hour, run: 0) != nil)
        }
        #expect(variable.gribIndexName(for: .nbm_conus, timestep: 47, run: 1) != nil)
        #expect(variable.gribIndexName(for: .nbm_conus, timestep: 48, run: 1) == nil)
    }

    @Test func visibilityCutoffByCycle() {
        let visibility = NbmSurfaceVariable.visibility
        let lastHours = [78, 77, 76, 75, 80, 79]
        for run in 0..<24 {
            let last = lastHours[run % 6]
            #expect(visibility.gribIndexName(for: .nbm_conus, timestep: last, run: run) != nil)
            #expect(visibility.gribIndexName(for: .nbm_conus, timestep: last + 3, run: run) == nil)
        }
        #expect(visibility.gribIndexName(for: .nbm_alaska, timestep: 80, run: 4) == nil)
    }

    @Test func solarForecastIntervals() {
        let solar = NbmSurfaceVariable.shortwave_radiation
        #expect(solar.gribIndexName(for: .nbm_conus, timestep: 37, run: 0) == nil)
        #expect(solar.gribIndexName(for: .nbm_conus, timestep: 39, run: 0) == ":DSWRF:surface:39 hour fcst:")
        #expect(solar.gribIndexName(for: .nbm_alaska, timestep: 192, run: 0) == ":DSWRF:surface:192 hour fcst:")
        #expect(solar.gribIndexName(for: .nbm_conus, timestep: 198, run: 0) == nil)
        #expect(NbmDomain.solarIntervalHours(forecastHour: 37, run: 2) == 1)
        #expect(NbmDomain.solarIntervalHours(forecastHour: 38, run: 4) == 2)
        #expect(NbmDomain.solarIntervalHours(forecastHour: 41, run: 4) == 3)
        #expect(NbmDomain.solarIntervalHours(forecastHour: 188, run: 4) == 3)
        #expect(NbmDomain.solarIntervalHours(forecastHour: 194, run: 4) == nil)
    }

    @Test func solarSunsetAcrossHourlyTransition() async throws {
        // At 00 UTC the sun is up in North Dakota. By 02 UTC it has set.
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 47, lonMin: -98, dx: 1, dy: 1)
        let run = Timestamp(2022, 8, 16, 12)
        let time = TimerangeDt(start: run.add(hours: 35), nTime: 5, dtSeconds: 3600)
        let solar = NbmSurfaceVariable.shortwave_radiation
        let converter = InstantaneousSolarRadiationConverter<NbmSurfaceVariable>()
        var values = [Float](repeating: .nan, count: time.count)
        for (hour, instant) in [(35, Float(400)), (36, 200), (39, 0)] {
            let hours = try #require(NbmDomain.solarIntervalHours(forecastHour: hour, run: run.hour))
            let mean = await converter.convert(data: [instant], variable: solar, member: 0,
                grid: grid, time: run.add(hours: hour), dtSeconds: hours * 3600)
            values[hour - 35] = mean[0]
        }
        let energy = values[4] * 3
        values.interpolateInplace(type: solar.interpolation, time: time, grid: grid, locationRange: 0..<1)
        // One-second integration of the Haurwitz profile using NOAA's approximate solar
        // position, scaled to 200 W/m² at 00 UTC. Allow for differences in solar geometry.
        #expect(abs(values[2] - 127) < 5)
        #expect(abs(values[3] - 12) < 5)
        #expect(values[4] == 0)
        #expect(abs(values[2] + values[3] - energy) < 0.01)
    }
}
