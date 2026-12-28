import Foundation
@testable import App
import Testing

@Suite struct ZensunTests {
    /// Clear sky radiation approximation
    @Test func inlineSolarInterpolationMatchesBulkClearSky() {
        let grid = GoesDomain.fixedGrid
        let locations = [2712 * 5424 + 2600, 2712 * 5424 + 2800, 3200 * 5424 + 2712]
        let time = TimerangeDt(start: Timestamp(2026, 11, 3, 15), nTime: 24, dtSeconds: 600)
        let factors = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: locations, timerange: time)
        // Constant clearness factors must reproduce the bulk integral at missing
        // timestamps, including when the per-location cache is shared by members.
        var expected = [Float]()
        var input = [Float]()
        for location in locations.indices {
            for member in 0..<2 {
                for t in 0..<time.count {
                    let value = factors[location, t] * Float(400 + member * 100)
                    expected.append(value)
                    input.append(t > 0 && t < time.count - 1 && t % 3 == 1 ? .nan : value)
                }
            }
        }
        input.interpolateInplaceSolarSatellite(time: time, grid: grid, locationRange: locations)
        for (actual, reference) in zip(input, expected) {
            #expect(abs(actual - reference) < 0.001)
        }
    }

    @Test func clearSkyRadiationTest() {
        let time1h = TimerangeDt(start: Timestamp(2022, 8, 17, 1), nTime: 24, dtSeconds: 3600)
        let time3h = TimerangeDt(start: Timestamp(2022, 8, 17, 3), nTime: 24/3, dtSeconds: 3*3600)
        let time15m = TimerangeDt(start: Timestamp(2022, 8, 17, 0, 15), nTime: 24*4, dtSeconds: 3600/4)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 47, lonMin: 4.5, dx: 1, dy: 1)
        
        let clearsky15min = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time15m).data.map{1098 * $0}
        
        #expect(arraysEqual(clearsky15min, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.8888949, 24.169424, 62.123974, 104.62052, 148.83984, 193.75536, 238.82538, 283.6846, 328.04675, 371.66437, 414.31506, 455.791, 495.89835, 534.45245, 571.27936, 606.21436, 639.1024, 669.7985, 698.16736, 724.08527, 747.43854, 768.1251, 786.05505, 801.1505, 813.3451, 822.5862, 828.8332, 832.05884, 832.24896, 829.40234, 823.53094, 814.66003, 802.82733, 788.0845, 770.495, 750.1344, 727.0912, 701.4656, 673.36865, 642.923, 610.2622, 575.52924, 538.87787, 500.47144, 460.48257, 419.094, 376.49927, 332.90344, 288.5278, 243.61626, 198.45102, 153.38725, 108.94294, 66.07627, 27.317997, 2.7596323, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]))
        
        let clearsky1h = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time1h).data.map{1098 * $0}
        
        #expect(arraysEqual(clearsky1h, [0.0, 0.0, 0.0, 0.0, 0.47222197, 84.87222, 261.0263, 434.3688, 587.71625, 709.8281, 792.1245, 828.8859, 817.5562, 758.89844, 656.9471, 518.77704, 354.18735, 176.0258, 24.053576, 0.0, 0.0, 0.0, 0.0, 0.0]))
        
        let averaged = clearsky15min.mean(by: 4)
        #expect(arraysEqual(averaged, clearsky1h, accuracy: 1))
        
        let clearsky3h = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time3h).data.map{1098 * $0}
        #expect(arraysEqual(clearsky3h, [0.0, 28.426155, 427.56738, 776.82776, 744.33136, 349.47205, 7.9511237, 0.0]))
        let averaged3h = clearsky15min.mean(by: 4*3)
        #expect(arraysEqual(averaged3h, clearsky3h, accuracy: 1))
    }
    
    @Test func isDaylightTime() {
        let time = TimerangeDt(start: Timestamp(2023, 04, 06), nTime: 48, dtSeconds: 3600)
        let isDay = Zensun.calculateIsDay(timeRange: time, lat: 52.52, lon: 13.42)
        #expect(isDay == [0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    }

    @Test func isDayBeforeUnixEpoch() {
        let time = TimerangeDt(start: Timestamp(1969, 3, 20), nTime: 5, dtSeconds: 21600)
        #expect(Timestamp(1969, 3, 20, 12).secondsSinceMidnight == 43200)
        #expect(Zensun.calculateIsDay(timeRange: time, lat: 0, lon: 0) == [0, 0, 1, 1, 0])
    }

    @Test func isDayAtDateLine() {
        // On May 26 at 68°N, 180°E, sunrise is at 00:26 and sunset at 23:53 UTC+12.
        let rise = TimerangeDt(start: Timestamp(2026, 5, 25, 12, 20), nTime: 4, dtSeconds: 300)
        // The next local date is polar day. At midnight the sun is back above -0.83333°.
        let set = TimerangeDt(start: Timestamp(2026, 5, 26, 11, 44), nTime: 5, dtSeconds: 240)
        for longitude: Float in [180, -180] {
            #expect(Zensun.calculateIsDay(timeRange: rise, lat: 68, lon: longitude) == [0, 0, 1, 1])
            #expect(Zensun.calculateIsDay(timeRange: set, lat: 68, lon: longitude) == [1, 1, 1, 0, 1])
        }
    }

    struct SunReference: Sendable {
        let name: String
        let latitude: Float
        let longitude: Float
        let utcOffsetSeconds: Int
        let date: (year: Int, month: Int, day: Int)
        let sunrise: (hour: Int, minute: Int, second: Int)
        let sunset: (hour: Int, minute: Int, second: Int)
        /// Close to the poles a day can start before local midnight or end after it
        private(set) var riseDayOffset: Int = 0
        private(set) var setDayOffset: Int = 0

        /// Local midnight of `date` expressed in UTC
        var localMidnight: Timestamp {
            Timestamp(date.year, date.month, date.day).add(-utcOffsetSeconds)
        }

        var expectedRise: Timestamp {
            Timestamp(date.year, date.month, date.day, sunrise.hour, sunrise.minute, sunrise.second).add(days: riseDayOffset).add(-utcOffsetSeconds)
        }

        var expectedSet: Timestamp {
            Timestamp(date.year, date.month, date.day, sunset.hour, sunset.minute, sunset.second).add(days: setDayOffset).add(-utcOffsetSeconds)
        }
    }

    /// Date line crossings, extreme and fractional time zone offsets, equinoxes, solstices and high latitudes.
    /// Generated with Skyfield using the JPL DE440s ephemeris.
    static let sunReferences: [SunReference] = [
        .init(name: "Los Angeles", latitude: 34.05223, longitude: -118.24368, utcOffsetSeconds: -25200, date: (2021, 11, 6), sunrise: (7, 17, 30), sunset: (17, 55, 20)),
        .init(name: "Vancouver", latitude: 49.25, longitude: -123.12, utcOffsetSeconds: -25200, date: (2021, 11, 6), sunrise: (8, 9, 8), sunset: (17, 42, 29)),
        .init(name: "Chatham Islands", latitude: -44.0, longitude: -176.5833, utcOffsetSeconds: 45900, date: (2024, 6, 12), sunrise: (8, 3, 15), sunset: (16, 59, 3)),
        .init(name: "Chatham Islands", latitude: -44.0, longitude: -176.5833, utcOffsetSeconds: 45900, date: (2024, 6, 13), sunrise: (8, 3, 45), sunset: (16, 58, 59)),
        .init(name: "Kiritimati", latitude: 1.87, longitude: -157.43, utcOffsetSeconds: 50400, date: (2024, 6, 12), sunrise: (6, 22, 43), sunset: (18, 36, 27)),
        .init(name: "Apia Samoa", latitude: -13.83, longitude: -171.77, utcOffsetSeconds: 46800, date: (2024, 6, 12), sunrise: (6, 47, 20), sunset: (18, 6, 32)),
        .init(name: "Nukualofa Tonga", latitude: -21.13, longitude: -175.2, utcOffsetSeconds: 46800, date: (2024, 6, 12), sunrise: (7, 14, 45), sunset: (18, 6, 32)),
        .init(name: "Attu Aleutians", latitude: 52.88, longitude: 173.18, utcOffsetSeconds: -32400, date: (2024, 6, 12), sunrise: (7, 1, 55), sunset: (23, 53, 7)),
        .init(name: "Marquesas UTC-9:30", latitude: -9.78, longitude: -139.03, utcOffsetSeconds: -34200, date: (2024, 6, 12), sunrise: (5, 59, 24), sunset: (17, 32, 56)),
        .init(name: "Kathmandu UTC+5:45", latitude: 27.72, longitude: 85.32, utcOffsetSeconds: 20700, date: (2024, 6, 12), sunrise: (5, 7, 25), sunset: (18, 59, 58)),
        .init(name: "Delhi UTC+5:30", latitude: 28.61, longitude: 77.21, utcOffsetSeconds: 19800, date: (2024, 6, 12), sunrise: (5, 22, 48), sunset: (19, 19, 29)),
        .init(name: "Kashgar", latitude: 39.47, longitude: 75.99, utcOffsetSeconds: 28800, date: (2024, 6, 12), sunrise: (7, 28, 21), sunset: (22, 23, 45)),
        .init(name: "Vigo", latitude: 42.24, longitude: -8.72, utcOffsetSeconds: 7200, date: (2024, 6, 12), sunrise: (6, 57, 57), sunset: (22, 11, 57)),
        .init(name: "Berlin", latitude: 52.52, longitude: 13.42, utcOffsetSeconds: 7200, date: (2023, 4, 6), sunrise: (6, 29, 59), sunset: (19, 48, 44)),
        .init(name: "Quito equinox", latitude: -0.18, longitude: -78.47, utcOffsetSeconds: -18000, date: (2024, 3, 20), sunrise: (6, 17, 52), sunset: (18, 24, 22)),
        .init(name: "Singapore equinox", latitude: 1.35, longitude: 103.82, utcOffsetSeconds: 28800, date: (2024, 9, 23), sunrise: (6, 53, 46), sunset: (19, 0, 11)),
        .init(name: "Sydney solstice", latitude: -33.87, longitude: 151.21, utcOffsetSeconds: 39600, date: (2023, 12, 21), sunrise: (5, 40, 31), sunset: (20, 5, 16)),
        .init(name: "Ushuaia winter solstice", latitude: -54.8, longitude: -68.3, utcOffsetSeconds: -10800, date: (2024, 6, 21), sunrise: (9, 58, 56), sunset: (17, 11, 24)),
        .init(name: "Reykjavik", latitude: 64.15, longitude: -21.94, utcOffsetSeconds: 0, date: (2024, 6, 12), sunrise: (3, 0, 5), sunset: (23, 56, 40)),
        .init(name: "Nome", latitude: 64.5, longitude: -165.4, utcOffsetSeconds: -28800, date: (2024, 6, 12), sunrise: (4, 24, 34), sunset: (1, 40, 9), setDayOffset: 1),
        .init(name: "Anchorage equinox", latitude: 61.22, longitude: -149.9, utcOffsetSeconds: -28800, date: (2024, 3, 20), sunrise: (7, 58, 24), sunset: (20, 16, 37)),
        .init(name: "Oslo equinox", latitude: 59.91, longitude: 10.75, utcOffsetSeconds: 7200, date: (2024, 3, 20), sunrise: (7, 17, 30), sunset: (19, 32, 30)),
        .init(name: "Helsinki equinox", latitude: 60.17, longitude: 24.94, utcOffsetSeconds: 10800, date: (2024, 9, 23), sunrise: (7, 7, 35), sunset: (19, 15, 55)),
        .init(name: "Tromso", latitude: 69.65, longitude: 18.96, utcOffsetSeconds: 7200, date: (2024, 8, 15), sunrise: (3, 47, 5), sunset: (21, 46, 13)),
        .init(name: "Fairbanks", latitude: 64.84, longitude: -147.72, utcOffsetSeconds: -28800, date: (2024, 4, 15), sunrise: (6, 13, 11), sunset: (21, 30, 23))
    ]

    @Test(arguments: sunReferences) func sunRiseSetReference(reference: SunReference) {
        let time = reference.localMidnight ..< reference.localMidnight.add(86400)
        let times = Zensun.calculateSunRiseSet(timeRange: time, lat: reference.latitude, lon: reference.longitude, utcOffsetSeconds: reference.utcOffsetSeconds)

        let riseError = times.rise[0].timeIntervalSince1970 - reference.expectedRise.timeIntervalSince1970
        let setError = times.set[0].timeIntervalSince1970 - reference.expectedSet.timeIntervalSince1970
        /// Output truncates seconds, so allow errors of up to 30s
        #expect(abs(riseError) <= 30, "\(reference.name) sunrise off by \(riseError) seconds")
        #expect(abs(setError) <= 30, "\(reference.name) sunset off by \(setError) seconds")
    }

    @Test func sunRiseSetPolar() {
        // https://www.timeanddate.com/sun/usa/los-angeles?month=11&year=2021
        let utcOffsetSeconds = -25200
       // let currentTime = Timestamp(1636199223) // UTC 2021-11-06T11:47:03+00:00
        let time = Timestamp(1636182000) ..< Timestamp(1636268400)

        let times = Zensun.calculateSunRiseSet(timeRange: time, lat: 85.05223, lon: -118.24368, utcOffsetSeconds: utcOffsetSeconds)
        #expect(times.rise[0] == Timestamp(1636182000))
        #expect(times.set[0] == Timestamp(1636182000))
        let sunset = times.set.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm
        let sunrise = times.rise.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm
        #expect(sunrise[0] == "2021-11-06T00:00") // polar night -> 0h length // polar night -> 0h length
        #expect(sunset[0] == "2021-11-06T00:00") // //

        let times2 = Zensun.calculateSunRiseSet(timeRange: time, lat: -85.05223, lon: -118.24368, utcOffsetSeconds: utcOffsetSeconds)
        #expect(times2.rise[0] == Timestamp(1636182000))
        #expect(times2.set[0] == Timestamp(1636268400))
        let sunset2 = times2.set.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm
        let sunrise2 = times2.rise.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm
        #expect(sunrise2[0] == "2021-11-06T00:00") // polar day -> 24h length // polar day -> 24h length
        #expect(sunset2[0] == "2021-11-07T00:00") // //
    }

    /// Sunrise/set must be labelled with the correct local day, see #847
    @Test func sunRiseSetChathamIslandsFormatted() {
        // Chatham Islands use UTC+12:45, although -176.58° longitude corresponds to solar time UTC-11:47
        let utcOffsetSeconds = 12 * 3600 + 45 * 60
        // Local midnight 2024-06-12T00:00+12:45 and 2024-06-13T00:00+12:45 expressed in UTC
        let time = Timestamp(2024, 6, 11, 11, 15) ..< Timestamp(2024, 6, 13, 11, 15)

        let times = Zensun.calculateSunRiseSet(timeRange: time, lat: -44, lon: -176.5833, utcOffsetSeconds: utcOffsetSeconds)
        let sunrise = times.rise.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm
        let sunset = times.set.map({ $0.add(utcOffsetSeconds) }).iso8601_YYYYMMddHHmm

        #expect(sunrise[0] == "2024-06-12T08:03")
        #expect(sunrise[1] == "2024-06-13T08:03")
        // Sunset 16:59:03 and 16:58:59 are within seconds of a minute boundary, so only assert the date
        #expect(sunset[0].hasPrefix("2024-06-12T"))
        #expect(sunset[1].hasPrefix("2024-06-13T"))
    }

    @Test func sunRiseSetDateLineEquivalence() {
        /// longitude -180 and +180 are the same meridian, but take different paths through the day offset.
        for utcOffsetSeconds in [0, 12 * 3600, -12 * 3600, 14 * 3600] {
            let midnight = Timestamp(2024, 6, 12).add(-utcOffsetSeconds)
            let time = midnight ..< midnight.add(2 * 86400)
            let west = Zensun.calculateSunRiseSet(timeRange: time, lat: 20, lon: -180, utcOffsetSeconds: utcOffsetSeconds)
            let east = Zensun.calculateSunRiseSet(timeRange: time, lat: 20, lon: 180, utcOffsetSeconds: utcOffsetSeconds)
            for i in west.rise.indices {
                let riseDelta = west.rise[i].timeIntervalSince1970 - east.rise[i].timeIntervalSince1970
                let setDelta = west.set[i].timeIntervalSince1970 - east.set[i].timeIntervalSince1970
                #expect(abs(riseDelta) <= 2, "sunrise differs by \(riseDelta)s for ±180° at offset \(utcOffsetSeconds)")
                #expect(abs(setDelta) <= 2, "sunset differs by \(setDelta)s for ±180° at offset \(utcOffsetSeconds)")
            }
        }
    }

    @Test func sunRiseSetPolarTransitionContinuity() {
        for lat in [Float(66), 66.5, 67, 68, 70, -66, -66.5, -67, -68, -70] {
            for (year, month, day) in [(2024, 3, 15), (2024, 6, 15), (2024, 9, 15), (2024, 12, 15)] {
                let midnight = Timestamp(year, month, day)
                let time = midnight ..< midnight.add(40 * 86400)
                let times = Zensun.calculateSunRiseSet(timeRange: time, lat: lat, lon: 25, utcOffsetSeconds: 0)
                for i in times.rise.indices {
                    #expect(times.set[i] >= times.rise[i], "sunset before sunrise at lat \(lat) day \(i) of \(year)-\(month)-\(day)")
                    let length = times.set[i].timeIntervalSince1970 - times.rise[i].timeIntervalSince1970
                    #expect(length >= 0 && length <= 86400, "day length \(length)s out of range at lat \(lat) day \(i)")
                }
            }
        }
    }

    @Test func extraTerrestrialRadiation() {
        // january 3rd sun is closest to earth
        #expect(Zensun.extraTerrestrialRadiationBackwards(latitude: -23.5, longitude: 0, timerange: TimerangeDt(start: Timestamp(2020, 12, 26, 12), nTime: 1, dtSeconds: 3600))[0] == 1400.073)
        // on july 4th the sun is the farthest away from earth
        #expect(Zensun.extraTerrestrialRadiationBackwards(latitude: 23.5, longitude: 0, timerange: TimerangeDt(start: Timestamp(2020, 6, 26, 12), nTime: 1, dtSeconds: 3600))[0] == 1308.9365)
    }

    /*func testZenith() {
        let z2 = SolarPositionAlgorithm.zenith(lat: 23.5, lon: 2, time: Timestamp(1636211364))
        let z = Zensun.calculateZenithInstant(lat: 23.5, lon: 2, time: Timestamp(1636211364))

        #expect(z == z2)
        // 65.556435 vs 65.53193
    }*/

    @Test func sunRadius() {
        #expect(Timestamp(2009, 12, 31).getSunRadius() == 0.9833197)
        #expect(Timestamp(2010, 1, 2).getSunRadius() == 0.9832899)
        #expect(Timestamp(2010, 1, 3).getSunRadius() == 0.98328245)
        #expect(Timestamp(2010, 1, 4).getSunRadius() == 0.98328) // NASA 0.983297
        #expect(Timestamp(2010, 1, 5).getSunRadius() == 0.98328245)
        #expect(Timestamp(2010, 1, 6).getSunRadius() == 0.9832899)
        #expect(Timestamp(2010, 7, 4).getSunRadius() == 1.0167135) // NASA 1.016705
        #expect(Zensun.solarConstant * powf(0.9832855, 2) == 1322.3612) // should 1321
        #expect(Zensun.solarConstant * powf(1.0167282, 2) == 1413.8408) // should 1412
    }

    @Test func daylightDuration() {
        // https://www.timeanddate.com/sun/usa/los-angeles?month=11&year=2021
        // should be length 10:46:48 -> 10.78
        let duration = Zensun.calculateDaylightDuration(utcMidnight: Timestamp(2021, 11, 01) ..< Timestamp(2021, 11, 02), lat: 34.05223, lon: -118.24368)
        #expect((duration[0] / 3600).isApproximatelyEqual(to: 10.78, absoluteTolerance: 0.002))

        // https://www.timeanddate.com/sun/@3027582?month=1&year=2021
        // should be 9:04:53 -> 9.08138888889
        let duration2 = Zensun.calculateDaylightDuration(utcMidnight: Timestamp(2021, 1, 01) ..< Timestamp(2021, 1, 02), lat: 43, lon: 2)
        #expect((duration2[0] / 3600).isApproximatelyEqual(to: 9.0787735, absoluteTolerance: 0.002))
    }

    @Test func zensunDate() {
        // https://en.wikipedia.org/wiki/June_solstice
        #expect(Timestamp(2018, 03, 20, 16, 15).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2018, 06, 21, 10, 07).getSunDeclination() - 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect(Timestamp(2018, 09, 23, 01, 54).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2018, 12, 21, 22, 22).getSunDeclination() + 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))

        #expect(Timestamp(2019, 03, 20, 21, 58).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2019, 06, 21, 15, 54).getSunDeclination() - 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect(Timestamp(2019, 09, 23, 07, 50).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2019, 12, 22, 04, 19).getSunDeclination() + 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))

        #expect(Timestamp(2020, 03, 20, 03, 50).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2020, 06, 20, 21, 43).getSunDeclination() - 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect(Timestamp(2020, 09, 22, 13, 31).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2020, 12, 21, 10, 03).getSunDeclination() + 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))

        #expect(Timestamp(2021, 03, 20, 09, 37).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2021, 06, 21, 03, 32).getSunDeclination() - 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect(Timestamp(2021, 09, 22, 19, 21).getSunDeclination().isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))
        #expect((Timestamp(2021, 12, 21, 15, 59).getSunDeclination() + 23.44).isApproximatelyEqual(to: 0, absoluteTolerance: 0.02))

        #expect(Timestamp(2023, 3, 20, 12, 25).getSunDeclination().isApproximatelyEqual(to: -0.1483404, absoluteTolerance: 0.01))

        // reference https://gml.noaa.gov/grad/solcalc/azel.html
        let p = Timestamp(2022, 1, 1, 12).getSunDeclination()
        let e = Timestamp(2022, 1, 1, 12).getSunEquationOfTime()
        #expect(p.isApproximatelyEqual(to: -22.977999, absoluteTolerance: 0.02))
        #expect((e * 60).isApproximatelyEqual(to: -3.5339856, absoluteTolerance: 0.05))

        let p2 = Timestamp(2024, 1, 1, 12).getSunDeclination()
        let e2 = Timestamp(2024, 1, 1, 12).getSunEquationOfTime()
        #expect(p2.isApproximatelyEqual(to: -23.018219, absoluteTolerance: 0.02))
        #expect((e2 * 60).isApproximatelyEqual(to: -3.3114738, absoluteTolerance: 0.05))

        let p3 = Timestamp(2022, 7, 1, 12).getSunDeclination()
        let e3 = Timestamp(2022, 7, 1, 12).getSunEquationOfTime()
        #expect(p3.isApproximatelyEqual(to: 23.08617, absoluteTolerance: 0.001))
        #expect((e3 * 60).isApproximatelyEqual(to: -3.9086208, absoluteTolerance: 0.02))
    }

    @Test func solarInterpolationMalaga() {
        let hourly = TimerangeDt(start: Timestamp(2026, 12, 15), nTime: 72, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 12, 14, 23, 15), nTime: 288, dtSeconds: 900)
        let shortwave: [Float] = [0, 0, 0, 0, 0, 0, 0, 0, 15, 135, 289, 408, 483, 499, 447, 277, 131, 36, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 13, 126, 269, 365, 404, 394, 390, 291, 133, 36, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 143, 301, 417, 437, 299, 227, 156, 89, 22, 0, 0, 0, 0, 0, 0]
        let direct: [Float] = [0, 0, 0, 0, 0, 0, 0, 0, 5, 81, 213, 316, 390, 408, 349, 112, 9, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 73, 180, 233, 241, 219, 226, 126, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7, 102, 244, 343, 273, 66, 15, 3, 3, 0, 0, 0, 0, 0, 0, 0]
        for isDirect in [false, true] {
            let input = isDirect ? direct : shortwave
            let type: ReaderInterpolation = isDirect ? .solar_direct_backwards_averaged : .solar_backwards_averaged
            let values = input.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 36.499405, longitude: -4.8525114, scalefactor: 1)
            // At 14:00 UTC on Dec 15 the old hourly rescaling produced a
            // 105 W/m² direct drop in one step, followed by only 46 W/m².
            let afternoon: [Float] = isDirect
                ? [401.0, 390.0, 370.0, 326.0, 263.0, 196.0, 136.0, 92.0, 58.0]
                : [492.0, 481.0, 463.0, 432.0, 391.0, 345.0, 299.0, 258.0, 217.0]
            #expect(arraysEqual(Array(values[55..<64]), afternoon, accuracy: 0.01))
            #expect(values.allSatisfy { $0 >= 0 })
            if isDirect {
                let dni = Zensun.calculateBackwardsDNI(directRadiation: values, latitude: 36.499405, longitude: -4.8525114, timerange: fine)
                #expect(arraysEqual(Array(dni[34..<40]), [21.479042, 162.14703, 298.345, 407.15698, 487.96027, 553.241], accuracy: 0.01))
            }
        }
    }

    /// Berlin direct_radiation in W/m² on 2026-06-26, grouped by hour starting at 00:00 (UTC+1).
    private static let berlinDirect15min: [Float] = [
        0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0,
        0, 1, 4, 11,   24, 39, 59, 83,   110, 137, 167, 199,   232, 266, 300, 335,
        370, 403, 437, 470,   501, 530, 558, 585,   609, 634, 654, 672,   688, 701, 712, 721,
        727, 729, 729, 726,   721, 712, 702, 688,   672, 653, 632, 609,   584, 559, 532, 503,
        474, 443, 411, 377,   343, 309, 275, 239,   205, 173, 141, 110,   82, 59, 37, 19,
        7, 2, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0
    ]

    /// Berlin shortwave_radiation in W/m² on the same quarter-hour grid.
    private static let berlinShortwave15min: [Float] = [
        0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0,
        2, 12, 27, 45,   68, 93, 122, 154,   188, 222, 258, 295,   333, 371, 409, 448,
        486, 522, 558, 593,   626, 656, 686, 714,   739, 765, 786, 804,   820, 833, 843, 852,
        857, 858, 857, 853,   847, 837, 826, 810,   793, 772, 749, 724,   697, 669, 640, 609,
        577, 543, 508, 471,   434, 397, 359, 320,   282, 245, 208, 172,   138, 108, 79, 52,
        31, 15, 3, 0,   0, 0, 0, 0,   0, 0, 0, 0,   0, 0, 0, 0
    ]

    @Test func berlinDirectRadiationRoundTrip() {
        let means = checkBerlinRoundTrip(Self.berlinDirect15min, type: IconSurfaceVariable.direct_radiation.interpolation,
                                        maxError: 3, maxMeanError: 0.4)
        #expect(arraysEqual(means, [
            0, 0, 0, 0, 10, 72.75, 183.75, 317.75, 452.75, 570.5, 662, 715.25,
            726.25, 693.5, 619.5, 517, 393.5, 257, 126.5, 30.5, 0.5, 0, 0, 0
        ]))
    }

    @Test func berlinShortwaveRadiationRoundTrip() {
        let means = checkBerlinRoundTrip(Self.berlinShortwave15min, type: DwdIconEpsGlobalVariable.shortwave_radiation.interpolation,
                                        maxError: 7, maxMeanError: 0.85)
        #expect(arraysEqual(means, [
            0, 0, 0, 0.5, 38, 139.25, 277, 428.5, 574.75, 698.75, 793.75, 846.25,
            853.75, 816.5, 735.5, 623.75, 489, 339.5, 190.75, 67.5, 4.5, 0, 0, 0
        ]))
        // The hourly and quarter-hour exports are independently rounded to whole W/m².
        #expect(arraysEqual(means, [
            0, 0, 0, 0, 38, 139, 277, 429, 575, 699, 794, 846,
            853, 816, 736, 624, 489, 339, 190, 68, 5, 0, 0, 0
        ], accuracy: 1))
    }

    private func checkBerlinRoundTrip(_ fixture: [Float], type: ReaderInterpolation, maxError: Float, maxMeanError: Float) -> [Float] {
        // Backwards averages end at :15, :30, :45 and :00. Complete the final hour
        // with a zero at midnight and use the fixed UTC offset from the export.
        let radiation = Array(fixture.dropFirst()) + [0]
        let fine = TimerangeDt(start: Timestamp(2026, 6, 25, 23, 15), nTime: 96, dtSeconds: 900)
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26), nTime: 24, dtSeconds: 3600)
        let means = radiation.aggregate(type: type, timeOld: fine, timeNew: hourly)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.528915, lonMin: 13.423877, dx: 1, dy: 1)
        let values = means.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: grid.latMin, longitude: grid.lonMin, scalefactor: 1)
        var model = means.flatMap { [Float.nan, .nan, .nan, $0] }
        model.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
        // Compare both reconstructions with the original quarter-hours in W/m².
        for reconstructed in [values, model] {
            #expect(arraysEqual(reconstructed, radiation, accuracy: maxError))
            let meanAbsoluteError = zip(reconstructed, radiation).map { abs($0 - $1) }.mean()
            #expect(meanAbsoluteError < maxMeanError)
            #expect(abs(reconstructed.mean() / radiation.mean() - 1) < 0.001)
        }
        return means
    }

    @Test(arguments: [false, true])
    func solarInterpolationHorizontalLimit(direct: Bool) {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 0, lonMin: 0, dx: 1, dy: 1)
        let hourly = TimerangeDt(start: Timestamp(2026, 3, 20, 8), nTime: 2, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 3, 20, 7, 15), nTime: 8, dtSeconds: 900)
        let type: ReaderInterpolation = direct ? .solar_direct_backwards_averaged : .solar_backwards_averaged
        let limit = Zensun.extraTerrestrialRadiationBackwards(latitude: 0, longitude: 0, timerange: fine)
        // A constant profile scale above the solar constant can still yield valid horizontal radiation.
        let source = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: hourly, direct: direct).data.map { $0 * 1400 }
        let expected = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: fine, direct: direct).data.map { $0 * 1400 }
        #expect(zip(expected, limit).allSatisfy { $0 < $1 })
        let values = source.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 0, longitude: 0, scalefactor: 1000)
        #expect(arraysEqual(values, expected, accuracy: 0.001))

        let excessive: [Float] = [5000, 5000]
        let capped = excessive.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 0, longitude: 0, scalefactor: 1000)
        #expect(arraysEqual(capped, limit, accuracy: 0.001))

        // A near-limit morning mean clips the last quarter and leaves room in
        // earlier quarters. The second mean exceeds the whole interval's capacity.
        let feasible = limit[0..<4].mean() * 0.99
        var model: [Float] = [.nan, .nan, .nan, feasible, .nan, .nan, .nan, 5000]
        model.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
        #expect(zip(model, limit).allSatisfy { $0 <= $1 + 0.001 })
        #expect(abs(model[0..<4].mean() - feasible) < 0.001)
        #expect(arraysEqual(Array(model[4...]), Array(limit[4...]), accuracy: 0.001))
    }

    @Test func directSolarInterpolation() {
        let latitude: Float = 52.528915
        let longitude: Float = 13.423877
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26, 4), nTime: 3, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 6, 26, 3, 15), nTime: 12, dtSeconds: 900)
        let direct: [Float] = [10, 73, 184]
        let type = IconSurfaceVariable.direct_radiation.interpolation
        let values = direct.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: latitude, longitude: longitude, scalefactor: 1)
        #expect(arraysEqual(values, [1.0, 5.0, 12.0, 24.0, 41.0, 61.0, 84.0, 110.0, 139.0, 169.0, 197.0, 225.0], accuracy: 0.01))
        #expect(arraysEqual(values.aggregate(type: type, timeOld: fine, timeNew: hourly), [10.5, 74, 182.5], accuracy: 0.001))

        let partial = TimerangeDt(start: Timestamp(2026, 6, 26, 4, 30), nTime: 3, dtSeconds: 900)
        let subset = direct.interpolate(type: type, timeOld: hourly, timeNew: partial, latitude: latitude, longitude: longitude, scalefactor: 1)
        #expect(arraysEqual(subset, Array(values[5...7])))
        let grid = RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1)
        var model: [Float] = [.nan, .nan, .nan, 10, .nan, .nan, .nan, 73, .nan, .nan, .nan, 184]
        model.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(model, [0.6568618, 4.3559294, 11.858592, 23.128616, 42.725273, 60.924503, 82.0329, 106.31732, 140.30963, 169.48643, 198.80766, 227.39627], accuracy: 0.01))
        #expect(arraysEqual(model.mean(by: 4), direct, accuracy: 0.001))

        // Synthetic edge case outside the expected model inputs. The isolated daylight
        // zero intentionally exercises the sunrise/sunset fallback. Its reconstructed
        // mean can be positive because intervals at or below 5 W/m² are not rescaled.
        var weak: [Float] = [.nan, .nan, .nan, 1, .nan, .nan, .nan, 0, .nan, .nan, .nan, 184]
        weak.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(weak.mean(by: 4), [0.6184123, 83.7237, 184], accuracy: 0.001))

        var satellite: [Float] = [1, 4, 11, 24, .nan, .nan, .nan, 110, 137, 167, 199, 232]
        satellite.interpolateInplace(type: DwdSisVariable.direct_radiation.weatherField.metadata(for: .dwd_sis_europe_africa_v4).interpolation, time: fine, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(satellite, [1.0, 4.0, 11.0, 24.0, 39.82869, 59.498913, 82.920525, 110.0, 137.0, 167.0, 199.0, 232.0], accuracy: 0.01))

        // Only the two scans bracketing the gap contribute, even at the series edges.
        var isolated: [Float] = [.nan, .nan, .nan, 24, .nan, .nan, .nan, 110, .nan, .nan, .nan, .nan]
        isolated.interpolateInplace(type: DwdSisVariable.direct_radiation.weatherField.metadata(for: .dwd_sis_europe_africa_v4).interpolation, time: fine, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(Array(isolated[3...7]), [24, 39.82869, 59.498913, 82.920525, 110], accuracy: 0.01))
        #expect(isolated.prefix(3).allSatisfy { $0.isNaN })
        #expect(isolated.suffix(4).allSatisfy { $0.isNaN })
    }

    @Test func solarInterpolationMeanPreservation() {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.528915, lonMin: 13.423877, dx: 1, dy: 1)
        let input: [Float] = [0, 1, 73, 184, 318, 453, 570, 662, 715, 4, 0, 620, 517, 394, 257, 126, 31, 1, 0]
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26, 3), nTime: input.count, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 6, 26, 2, 15), nTime: input.count * 4, dtSeconds: 900)
        for type in [ReaderInterpolation.solar_backwards_averaged, .solar_direct_backwards_averaged] {
            let values = input.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52.528915, longitude: 13.423877, scalefactor: 1)
            var model = input.flatMap { [Float.nan, .nan, .nan, $0] }
            model.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
            #expect(values.allSatisfy { $0 >= 0 })
            for (mean, source) in zip(model.mean(by: 4), input) where source > 5 {
                #expect(abs(mean - source) < 0.001)
            }
        }
    }

    @Test(arguments: [1800, 3600, 5400, 10800])
    func solarInterpolationSourceInterval(dtSeconds: Int) {
        // Rebin the same six hours, including sunrise, at several source resolutions.
        let start = Timestamp(2026, 6, 26, 2)
        let fine = TimerangeDt(start: start.add(900), nTime: 24, dtSeconds: 900)
        let width = dtSeconds / fine.dtSeconds
        let source = TimerangeDt(start: start.add(dtSeconds), nTime: fine.count / width, dtSeconds: dtSeconds)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.528915, lonMin: 13.423877, dx: 1, dy: 1)
        for direct in [false, true] {
            let type: ReaderInterpolation = direct ? .solar_direct_backwards_averaged : .solar_backwards_averaged
            let fixture = direct ? Self.berlinDirect15min : Self.berlinShortwave15min
            let means = Array(fixture[13..<37]).mean(by: width)
            let values = means.interpolate(type: type, timeOld: source, timeNew: fine, latitude: grid.latMin, longitude: grid.lonMin, scalefactor: 1)
            var model = means.flatMap { Array(repeating: Float.nan, count: width - 1) + [$0] }
            model.interpolateInplace(type: type, time: fine, grid: grid, locationRange: 0..<1)
            #expect(values.allSatisfy { $0 >= 0 })
            for (mean, source) in zip(model.mean(by: width), means) where source > 5 {
                #expect(abs(mean - source) < 0.001)
            }
        }
    }

    @Test func solarInterpolationLowWinterSun() {
        let day = Timestamp(2026, 12, 21)
        let hourly = TimerangeDt(start: day, nTime: 24, dtSeconds: 3600)
        let fine = TimerangeDt(start: day.add(-2700), nTime: 96, dtSeconds: 900)
        let zeros = [Float](repeating: 0, count: 24)
        let dni = Zensun.calculateBackwardsDNISupersampled(directRadiation: zeros, latitude: 65.5, longitude: 0, timerange: hourly)
        #expect(dni == zeros)

        // At this latitude even the noon profile stays below the clearness threshold.
        let noon = TimerangeDt(start: day.add(12 * 3600), nTime: 2, dtSeconds: 3600)
        let quarters = TimerangeDt(start: noon.range.lowerBound.add(-2700), nTime: 8, dtSeconds: 900)
        for direct in [false, true] {
            let values = zeros.interpolateSolarBackwards(timeOld: hourly, timeNew: fine, latitude: 65.5, longitude: 0, scalefactor: 1000, direct: direct)
            #expect(values.allSatisfy { $0 == 0 })
            let weak = [Float(1), .nan].interpolateSolarBackwards(timeOld: noon, timeNew: quarters, latitude: 65.5, longitude: 0, scalefactor: 1000, direct: direct)
            #expect(arraysEqual(weak, [1, 1, 1, 1, .nan, .nan, .nan, .nan]))
            // The quarter hour ending at 12:05 spans ten minutes of 1 and five of 4.
            let overlap = TimerangeDt(start: noon.range.lowerBound.add(300), nTime: 1, dtSeconds: 900)
            let mixed = [Float(1), 4].interpolateSolarBackwards(timeOld: noon, timeNew: overlap, latitude: 65.5, longitude: 0, scalefactor: 1000, direct: direct)
            #expect(mixed == [2])
        }
    }

    @Test(arguments: [false, true])
    func solarFactorsResetBetweenLocations(satellite: Bool) {
        // At noon UTC the first cell is in daylight and the last is in darkness.
        // The gap-free middle cell does not need any solar factors.
        let grid = RegularGrid(nx: 3, ny: 1, latMin: 0, lonMin: 0, dx: 90, dy: 1)
        let time = TimerangeDt(start: Timestamp(2026, 6, 20, 11), nTime: 3, dtSeconds: 3600)
        var values: [Float] = [100, .nan, 100, 1, 2, 3, 100, .nan, 100]
        if satellite {
            values.interpolateInplaceSolarSatellite(time: time, grid: grid, locationRange: 0..<3)
        } else {
            values.interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: 0..<3)
        }
        #expect(values[1] > 0)
        #expect(values[3...5] == [1, 2, 3])
        #expect(values[7] == 0)
    }

    @Test func solarInterpolationMemberIndependence() {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 80, lonMin: 0, dx: 1, dy: 1)
        let time = TimerangeDt(start: Timestamp(2026, 6, 20), nTime: 40, dtSeconds: 3600)
        // A maximum-length gap puts the preceding interval exactly at the cache boundary.
        var input = [Float](repeating: 60, count: time.count)
        for i in 16..<28 { input[i] = .nan }
        input[28] = 180
        var other = input
        other[8] = .nan
        for direct in [false, true] {
            var single = input
            var batch = input + other
            single.interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: 0..<1, direct: direct)
            batch.interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: 0..<1, direct: direct)
            #expect(single == Array(batch.prefix(time.count)))
            #expect(abs(single[16...28].mean() - 180) < 0.001)
        }
    }

    @Test func solarInterpolationBoundary() {
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26, 10), nTime: 2, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 6, 26, 9), nTime: 10, dtSeconds: 900)
        let cases: [(ReaderInterpolation, [Float])] = [
            (.solar_backwards_averaged, [.nan, 96.790, 99.119, 140.845, 269.090, 423.353, 557.066, 603.303, 606.378, .nan]),
            (.solar_direct_backwards_averaged, [.nan, 96.173, 98.945, 140.638, 268.403, 422.652, 556.890, 603.923, 607.580, .nan])
        ]
        for (type, expected) in cases {
            let values = [Float(100), 600].interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52, longitude: 13, scalefactor: 1000)
            #expect(arraysEqual(values, expected))
            // The first and last two quarter-hours should match the corresponding
            // single-hour request, regardless of the neighbouring hour's value.
            for (index, value) in [Float(100), 600].enumerated() {
                let single = TimerangeDt(start: hourly.range.lowerBound.add(index * 3600), nTime: 1, dtSeconds: 3600)
                let start = index == 0 ? 1 : 7
                let partial = TimerangeDt(start: fine.range.lowerBound.add(start * 900), nTime: 2, dtSeconds: 900)
                let subset = [value].interpolate(type: type, timeOld: single, timeNew: partial, latitude: 52, longitude: 13, scalefactor: 1000)
                #expect(arraysEqual(subset, Array(expected[start..<start + 2])))
            }
        }
    }

    @Test(arguments: [900, 1800, 3600, 10800])
    func directInstantReadPadding(dtSeconds: Int) {
        let start = Timestamp(2026, 6, 26, 10)
        let time = TimerangeDt(start: start, nTime: 1, dtSeconds: dtSeconds).toSettings(ensembleMember: 2, previousDay: 1)
        let padded = time.with(time: TimerangeDt(start: start, nTime: 2, dtSeconds: dtSeconds))
        let empty = time.with(time: TimerangeDt(start: start, nTime: 0, dtSeconds: dtSeconds))
        #expect(ReadPadding.none.readTime(time) == time)
        #expect(ReadPadding.nextStep.readTime(time) == padded)
        #expect(ReadPadding.nextStep.readTime(empty) == empty)
    }

    @Test(arguments: [900, 1800, 3600, 10800])
    func instantRadiationResolution(dtSeconds: Int) {
        // At midday both intervals are fully sunlit. A zero following mean halves
        // the normalized irradiance at their shared endpoint for every step size.
        let time = TimerangeDt(start: Timestamp(2026, 3, 20, 12), nTime: 1, dtSeconds: dtSeconds)
        let total = Zensun.calculateInstantRadiation([300], latitude: 0, longitude: 0, timerange: time, output: .shortwave)
        let dni = Zensun.calculateBackwardsDNI(directRadiation: [200], latitude: 0, longitude: 0, timerange: time, convertToInstant: true)
        let tilted = Zensun.calculateTiltedIrradiance(directRadiation: [200], shortwaveRadiation: [300], tilt: 45, azimuth: 0, latitude: 0, longitude: 0, timerange: time, convertBackwardsToInstant: true)
        let fallingTotal = Zensun.calculateInstantRadiation([300, 0], latitude: 0, longitude: 0, timerange: time, output: .shortwave)
        let fallingDni = Zensun.calculateBackwardsDNI(directRadiation: [200, 0], latitude: 0, longitude: 0, timerange: time, convertToInstant: true)
        let fallingTilted = Zensun.calculateTiltedIrradiance(directRadiation: [200, 0], shortwaveRadiation: [300, 0], tilt: 45, azimuth: 0, latitude: 0, longitude: 0, timerange: time, convertBackwardsToInstant: true)
        #expect(arraysEqual(fallingTotal, [total[0] / 2], accuracy: 0.001))
        #expect(arraysEqual(fallingDni, [dni[0] / 2], accuracy: 0.001))
        #expect(arraysEqual(fallingTilted, [tilted[0] / 2], accuracy: 0.001))
    }

    @Test func directInterpolationReaderPadding() {
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26, 8), nTime: 6, dtSeconds: 3600)
        let input: [Float] = [180, 410, 250, 550, 75, 390]
        let fine = TimerangeDt(start: Timestamp(2026, 6, 26, 10), nTime: 4, dtSeconds: 900)
        for type in [ReaderInterpolation.solar_direct_backwards_averaged, .solar_direct_backwards_missing_not_averaged] {
            #expect(type.padding == 2)
            let full = input.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52, longitude: 13, scalefactor: 1)
            for (i, timestamp) in fine.enumerated() {
                let single = TimerangeDt(start: timestamp, nTime: 1, dtSeconds: 900)
                let padded = single.forInterpolationTo(modelDt: hourly.dtSeconds, interpolation: type)
                let subset = padded.map { input[($0.timeIntervalSince1970 - hourly.range.lowerBound.timeIntervalSince1970) / hourly.dtSeconds] }
                let value = subset.interpolate(type: type, timeOld: padded, timeNew: single, latitude: 52, longitude: 13, scalefactor: 1)
                #expect(arraysEqual(value, [full[i]]))
            }
        }
    }

    @Test func solarInterpolationAfterLongOutage() {
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52, lonMin: 13, dx: 1, dy: 1)
        let input: [Float] = [0] + Array(repeating: Float.nan, count: 15) + [200, .nan, 300, .nan]
        let time = TimerangeDt(start: Timestamp(2026, 6, 25, 17), nTime: input.count, dtSeconds: 3600)
        for type in [ReaderInterpolation.solar_backwards_averaged, .solar_direct_backwards_averaged,
                     .solar_backwards_missing_not_averaged, .solar_direct_backwards_missing_not_averaged] {
            var values = input
            values.interpolateInplace(type: type, time: time, grid: grid, locationRange: 0..<1)
            #expect(values[1...15].allSatisfy { $0.isNaN })
            #expect(values[16] == 200 && values[17] > 0 && values[19].isNaN)
            switch type {
            case .solar_backwards_averaged, .solar_direct_backwards_averaged:
                #expect(abs((values[17] + values[18]) / 2 - 300) < 0.001)
            default:
                #expect(values[18] == 300)
            }
        }
    }

    @Test func solarElevationCutoffAtPolarMidnight() {
        let end = Timestamp(2026, 6, 21)
        let step = Zensun.SolarIntegral.Step(end, dtSeconds: 10800)
        let longitude = 15 * (1.5 - step.equationOfTime)
        let threshold = sin(Float.pi / 180)
        // At 67°N the sun remains above the horizon but crosses 1° twice.
        for latitude: Float in [67, 70, -70] {
            let location = Zensun.SolarIntegral.Location(latitude: latitude, longitude: longitude)
            let solar = Zensun.SolarIntegral(location: location, step: step)
            let projected = solar.projection(minimumProjection: threshold)
            var seconds = 0
            var sum = 0.0
            for second in 0..<10800 {
                let angle = Double(step.lower - solar.longitude) + (Double(second) + 0.5) * Double(step.width) / 10800
                let mu = Double(solar.a) + Double(solar.b) * cos(angle)
                if mu > Double(threshold) {
                    seconds += 1
                    sum += mu
                }
            }
            #expect(abs(projected.width / step.width * 10800 - Float(seconds)) < 2)
            #expect(abs(projected.value / step.width - Float(sum / 10800)) < 0.00001)
            if latitude == 67 {
                #expect(seconds > 0 && seconds < 10800)
                let grid = RegularGrid(nx: 1, ny: 1, latMin: latitude, lonMin: longitude, dx: 1, dy: 1)
                let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 10800)
                var scan: [Float] = [20]
                Zensun.instantaneousSolarRadiationToBackwardsAverages(timeOrientedData: &scan, grid: grid, locationRange: 0..<1, timerange: time, sunDeclinationCutOffDegrees: 1, scanTimeDifferenceHours: [-1.5])
                #expect(scan == [0])
            }
        }
    }

    @Test func directInterpolationCrossingHour() {
        let hourly = TimerangeDt(start: Timestamp(2026, 6, 26, 10), nTime: 2, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 6, 26, 9, 40), nTime: 3, dtSeconds: 2400)
        let type = IconSurfaceVariable.direct_radiation.interpolation
        let values = [Float(600), 700].interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52, longitude: 13, scalefactor: 1)
        #expect(arraysEqual(values, [591, 654, 705]))
        let missing = [Float.nan, 700].interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52, longitude: 13, scalefactor: 1)
        #expect(arraysEqual(missing, [.nan, .nan, 705]))
        let missingLast = [Float(600), .nan].interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 52, longitude: 13, scalefactor: 1)
        #expect(arraysEqual(missingLast, [591, .nan, .nan]))
    }

    @Test func solarInterpolation() {
        let samples = 4
        let shortwave = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 116.0, 305.0, 485.0, 615.0, 680.0, 681.0, 579.0, 428.0, 272.0, 87.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let time = TimerangeDt(start: Timestamp(2022, 7, 31), nTime: 24, dtSeconds: 3600)
        let dtNew = time.dtSeconds / samples
        let timeNew = time.range.add(-time.dtSeconds + dtNew).range(dtSeconds: dtNew)
        #expect(timeNew.range.lowerBound.iso8601_YYYY_MM_dd_HH_mm == "2022-07-30T23:15")

        let interpolated = shortwave.interpolate(type: .solar_backwards_averaged, timeOld: time, timeNew: timeNew, latitude: -22.5, longitude: 17, scalefactor: 1000)
        let averaged = interpolated.mean(by: samples)

        #expect(arraysEqual(averaged, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 7.3972497, 118.64876, 305.218, 484.64404, 614.4857, 680.105, 676.857, 579.0565, 430.74524, 270.19125, 90.775, 3.588, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
    }
    
    @Test func polarSolarMidnight() {
        let end = Timestamp(2026, 6, 21)
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
        let longitude = 15 * (0.5 - end.getSunEquationOfTime())
        let grid = RegularGrid(nx: 1, ny: 3, latMin: -80, lonMin: longitude, dx: 1, dy: 80)
        let mean = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<3, timerange: time).data
        let clear = Zensun.calculateClearSkyRadiationBackwardsAveraged(grid: grid, locationRange: 0..<3, timerange: time).data
        let factors = Zensun.backwardsAveragedToInstantFactor(grid: grid, locationRange: 0..<3, timerange: time).data
        let point = Zensun.backwardsAveragedToInstantFactor(time: time, latitude: 80, longitude: longitude)
        let sunshine = Zensun.calculateBackwardsSunshineDuration(directRadiation: [100], latitude: 80, longitude: longitude, timerange: time)
        // One-second midpoint integration for the hour centred on solar midnight.
        // The same hour is dark at 80°S and at the equator.
        #expect(arraysEqual(mean, [0, 0, 0.22531603], accuracy: 0.00001))
        #expect(arraysEqual(clear, [0, 0, 0.17635948], accuracy: 0.00001))
        #expect(arraysEqual(factors, [0, 0, 1.0039046], accuracy: 0.00001))
        #expect(arraysEqual(point, [1.0039046], accuracy: 0.00001))
        #expect(arraysEqual(sunshine, [3600], accuracy: 0.01))
    }

    @Test func shortNightAcrossSolarMidnight() {
        // A three-hour interval at 66.5°N includes both sunset and sunrise.
        let end = Timestamp(2026, 6, 21)
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 10800)
        let longitude = 15 * (1.5 - end.getSunEquationOfTime())
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 66.5, lonMin: longitude, dx: 1, dy: 1)
        let mean = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data
        let factor = Zensun.backwardsAveragedToInstantFactor(time: time, latitude: 66.5, longitude: longitude)
        let sunshine = Zensun.calculateBackwardsSunshineDuration(directRadiation: [10], latitude: 66.5, longitude: longitude, timerange: time)
        #expect(arraysEqual(mean, [0.00798655], accuracy: 0.00001))
        #expect(arraysEqual(factor, [3.2239], accuracy: 0.001))
        // Even at the brightest point the Meinel limit stays below 60 W/m².
        #expect(arraysEqual(sunshine, [0]))
    }

    @Test func solarFactorBackwardsIntegral() {
        let samples = 4
        let time = TimerangeDt(start: Timestamp(2022, 7, 31, 1), nTime: 24, dtSeconds: 3600)
        let time3h = TimerangeDt(start: Timestamp(2022, 7, 31, 3), nTime: 24/3, dtSeconds: 3*3600)
        let time15m = TimerangeDt(start: Timestamp(2022, 7, 31, 0, 15), nTime: 24*4, dtSeconds: 3600/4)

        let grid = RegularGrid(nx: 1, ny: 1, latMin: 40.4751129, lonMin: -7.5, dx: 1, dy: 1)
        let solar3hourly = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time3h).data.map {$0 * Zensun.solarConstant}
        let solar1hourly = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data.map {$0 * Zensun.solarConstant}
        let solar15min = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time15m).data.map {$0 * Zensun.solarConstant}
        
        let solarAggregated = solar15min.mean(by: samples)
        
        #expect(arraysEqual(solar3hourly, [0.0, 9.483822, 486.09094, 1065.2064, 1178.0295, 757.9968, 117.25071, 0.0], accuracy: 0.001))
        
        /// Aggregate 1h to 3h
        let solar1hourlyTo3h = solar1hourly.mean(by: 3)
        #expect(arraysEqual(solar1hourlyTo3h, [0.0, 9.483827, 486.22403, 1065.297, 1178.1105, 758.1069, 117.393105, 0.0], accuracy: 0.001))
        
        /// Diff 3h calculated vs aggregated
        let difference3gh = zip(solar3hourly, solar1hourlyTo3h).map(-)
        #expect(arraysEqual(difference3gh, [0.0, -4.7683716e-06, -0.13308716, -0.09057617, -0.08093262, -0.11004639, -0.14240265, 0.0], accuracy: 0.001))
        
        #expect(arraysEqual(solar1hourly, [0.0, 0.0, 0.0, 0.0, 0.0, 28.45148, 243.09027, 491.24808, 724.3337, 926.44653, 1083.7981, 1185.6466, 1225.0326, 1199.253, 1110.0457, 963.4721, 769.5037, 541.34467, 294.53146, 57.647854, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        
        #expect(arraysEqual(solar15min, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 26.427395, 87.41708, 149.32352, 211.74786, 274.4251, 337.0804, 399.45273, 461.27002, 522.27045, 582.1894, 640.77167, 697.7684, 752.93036, 806.0263, 856.82416, 905.1096, 950.6733, 993.32153, 1032.8684, 1069.1508, 1102.0052, 1131.2949, 1156.8943, 1178.6906, 1196.595, 1210.526, 1220.4258, 1226.2511, 1227.9769, 1225.5953, 1219.1165, 1208.5676, 1193.9934, 1175.4568, 1153.0374, 1126.8274, 1096.9445, 1063.51, 1026.6696, 986.5837, 943.42017, 897.36536, 848.61365, 797.37494, 743.87067, 688.3282, 630.983, 572.0816, 511.8807, 450.63205, 388.59778, 326.04785, 263.247, 200.46379, 137.96501, 76.02444, 16.8495, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        
        #expect(arraysEqual(solarAggregated, [0.0, 0.0, 0.0, 0.0, 0.0, 28.46112, 243.14423, 491.29565, 724.3742, 926.4822, 1083.8298, 1185.6765, 1225.0623, 1199.2836, 1110.0798, 963.50964, 769.5468, 541.39435, 294.5891, 57.709736, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        
        /// The differences are so small that in practice it does not make a difference
        let difference = zip(solar1hourly, solarAggregated).map(-)
        #expect(arraysEqual(difference, [0.0, 0.0, 0.0, 0.0, 0.0, -0.00963974, -0.053955078, -0.047576904, -0.040527344, -0.03564453, -0.03173828, -0.029907227, -0.029663086, -0.030517578, -0.034179688, -0.03753662, -0.04309082, -0.049682617, -0.057647705, -0.06188202, 0.0, 0.0, 0.0, 0.0]))
    }
    
    @Test func solarFactorBackwardsIntegral2() {
        // sunset 17:05
        let timeInstant = TimerangeDt(start: Timestamp(2025, 3, 1, 17), nTime: 1, dtSeconds: 3600)
        let time = TimerangeDt(start: Timestamp(2025, 3, 1, 18), nTime: 1, dtSeconds: 3600)
        let time3h = TimerangeDt(start: Timestamp(2025, 3, 1, 20), nTime: 1, dtSeconds: 3*3600)
        let time15m = TimerangeDt(start: Timestamp(2025, 3, 1, 17, 15), nTime: 1, dtSeconds: 3600/4)
        let time5m = TimerangeDt(start: Timestamp(2025, 3, 1, 17, 0), nTime: 3, dtSeconds: 60*5)
        let time1m = TimerangeDt(start: Timestamp(2025, 3, 1, 17, 1), nTime: 3, dtSeconds: 60)

        let grid = RegularGrid(nx: 1, ny: 1, latMin: 30, lonMin: 13.44, dx: 1, dy: 1)
        
        let solarInstant = Zensun.calculateRadiationInstant(grid: grid, timerange: timeInstant).map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solarInstant, [7.540143], accuracy: 0.001))
        
        let solar1hourly = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time).data.map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solar1hourly, [0.094545215], accuracy: 0.001))
        
        let solar3hourly = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time3h).data.map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solar3hourly, [0.034051836], accuracy: 0.001))
        
        let solar15min = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time15m).data.map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solar15min, [0.36803406], accuracy: 0.001))
        
        let solar5min = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time5m).data.map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solar5min, [20.547714, 1.0964854, 0.0], accuracy: 0.001))
        
        // Technically sunset is at 7:03, because the integral cannot not consider half disk angle
        let solar1min = Zensun.calculateRadiationBackwardsAveraged(grid: grid, locationRange: 0..<1, timerange: time1m).data.map {$0 * Zensun.solarConstant}
        #expect(arraysEqual(solar1min, [4.9304376, 0.5330346, 0.0], accuracy: 0.001))
    }
    
    /// Without proper bounding in solar factor calculations, would show radiation peaks
    @Test func solarInterpolation15min() {
        let samples = 4
        let shortwave = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 94.0, 226.0, 347.0, 447.0, 483.0, 409.0, 269.0, 162.0, 132.0, 114.0, 65.0, 12.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        //timeIntervalSince1970    Int    1773360000
        let time = TimerangeDt(start: Timestamp(2026, 3, 12, 23), nTime: 26, dtSeconds: 3600)
        let dtNew = time.dtSeconds / samples
        let timeNew = time.range.add(-time.dtSeconds + dtNew).range(dtSeconds: dtNew)

        let solar = Zensun.calculateRadiationBackwardsAveraged(grid: RegularGrid(nx: 1, ny: 1, latMin: 40.4751129, lonMin: -7.5, dx: 1, dy: 1), locationRange: 0..<1, timerange: timeNew).data
//        print(solar)
        #expect(arraysEqual(solar, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.012618701, 0.060688883, 0.1104959, 0.15968691, 0.20805171, 0.2553846, 0.30148143, 0.34614527, 0.38918778, 0.4304188, 0.46966717, 0.5067633, 0.5415477, 0.57387257, 0.6036, 0.63060194, 0.6547628, 0.6759796, 0.69416225, 0.7092324, 0.72112566, 0.72979206, 0.73519385, 0.73730874, 0.7361272, 0.7316551, 0.7239114, 0.71292967, 0.69875735, 0.681455, 0.66109824, 0.63777256, 0.61157876, 0.58262956, 0.55104864, 0.5169739, 0.48054716, 0.44192877, 0.4012807, 0.35878098, 0.31460992, 0.2689582, 0.22201985, 0.17399698, 0.1250954, 0.075524434, 0.025497437, 1.8446293e-06, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.0001))
        
        let interpolated = shortwave.interpolate(type: .solar_backwards_averaged, timeOld: time, timeNew: timeNew, latitude: 40.4751129, longitude: -7.5, scalefactor: 1)
        #expect(arraysEqual(interpolated, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 25.0, 69.0, 115.0, 154.0, 186.0, 213.0, 241.0, 271.0, 303.0, 334.0, 362.0, 389.0, 416.0, 439.0, 457.0, 472.0, 482.0, 486.0, 481.0, 468.0, 449.0, 424.0, 395.0, 361.0, 323.0, 286.0, 254.0, 223.0, 194.0, 171.0, 159.0, 152.0, 144.0, 136.0, 130.0, 127.0, 123.0, 118.0, 109.0, 93.0, 77.0, 68.0, 63.0, 56.0, 33.0, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        #expect(arraysEqual(interpolated.mean(by: samples), [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.25, 90.75, 227.75, 347.0, 446.0, 479.25, 407.25, 271.5, 169.0, 134.25, 110.75, 66.0, 9.5, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        let partial = TimerangeDt(start: timeNew.range.lowerBound.add(33 * dtNew), nTime: 9, dtSeconds: dtNew)
        let satellite = shortwave.interpolate(type: .solar_backwards_missing_not_averaged, timeOld: time, timeNew: partial, latitude: 40.4751129, longitude: -7.5, scalefactor: 1)
        #expect(arraysEqual(satellite, Array(interpolated[33..<42]), accuracy: 0.001))
    }
    
    @Test(arguments: [false, true])
    func solarInterpolationClearnessBounds(direct: Bool) {
        let hourly = TimerangeDt(start: Timestamp(2026, 3, 20, 11), nTime: 4, dtSeconds: 3600)
        let fine = TimerangeDt(start: Timestamp(2026, 3, 20, 11, 45), nTime: 4, dtSeconds: 900)
        let location = Zensun.SolarIntegral.Location(latitude: 0, longitude: 0)
        let type: ReaderInterpolation = direct ? .solar_direct_backwards_averaged : .solar_backwards_averaged
        // Equal middle indices should follow the solar profile even when both
        // neighbouring hours are much darker or brighter.
        for center in [Float(800), 100] {
            let outer = 900 - center
            let input = zip(hourly, [outer, center, center, outer]).map { time, kt in
                kt * Zensun.SolarIntegral.ClearSkyStep(time, dtSeconds: hourly.dtSeconds).factor(at: location, direct: direct)
            }
            let values = input.interpolate(type: type, timeOld: hourly, timeNew: fine, latitude: 0, longitude: 0, scalefactor: 1000)
            let expected = fine.map { center * Zensun.SolarIntegral.ClearSkyStep($0, dtSeconds: fine.dtSeconds).factor(at: location, direct: direct) }
            #expect(arraysEqual(values, expected, accuracy: 0.001))
        }
    }

    @Test func solarInterpolationNegative() {
        let samples = 4
        // 7 watts at noon is completely unrealistic, but this case may trigger negative values
        let shortwave = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 116.0, 305.0, 485.0, 615.0, 180.0, 7, 579.0, 428.0, 272.0, 87.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let time = TimerangeDt(start: Timestamp(2022, 7, 31), nTime: 24, dtSeconds: 3600)
        let dtNew = time.dtSeconds / samples
        let timeNew = time.range.add(-time.dtSeconds + dtNew).range(dtSeconds: dtNew)
        #expect(timeNew.range.lowerBound.iso8601_YYYY_MM_dd_HH_mm == "2022-07-30T23:15")
        let interpolated = shortwave.interpolate(type: .solar_backwards_averaged, timeOld: time, timeNew: timeNew, latitude: -22.5, longitude: 17, scalefactor: 10000)

        #expect(arraysEqual(interpolated, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 3.623, 25.9659, 58.5277, 96.1146, 137.32, 182.6323, 231.284, 281.371, 330.4132, 377.8044, 423.1561, 466.1291, 509.0813, 554.7564, 582.082, 606.2133, 590.8861, 490.7803, 356.9314, 229.0948, 138.7638, 57.3539, 7.0996, 7.0579, 51.6841, 209.6893, 397.0876, 543.285, 570.3469, 546.856, 512.8036, 452.6009, 410.6692, 374.7709, 337.5759, 295.9854, 248.6772, 198.5272, 150.0645, 106.4974, 69.1566, 37.3818, 13.3621, 0.9901, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        #expect(arraysEqual(interpolated.mean(by: samples), [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 7.397225, 118.64865, 305.21817, 488.2807, 567.4904, 195.53596, 68.88272, 514.39386, 437.71115, 270.1914, 90.77508, 3.58805, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.001))
        
        let time2 = TimerangeDt(start: Timestamp(2006, 5, 18), nTime: 24 * 2, dtSeconds: 1800)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.25, lonMin: 21, dx: 1, dy: 1)
        /// Artificial radiation drop just before and after missing values
        var rad = [0.0, 0.0, 0.0, 1.0, 4.0, 23.0, 113.0, 190.0, 284.0, 287.0, 407.0, 568.0, 638.0, 691.0, 706.0, 738.0, 692.0, 559.0, 361.0, 380.0, 420.0, 700.0, 631.0, 659.0, 302.0, 10.1, Float.nan, .nan, .nan, .nan, .nan, .nan, 11.0, 44.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        rad.interpolateInplaceSolarSatellite(time: time2, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(rad, [0.0, 0.0, 0.0, 1.0, 4.0, 23.0, 113.0, 190.0, 284.0, 287.0, 407.0, 568.0, 638.0, 691.0, 706.0, 738.0, 692.0, 559.0, 361.0, 380.0, 420.0, 700.0, 631.0, 659.0, 302.0, 10.1, 11.509291, 12.555098, 13.186505, 13.364571, 13.063875, 12.273839, 11.0, 44.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
    }

//    @Test func solarGapfilling() {
//        let time = TimerangeDt(start: Timestamp(2020, 12, 26, 0), nTime: 48, dtSeconds: 3600)
//        let position = RegularGrid(nx: 1, ny: 1, latMin: 47.5, lonMin: 7, dx: 1, dy: 1)
//        /// 60% ex rad
//        let reference = Zensun.extraTerrestrialRadiationBackwards(latitude: position.latMin, longitude: position.lonMin, timerange: time).map { $0 * 0.6 }
//        var averagedWithNaNs = reference
//        for i in 0..<20 {
//            averagedWithNaNs[7 + i * 2 + 1] = averagedWithNaNs[7 + i * 2..<9 + i * 2].mean()
//            averagedWithNaNs[7 + i * 2] = .nan
//        }
//        averagedWithNaNs.interpolateInplaceSolarBackwardsAveraged(time: time, grid: position, locationRange: 0..<1)
//        #expect(arraysEqual(reference, averagedWithNaNs, accuracy: 0.001))
//
//        averagedWithNaNs = reference
//        for i in 0..<13 {
//            averagedWithNaNs[7 + i * 3 + 2] = averagedWithNaNs[7 + i * 3..<10 + i * 3].mean()
//            averagedWithNaNs[7 + i * 3 + 1] = .nan
//            averagedWithNaNs[7 + i * 3] = .nan
//        }
//        print(averagedWithNaNs)
//        averagedWithNaNs.interpolateInplaceSolarBackwardsAveraged(time: time, grid: position, locationRange: 0..<1)
//        #expect(arraysEqual(reference, averagedWithNaNs, accuracy: 0.01))
//    }

    @Test func dNI() {
        let directRadiation = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 116.0, 305.0, 485.0, 615.0, 680.0, 681.0, 579.0, 428.0, 272.0, 87.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let time = TimerangeDt(start: Timestamp(2022, 7, 31), nTime: 24, dtSeconds: 3600)
        let dni = Zensun.calculateBackwardsDNISupersampled(directRadiation: directRadiation, latitude: -22.5, longitude: 17, timerange: time, samples: 4)
        #expect(arraysEqual(dni, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 58.95119, 499.2572, 725.8759, 836.5043, 889.0382, 909.1607, 906.92346, 842.65845, 752.9397, 653.05304, 397.39194, 36.068676, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))

        // Compare the default one-minute sampling with one-second midpoint integration.
        let minute = Zensun.calculateBackwardsDNISupersampled(directRadiation: directRadiation, latitude: -22.5, longitude: 17, timerange: time)
        #expect(arraysEqual(minute, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 61.186596, 498.2136, 725.61816, 836.3315, 888.9486, 909.10675, 906.7819, 842.5841, 752.954, 652.62115, 396.6734, 38.41212, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.02))

        // The analytical mean assumes a constant beam during daylight.
        let dni2 = Zensun.calculateBackwardsDNI(directRadiation: directRadiation, latitude: -22.5, longitude: 17, timerange: time)
        #expect(arraysEqual(dni2, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 62.00932, 480.9448, 730.0353, 838.7034, 889.7469, 908.0077, 911.1668, 843.0275, 749.208, 665.61444, 397.9778, 35.951992, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
        
        let dniInstant = Zensun.calculateBackwardsDNI(directRadiation: directRadiation, latitude: -22.5, longitude: 17, timerange: time, convertToInstant: true)
        #expect(arraysEqual(dniInstant, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 305.96207, 644.1654, 792.3196, 869.2853, 902.7276, 913.0989, 880.58093, 800.1984, 715.4603, 548.7412, 209.68172, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
    }
    
    @Test func dniSupersampledMissingAndDark() {
        let time = TimerangeDt(start: Timestamp(2026, 3, 20), nTime: 3, dtSeconds: 3600)
        let dni = Zensun.calculateBackwardsDNISupersampled(directRadiation: [1, .nan, 0], latitude: 0, longitude: 0, timerange: time)
        #expect(arraysEqual(dni, [0, .nan, 0]))
    }

    @Test func dNI2() {
        let directRadiation: [Float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 5.0, 19.0, 33.0, 49.0, 66.0, 86.0, 107.0, 130.0, 155.0, 182.0, 211.0, 242.0, 275.0, 309.0, 345.0, 381.0, 418.0, 454.0, 491.0, 527.0, 562.0, 595.0, 626.0, 654.0, 678.0, 699.0, 717.0, 731.0, 741.0, 747.0, 750.0, 750.0, 747.0, 740.0, 730.0, 716.0, 700.0, 680.0, 657.0, 632.0, 605.0, 575.0, 544.0, 510.0, 475.0, 438.0, 401.0, 362.0, 323.0, 284.0, 245.0, 205.0, 166.0, 128.0, 93.0, 59.0, 27.0, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let time = TimerangeDt(start: Timestamp(2026, 7, 30), nTime: 24*4, dtSeconds: 900)
        
        // close to sunrise -> lead to division by 0.001
        let dni = Zensun.calculateBackwardsDNI(directRadiation: directRadiation, latitude: 41.581722, longitude: 2.3376625, timerange: time)
        
//        let exrad = Zensun.extraTerrestrialRadiationBackwards(latitude: 41.581722, longitude: 2.3376625, timerange: time)
//        for (i,t) in time.enumerated() {
//            print("\(t.iso8601_YYYYMMddTHHmm): \(exrad[i]) \(directRadiation[i]) \(dni[i])")
//        }
        
        #expect(arraysEqual(dni, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 10.163162, 126.14328, 274.60956, 326.68698, 336.19998, 354.3543, 370.3172, 388.22986, 407.64447, 428.3488, 450.2543, 473.3442, 497.64746, 521.5371, 546.9912, 571.0714, 595.7343, 618.49554, 642.5181, 665.4458, 687.6899, 708.4111, 728.0001, 745.64795, 760.5735, 774.20844, 786.77484, 797.3651, 806.139, 813.2069, 819.72675, 825.7433, 831.2797, 835.2089, 838.598, 840.2133, 842.2812, 842.2867, 841.2128, 840.1394, 838.91235, 835.88293, 833.6284, 828.8051, 824.1107, 817.40643, 811.89874, 803.11176, 794.4821, 785.5822, 775.75116, 759.2817, 661.0797, 469.75775, 351.92828, 215.84184, 62.396347, 0.3081376, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
        
        let instant = Zensun.calculateBackwardsDNI(directRadiation: directRadiation, latitude: 41.581722, longitude: 2.3376625, timerange: time, convertToInstant: true)
        
        #expect(arraysEqual(instant, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 48.054276, 205.71144, 332.58524, 335.84723, 347.27805, 363.56503, 380.03046, 398.43796, 418.34683, 439.55774, 461.99405, 485.64917, 509.72687, 534.37555, 559.1396, 583.5015, 607.21533, 630.5997, 654.0758, 676.6621, 698.1473, 718.3042, 736.92566, 753.2159, 767.4979, 780.60046, 792.1814, 801.86597, 809.7895, 816.58655, 822.8588, 828.6405, 833.37854, 837.0449, 839.554, 841.4075, 842.4537, 841.93286, 840.87836, 839.75165, 837.64667, 835.04456, 831.54065, 826.84186, 821.20807, 815.21594, 808.1858, 799.6841, 791.22473, 782.33044, 770.3097, 745.6779, 558.5586, 409.83884, 289.16794, 137.92404, 4.568553, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
        
    }
    
    /// Native MSG 15-minute averages from the Iberian LSA SAF report. Times are UTC
    /// interval ends. The last sample is sunset, the others are sunrise.
    @Test func lsaSafLowSunDNI() throws {
        let grid = EumetsatLsaSafDomain.msg.grid
        let samples: [(latitude: Float, longitude: Float, end: Timestamp)] = [
            (40.35, -7.65, Timestamp(2026, 6, 9, 5, 30)),
            (40.35, -7.65, Timestamp(2026, 6, 19, 5, 30)),
            (39.85, -7.35, Timestamp(2026, 6, 9, 5, 30)),
            (40.45, -7.65, Timestamp(2026, 6, 9, 5, 30)),
            (40.35, -7.65, Timestamp(2026, 6, 10, 19, 45))
        ]
        let ghi: [Float] = [34, 33, 32, 33, 28]
        let direct: [Float] = [22, 20, 20, 19, 18]
        let diffuse: [Float] = [12, 13, 12, 14, 10]
        let reportedDNI: [Float] = [416, 381, 379, 357, 337]
        #expect(arraysEqual(zip(ghi, direct).map(Zensun.radiationResidual), diffuse))

        // Recover approximate scan inputs by undoing the geometric conversion
        // from 7baab4b1d. The original scans are unavailable and the reported
        // averages were rounded to whole W/m². Replay each scan independently.
        let oldMeanPerScan: [Float] = [0.8689884, 0.86905587, 0.86817, 0.87102866, 1.1732372]
        let scanOffsetSeconds: [Double] = [-298, -298, -300, -298, -298]
        var storedDNI = [Float]()
        var replayGHI = [Float]()
        var replayDirect = [Float]()
        var replayDNI = [Float]()
        var sharedDirect = [Float]()
        var sharedDNI = [Float]()
        for (i, sample) in samples.enumerated() {
            let point = try #require(grid.findPoint(lat: sample.latitude, lon: sample.longitude))
            let (lat, lon) = grid.getCoordinates(gridpoint: point)
            let time = TimerangeDt(start: sample.end, nTime: 1, dtSeconds: 900)
            storedDNI += Zensun.calculateBackwardsDNI(directRadiation: [direct[i]], latitude: lat, longitude: lon, timerange: time)

            var total = [ghi[i] / oldMeanPerScan[i]]
            var beam = [direct[i] / oldMeanPerScan[i]]
            let offset = [scanOffsetSeconds[i] / 3600]
            let fraction = diffuse[i] / ghi[i]
            let corrected = EumetsatLsaSafDownload.convertScan(shortwave: &total, diffuseFraction: [fraction], grid: grid, locationRange: point..<(point + 1), timerange: time, scanTimeDifferenceHours: offset)
            #expect(abs(1 - corrected[0] / total[0] - fraction) < 0.00001)

            // Replay the former separate Meinel correction for comparison.
            Zensun.instantaneousSolarRadiationToBackwardsAverages(timeOrientedData: &beam, grid: grid, locationRange: point..<(point + 1), timerange: time, sunDeclinationCutOffDegrees: 1, scanTimeDifferenceHours: offset, direct: true)
            // Apply the downloader's component bound before rounding for storage.
            let rounded = min(beam[0], total[0]).rounded()
            replayGHI.append(total[0].rounded())
            replayDirect.append(rounded)
            replayDNI += Zensun.calculateBackwardsDNI(directRadiation: [rounded], latitude: lat, longitude: lon, timerange: time)

            let shared = corrected[0].rounded()
            sharedDirect.append(shared)
            sharedDNI += Zensun.calculateBackwardsDNI(directRadiation: [shared], latitude: lat, longitude: lon, timerange: time)

            // Sunset is sensitive to the conversion even allowing for the original
            // direct field's ±0.5 W/m² rounding. Both factors are linear here:
            // the GHI and extraterrestrial limits remain inactive over this range.
            if sample.end == Timestamp(2026, 6, 10, 19, 45) {
                let bounds: [Float] = [17.5, 18.5]
                let splitBounds = bounds.map { ($0 * beam[0] / direct[i]).rounded() }
                let sharedBounds = bounds.map { ($0 * total[0] / ghi[i]).rounded() }
                #expect(arraysEqual(splitBounds, [27, 28]))
                #expect(arraysEqual(sharedBounds, [22, 23]))
            }
        }
        #expect(arraysEqual(storedDNI, [94.42236, 93.24438, 92.59411, 97.17922, 98.846855], accuracy: 0.01))
        #expect(zip(storedDNI, reportedDNI).allSatisfy { $0 < $1 })
        #expect(arraysEqual(replayGHI, [31, 30, 29, 30, 35]))
        #expect(arraysEqual(replayDirect, [19, 18, 18, 17, 28]))
        #expect(arraysEqual(replayDNI, [94.42231, 93.24438, 92.59411, 97.17922, 98.846855], accuracy: 0.01))
        #expect(arraysEqual(sharedDirect, [20, 18, 18, 17, 23]))
        #expect(arraysEqual(sharedDNI, [94.42231, 93.24438, 92.59411, 97.17922, 98.846855], accuracy: 0.01))
    }

    @Test func lsaSafScanFractionBounds() {
        let grid = RegularGrid(nx: 6, ny: 1, latMin: 0, lonMin: 0, dx: 0.05, dy: 0.05)
        let time = TimerangeDt(start: Timestamp(2026, 6, 9, 12), nTime: 1, dtSeconds: 900)
        var total: [Float] = [500, 500, 500, 500, 0, .nan]
        let direct = EumetsatLsaSafDownload.convertScan(
            shortwave: &total, diffuseFraction: [-0.01, 1.01, 0.25, .nan, .nan, 0.5],
            grid: grid, locationRange: 0..<6, timerange: time, scanTimeDifferenceHours: Array(repeating: 0, count: 6)
        )
        #expect(arraysEqual(direct, [total[0], 0, total[2] * 0.75, .nan, 0, .nan]))
    }

    @Test func lsaSafJuneSunriseDNI() {
        // Only the 05:30 direct value was supplied. Infer the other whole-W/m²
        // means from the reported DNI using the pre-branch projection factors.
        let time = TimerangeDt(start: Timestamp(2026, 6, 9, 5, 15), nTime: 6, dtSeconds: 900)
        let reportedDNI: [Float] = [0, 416, 546, 621, 663, 714]
        let direct: [Float] = [0, 22, 51, 86, 122, 164]
        let dni = Zensun.calculateBackwardsDNI(directRadiation: direct, latitude: 40.35, longitude: -7.65, timerange: time)
        #expect(arraysEqual(dni, [0, 94.42236, 245.1617, 372.66602, 488.23367, 663.12695], accuracy: 0.01))
        // The low-sun limit fades as the sun rises.
        #expect(zip(dni.dropFirst(), reportedDNI.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func dniInstantMalaga() {
        // Approximate hourly horizontal means inferred from the Málaga DNI export.
        let time = TimerangeDt(start: Timestamp(2026, 12, 15, 13), nTime: 4, dtSeconds: 3600)
        let horizontal: [Float] = [386, 314, 104, 16]
        let instant = Zensun.calculateBackwardsDNI(directRadiation: horizontal, latitude: 36.499405, longitude: -4.8525114, timerange: time, convertToInstant: true)
        #expect(arraysEqual(instant, [730.6853, 474.69907, 163.72205, 49.408424], accuracy: 0.01))

        // Compare the three endpoints with both neighbouring hourly means available.
        let reference: [Float] = [755.6, 534.6, 169.0]
        let error = zip(instant, reference).map { abs($0 - $1) }.mean()
        #expect(error < 31) // Single-interval Meinel gave 72.8 W/m².

        // The next mean is unavailable at the end of the forecast or across missing data.
        let missing = Zensun.calculateBackwardsDNI(directRadiation: [386, 314, .nan, 16], latitude: 36.499405, longitude: -4.8525114, timerange: time, convertToInstant: true)
        #expect(arraysEqual(missing, [730.6853, 657.52997, .nan, 49.408424], accuracy: 0.01))
    }

    @Test func dniBerlin() {
        // Berlin, 05:00–21:00 at the export's fixed UTC+1 offset. Each input is rounded independently.
        let latitude: Float = 52.528915
        let longitude: Float = 13.423877
        let hourly: [Float] = [10, 73, 184, 318, 453, 570, 662, 715, 726, 693, 620, 517, 394, 257, 126, 31, 1]
        let quarterHourly: [Float] = [
            1, 4, 11, 24, 39, 59, 83, 110, 137, 167, 199, 232, 266, 300, 335, 370,
            403, 437, 470, 501, 530, 558, 585, 609, 634, 654, 672, 688, 701, 712, 721, 727,
            729, 729, 726, 721, 712, 702, 688, 672, 653, 632, 609, 584, 559, 532, 503, 474,
            443, 411, 377, 343, 309, 275, 239, 205, 173, 141, 110, 82, 59, 37, 19, 7,
            2, 0, 0, 0
        ]

        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 4), nTime: hourly.count, dtSeconds: 3600)
        let dni = Zensun.calculateBackwardsDNI(directRadiation: hourly, latitude: latitude, longitude: longitude, timerange: time)
        #expect(arraysEqual(dni, [101.03544, 332.04736, 503.99167, 627.36475, 712.7386, 767.7806, 807.2465, 828.21796, 835.31287, 827.7785, 805.6036, 770.46484, 718.79755, 627.86755, 477.21436, 232.23087, 14.598082], accuracy: 0.01))

        let instant = Zensun.calculateBackwardsDNI(directRadiation: hourly, latitude: latitude, longitude: longitude, timerange: time, convertToInstant: true)
        #expect(arraysEqual(instant, [197.07846, 419.3894, 568.01917, 672.2759, 742.2587, 789.26245, 819.3811, 833.3808, 833.213, 818.50977, 790.1891, 747.4355, 676.9088, 556.7209, 366.34995, 81.15347, 0.0], accuracy: 0.01))

        let direct = Zensun.calculateInstantRadiation(hourly, latitude: latitude, longitude: longitude, timerange: time, output: .direct)
        #expect(arraysEqual(direct, [29.283337, 122.55888, 248.45169, 386.02176, 514.61835, 620.8506, 694.64215, 727.18823, 716.0333, 662.19574, 572.87897, 458.16162, 325.33652, 187.5779, 70.23063, 4.449201, 0.0], accuracy: 0.01))
        #expect(arraysEqual(Zensun.calculateInstantDNI(directRadiation: direct, latitude: latitude, longitude: longitude, timerange: time), instant, accuracy: 0.01))

        let fineTime = TimerangeDt(start: Timestamp(2026, 6, 26, 3, 15), nTime: quarterHourly.count, dtSeconds: 900)
        let fine = Zensun.calculateBackwardsDNI(directRadiation: quarterHourly, latitude: latitude, longitude: longitude, timerange: fineTime, convertToInstant: true)
        let endpoints = hourly.indices.map { fine[4 * $0 + 3] }
        #expect(arraysEqual(endpoints, [208.66899, 421.53925, 568.9035, 673.2064, 743.827, 790.4603, 819.67206, 834.79486, 834.23224, 819.3235, 788.6792, 748.2614, 678.3024, 560.3755, 365.65665, 68.460075, 0.0], accuracy: 0.01))
        #expect(zip(instant, endpoints).map { abs($0 - $1) }.mean() < 3.5)
    }

    /// Limit excessive inferred DNI at sunset.
    @Test func dniCloseToSunset() {
        let directRadiation = [Float(32), 11, 1]
        let time = TimerangeDt(start: Timestamp(2026, 3, 13, 18, 0), nTime: 3, dtSeconds: 900)
        let dni = Zensun.calculateBackwardsDNI(directRadiation: directRadiation, latitude: 36.5, longitude: -4.875, timerange: time)
        #expect(arraysEqual(dni, [269.71817, 90.78779, 0.8272189], accuracy: 0.01))
    }

    @Test(arguments: [100.0, 230.0, 400.0, 500.0, 800.0])
    func dniAcrossClearSkyTransition(beam: Double) {
        // At the equator near equinox, one hour spans approximately 0° to 15°.
        // Keep the beam constant before limiting so the same inputs can be
        // compared at hourly, quarter-hourly and one-second resolution.
        for sunrise in [true, false] {
            let end = Timestamp(2026, 3, 20, sunrise ? 7 : 18)
            let longitude = -15 * end.getSunEquationOfTime()
            let site = Zensun.SolarSite(latitude: 0, longitude: longitude)
            let hour = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
            let quarters = TimerangeDt(start: end.add(-2700), nTime: 4, dtSeconds: 900)
            let sun = Zensun.SolarBeamInterval(timestamp: end, site: site, width: .pi / 12)
            var reference = 0.0
            for second in 0..<3600 {
                let angle = sun.start + (Double(second) + 0.5) * sun.width / 3600
                let mu = sun.cosZenith(at: angle)
                reference += sun.limitedDNI(beam, at: mu)
            }
            reference /= 3600
            let direct = quarters.map { timestamp in
                let sample = Zensun.SolarBeamInterval(timestamp: timestamp, site: site, width: .pi / 48)
                return Float(beam * sample.daylightProjection.integral / sample.width)
            }
            let hourly = Zensun.calculateBackwardsDNI(directRadiation: [direct.mean()], latitude: 0, longitude: longitude, timerange: hour)
            let fine = Zensun.calculateBackwardsDNI(directRadiation: direct, latitude: 0, longitude: longitude, timerange: quarters)
            #expect(abs(Double(hourly[0]) - reference) < 1.5)
            #expect(abs(Double(fine.mean()) - reference) < 1.5)
        }
    }

    @Test func dniSpreadUsesGeometry() async throws {
        struct SpreadReader: GenericReaderProtocol {
            let modelLat: Float = 0
            let modelLon: Float
            let modelElevation: ElevationOrSea = .noData
            let targetElevation: Float = 0
            let modelDtSeconds = 3600
            let spread: Float

            func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
            func prefetchData(variable: Era5Variable, time: TimerangeDtAndSettings) async throws {}
            func get(variable: Era5Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
                #expect(variable == .direct_radiation_spread)
                return DataAndUnit([spread, spread, 0, .nan], .wattPerSquareMetre)
            }
        }

        // Five minutes of sunlight span 1.25° of hour angle. The full interval
        // cancels when converting between horizontal and normal standard deviations.
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 1.25 - 15 * end.getSunEquationOfTime()
        let time = TimerangeDt(start: end.add(-3600), nTime: 4, dtSeconds: 3600)
        let angle = 1.25 * Double.pi / 180
        let factor = Float(angle / (1 - cos(angle))) / cos(end.getSunDeclination().degreesToRadians)
        let variable = try #require(ForecastVariable(rawValue: "direct_normal_irradiance_spread"))
        for spread: Float in [1, 2] {
            let source = SpreadReader(modelLon: longitude, spread: spread)
            let reader = VariableHourlyDeriver(reader: source, options: try GenericReaderOptions(), domainRegistry: .copernicus_era5_ensemble)
            let result = try #require(await reader.get(variable: variable, time: time.toSettings()))
            #expect(arraysEqual(result.data, [0, spread * factor, 0, .nan], accuracy: 0.001))
        }
    }

    @Test func weakBeamBelowThreeDegrees() {
        // At 2° a weak beam is below the Meinel limit and should project unchanged.
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 2 - 15 * end.getSunEquationOfTime()
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 900)
        let mu = sin(Float(2).degreesToRadians) * cos(end.getSunDeclination().degreesToRadians)
        let dni = Zensun.calculateInstantDNI(directRadiation: [10 * mu], latitude: 0, longitude: longitude, timerange: time)
        #expect(arraysEqual(dni, [10], accuracy: 0.001))
    }

    @Test func dniFiveMinutesOfDaylight() {
        // At the equator, 1.25° of hour angle places sunrise at 05:55 or sunset at 18:05.
        // The same horizontal energy averages 1 W/m² over the hour and 12 W/m² over five minutes.
        for sunrise in [true, false] {
            let end = Timestamp(2026, 3, 20, sunrise ? 6 : 19)
            let longitude = (sunrise ? Float(1.25) : -1.25) - 15 * end.getSunEquationOfTime()
            let hour = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
            let daylight = TimerangeDt(start: sunrise ? end : end.add(-3300), nTime: 1, dtSeconds: 300)
            let hourly = Zensun.calculateBackwardsDNI(directRadiation: [1], latitude: 0, longitude: longitude, timerange: hour)
            // Align solar time at sunset. Each interval uses its own endpoint equation of time.
            let daylightLongitude = (sunrise ? Float(1.25) : -1.25) - 15 * daylight.range.lowerBound.getSunEquationOfTime()
            let sunlit = Zensun.calculateBackwardsDNI(directRadiation: [12], latitude: 0, longitude: daylightLongitude, timerange: daylight)
            #expect(arraysEqual(hourly, [0.22628218], accuracy: 0.001))
            #expect(arraysEqual(sunlit, [2.7153862], accuracy: 0.001))
            #expect(abs(hourly[0] * 60 - sunlit[0] * 5) < 0.01)
        }
    }

    @Test func dniAtHorizon() {
        // At the equator, place sunrise one minute before 06:00 UTC.
        // Even 1 W/m² exceeds the possible horizontal mean for that hour.
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 0.25 - 15 * end.getSunEquationOfTime()
        let time = TimerangeDt(start: end.add(-3600), nTime: 2, dtSeconds: 3600)
        let dni = Zensun.calculateBackwardsDNI(directRadiation: [1, 1], latitude: 0, longitude: longitude, timerange: time)
        let instant = Zensun.calculateBackwardsDNI(directRadiation: [1, 1], latitude: 0, longitude: longitude, timerange: time, convertToInstant: true)
        #expect(arraysEqual(dni, [0, 1.4343927e-06], accuracy: 0.0000001))
        #expect(arraysEqual(instant, [0, 0.0010272535], accuracy: 0.00001))

        let direct = Zensun.calculateInstantRadiation([1, 1], latitude: 0, longitude: longitude, timerange: time, output: .direct)
        #expect(arraysEqual(direct, [0.0, 6.0225034], accuracy: 0.01))
        #expect(arraysEqual(Zensun.calculateInstantDNI(directRadiation: direct, latitude: 0, longitude: longitude, timerange: time), instant, accuracy: 0.01))

        // Mirror the interval with sunset one minute after 18:00 UTC.
        let evening = Timestamp(2026, 3, 20, 19)
        let west = -0.25 - 15 * evening.getSunEquationOfTime()
        let sunset = TimerangeDt(start: evening, nTime: 2, dtSeconds: 3600)
        let mean = Zensun.calculateBackwardsDNI(directRadiation: [1, 1], latitude: 0, longitude: west, timerange: sunset)
        let endpoint = Zensun.calculateBackwardsDNI(directRadiation: [1, 1], latitude: 0, longitude: west, timerange: sunset, convertToInstant: true)
        #expect(arraysEqual(mean, [1.4339823e-06, 0], accuracy: 0.0000001))
        #expect(arraysEqual(endpoint, [0, 0], accuracy: 0.01))
    }

    @Test func lowSunTrackerDNI() {
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 5 - 15 * end.getSunEquationOfTime()
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 900)
        let mu = sin(Float(5).degreesToRadians) * cos(end.getSunDeclination().degreesToRadians)
        let total = Zensun.calculateInstantRadiation([60], latitude: 0, longitude: longitude, timerange: time, output: .shortwave)[0]
        let dni = Zensun.calculateBackwardsDNI(directRadiation: [30], latitude: 0, longitude: longitude, timerange: time, convertToInstant: true)[0]
        let tracker = Zensun.calculateTiltedIrradiance(directRadiation: [30], shortwaveRadiation: [60], tilt: .nan, azimuth: .nan, latitude: 0, longitude: longitude, timerange: time, convertBackwardsToInstant: true)
        let skyView = (1 + mu) / 2
        let sky = (total - dni * mu) * skyView
        let ground = total * 0.2 * (1 - skyView)
        #expect(abs(tracker[0] - sky - ground - dni) < 0.001)
    }

    @Test func gTIFiveMinutesOfDaylight() {
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 1.25 - 15 * end.getSunEquationOfTime()
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
        let flat = Zensun.calculateTiltedIrradiance(directRadiation: [1], diffuseRadiation: [2], tilt: 0, azimuth: 0, latitude: 0, longitude: longitude, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(flat, [3], accuracy: 0.001))
        let tracker = Zensun.calculateTiltedIrradiance(directRadiation: [1], diffuseRadiation: [0], tilt: .nan, azimuth: .nan, latitude: 0, longitude: longitude, timerange: time, convertBackwardsToInstant: false)
        // Excess beam contributes to diffuse sky light. The tracker also receives ground reflection.
        #expect(arraysEqual(tracker, [0.82998574], accuracy: 0.001))
    }

    @Test(arguments: [900, 1800, 3600, 10800])
    func lowSunInterpolationWeight(dtSeconds: Int) {
        // Set the next interval's ending elevation at the equator. With a zero
        // following mean the endpoint ratio directly measures its influence.
        let end = Timestamp(2026, 3, 20, 18)
        let time = TimerangeDt(start: end.add(-dtSeconds), nTime: 1, dtSeconds: dtSeconds)
        let cases: [(elevation: Float, ratio: Float)] = [(-1, 1), (0, 1), (1.5, 0.75), (3, 0.5), (5, 0.5)]
        for (elevation, ratio) in cases {
            let longitude = -elevation - 15 * end.getSunEquationOfTime()
            let direct = Zensun.calculateInstantRadiation([1], latitude: 0, longitude: longitude, timerange: time, output: .direct)
            let total = Zensun.calculateInstantRadiation([1], latitude: 0, longitude: longitude, timerange: time, output: .shortwave)
            let fallingDirect = Zensun.calculateInstantRadiation([1, 0], latitude: 0, longitude: longitude, timerange: time, output: .direct)
            let fallingTotal = Zensun.calculateInstantRadiation([1, 0], latitude: 0, longitude: longitude, timerange: time, output: .shortwave)
            #expect(abs(fallingDirect[0] / direct[0] - ratio) < 0.001)
            #expect(abs(fallingTotal[0] / total[0] - ratio) < 0.001)
        }
    }

    @Test func shortwaveInstantAtSunrise() {
        let latitude: Float = 52.528915
        let longitude: Float = 13.423877
        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 3), nTime: 1, dtSeconds: 3600)
        let limit = Zensun.extraTerrestrialRadiationInstant(latitude: latitude, longitude: longitude, timerange: time)
        // Berlin at 03:00 UTC. The unbounded Haurwitz ratio amplified 2 W/m² to 92 W/m².
        let sunrise = Zensun.calculateInstantRadiation([2, 10], latitude: latitude, longitude: longitude, timerange: time, output: .shortwave)
        #expect(arraysEqual(sunrise, [0.11590403], accuracy: 0.001))
        for input: [Float] in [[2], [2, .nan]] {
            let isolated = Zensun.calculateInstantRadiation(input, latitude: latitude, longitude: longitude, timerange: time, output: .shortwave)
            #expect(arraysEqual(isolated, limit, accuracy: 0.001))
        }
        let zero = Zensun.calculateInstantRadiation([0, 10], latitude: latitude, longitude: longitude, timerange: time, output: .shortwave)
        #expect(arraysEqual(zero, [0]))
    }

    @Test func clearSkyShortwaveInstant() async throws {
        struct ClearSkyReader: GenericReaderProtocol {
            let modelLat: Float = 52.528915
            let modelLon: Float = 13.423877
            let modelElevation: ElevationOrSea = .noData
            let targetElevation: Float = 46
            let modelDtSeconds = 3600

            func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
            func prefetchData(variable: DwdSisVariable, time: TimerangeDtAndSettings) async throws {}
            func get(variable: DwdSisVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
                #expect(variable == .shortwave_radiation_clear_sky)
                #expect(time.dtSeconds == 3600)
                #expect(time.time.count == 7)
                return DataAndUnit([1, 0, 20, 113, 254, .nan, 500], .wattPerSquareMetre)
            }
        }

        let reader = VariableHourlyDeriver(reader: ClearSkyReader(), options: try GenericReaderOptions(), domainRegistry: .dwd_sis_europe_africa_v4)
        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 2), nTime: 6, dtSeconds: 3600)
        let variable = try #require(ForecastVariable(rawValue: "shortwave_radiation_clear_sky_instant"))
        let result = try #require(await reader.get(variable: variable, time: time.toSettings()))
        #expect(result.unit == .wattPerSquareMetre)
        #expect(arraysEqual(result.data, [0.0, 0.0, 49.491024, 177.74243, 312.21722, .nan], accuracy: 0.01))
    }

    @Test func nonnegativeRadiationComponents() async throws {
        struct RadiationReader<Variable: GenericVariable>: GenericReaderProtocol {
            typealias MixingVar = Variable
            let modelLat: Float = 52.528915
            let modelLon: Float = 13.423877
            let modelElevation: ElevationOrSea = .noData
            let targetElevation: Float = 46
            let modelDtSeconds = 3600

            func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
            func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws {}
            func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
                // Quarter-hour crossings from the Berlin cloud transition and clearing cases.
                switch variable.rawValue {
                case "shortwave_radiation":
                    return DataAndUnit([842.65, 184.79, 100, -2, 80, .nan, 120], .wattPerSquareMetre)
                case "direct_radiation", "diffuse_radiation":
                    return DataAndUnit([861.88, 252.36, -5, 1, .nan, 20, 40], .wattPerSquareMetre)
                default:
                    Issue.record("Unexpected radiation input")
                    return DataAndUnit([], .wattPerSquareMetre)
                }
            }
        }

        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 10), nTime: 7, dtSeconds: 900)
        let options = try GenericReaderOptions()
        func check<V: GenericVariable>(_ source: RadiationReader<V>, domain: DomainRegistry, stored: String, derived: String) async throws {
            let reader = VariableHourlyDeriver(reader: source, options: options, domainRegistry: domain)
            func read(_ name: String) async throws -> [Float] {
                let variable = try #require(ForecastVariable(rawValue: name))
                let result = try #require(await reader.get(variable: variable, time: time.toSettings()))
                return result.data
            }
            let shortwave = try await read("shortwave_radiation")
            let component = try await read(stored)
            let residual = try await read(derived)
            #expect(arraysEqual(shortwave, [842.65, 184.79, 100, 0, 80, .nan, 120]))
            #expect(arraysEqual(component, [861.88, 252.36, 0, 1, .nan, 20, 40]))
            #expect(arraysEqual(residual, [0, 0, 100, 0, .nan, .nan, 80]))

            let flat = try await read("global_tilted_irradiance")
            let instant = try await read("shortwave_radiation_instant")
            let flatInstant = try await read("global_tilted_irradiance_instant")
            #expect(arraysEqual(flat, shortwave))
            #expect(arraysEqual(flatInstant, instant))

            // A north-facing vertical panel sees ground reflection and half the diffuse sky.
            // The instant at the second crossing also depends on the next quarter-hour.
            let north = VariableHourlyDeriver(reader: source, options: try GenericReaderOptions(tilt: 90, azimuth: 180), domainRegistry: domain)
            let hasDirect = stored == "direct_radiation"
            let averaged: [Float] = hasDirect ? [84.265, 18.479] : [505.59, 110.874]
            let endpoint: [Float] = hasDirect ? [51.624336, 22.087774] : [309.746, 60.759476]
            for (name, expected) in [("global_tilted_irradiance", averaged), ("global_tilted_irradiance_instant", endpoint)] {
                let variable = try #require(ForecastVariable(rawValue: name))
                let result = try #require(await north.get(variable: variable, time: time.toSettings()))
                #expect(arraysEqual(Array(result.data.prefix(2)), expected, accuracy: 0.01))
            }
        }
        try await check(RadiationReader<DwdSisVariable>(), domain: .dwd_sis_europe_africa_v4, stored: "direct_radiation", derived: "diffuse_radiation")
        try await check(RadiationReader<Gfs013Variable>(), domain: .ncep_gfs013, stored: "diffuse_radiation", derived: "direct_radiation")
    }

    @Test func instantRadiationSharedGeometry() {
        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 3), nTime: 5, dtSeconds: 3600)
        let latitude: Float = 52.528915
        let longitude: Float = 13.423877
        let direct: [Float] = [1, 10, 73, .nan, 318, 453]
        let total: [Float] = [1, 10, .nan, 277, 429, 575]
        // Compare with separate conversions when either input lacks the next hour.
        for (beam, sw) in [(direct, total), (Array(direct.dropLast()), total), (direct, Array(total.dropLast()))] {
            let horizontal = Zensun.calculateInstantRadiation(beam, latitude: latitude, longitude: longitude, timerange: time, output: .direct)
            let shortwave = Zensun.calculateInstantRadiation(sw, latitude: latitude, longitude: longitude, timerange: time, output: .shortwave)
            let bounded = zip(horizontal, shortwave).map { direct, total in total.isNaN ? direct : min(direct, total) }
            let dni = Zensun.calculateInstantDNI(directRadiation: bounded, latitude: latitude, longitude: longitude, timerange: time)
            let diffuse = zip(shortwave, horizontal).map(Zensun.radiationResidual)
            for (output, expected) in [(Zensun.InstantRadiationOutput.direct, bounded), (.dni, dni), (.diffuse, diffuse)] {
                let values = Zensun.calculateInstantRadiation(beam, component: .shortwave(sw), latitude: latitude, longitude: longitude, timerange: time, output: output)
                #expect(arraysEqual(values, expected))
            }
        }
    }

    @Test func tiltedIrradianceDiffuseInput() {
        let time = TimerangeDt(start: Timestamp(2026, 3, 20, 12), nTime: 2, dtSeconds: 3600)
        let direct: [Float] = [200, 300, 100]
        let diffuse: [Float] = [100, 50, 200]
        let total: [Float] = [300, 350, 300]
        for instant in [false, true] {
            for (beam, sky) in [(direct, diffuse), (Array(direct.dropLast()), diffuse), (direct, Array(diffuse.dropLast()))] {
                let actual = Zensun.calculateTiltedIrradiance(directRadiation: beam, diffuseRadiation: sky, tilt: 45, azimuth: 0, latitude: 40, longitude: 0, timerange: time, convertBackwardsToInstant: instant)
                let shortwave = Array(total.prefix(min(beam.count, sky.count)))
                let expected = Zensun.calculateTiltedIrradiance(directRadiation: beam, shortwaveRadiation: shortwave, tilt: 45, azimuth: 0, latitude: 40, longitude: 0, timerange: time, convertBackwardsToInstant: instant)
                #expect(actual == expected)
            }
        }
    }

    @Test func tiltedIrradiancePartialLookahead() {
        let time = TimerangeDt(start: Timestamp(2026, 3, 20, 12), nTime: 1, dtSeconds: 3600)
        func tilted(_ direct: [Float], _ shortwave: [Float]) -> [Float] {
            Zensun.calculateTiltedIrradiance(directRadiation: direct, shortwaveRadiation: shortwave, tilt: 45, azimuth: 0, latitude: 40, longitude: 0, timerange: time, convertBackwardsToInstant: true)
        }

        // Missing lookahead for one component must leave the other component's interpolation intact.
        let directOnly = tilted([200, 0], [500])
        let shortwaveOnly = tilted([200], [500, 300])
        #expect(arraysEqual(directOnly, tilted([200, 0], [500, .nan])))
        #expect(arraysEqual(shortwaveOnly, tilted([200, .nan], [500, 300])))
        let neither = tilted([200], [500])
        #expect(abs(directOnly[0] - neither[0]) > 1)
        #expect(abs(shortwaveOnly[0] - neither[0]) > 1)
    }

    @Test func instantRadiationBalance() async throws {
        struct RadiationReader: GenericReaderProtocol {
            let modelLat: Float = 52.528915
            let modelLon: Float = 13.423877
            let modelElevation: ElevationOrSea = .noData
            let targetElevation: Float = 46
            let modelDtSeconds = 3600

            func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }
            func prefetchData(variable: IconVariable, time: TimerangeDtAndSettings) async throws {
                #expect(time.dtSeconds == 3600)
                #expect(time.time.count == 2)
            }
            func get(variable: IconVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
                #expect(time.dtSeconds == 3600)
                let start = (time.range.lowerBound.timeIntervalSince1970 - Timestamp(2026, 6, 26, 2).timeIntervalSince1970) / 3600
                let range = start..<(start + time.time.count)
                switch variable.rawValue {
                case "direct_radiation":
                    let values: [Float] = [1, 1, 10, 73, 184, 0, 0, .nan, 100]
                    return DataAndUnit(Array(values[range]), .wattPerSquareMetre)
                case "diffuse_radiation":
                    let values: [Float] = [1, 1, 0, 40, 70, 100, 0, 20, 50]
                    return DataAndUnit(Array(values[range]), .wattPerSquareMetre)
                default:
                    Issue.record("Unexpected radiation input")
                    return DataAndUnit([], .wattPerSquareMetre)
                }
            }
        }

        let source = RadiationReader()
        let reader = VariableHourlyDeriver(reader: source, options: try GenericReaderOptions(), domainRegistry: .dwd_icon_d2)
        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 2), nTime: 8, dtSeconds: 3600)
        func read(_ name: String) async throws -> [Float] {
            let variable = try #require(ForecastVariable(rawValue: name))
            let result = try #require(await reader.get(variable: variable, time: time.toSettings()))
            #expect(result.unit == .wattPerSquareMetre)
            return result.data
        }

        // Berlin at night, sunrise, a direct-only hour, mixed sky, overcast, zero and missing radiation.
        let total = try await read("shortwave_radiation_instant")
        let direct = try await read("direct_radiation_instant")
        let diffuse = try await read("diffuse_radiation_instant")
        let dni = try await read("direct_normal_irradiance_instant")
        #expect(arraysEqual(total, [0.0, 0.11590403, 28.593489, 177.74243, 198.48921, 57.38998, 0.0, .nan], accuracy: 0.01))
        #expect(arraysEqual(direct, [0.0, 0.11590403, 28.593489, 122.55888, 119.271095, 0.0, 0.0, .nan], accuracy: 0.01))
        #expect(arraysEqual(diffuse, [0.0, 0.0, 0.0, 55.183548, 79.21812, 57.38998, 0.0, .nan], accuracy: 0.01))
        #expect(arraysEqual(dni, [0.0, 4.30244, 192.43561, 419.38928, 272.6818, 0.0, 0.0, .nan], accuracy: 0.01))
        #expect(arraysEqual(zip(direct, diffuse).map(+), total, accuracy: 0.001))
        let flat = try await read("global_tilted_irradiance_instant")
        #expect(arraysEqual(flat, total, accuracy: 0.001))

        // The final requested timestamp must use the same next hour as a longer query.
        let single = TimerangeDt(start: Timestamp(2026, 6, 26, 5), nTime: 1, dtSeconds: 3600)
        for (name, expected) in [("direct_normal_irradiance_instant", dni), ("shortwave_radiation_instant", total), ("global_tilted_irradiance_instant", flat)] {
            let variable = try #require(ForecastVariable(rawValue: name))
            _ = try await reader.prefetchData(variable: variable, time: single.toSettings())
            let result = try #require(await reader.get(variable: variable, time: single.toSettings()))
            #expect(arraysEqual(result.data, [expected[3]], accuracy: 0.001))
        }

        // A tilted panel needs the next hour for both direct and total radiation.
        let tilted = VariableHourlyDeriver(reader: source, options: try GenericReaderOptions(tilt: 45, azimuth: 0), domainRegistry: .dwd_icon_d2)
        let variable = try #require(ForecastVariable(rawValue: "global_tilted_irradiance_instant"))
        _ = try await tilted.prefetchData(variable: variable, time: single.toSettings())
        let full = try #require(await tilted.get(variable: variable, time: time.toSettings()))
        let one = try #require(await tilted.get(variable: variable, time: single.toSettings()))
        #expect(arraysEqual(one.data, [full.data[3]], accuracy: 0.001))
    }

    @Test(arguments: [3600, 10800])
    func verticalPanelAcrossSolarNoon(dtSeconds: Int) {
        // A vertical east or west panel receives direct sunlight during half the step.
        let end = Timestamp(2026, 3, 20, 12).add(dtSeconds / 2)
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: dtSeconds)
        let longitude = -15 * end.getSunEquationOfTime()
        let halfWidth = Double(dtSeconds) * .pi / 86400
        let beam = 800 * cos(Double(end.getSunDeclination()) * .pi / 180)
        let horizontal = Float(beam * sin(halfWidth) / halfWidth)
        let panelDirect = Float(beam * (1 - cos(halfWidth)) / (2 * halfWidth))
        for azimuth: Float in [-90, 90] {
            let tilted = Zensun.calculateTiltedIrradiance(directRadiation: [horizontal], diffuseRadiation: [0], tilt: 90, azimuth: azimuth, latitude: 0, longitude: longitude, timerange: time, convertBackwardsToInstant: false)
            #expect(arraysEqual(tilted, [panelDirect + 0.1 * horizontal], accuracy: 0.001))
        }
    }

    @Test func tiltTrackerAcrossPanelPlane() {
        // West-facing tilt tracker at the equator, 08:30–09:30 solar time.
        let end = Timestamp(2026, 3, 20, 9, 30)
        let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
        let longitude = -15 * end.getSunEquationOfTime()
        let cosDeclination = cos(Double(end.getSunDeclination()) * .pi / 180)
        var horizontal = 0.0
        var reference = 0.0
        for second in 0..<3600 {
            let angle = (-52.5 + (Double(second) + 0.5) / 240) * .pi / 180
            let up = cosDeclination * cos(angle)
            let west = cosDeclination * sin(angle)
            let incidence = up * up + west * sqrt(1 - up * up)
            horizontal += 800 * up / 3600
            reference += 800 * (max(0, incidence) + 0.1 * up * (1 - up)) / 3600
        }
        let tilted = Zensun.calculateTiltedIrradiance(directRadiation: [Float(horizontal)], diffuseRadiation: [0], tilt: .nan, azimuth: 90, latitude: 0, longitude: longitude, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(tilted, [Float(reference)], accuracy: 0.01))
    }

    @Test func sunshineAcrossHorizon() {
        for sunrise in [true, false] {
            let end = Timestamp(2026, 3, 20, sunrise ? 6 : 19)
            let longitude = (sunrise ? Float(7.5) : -7.5) - 15 * end.getSunEquationOfTime()
            let time = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
            let daylightAngle = Double.pi / 24
            let cosDeclination = cos(Double(end.getSunDeclination()) * .pi / 180)
            let projection = cosDeclination * (1 - cos(daylightAngle)) / (2 * daylightAngle)
            let radius = Double(end.getSunRadius())
            let normal = Double(Zensun.solarConstant) / (radius * radius)
            // Independent one-second midpoints across the 30 sunlit minutes.
            for beam in [0.0, 60, 120, 180, 800] {
                let direct = Float(beam * projection)
                let duration = Zensun.calculateBackwardsSunshineDuration(directRadiation: [direct], latitude: 0, longitude: longitude, timerange: time)
                var seconds = 0.0
                for sample in 0..<1800 {
                    let mu = cosDeclination * sin(daylightAngle * (Double(sample) + 0.5) / 1800)
                    let limit = 1.1 * normal * pow(0.7, pow(1 / mu, 0.678))
                    seconds += min(1, max(0, (min(beam, limit) - 60) / 120))
                }
                #expect(abs(Double(duration[0]) - seconds) < 1)
            }
        }
    }

    @Test func diffuseRadiationPartialDaylight() {
        // At the equator the final half-hour contains all the energy of the hour.
        let end = Timestamp(2026, 3, 20, 6)
        let longitude = 7.5 - 15 * end.getSunEquationOfTime()
        let hour = TimerangeDt(start: end, nTime: 1, dtSeconds: 3600)
        let halfHour = TimerangeDt(start: end, nTime: 1, dtSeconds: 1800)
        let full = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: [20], latitude: 0, longitude: longitude, timerange: hour)
        let sunlit = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: [40], latitude: 0, longitude: longitude, timerange: halfHour)
        #expect(full[0] > 0 && full[0] < 20)
        #expect(abs(2 * full[0] - sunlit[0]) < 0.001)
    }

    @Test func gTIInstantOrientation() {
        let time = TimerangeDt(start: Timestamp(2026, 6, 26, 5), nTime: 1, dtSeconds: 3600)
        let flat = Zensun.calculateTiltedIrradiance(directRadiation: [73], diffuseRadiation: [0], tilt: 0, azimuth: 0, latitude: 52.528915, longitude: 13.423877, timerange: time, convertBackwardsToInstant: true)
        #expect(arraysEqual(flat, [103.340096], accuracy: 0.01))
        let west = Zensun.calculateTiltedIrradiance(directRadiation: [73], diffuseRadiation: [0], tilt: 90, azimuth: 90, latitude: 52.528915, longitude: 13.423877, timerange: time, convertBackwardsToInstant: true)
        // The west-facing panel receives only ground reflection in the morning.
        #expect(arraysEqual(west, [10.334009], accuracy: 0.01))
    }

    @Test func gTI() {
        let directRadiation = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 116.0, 305.0, 485.0, 615.0, 680.0, 681.0, 579.0, 428.0, 272.0, 87.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let diffuseRadiation = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 130.0, 118.0, 224.0, 315.0, 316.0, 318.0, 280.0, 215.0, 139.0, 40.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let time = TimerangeDt(start: Timestamp(2022, 7, 31), nTime: 24, dtSeconds: 3600)
        let gti = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation, diffuseRadiation: diffuseRadiation, tilt: 45, azimuth: 0, latitude: -22.5, longitude: 17, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(gti, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 3.665144, 123.67063, 113.10868, 218.05019, 338.0004, 363.4627, 365.03726, 302.6463, 207.05199, 130.68184, 39.52037, 1.3937273, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))

        let gtiInstant = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation, diffuseRadiation: diffuseRadiation, tilt: 45, azimuth: 0, latitude: -22.5, longitude: 17, timerange: time, convertBackwardsToInstant: true)
        #expect(arraysEqual(gtiInstant, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 13.284322, 133.7789, 158.98111, 277.67172, 357.4089, 370.79544, 339.29068, 254.5925, 165.88307, 78.02362, 22.429539, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))

        let gtiTrackHorizontal = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation, diffuseRadiation: diffuseRadiation, tilt: 45, azimuth: .nan, latitude: -22.5, longitude: 17, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(gtiTrackHorizontal, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 50.903973, 531.64386, 796.83777, 1037.8748, 1185.117, 1205.1359, 1210.1901, 1106.3274, 939.0095, 751.7181, 374.0366, 28.51953, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))

        let gtiTrackVertical = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation, diffuseRadiation: diffuseRadiation, tilt: .nan, azimuth: 0, latitude: -22.5, longitude: 17, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(gtiTrackVertical, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.946903, 102.896996, 108.38621, 206.78061, 326.31055, 420.6369, 420.2727, 289.0208, 196.6043, 122.39961, 35.45288, 1.1557517, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))

        let gtiBiAxialTracking = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation, diffuseRadiation: diffuseRadiation, tilt: .nan, azimuth: .nan, latitude: -22.5, longitude: 17, timerange: time, convertBackwardsToInstant: false)
        #expect(arraysEqual(gtiBiAxialTracking, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 64.95622, 583.8418, 838.4215, 1045.484, 1184.8881, 1209.3486, 1214.2448, 1106.1366, 945.81226, 788.01404, 433.4307, 37.114285, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
    }

    @Test func diffuseRadiation() {
        let directRadiation = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 7.0, 116.0, 305.0, 485.0, 615.0, 680.0, 681.0, 579.0, 428.0, 272.0, 87.0, 3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let diffuseRadiation = [Float(0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 130.0, 118.0, 224.0, 315.0, 316.0, 318.0, 280.0, 215.0, 139.0, 40.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let swrad = zip(directRadiation, diffuseRadiation).map(+)
        let time = TimerangeDt(start: Timestamp(2022, 7, 31), nTime: 24, dtSeconds: 3600)
        let diff = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: swrad, latitude: -22.5, longitude: 17, timerange: time)
        // Note: Differences to the actual diffuse radiation are expected!
        #expect(arraysEqual(diff, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 8.588602, 120.752716, 131.05075, 176.80937, 248.62975, 224.52373, 230.76805, 177.83488, 145.87494, 129.93073, 82.64599, 4.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
    }

    @Test func sarahInterpolation() {
        let time = TimerangeDt(start: Timestamp(2006, 5, 18), nTime: 24 * 2, dtSeconds: 1800)
        let grid = RegularGrid(nx: 1, ny: 1, latMin: 52.25, lonMin: 21, dx: 1, dy: 1)
        var rad = [0.0, 0.0, 0.0, 1.0, 4.0, 23.0, 113.0, 190.0, 284.0, 287.0, 407.0, 568.0, 638.0, 691.0, 706.0, 738.0, 692.0, 559.0, 361.0, 380.0, 420.0, 700.0, 631.0, 659.0, 502.0, 464.0, Float.nan, .nan, .nan, .nan, .nan, .nan, 62.0, 34.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        rad.interpolateInplaceSolarSatellite(time: time, grid: grid, locationRange: 0..<1)
        #expect(arraysEqual(rad, [0.0, 0.0, 0.0, 1.0, 4.0, 23.0, 113.0, 190.0, 284.0, 287.0, 407.0, 568.0, 638.0, 691.0, 706.0, 738.0, 692.0, 559.0, 361.0, 380.0, 420.0, 700.0, 631.0, 659.0, 502.0, 464.0, 396.16815, 328.8865, 264.08337, 203.53566, 148.82379, 101.2896, 62.0, 34.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], accuracy: 0.01))
    }

    @Test func _3to6HourlyInterpolation() {
        // data contains 2 locations times 2 members. 4 series in total
        // First step is NaN as usual for model data
        var rad: [Float] = [Float.nan, 0.0, 0.0, 0.0, 210.0, 504.0, 336.0, 51.0, 0.0, 0.0, 0.0, 0.0, 197.0, 564.0, 441.0, 50.0, 0.0, 0.0, 0.0, 0.0, 215.0, 567.0, 442.0, 45.0, 0.0, 0.0, 0.0, 0.0, 189.0, 474.0, 330.0, 34.0, 0.0, 0.0, 0.0, 0.0, 153.0, 481.0, 336.0, 39.0, 0.0, 0.0, 0.0, 0.0, 191.0, 520.0, 402.0, 42.0, 0.0, .nan, 0.0, .nan, 63.0, .nan, 347.0, .nan, 20.0, .nan, 0.0, .nan, 95.0, .nan, 422.0, .nan, 20.0, .nan, 0.0, .nan, 91.0, .nan, 336.0, .nan, 14.0, .nan, 0.0, .nan, 81.0, .nan, 338.0, .nan, 10.0, .nan, 0.0, .nan, 94.0, .nan, 465.0, .nan, 19.0, .nan, 0.0, .nan, 87.0, .nan, 405.0, .nan, 17.0, .nan, 0.0, .nan, 66.0, .nan, 347.0, .nan, 15.0, .nan, 0.0, .nan, 49.0, .nan, 306.0, .nan, 14.0, .nan, 0.0, .nan, 86.0, .nan, 407.0, .nan, 14.0, .nan, 0.0, 0.0, 0.0, 210.0, 504.0, 336.0, 51.0, 0.0, 0.0, 0.0, 0.0, 197.0, 564.0, 441.0, 50.0, 0.0, 0.0, 0.0, 0.0, 215.0, 567.0, 442.0, 45.0, 0.0, 0.0, 0.0, 0.0, 189.0, 474.0, 330.0, 34.0, 0.0, 0.0, 0.0, 0.0, 153.0, 481.0, 336.0, 39.0, 0.0, 0.0, 0.0, 0.0, 191.0, 520.0, 402.0, 42.0, 0.0, .nan, 0.0, .nan, 63.0, .nan, 347.0, .nan, 20.0, .nan, 0.0, .nan, 95.0, .nan, 422.0, .nan, 20.0, .nan, 0.0, .nan, 91.0, .nan, 336.0, .nan, 14.0, .nan, 0.0, .nan, 81.0, .nan, 338.0, .nan, 10.0, .nan, 0.0, .nan, 94.0, .nan, 465.0, .nan, 19.0, .nan, 0.0, .nan, 87.0, .nan, 405.0, .nan, 17.0, .nan, 0.0, .nan, 66.0, .nan, 347.0, .nan, 15.0, .nan, 0.0, .nan, 49.0, .nan, 306.0, .nan, 14.0, .nan, 0.0, .nan, 86.0, .nan, 407.0, .nan, 14.0,.nan, 0.0, 0.0, 0.0, 215.0, 501.0, 333.0, 49.0, 0.0, 0.0, 0.0, 0.0, 212.0, 565.0, 439.0, 48.0, 0.0, 0.0, 0.0, 0.0, 218.0, 568.0, 441.0, 46.0, 0.0, 0.0, 0.0, 0.0, 196.0, 513.0, 339.0, 29.0, 0.0, 0.0, 0.0, 0.0, 162.0, 484.0, 325.0, 39.0, 0.0, 0.0, 0.0, 0.0, 190.0, 515.0, 398.0, 41.0, 0.0, .nan, 0.0, .nan, 68.0, .nan, 310.0, .nan, 17.0, .nan, 0.0, .nan, 96.0, .nan, 419.0, .nan, 19.0, .nan, 0.0, .nan, 93.0, .nan, 333.0, .nan, 13.0, .nan, 0.0, .nan, 61.0, .nan, 314.0, .nan, 8.0, .nan, 0.0, .nan, 96.0, .nan, 459.0, .nan, 18.0, .nan, 0.0, .nan, 87.0, .nan, 404.0, .nan, 16.0, .nan, 0.0, .nan, 61.0, .nan, 332.0, .nan, 15.0, .nan, 0.0, .nan, 39.0, .nan, 279.0, .nan, 14.0, .nan, 0.0, .nan, 87.0, .nan, 380.0, .nan, 12.0, .nan, 0.0, 0.0, 0.0, 215.0, 501.0, 333.0, 49.0, 0.0, 0.0, 0.0, 0.0, 212.0, 565.0, 439.0, 48.0, 0.0, 0.0, 0.0, 0.0, 218.0, 568.0, 441.0, 46.0, 0.0, 0.0, 0.0, 0.0, 196.0, 513.0, 339.0, 29.0, 0.0, 0.0, 0.0, 0.0, 162.0, 484.0, 325.0, 39.0, 0.0, 0.0, 0.0, 0.0, 190.0, 515.0, 398.0, 41.0, 0.0, .nan, 0.0, .nan, 68.0, .nan, 310.0, .nan, 17.0, .nan, 0.0, .nan, 96.0, .nan, 419.0, .nan, 19.0, .nan, 0.0, .nan, 93.0, .nan, 333.0, .nan, 13.0, .nan, 0.0, .nan, 61.0, .nan, 314.0, .nan, 8.0, .nan, 0.0, .nan, 96.0, .nan, 459.0, .nan, 18.0, .nan, 0.0, .nan, 87.0, .nan, 404.0, .nan, 16.0, .nan, 0.0, .nan, 61.0, .nan, 332.0, .nan, 15.0, .nan, 0.0, .nan, 39.0, .nan, 279.0, .nan, 14.0, .nan, 0.0, .nan, 87.0, .nan, 380.0, .nan, 12.0]
        let time = TimerangeDt(start: Timestamp(2025, 4, 30, 12), nTime: 121, dtSeconds: 3*3600)
        /// ifs025 grid, 302260..<302262
        let grid = RegularGrid(nx: 1440, ny: 721, latMin: -90, lonMin: -180, dx: 360 / 1440, dy: 180 / (721 - 1))
        let range: any RandomAccessCollection<Int> = RegularGridSlice(grid: grid, yRange: 209..<209+1, xRange: 1300..<1300+2)
        #expect(range.map{$0} == [302260, 302261])
        rad.interpolateInplaceSolarBackwardsAveraged(time: time, grid: grid, locationRange: range)
        #expect(arraysEqual(rad, [.nan, 0.0, 0.0, 0.0, 210.0, 504.0, 336.0, 51.0, 0.0, 0.0, 0.0, 0.0, 197.0, 564.0, 441.0, 50.0, 0.0, 0.0, 0.0, 0.0, 215.0, 567.0, 442.0, 45.0, 0.0, 0.0, 0.0, 0.0, 189.0, 474.0, 330.0, 34.0, 0.0, 0.0, 0.0, 0.0, 153.0, 481.0, 336.0, 39.0, 0.0, 0.0, 0.0, 0.0, 191.0, 520.0, 402.0, 42.0, 0.0, 0.0, 0.0, 0.0, 126.0, 368.2505, 325.74948, 40.0, 0.0, 0.0, 0.0, 0.0, 190.0, 468.10294, 375.89703, 40.0, 0.0, 0.0, 0.0, 0.0, 182.0, 384.27374, 287.72623, 28.0, 0.0, 0.0, 0.0, 0.0, 162.0, 402.46747, 273.53253, 20.0, 0.0, 0.0, 0.0, 0.0, 188.0, 521.4942, 408.5058, 38.0, 0.0, 0.0, 0.0, 0.0, 174.0, 452.4931, 357.50693, 34.0, 0.0, 0.0, 0.0, 0.0, 132.0, 382.12314, 311.87686, 30.0, 0.0, 0.0, 0.0, 0.0, 98.0, 329.81192, 282.18805, 28.0, 0.0, 0.0, 0.0, 0.0, 172.0, 465.773, 348.22693, 28.0, 0.0, .nan, 0.0, 0.0, 0.0, 210.0, 504.0, 336.0, 51.0, 0.0, 0.0, 0.0, 0.0, 197.0, 564.0, 441.0, 50.0, 0.0, 0.0, 0.0, 0.0, 215.0, 567.0, 442.0, 45.0, 0.0, 0.0, 0.0, 0.0, 189.0, 474.0, 330.0, 34.0, 0.0, 0.0, 0.0, 0.0, 153.0, 481.0, 336.0, 39.0, 0.0, 0.0, 0.0, 0.0, 191.0, 520.0, 402.0, 42.0, 0.0, 0.0, 0.0, 0.0, 126.0, 368.2505, 325.74948, 40.0, 0.0, 0.0, 0.0, 0.0, 190.0, 468.10294, 375.89703, 40.0, 0.0, 0.0, 0.0, 0.0, 182.0, 384.27374, 287.72623, 28.0, 0.0, 0.0, 0.0, 0.0, 162.0, 402.46747, 273.53253, 20.0, 0.0, 0.0, 0.0, 0.0, 188.0, 521.4942, 408.5058, 38.0, 0.0, 0.0, 0.0, 0.0, 174.0, 452.4931, 357.50693, 34.0, 0.0, 0.0, 0.0, 0.0, 132.0, 382.12314, 311.87686, 30.0, 0.0, 0.0, 0.0, 0.0, 98.0, 329.81192, 282.18805, 28.0, 0.0, 0.0, 0.0, 0.0, 172.0, 465.773, 348.22693, 28.0, 0.0, .nan, 0.0, 0.0, 0.0, 215.0, 501.0, 333.0, 49.0, 0.0, 0.0, 0.0, 0.0, 212.0, 565.0, 439.0, 48.0, 0.0, 0.0, 0.0, 0.0, 218.0, 568.0, 441.0, 46.0, 0.0, 0.0, 0.0, 0.0, 196.0, 513.0, 339.0, 29.0, 0.0, 0.0, 0.0, 0.0, 162.0, 484.0, 325.0, 39.0, 0.0, 0.0, 0.0, 0.0, 190.0, 515.0, 398.0, 41.0, 0.0, 0.0, 0.0, 0.0, 136.0, 334.43414, 285.56586, 34.0, 0.0, 0.0, 0.0, 0.0, 192.0, 467.47922, 370.52078, 38.0, 0.0, 0.0, 0.0, 0.0, 186.00002, 384.55472, 281.44528, 26.0, 0.0, 0.0, 0.0, 0.0, 122.0, 376.0488, 251.95128, 16.0, 0.0, 0.0, 0.0, 0.0, 192.0, 517.78674, 400.2133, 36.0, 0.0, 0.0, 0.0, 0.0, 174.00002, 454.53775, 353.46222, 32.0, 0.0, 0.0, 0.0, 0.0, 122.0, 360.95975, 303.04025, 30.0, 0.0, 0.0, 0.0, 0.0, 78.0, 292.83386, 265.16614, 28.000002, 0.0, 0.0, 0.0, 0.0, 173.99998, 441.4424, 318.5576, 24.0, 0.0, .nan, 0.0, 0.0, 0.0, 215.0, 501.0, 333.0, 49.0, 0.0, 0.0, 0.0, 0.0, 212.0, 565.0, 439.0, 48.0, 0.0, 0.0, 0.0, 0.0, 218.0, 568.0, 441.0, 46.0, 0.0, 0.0, 0.0, 0.0, 196.0, 513.0, 339.0, 29.0, 0.0, 0.0, 0.0, 0.0, 162.0, 484.0, 325.0, 39.0, 0.0, 0.0, 0.0, 0.0, 190.0, 515.0, 398.0, 41.0, 0.0, 0.0, 0.0, 0.0, 136.0, 334.43414, 285.56586, 34.0, 0.0, 0.0, 0.0, 0.0, 192.0, 467.47922, 370.52078, 38.0, 0.0, 0.0, 0.0, 0.0, 186.00002, 384.55472, 281.44528, 26.0, 0.0, 0.0, 0.0, 0.0, 122.0, 376.0488, 251.95128, 16.0, 0.0, 0.0, 0.0, 0.0, 192.0, 517.78674, 400.2133, 36.0, 0.0, 0.0, 0.0, 0.0, 174.00002, 454.53775, 353.46222, 32.0, 0.0, 0.0, 0.0, 0.0, 122.0, 360.95975, 303.04025, 30.0, 0.0, 0.0, 0.0, 0.0, 78.0, 292.83386, 265.16614, 28.000002, 0.0, 0.0, 0.0, 0.0, 173.99998, 441.4424, 318.5576, 24.0, 0.0], accuracy: 0.01))
    }

    @Test func diffuseRadiationAtLowAngles() {
        // https://github.com/open-meteo/open-meteo/issues/1355
        let ghi = [Float(0.0), 0.0, 0.0, 1.0, 21.0, 39.0, 152.0, 422.0, 560.0, 682.0, 701.0, 614.0, 723.0, 654.0, 421.0, 602.0, 106.0, 332.0, 194.0, 52.0, 31.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 10.0, 55.0, 103.0, 202.0, 253.0, 337.0, 228.0, 147.0, 97.0, 50.0, 53.0, 41.0, 41.0, 27.0, 16.0, 6.0, 22.0, 16.0, 0.0, 0.0, 0.0]
        let diff = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: ghi, latitude: 60.51212 , longitude: 10.296539, timerange: TimerangeDt(range: Timestamp(1748217600)..<Timestamp(1748390400), dtSeconds: 3600))
        #expect(arraysEqual(diff, [0.0, 0.0, 0.0, 1.0, 20.961174, 37.789276, 114.43146, 137.55342, 145.1971, 149.67882, 177.92184, 246.6837, 203.1104, 217.12318, 254.10016, 154.01901, 99.252426, 135.10358, 108.76663, 47.262524, 25.668144, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 8.262366, 43.89587, 79.43782, 125.179436, 161.9805, 200.98552, 195.7186, 142.61743, 97.0, 50.0, 53.0, 40.95562, 40.61647, 26.551403, 15.716396, 5.955489, 22.0, 15.882304, 0.0, 0.0, 0.0], accuracy: 0.01))
    }
}
