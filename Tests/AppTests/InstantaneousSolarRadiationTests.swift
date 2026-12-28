import Foundation
import Testing
@testable import App

@Suite struct InstantaneousSolarRadiationTests {
    let grid = RegularGrid(nx: 1, ny: 1, latMin: 47, lonMin: 4.5, dx: 1, dy: 1)

    // Input is the geometric horizontal projection divided by squared Sun distance.
    private func haurwitz(_ projection: Float, at time: Timestamp) -> Float {
        let radius = time.getSunRadius()
        let mu = projection * radius * radius
        return mu > 0 ? projection * exp(-0.057 / mu) : 0
    }

    private func afternoonGrid(at time: Timestamp, elevation: Float) -> RegularGrid {
        let solarLongitude = -15 * (time.hourWithFraction - 12 + time.getSunEquationOfTime())
        let hourAngle = acos(sin(elevation.degreesToRadians) / cos(time.getSunDeclination().degreesToRadians)).radiansToDegrees
        return RegularGrid(nx: 1, ny: 1, latMin: 0, lonMin: solarLongitude + hourAngle, dx: 1, dy: 1)
    }

    @Test(arguments: [3600, 10800], [false, true])
    func sunsetRadiationLimit(dtSeconds: Int, direct: Bool) {
        let time = Timestamp(2022, 8, 17, 18, 36)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: dtSeconds)
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range, direct: direct).data[0]
        // Just above the horizon, even 30 W/m² implies an implausibly large clear-sky scale.
        var data: [Float] = [30]
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: nil,
            grid: grid, time: time, dtSeconds: dtSeconds, direct: direct)
        #expect(kt[0] == 1.1)
        #expect(abs(data[0] - 1.1 * Zensun.solarConstant * mean) < 0.01)
    }

    @Test(arguments: [false, true])
    func sunsetLimitWithAndWithoutHistory(direct: Bool) {
        let time = Timestamp(2022, 8, 17, 18, 45)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range, direct: direct).data[0]
        let limit = 1.1 * Zensun.solarConstant * mean
        if !direct { #expect(abs(limit - 70.20) < 0.02) }
        for previous: [Float]? in [nil, [4]] {
            var data: [Float] = [300]
            let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
                previous: previous.map { (time.add(-3600), $0) }, grid: grid, time: time, dtSeconds: 3600, direct: direct)
            #expect(abs(data[0] - limit) < 0.01)
            #expect(previous == nil ? kt[0].isNaN : kt[0] == 1.1)
        }
    }

    @Test(arguments: [(Float(2), Float(0.65)), (10, 1.1), (12.5, 1.351814), (15, 1.6)])
    func shortwaveLimitTransition(elevation: Float, expectedKt: Float) {
        let time = Timestamp(2022, 8, 17, 12)
        let grid = afternoonGrid(at: time, elevation: elevation)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
        let instant = Zensun.calculateRadiationInstant(grid: grid, timerange: range)[0]
        var data = [1.6 * Zensun.solarConstant * haurwitz(instant, at: time)]
        // At 2° the bounded observation and the previous KT each have half the weight.
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
            previous: (time.add(-3600), [0.2]), grid: grid, time: time, dtSeconds: 3600)
        #expect(abs(kt[0] - expectedKt) < 0.0001)
    }

    @Test func daytimeDirectBeamLimit() {
        // Above 15° the extraterrestrial ceiling still applies to direct radiation.
        let time = Timestamp(2022, 8, 17, 12)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
        let maximum = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range).data[0] * Zensun.solarConstant
        var beam: [Float] = [2000]
        let scale = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &beam, previous: nil,
            grid: grid, time: time, dtSeconds: 3600, direct: true)
        #expect(scale[0].isFinite)
        #expect(abs(beam[0] - maximum) < 0.001)
    }

    @Test(arguments: [false, true], [Float(40), 50])
    func instantToMeanRoundTrip(direct: Bool, watts: Float) async {
        let converter = InstantaneousSolarRadiationConverter<String>()
        for hour in [6, 17] {
            let time = Timestamp(2022, 8, 17, hour)
            let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
            let instant = Zensun.calculateInstantRadiation([watts], latitude: 47, longitude: 4.5, timerange: range, output: direct ? .direct : .shortwave)
            let model = await converter.convert(data: instant, variable: direct ? "direct" : "shortwave",
                member: 0, grid: grid, time: time, dtSeconds: 3600, direct: direct)
            var satellite = instant
            Zensun.instantaneousSolarRadiationToBackwardsAverages(timeOrientedData: &satellite,
                grid: grid, locationRange: 0..<1, timerange: range, sunDeclinationCutOffDegrees: 1,
                scanTimeDifferenceHours: [0], direct: direct)
            // Only the stronger morning beam exceeds the low-sun Meinel limit.
            let expected = direct && hour == 6 && watts == 50 ? Float(47.57) : watts
            #expect(abs(model[0] - expected) < 0.01)
            #expect(arraysEqual(satellite, [watts], accuracy: 0.001))
        }
    }

    @Test(arguments: [false, true])
    func satelliteScanAndMissingRetrieval(direct: Bool) {
        let range = TimerangeDt(start: Timestamp(2022, 8, 17, 6), nTime: 3, dtSeconds: 1800)
        // Independent one-second midpoint integration with a scan 10 minutes before the end.
        var expected = [Float]()
        var observations = [Float]()
        for time in range {
            let lat = 47 * Double.pi / 180
            let declination = Double(time.getSunDeclination()) * Double.pi / 180
            let hour = Double(time.hourWithFraction) + Double(time.getSunEquationOfTime()) - 12
            func flux(seconds: Double) -> Double {
                let angle = (15 * (hour + seconds / 3600) + 4.5) * Double.pi / 180
                let mu = sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(angle)
                guard mu > sin(Double.pi / 180) else { return 0 }
                return 800 * mu * (direct ? pow(0.7, pow(1 / mu, 0.678)) : exp(-0.057 / mu))
            }
            var sum = 0.0
            for i in 0..<1800 { sum += flux(seconds: -Double(i) - 0.5) }
            expected.append(Float(sum / 1800))
            observations.append(Float(flux(seconds: -600)))
        }
        observations[1] = .nan
        observations[2] = .nan
        Zensun.instantaneousSolarRadiationToBackwardsAverages(timeOrientedData: &observations,
            grid: grid, locationRange: 0..<1, timerange: range, sunDeclinationCutOffDegrees: 1,
            scanTimeDifferenceHours: [-1.0 / 6], direct: direct)
        #expect(arraysEqual(observations, [expected[0], expected[1], .nan], accuracy: 0.01))
    }

    @Test(arguments: [900, 3600, 10800])
    func downloaderHistorySeparatesFieldsAndMembers(dtSeconds: Int) async {
        let converter = InstantaneousSolarRadiationConverter<String>()
        let previousTime = Timestamp(2022, 8, 17, 16)
        let sunset = Timestamp(2022, 8, 17, 18).add(45 * 60)
        let instant = Zensun.calculateRadiationInstant(grid: grid,
            timerange: TimerangeDt(start: previousTime, nTime: 1, dtSeconds: 3600))[0]
        let fields: [(String, Int, Float)] = [("shortwave", 0, 0.6), ("diffuse", 0, 0.3), ("shortwave", 1, 0.15)]
        for (variable, member, kt) in fields {
            _ = await converter.convert(data: [kt * haurwitz(instant, at: previousTime) * Zensun.solarConstant], variable: variable,
                member: member, grid: grid, time: previousTime, dtSeconds: 3600)
        }
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1,
            timerange: TimerangeDt(start: sunset, nTime: 1, dtSeconds: dtSeconds)).data[0]
        for (variable, member, kt) in fields {
            // The last sample is 2h45m earlier, independently of the output averaging interval.
            let data = await converter.convert(data: [0], variable: variable, member: member,
                grid: grid, time: sunset, dtSeconds: dtSeconds)
            #expect(data[0] > 0)
            #expect(abs(data[0] - kt * Zensun.solarConstant * mean) < 0.001)
            if dtSeconds == 900 && variable == "shortwave" && member == 0 {
                #expect((data[0] * 100).rounded() / 100 == 2.06)
            }
            let missing = await converter.convert(data: [.nan], variable: variable, member: member,
                grid: grid, time: sunset.add(60), dtSeconds: dtSeconds)
            #expect(missing[0].isNaN)
            let afterMissing = await converter.convert(data: [0], variable: variable, member: member,
                grid: grid, time: sunset.add(120), dtSeconds: dtSeconds)
            #expect(afterMissing == [0])
        }
        let newRun = InstantaneousSolarRadiationConverter<String>()
        let unseeded = await newRun.convert(data: [0], variable: "shortwave", member: 0,
            grid: grid, time: sunset, dtSeconds: dtSeconds)
        #expect(unseeded == [0])
    }

    @Test(arguments: [900, 3600, 10800])
    func combinedGeometryMatchesSeparateCalculations(dtSeconds: Int) {
        // Include the date line and polar day/night in both hemispheres.
        let grid = RegularGrid(nx: 37, ny: 17, latMin: -80, lonMin: -180, dx: 10, dy: 10)
        for time in [Timestamp(2022, 3, 20), Timestamp(2022, 6, 21, 12),
                     Timestamp(2022, 9, 22, 18), Timestamp(2022, 12, 21, 6)] {
            let range = TimerangeDt(start: time, nTime: 1, dtSeconds: dtSeconds)
            let instant = Zensun.calculateRadiationInstant(grid: grid, timerange: range)
            let averaged = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<grid.count, timerange: range).data
            let radius = time.getSunRadius()
            var data = instant.map { haurwitz($0, at: time) * Zensun.solarConstant * 0.6 }
            data[0] = .nan
            let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
                previous: (time.add(-dtSeconds), [Float](repeating: 0.2, count: grid.count)),
                grid: grid, time: time, dtSeconds: dtSeconds)
            #expect(data[0].isNaN && kt[0].isNaN)
            for i in 1..<grid.count {
                let mean = max(averaged[i], 0)
                if mean == 0 {
                    #expect(data[i] == 0 && kt[i].isNaN)
                    continue
                }
                let elevation = asin(min(instant[i] * radius * radius, 1)).radiansToDegrees
                let expectedKt: Float = 0.2 + min(max((elevation - 1) / 2, 0), 1) * 0.4
                #expect(abs(kt[i] - expectedKt) < 0.0001)
                #expect(abs(data[i] - expectedKt * Zensun.solarConstant * mean) < 0.02)
            }
        }
    }

    @Test(arguments: [900, 3600])
    func sunsetAndLowSun(dtSeconds: Int) throws {
        let day = TimerangeDt(start: Timestamp(2022, 8, 17), nTime: 1440, dtSeconds: 60)
        let times = Array(day)
        let sun = Zensun.calculateRadiationInstant(grid: grid, timerange: day)
        // Find sunset and the last sunlit minute, below the elevation cutoff.
        let sunset = try #require((720..<1440).first { sun[$0] <= 0 })
        let lowSun = sunset - 1
        #expect(sun[lowSun] > 0 && sun[lowSun] * Zensun.solarConstant < 5)
        #expect(lowSun == 1124 && sunset == 1125) // 18:44 and 18:45 UTC
        let expectedRadiation: [Float] = dtSeconds == 900 ? [2.66, 2.06] : [39.92, 38.29]
        for (index, watts) in zip([lowSun, sunset], expectedRadiation) {
            let previous: [Float] = [0.6]
            let range = TimerangeDt(start: times[index], nTime: 1, dtSeconds: dtSeconds)
            let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range).data[0]
            #expect(mean > 0)
            // Low sun and sunset use only cached KT.
            let expectedKt: Float = 0.6
            var data: [Float] = [max(sun[index], 0) * 0.4 * Zensun.solarConstant]
            let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: (times[index].add(-dtSeconds), previous), grid: grid, time: times[index], dtSeconds: dtSeconds)
            #expect(abs(data[0] - expectedKt * Zensun.solarConstant * mean) < 0.001)
            #expect(abs(kt[0] - expectedKt) < 0.0001)
            #expect((kt[0] * 10000).rounded() / 10000 == 0.6)
            #expect((data[0] * 100).rounded() / 100 == watts)

            for missingPrevious: [Float]? in [nil, [.nan], [0]] {
                var data: [Float] = [0]
                _ = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: missingPrevious.map { (times[index].add(-dtSeconds), $0) }, grid: grid, time: times[index], dtSeconds: dtSeconds)
                #expect(data[0] == 0)
            }
            var missing: [Float] = [.nan]
            _ = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &missing, previous: (times[index].add(-dtSeconds), previous), grid: grid, time: times[index], dtSeconds: dtSeconds)
            #expect(missing[0].isNaN)
        }
    }

    @Test(arguments: [3600, 10800])
    func irregularPreviousTimestamp(dtSeconds: Int) {
        let previousTime = Timestamp(2022, 8, 17, 16)
        let time = Timestamp(2022, 8, 17, 19)
        let previousSun = Zensun.calculateRadiationInstant(grid: grid,
            timerange: TimerangeDt(start: previousTime, nTime: 1, dtSeconds: 3600))[0]
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: dtSeconds)
        #expect(Zensun.calculateRadiationInstant(grid: grid, timerange: range)[0] < 0)
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range).data[0]
        #expect(mean > 0)
        var previousData = [0.6 * Zensun.solarConstant * haurwitz(previousSun, at: previousTime)]
        let previousKt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &previousData,
            previous: nil, grid: grid, time: previousTime, dtSeconds: 3600)
        var data: [Float] = [0]
        // A three-hour sample gap supports either a one-hour or three-hour output average.
        // The previous KT must always use the actual 16:00 timestamp.
        _ = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
            previous: (previousTime, previousKt),
            grid: grid, time: time, dtSeconds: dtSeconds)
        #expect(abs(data[0] - 0.6 * Zensun.solarConstant * mean) < 0.001)
        let expectedRadiation: Float = dtSeconds == 3600 ? 17.98 : 137.48
        #expect((data[0] * 100).rounded() / 100 == expectedRadiation)
        #expect((previousKt[0] * 10000).rounded() / 10000 == 0.6)
    }

    @Test func cachedKtSurvivesLowSunAndClearsAtNight() {
        var previous: (time: Timestamp, clearnessIndex: [Float])?
        let expectedRadiation: [Float] = [131.56, 38.29, 17.98, 0]
        for (time, watts) in zip([Timestamp(2022, 8, 17, 18), Timestamp(2022, 8, 17, 18, 45),
                                 Timestamp(2022, 8, 17, 19), Timestamp(2022, 8, 17, 20)], expectedRadiation) {
            let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
            let sun = Zensun.calculateRadiationInstant(grid: grid, timerange: range)[0]
            var data = [haurwitz(sun, at: time) * 0.6 * Zensun.solarConstant]
            let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
                previous: previous, grid: grid, time: time, dtSeconds: 3600)
            if time == Timestamp(2022, 8, 17, 20) {
                #expect(data[0] == 0 && kt[0].isNaN)
            } else {
                #expect(data[0] > 0 && abs(kt[0] - 0.6) < 0.0001)
                #expect((kt[0] * 10000).rounded() / 10000 == 0.6)
            }
            #expect((data[0] * 100).rounded() / 100 == watts)
            previous = (time, kt)
        }
        var missing: [Float] = [.nan]
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &missing,
            previous: nil, grid: grid, time: Timestamp(2022, 8, 18, 12), dtSeconds: 3600)
        #expect(missing[0].isNaN && kt[0].isNaN)
    }

    // Fixed reference values supplement the formula checks below. Round radiation to
    // 0.01 W/m² and KT to four decimals to tolerate platform-specific floating-point noise.
    @Test(arguments: [
        (Float(-0.01), Float(0.2), Float(22.75)),
        (0, 0.2, 22.79),
        (0.01, 0.2, 22.82),
        (0.99, 0.2, 26.58),
        (1, 0.2, 26.62),
        (1.01, 0.203, 27.06),
        (2, 0.5, 76.77),
        (3, 0.8, 139.69),
        (4, 0.8, 156.83),
        (4.99, 0.8, 173.96),
        (5, 0.8, 174.14),
        (5.01, 0.8, 174.31)
    ])
    func blendsFromThreeToOneDegrees(elevation: Float, expectedKt: Float, expectedRadiation: Float) {
        let time = Timestamp(2022, 8, 17, 12)
        // Position an equatorial grid point at the requested afternoon solar elevation.
        let grid = afternoonGrid(at: time, elevation: elevation)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
        let instant = Zensun.calculateRadiationInstant(grid: grid, timerange: range)[0]
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range).data[0]
        #expect(mean > 0)
        var data = [haurwitz(instant, at: time) * Zensun.solarConstant * 0.8]
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data,
            previous: (time.add(-3600), [0.2]), grid: grid, time: time, dtSeconds: 3600)
        // 1° -> cached KT, 2° -> equal weights, 3° -> current KT.
        let expected: Float = 0.2 + min(max((elevation - 1) / 2, 0), 1) * 0.6
        #expect(abs(kt[0] - expected) < 0.0001)
        #expect((kt[0] * 10000).rounded() / 10000 == expectedKt)
        #expect((data[0] * 100).rounded() / 100 == expectedRadiation)
        #expect(abs(data[0] - expected * Zensun.solarConstant * mean) < 0.01)
    }

    @Test func daytimeUsesCurrentSample() {
        let time = Timestamp(2022, 8, 17, 12)
        let range = TimerangeDt(start: time, nTime: 1, dtSeconds: 3600)
        let instant = Zensun.calculateRadiationInstant(grid: grid, timerange: range)[0]
        let mean = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: range).data[0]
        var data = [0.4 * Zensun.solarConstant * haurwitz(instant, at: time)]
        let kt = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: (time.add(-3600), [1000]), grid: grid, time: time, dtSeconds: 3600)
        #expect(abs(data[0] - 0.4 * Zensun.solarConstant * mean) < 0.001)
        #expect((kt[0] * 10000).rounded() / 10000 == 0.4)
        #expect((data[0] * 100).rounded() / 100 == 412.99)
    }

    @Test func nightAndMissingHistory() {
        for time in [Timestamp(2022, 8, 17, 3), Timestamp(2022, 8, 17, 23)] {
            var data: [Float] = [2]
            _ = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: (time.add(-3600), [500]), grid: grid, time: time, dtSeconds: 3600)
            #expect(data[0] == 0)
        }
        // Sunrise stays finite even with a zero cached KT.
        let day = TimerangeDt(start: Timestamp(2022, 8, 17), nTime: 1440, dtSeconds: 60)
        let sun = Zensun.calculateRadiationInstant(grid: grid, timerange: day)
        let times = Array(day)
        let index = sun.firstIndex { $0 > 0 }!
        var data: [Float] = [1]
        _ = Zensun.instantaneousSolarRadiationToBackwardsAverage(data: &data, previous: (times[index].add(-900), [0]), grid: grid, time: times[index], dtSeconds: 900)
        #expect(data[0].isFinite && data[0] >= 0 && data[0] <= 1)
        #expect(data[0] == 0)
    }
}
