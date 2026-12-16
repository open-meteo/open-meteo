@testable import App
import Testing

@Suite struct SarahSunsetRepairTests {
    @Test func reconstructNegativeObservations() throws {
        for (value, next, currentSolar, nextSolar, expected): (Float, Float, Float, Float, Float) in [
            (-29210, 2, 0.70563567, 0.60934234, 2.3160566),
            (-29205, 9, 0.7054654, 0.60904497, 10.4248273)
        ] {
            let result = try #require(EumetsatSarahRepairSunsetCommand.reconstructNegative(value,
                previous: 0, next: next, solarPrevious: 0.7916,
                solarCurrent: currentSolar, solarNext: nextSolar))
            #expect(abs(result - expected) < 0.0001)
            var validation = EumetsatSarahRepairSunsetCommand.ValidationSummary()
            validation.observe(value: result, previous: 0, next: next, solarFactor: currentSolar)
            #expect(!validation.hasFailures)
        }
    }

    @Test func negativeObservationFallbacks() throws {
        for next: Float in [.nan, .infinity, -1, 1000] {
            let result = try #require(EumetsatSarahRepairSunsetCommand.reconstructNegative(-29210,
                previous: 100, next: next, solarPrevious: 0.5, solarCurrent: 0.25, solarNext: 0.5))
            #expect(abs(result - 50) < 0.0001)
        }
        #expect(EumetsatSarahRepairSunsetCommand.reconstructNegative(-1,
            previous: .nan, next: .nan, solarPrevious: 0, solarCurrent: 0, solarNext: 0) == 0)
        for solar: Float in [0, .nan, .infinity] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstructNegative(-1,
                previous: 0, next: 0, solarPrevious: solar, solarCurrent: 0.25, solarNext: solar) == nil)
        }
        #expect(EumetsatSarahRepairSunsetCommand.reconstructNegative(-1,
            previous: -1, next: .nan, solarPrevious: 0.5, solarCurrent: 0.25, solarNext: 0.5) == nil)
        for value: Float in [0, 100, .nan] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstructNegative(value,
                previous: 100, next: 100, solarPrevious: 0.5, solarCurrent: 0.25, solarNext: 0.5) == nil)
        }
    }

    @Test func reconstructSunset() throws {
        let time = Timestamp(2022, 8, 17, 19)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 47, lonMin: 8, dx: 1, dy: 1)
        let interval = TimerangeDt(start: time.add(-1800), nTime: 3, dtSeconds: 1800)
        let sun = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: interval).data
        #expect(sun[0] > sun[1] && sun[1] > 0 && sun[2] == 0)
        let result = try #require(EumetsatSarahRepairSunsetCommand.reconstruct(
            previous: sun[0] * Zensun.solarConstant * 0.6,
            solarPrevious: sun[0], solarCurrent: sun[1], solarNext: sun[2]))
        #expect(abs(result - sun[1] * Zensun.solarConstant * 0.6) < 0.001)
    }

    @Test func unrelatedGapsAndInvalidHistory() {
        for (previous, current, next): (Float, Float, Float) in [
            (0.1, 0.2, 0.3), // sunrise
            (0.6, 0.5, 0.4), // afternoon
            (0, 0.01, 0), // no usable previous solar denominator
            (.nan, 0.01, 0)
        ] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: 100,
                solarPrevious: previous, solarCurrent: current, solarNext: next) == nil)
        }
        for previous: Float in [.nan, .infinity, -1] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: previous,
                solarPrevious: 0.1, solarCurrent: 0.01, solarNext: 0) == nil)
        }
        #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: 0,
            solarPrevious: 0.1, solarCurrent: 0.01, solarNext: 0) == 0)
    }

    @Test func februarySunsetHole() {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 50.9211, lonMin: 5.7819, dx: 1, dy: 1)
        let time = TimerangeDt(start: Timestamp(2026, 2, 4, 16, 30), nTime: 3, dtSeconds: 1800)
        let solar = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data
        #expect(solar[0] > 0 && solar[1] == 0 && solar[2] == 0)
        #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: 1,
            solarPrevious: solar[0], solarCurrent: solar[1], solarNext: solar[2]) == 0)
    }

    @Test func holeImmediatelyAfterSunset() {
        // Observed 1 W/m², then a hole in a dark interval, then nighttime zero.
        for previousSolar: Float in [0.1, 0.001, 0] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: 1,
                solarPrevious: previousSolar, solarCurrent: 0, solarNext: 0) == 0)
        }
        // Missing history does not prevent a zero when the interval is fully dark.
        #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: .nan,
            solarPrevious: 0.001, solarCurrent: 0, solarNext: 0) == 0)
    }

    @Test func darkIntervalsDoNotRequireNeighbours() {
        // Includes consecutive missing observations, file boundaries, and the dark
        // interval before sunrise (whose following solar integral is positive).
        for nextSolar: Float in [0, 0.1, .nan] {
            for currentSolar: Float in [-0.000001, 0, 0.000001] {
                #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: .nan,
                    solarPrevious: .nan, solarCurrent: currentSolar, solarNext: nextSolar) == 0)
            }
        }
        // Missing solar geometry or a sunlit interval cannot use this zero fallback.
        for currentSolar: Float in [.nan, 0.01] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: .nan,
                solarPrevious: .nan, solarCurrent: currentSolar, solarNext: 0) == nil)
        }
    }

    @Test func reportedSunsetNulls() throws {
        let cases = """
        50.6 6.0 2023-03-12T18:00 4
        49.0 9.3 2023-04-09T18:30 8
        49.8 11.5 2023-04-14T18:30 6
        54.6 13.7 2023-04-14T18:30 4
        48.2 11.5 2023-05-07T19:00 4
        52.2 11.5 2023-06-16T20:00 4
        50.6 12.6 2023-07-24T19:30 4
        52.2 9.3 2023-09-29T17:30 2
        49.0 12.6 2023-11-10T16:00 15
        49.0 7.1 2023-12-21T16:00 7
        50.6 9.3 2024-01-08T16:00 5
        49.8 13.7 2024-01-18T16:00 2
        53.8 11.5 2024-02-07T16:30 5
        53.8 7.1 2024-02-28T17:30 3
        54.6 9.3 2024-03-04T17:30 5
        53.0 6.0 2024-03-12T18:00 9
        49.8 6.0 2024-03-30T18:30 4
        48.2 8.2 2024-04-06T18:30 11
        49.8 10.4 2024-04-30T19:00 9
        49.8 11.5 2024-05-25T19:30 8
        53.0 12.6 2024-07-03T20:00 10
        49.8 6.0 2024-08-24T19:00 2
        51.4 11.5 2024-10-22T16:30 11
        50.6 12.6 2024-11-06T16:00 4
        52.2 10.4 2024-12-06T15:30 2
        49.0 14.8 2024-12-22T15:30 4
        49.0 10.4 2025-01-05T16:00 2
        52.2 13.7 2025-01-23T16:00 2
        52.2 7.1 2025-01-25T16:30 1
        53.0 14.8 2025-02-27T17:00 5
        54.6 7.1 2025-03-15T18:00 7
        52.2 8.2 2025-03-17T18:00 8
        50.6 9.3 2025-04-26T19:00 5
        51.4 13.7 2025-09-21T17:30 5
        53.0 8.2 2025-10-13T17:00 12
        49.0 8.2 2025-10-16T17:00 8
        """.split(separator: "\n")
        #expect(cases.count == 36)
        for entry in cases {
            let fields = entry.split(separator: " ")
            let latitude = try #require(Float(fields[0]))
            let longitude = try #require(Float(fields[1]))
            let time = try IsoDateTime(fromIsoString: String(fields[2])).toTimestamp()
            let previous = try #require(Float(fields[3]))
            let grid = RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1)
            let interval = TimerangeDt(start: time.add(-1800), nTime: 3, dtSeconds: 1800)
            let solar = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: interval).data
            #expect(solar[1].isFinite && abs(solar[1] * Zensun.solarConstant) < 0.01, "Expected a dark interval: \(entry)")
            // The same geometry and zero fallback apply to shortwave and direct radiation.
            for precedingValue: Float in [previous, .nan] {
                #expect(EumetsatSarahRepairSunsetCommand.reconstruct(previous: precedingValue,
                    solarPrevious: solar[0], solarCurrent: solar[1], solarNext: solar[2]) == 0, "\(entry)")
            }
        }
    }

    @Test func lowSunHistoryRemainsUsable() throws {
        // A previous solar integral below 5 W/m² is still usable for the KT ratio.
        let result = try #require(EumetsatSarahRepairSunsetCommand.reconstruct(previous: 1,
            solarPrevious: 0.001, solarCurrent: 0.0001, solarNext: 0))
        #expect(abs(result - 0.1) < 0.0001)
    }

    @Test func septemberSunriseHole() throws {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 51.4, lonMin: 6.9500046, dx: 1, dy: 1)
        let time = TimerangeDt(start: Timestamp(2025, 9, 5, 5), nTime: 3, dtSeconds: 1800)
        let solar = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data
        #expect(solar[0] * Zensun.solarConstant < 5 && solar[1] > solar[0] && solar[2] > solar[1])
        let repaired = try #require(EumetsatSarahRepairSunsetCommand.reconstructSunrise(previous: 0, next: 81,
            solarPrevious: solar[0], solarCurrent: solar[1], solarNext: solar[2]))
        #expect(abs(repaired - 81 * solar[1] / solar[2]) < 0.0001)
        #expect(abs(repaired - 30.3) < 0.1)
        #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(repaired,
            solarFactor: solar[1], next: 81, solarNext: solar[2]) == repaired)
    }

    @Test func sunriseRequiresAdjacentObservations() {
        for next: Float in [.nan, .infinity, -1] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstructSunrise(previous: 0, next: next,
                solarPrevious: 0, solarCurrent: 0.01, solarNext: 0.1) == nil)
        }
        for previous: Float in [.nan, 10] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstructSunrise(previous: previous, next: 81,
                solarPrevious: 0, solarCurrent: 0.01, solarNext: 0.1) == nil)
        }
        for (previous, current, next): (Float, Float, Float) in [(0.1, 0.2, 0.3), (0, 0.1, 0), (0, 0, 0), (0, .nan, 0.1)] {
            #expect(EumetsatSarahRepairSunsetCommand.reconstructSunrise(previous: 0, next: 81,
                solarPrevious: previous, solarCurrent: current, solarNext: next) == nil)
        }
        #expect(EumetsatSarahRepairSunsetCommand.reconstructSunrise(previous: 0, next: 0,
            solarPrevious: 0, solarCurrent: 0.01, solarNext: 0.1) == 0)
    }

    @Test func berlinSunriseSpike() {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.5, lonMin: 13.400002, dx: 1, dy: 1)
        let time = TimerangeDt(start: Timestamp(2025, 10, 25, 6, 30), nTime: 2, dtSeconds: 1800)
        let solar = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data
        let extraterrestrial = solar[0] * Zensun.solarConstant
        #expect(extraterrestrial > 0 && extraterrestrial < 9095)
        let corrected = EumetsatSarahRepairSunsetCommand.limitRadiation(9095,
            solarFactor: solar[0], next: 33, solarNext: solar[1])
        #expect(abs(corrected - 33 * solar[0] / solar[1]) < 0.0001)
    }

    @Test func nextTimestepKtAndFallback() {
        let solar: Float = 0.1
        let solarNext: Float = 0.2
        let extraterrestrial = solar * Zensun.solarConstant
        for kt: Float in [0, 0.4, 0.9] {
            let corrected = EumetsatSarahRepairSunsetCommand.limitRadiation(9095,
                solarFactor: solar, next: kt * solarNext * Zensun.solarConstant, solarNext: solarNext)
            #expect(abs(corrected - kt * extraterrestrial) < 0.0001)
        }
        for (next, nextSolar): (Float, Float) in [(.nan, 0.2), (.infinity, 0.2), (-1, 0.2),
                                                (9095, 0.2), (0.95 * 0.2 * Zensun.solarConstant, 0.2), (0, 0), (33, .nan)] {
            #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(9095,
                solarFactor: solar, next: next, solarNext: nextSolar) == 0.8 * extraterrestrial)
        }
    }

    @Test func radiationLimitThreshold() {
        let solar: Float = 0.1
        let extraterrestrial = solar * Zensun.solarConstant
        for fraction: Float in [0, 0.8, 0.9] {
            let value = fraction * extraterrestrial
            #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(value, solarFactor: solar) == value)
        }
        for fraction: Float in [0.9001, 0.95, 1, 2] {
            #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(fraction * extraterrestrial, solarFactor: solar) == 0.8 * extraterrestrial)
            #expect(abs(EumetsatSarahRepairSunsetCommand.limitRadiation(fraction * extraterrestrial,
                solarFactor: solar, next: 0.4 * extraterrestrial, solarNext: solar) - 0.4 * extraterrestrial) < 0.0001)
        }
        #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(10, solarFactor: 0) == 0)
        #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(0, solarFactor: -0.000001) == 0)
        #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(.nan, solarFactor: solar).isNaN)
        #expect(EumetsatSarahRepairSunsetCommand.limitRadiation(10, solarFactor: .nan) == 10)
    }

    @Test func isolatedDaytimeHoles() throws {
        typealias Repair = EumetsatSarahRepairSunsetCommand
        let result = try #require(Repair.reconstructDaytime(previous: 0, next: 256,
            solarPrevious: 0.18810329, solarCurrent: 0.30210087, solarNext: 0.4135804))
        #expect(abs(result - 93.498) < 0.01)
        #expect(Repair.reconstructDaytime(previous: 0, next: 0,
            solarPrevious: 0.2, solarCurrent: 0.3, solarNext: 0.4) == 0)
        let single = try #require(Repair.reconstructDaytime(previous: 9095, next: 100,
            solarPrevious: 0.2, solarCurrent: 0.3, solarNext: 0.4))
        #expect(abs(single - 75) < 0.001)
        for (previous, next): (Float, Float) in [(.nan, 100), (100, .nan), (9095, 9095)] {
            #expect(Repair.reconstructDaytime(previous: previous, next: next,
                solarPrevious: 0.2, solarCurrent: 0.3, solarNext: 0.4) == nil)
        }
    }

    @Test func archiveValidation() {
        var check = EumetsatSarahRepairSunsetCommand.ValidationSummary()
        check.observe(value: .nan, previous: .nan, next: .nan, solarFactor: 0.1)
        check.observe(value: 0, previous: .nan, next: .nan, solarFactor: 0)
        check.observe(value: 0, previous: 1, next: 0, solarFactor: -0.000001)
        check.observe(value: 100, previous: 0, next: 100, solarFactor: 0.1)
        #expect(check.missing == 1 && !check.hasFailures)
        check.observe(value: .nan, previous: 1, next: .nan, solarFactor: 0.1)
        check.observe(value: .nan, previous: .nan, next: 0, solarFactor: 0.1)
        #expect(check.missingOneNeighbour == 2 && !check.hasFailures)
        check.observe(value: .nan, previous: 1, next: 0, solarFactor: 0.1)
        #expect(check.missingWithNeighbours == 1 && check.hasFailures)
        check.observe(value: 200, previous: 100, next: 100, solarFactor: 0.1)
        #expect(check.aboveToa == 1)
        check.observe(value: .infinity, previous: 0, next: 0, solarFactor: 0.1)
        check.observe(value: -1, previous: 0, next: 0, solarFactor: 0.1)
        #expect(check.invalid == 2)
    }

    @Test func validationDiagnosticsAreBoundedPerCategory() {
        var check = EumetsatSarahRepairSunsetCommand.ValidationSummary()
        #expect(check.observe(value: .nan, previous: .nan, next: .nan, solarFactor: 0.1) == nil)
        #expect(check.observe(value: 0, previous: 0, next: 0, solarFactor: 0) == nil)
        let limit = EumetsatSarahRepairSunsetCommand.ValidationSummary.diagnosticLimit
        for index in 0..<(limit + 5) {
            let warning = check.observe(value: .nan, previous: 0, next: .nan, solarFactor: 0.1)
            #expect(warning == (index < limit ? .missingOneNeighbour : nil))
            let failure = check.observe(value: .nan, previous: 0, next: 0, solarFactor: 0.1)
            #expect(failure == (index < limit ? .missingWithNeighbours : nil))
        }
        // These rare errors must still be logged after the missing-value budget is exhausted.
        for index in 0..<(limit + 5) {
            let invalid = check.observe(value: -1, previous: 0, next: 0, solarFactor: 0.1)
            let aboveToa = check.observe(value: 200, previous: 0, next: 0, solarFactor: 0.1)
            #expect(invalid == (index < limit ? .invalid : nil))
            #expect(aboveToa == (index < limit ? .aboveToa : nil))
        }
        #expect(check.missing == 2 * (limit + 5) + 1)
        #expect(check.missingWithNeighbours == limit + 5)
        #expect(check.invalid == limit + 5 && check.aboveToa == limit + 5)
        #expect(check.hasFailures)
    }

    @Test func correctedOutputPaths() {
        for variable in ["shortwave_radiation", "direct_radiation"] {
            for name in ["year_2020.om", "chunk_12345.om"] {
                #expect(EumetsatSarahRepairSunsetCommand.correctedFilePath("/data/eumetsat_sarah3_30min/" + variable + "/" + name)
                    == "/data/eumetsat_sarah3_30min/" + variable + "_corrected/" + name)
            }
        }
    }

    @Test func nativeSpatialChunks() {
        #expect(EumetsatSarahRepairSunsetCommand.spatialBlocks(dimensions: [5, 7], chunks: [3, 4]) == [
            [0..<3, 0..<4], [0..<3, 4..<7], [3..<5, 0..<4], [3..<5, 4..<7]
        ])
        #expect(EumetsatSarahRepairSunsetCommand.spatialBlocks(dimensions: [15], chunks: [8]) == [
            [0..<8], [8..<15]
        ])
    }
}
