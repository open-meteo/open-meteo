import Testing
@testable import App

@Suite struct NbmPrecipitationTests {
    @Test func conusCyclesRemainAlignedToUTC() {
        for run in 0..<24 {
            let hours = NbmDomain.nbm_conus.forecastHours(run: run)
            #expect(Array(hours.prefix(48)) == Array(1...48))
            #expect(hours.last == 264 - run % 6)
            #expect(zip(hours, hours.dropFirst()).allSatisfy { $0 < $1 })
            #expect(hours.dropFirst(48).allSatisfy { ($0 + run) % 3 == 0 })
        }
        #expect(Array(NbmDomain.nbm_conus.forecastHours(run: 1).dropFirst(48).prefix(3)) == [50, 53, 56])
        #expect(Array(NbmDomain.nbm_alaska.forecastHours(run: 0).dropFirst(35).prefix(3)) == [36, 39, 42])
    }

    @Test func useHourlyAmountsUntilHour48() {
        let precipitation = NbmSurfaceVariable.precipitation
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 37, previousTimestep: 36, run: 0) == ":APCP:surface:36-37 hour acc fcst:")
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 48, previousTimestep: 47, run: 0) == ":APCP:surface:47-48 hour acc fcst:")
        #expect(NbmSurfaceVariable.snowfall.gribIndexName(for: .nbm_conus, timestep: 48, previousTimestep: 47, run: 0) == ":ASNOW:surface:47-48 hour acc fcst:")
        #expect(NbmSurfaceVariable.precipitation_probability.gribIndexName(for: .nbm_conus, timestep: 46, previousTimestep: 45, run: 0) == ":APCP:surface:45-46 hour acc fcst:prob >0.254:prob fcst 255/255")
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 51, previousTimestep: 48, run: 0) == nil)
        #expect(precipitation.gribIndexName(for: .nbm_conus, timestep: 54, previousTimestep: 51, run: 0) == ":APCP:surface:48-54 hour acc fcst:")
        #expect(precipitation.gribIndexName(for: .nbm_alaska, timestep: 42, previousTimestep: 39, run: 0) == ":APCP:surface:36-42 hour acc fcst:")
        #expect(NbmSurfaceVariable.thunderstorm_probability.gribIndexName(for: .nbm_conus, timestep: 37, previousTimestep: 36, run: 0) == nil)
        #expect(NbmSurfaceVariable.shortwave_radiation.gribIndexName(for: .nbm_conus, timestep: 37, previousTimestep: 36, run: 0) == nil)
    }
}
