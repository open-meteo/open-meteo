import Foundation
@testable import App
import Testing
import VaporTesting

@Suite struct ApiTests {
    @Test func commaSeparatedParameters() throws {
        #expect(["", ",,,", ","].commaSeparatedFieldCount == 0)
        #expect([",47.5,,", "", "-1.25,1e2,", "0", "1"].commaSeparatedFieldCount == 5)
        #expect(try Float.load(commaSeparated: [",47.5,,", "", "-1.25,1e2,"]) == [47.5, -1.25, 100])
        #expect(try Int.load(commaSeparated: ["+3,-2", ",,0"]) == [3, -2, 0])
        let variables = try ForecastVariable.load(commaSeparated: ["temperature_2m,", ",wind_speed_10m,temperature_850hPa"])
        #expect(variables.map(\.rawValue) == ["temperature_2m", "wind_speed_10m", "temperature_850hPa"])
        #expect(throws: DecodingError.self) { try Int.load(commaSeparated: ["1", "2,invalid,3"]) }
        #expect(throws: DecodingError.self) { try ForecastVariable.load(commaSeparated: ["temperature_2m,unknown"]) }
    }

    /*@Test func generateS3SyncCommands() throws {
        for domain in DomainRegistry.allCases {
            let d = domain.rawValue
            //print("aws s3 sync --profile hetzner --exclude \"*~\" /var/lib/openmeteo-api/data/\(d) s3://openmeteo-\(domain.bucketName)/data/\(d)")
            print("find /var/lib/openmeteo-api/data/\(d) ! -name '*~' -mtime +4 -print0 | sed -z 's/^/--include=/' | xargs -0 aws s3 sync --profile hetzner /var/lib/openmeteo-api/data/\(d) s3://openmeteo-\(domain.bucketName)/data/\(d) --exclude '*'")
        }
        return
    }*/
    
    /*@Test func parseFlatBufferVariable() throws {
        let t2m = FlatBufferVariable(rawValue: "temperature_2m_minimum_previous_day4")
        #expect(t2m == FlatBufferVariable(variable: .altitude(variable: .temperature, altitude: 2), previousDay: 4, aggregation: .minimum))
    }*/

    @Test func timestampFormatting() {
        let times = [Timestamp(-1801), .noData, Timestamp(-1800), Timestamp(0), Timestamp(-1801)]
        let json = times.iterate(format: .iso8601, utc_offset_seconds: 1800, quotedString: true, onlyDate: false)
        let expected = ["\"1969-12-31T23:59\"", "null", "\"1970-01-01T00:00\"", "\"1970-01-01T00:30\"", "\"1969-12-31T23:59\""]
        #expect(Array(json) == expected)
        #expect(Array(json) == expected)
        let unix = times.iterate(format: .unixtime, utc_offset_seconds: 1800, quotedString: true, onlyDate: true)
        #expect(Array(unix) == ["-1801", "null", "-1800", "0", "-1801"])

        let range = TimerangeDt(start: Timestamp(2024, 3, 1), nTime: 3, dtSeconds: 900)
        let csv = range.iterate(format: .iso8601, utc_offset_seconds: -900, quotedString: false, onlyDate: false)
        #expect(Array(csv) == ["2024-02-29T23:45", "2024-03-01T00:00", "2024-03-01T00:15"])
        let dates = range.iterate(format: .iso8601, utc_offset_seconds: -900, quotedString: true, onlyDate: true)
        #expect(Array(dates) == ["\"2024-02-29\"", "\"2024-03-01\"", "\"2024-03-01\""])
    }

    @Test func timeSelection() throws {
        let current = Timestamp(2024, 02, 03, 12, 24)
        let a = try ApiQueryParameter.forecastTimeRange2(currentTime: current, utcOffset: 3600, pastSteps: nil, forecastSteps: 4, pastStepsMax: 10, forecastStepsMax: 10, forecastStepsDefault: 7, initialStep: nil, dtSeconds: 3600)
        #expect(a?.prettyString() == "2024-02-03T13:00 to 2024-02-03T16:00 (1-hourly)")

        let b = try ApiQueryParameter.forecastTimeRange2(currentTime: current, utcOffset: 3600, pastSteps: nil, forecastSteps: 4, pastStepsMax: 10, forecastStepsMax: 10, forecastStepsDefault: 7, initialStep: 0, dtSeconds: 3600)
        #expect(b?.prettyString() == "2024-02-03T00:00 to 2024-02-03T03:00 (1-hourly)")
    }

    @Test func forecastStepsOutOfRangeReportsGivenValue() throws {
        let current = Timestamp(2024, 02, 03, 12, 24)
        do {
            _ = try ApiQueryParameter.forecastTimeRange2(currentTime: current, utcOffset: 0, pastSteps: nil, forecastSteps: 30, pastStepsMax: 92, forecastStepsMax: 16, forecastStepsDefault: 7, initialStep: nil, dtSeconds: 86400)
            Issue.record("Expected forecast_days=30 to be rejected")
        } catch let error as ForecastApiError {
            #expect(error.reason == "Forecast days is invalid. Allowed range 0 to 16. Given 30.")
        }
    }

    @Test func singleRunDailyRequiresLocalMidnight() throws {
        let timezone = TimezoneWithOffset(utcOffsetSeconds: -4 * 3600, identifier: "America/New_York", abbreviation: "GMT-4")
        let invalidDaily = try JSONDecoder().decode(ApiQueryParameter.self, from: Data("""
        {"run":"2026-06-01T00:00","daily":["temperature_2m_mean"]}
        """.utf8))

        #expect(throws: ForecastApiError.self) {
            try invalidDaily.validateSingleRunAggregationsAlignWithLocalPeriodStart(timezone: timezone)
        }

        let valid = try JSONDecoder().decode(ApiQueryParameter.self, from: Data("""
        {"run":"2026-06-01T04:00","forecast_days":3,"daily":["temperature_2m_mean"]}
        """.utf8))
        try valid.validateSingleRunAggregationsAlignWithLocalPeriodStart(timezone: timezone)

        let current = Timestamp(2026, 6, 24)
        let allowedRange = Timestamp(2023, 1, 1)..<Timestamp(2026, 7, 1)
        let time = try valid.getTimerange2(timezone: timezone, current: current, forecastDaysDefault: 7, forecastDaysMax: 16, startEndDate: nil, allowedRange: allowedRange, pastDaysMax: 3650)
        let dailyDates = Array(time.dailyDisplay.iterate(format: .iso8601, utc_offset_seconds: timezone.utcOffsetSeconds, quotedString: false, onlyDate: true))

        #expect(dailyDates == ["2026-06-01", "2026-06-02", "2026-06-03"])
        #expect(time.dailyRead.range.lowerBound == Timestamp(2026, 6, 1, 4))
        #expect(time.hourlyRead.range.lowerBound == Timestamp(2026, 6, 1, 4))
    }

    /// Without `forecast_days`, single runs end at the last available step
    @Test(arguments: [
        // KNMI Harmonie 06z: 60 hours
        ("", 60, 3600, 61, 241, 2),
        // ECMWF IFS 00z: 360 hours
        ("", 360, 3600, 361, 1441, 15),
        // Short runs return at least one day
        ("", 18, 3600, 19, 73, 1),
        // 3-hourly output includes the last step at hour 60
        (#","temporal_resolution":"hourly_3""#, 60, 3600, 63, 241, 2),
        (#","temporal_resolution":"native""#, 60, 10800, 63, 241, 2),
        // Limited to 16 days
        ("", 1104, 3600, 384, 1536, 16),
        // Explicit lengths take priority
        (#","forecast_days":3"#, 60, 3600, 72, 288, 3),
        (#","forecast_hours":5"#, 60, 3600, 5, 20, 2)
    ])
    func singleRunDefaultsToFullRun(parameter: String, lastHour: Int, dtSeconds: Int, hours: Int, quarterHours: Int, days: Int) throws {
        let run = Timestamp(2026, 6, 1, 6)
        let params = try JSONDecoder().decode(ApiQueryParameter.self, from: Data("{\"run\":\"2026-06-01T06:00\"\(parameter)}".utf8))
        let time = try params.getTimerange2(
            timezone: .gmt, current: Timestamp(2026, 6, 24), forecastDaysDefault: 7, forecastDaysMax: 16, startEndDate: nil,
            allowedRange: Timestamp(2023, 1, 1)..<Timestamp(2026, 7, 1), pastDaysMax: 3650,
            runHorizon: RunHorizon(lastValidTime: run.add(hours: lastHour), dtSeconds: dtSeconds)
        )
        #expect(time.hourlyRead == TimerangeDt(start: run, nTime: hours, dtSeconds: 3600))
        #expect(time.hourlyDisplay == time.hourlyRead)
        #expect(time.minutely15 == TimerangeDt(start: run, nTime: quarterHours, dtSeconds: 900))
        #expect(time.dailyRead == TimerangeDt(start: run, nTime: days, dtSeconds: 86400))
    }

    @Test func runHorizonFromMetadata() throws {
        func meta(validTimes: String) throws -> FullRunMetaJson {
            let json = #"{"reference_time":0,"created_at":0,"variables":[],"temporal_resolution_seconds":3600,"valid_times":[\#(validTimes)]}"#
            return try JSONDecoder().decode(FullRunMetaJson.self, from: Data(json.utf8))
        }
        let horizon = try meta(validTimes: #""2026-12-29T06:00Z","2026-12-31T18:00Z""#).horizon()
        #expect(horizon == RunHorizon(lastValidTime: Timestamp(2026, 12, 31, 18), dtSeconds: 3600))
        #expect(try meta(validTimes: "").horizon() == nil)
    }

    @Test func timeAlignmentMinutely15() throws {
        // Test that unaligned timestamps are properly rounded to 15-minute boundaries
        let start = Timestamp(2025, 12, 03, 0, 20)  // 00:20 should round down to 00:15
        let end = Timestamp(2025, 12, 03, 1, 42)    // 01:42 should round down to 01:30

        let range = (start...end)
        let timerangeDt = range.toRange(dt: 900)  // 900 seconds = 15 minutes

        // Start should be rounded to nearest 15-minute boundary (00:15)
        #expect(timerangeDt.range.lowerBound.hour == 0)
        #expect(timerangeDt.range.lowerBound.minute == 15)

        // Verify that all timestamps in the sequence are properly aligned
        let timestamps = Array(timerangeDt)
        for timestamp in timestamps {
            let minute = timestamp.minute
            #expect(minute % 15 == 0, "All timestamps should be aligned to 15-minute boundaries, got \(timestamp.iso8601_YYYY_MM_dd_HH_mm)")
        }
    }

    @Test func parseApiParamsGET() async throws {
        try await withApp { app in
            let url = URI(string: "/forecast?latitude=52.52&longitude=13.41&timezone=auto")
            let request = Request(
                application: app,
                method: .GET,
                url: url,
                on: app.eventLoopGroup.next()
            )

            let params = try request.parseApiParams()

            #expect(params.latitude == [52.52])
            #expect(params.longitude == [13.41])
            #expect(params.start_date == [])
            #expect(params.end_date == [])
            #expect(params.bounding_box == [])
            #expect(params.start_hour == [])
            #expect(params.timezone == [.auto])
            #expect(params.end_hour == [])
            #expect(params.start_minutely_15 == [])
            #expect(params.end_minutely_15 == [])

            let url2 = URI(string: "/forecast?latitude=52.52,45.1&longitude=13.41,14.2&elevation=23%2C45")
            let request2 = Request(
                application: app,
                method: .GET,
                url: url2,
                on: app.eventLoopGroup.next()
            )

            let params2 = try request2.parseApiParams()
            #expect(params2.latitude == [52.52, 45.1])
            #expect(params2.longitude == [13.41, 14.2])
            #expect(params2.elevation == [23.0, 45.0])
        }
    }

    @Test func ensembleApiRejectsBestMatchModel() async throws {
        try await withApp { app in
            let request = Request(
                application: app,
                method: .GET,
                url: URI(string: "/v1/ensemble?latitude=52.52&longitude=13.41&hourly=temperature_2m&models=best_match"),
                on: app.eventLoopGroup.next()
            )
            let controller = WeatherApiController(
                defaultModel: .best_match,
                subdomain: "ensemble-api",
                type: .ensemble
            )

            do {
                _ = try await controller.query(request)
                Issue.record("Expected the Ensemble API to reject models=best_match")
            } catch let error as ForecastApiError {
                #expect(error.reason == "Model 'best_match' is not supported by the Ensemble API. Please select a specific ensemble model.")
            }
        }
    }

    @Test func parseApiParamsPOST() async throws {
        try await withApp { app in
            let body = """
            {
                "latitude": ["52.52"],
                "longitude": ["13.41"],
            }
            """
            var headers = HTTPHeaders()
            headers.add(name: .contentType, value: "application/json")
            let request = Request(
                application: app,
                method: .POST,
                url: URI(path: "/forecast"),
                headers: headers,
                collectedBody: .init(buffer: ByteBuffer(string: body)),
                on: app.eventLoopGroup.next()
            )

            let params = try request.parseApiParams()

            #expect(params.latitude == [52.52])
            #expect(params.longitude == [13.41])
            #expect(params.start_date == [])
            #expect(params.end_date == [])
            #expect(params.bounding_box == [])
            #expect(params.start_hour == [])
            #expect(params.end_hour == [])
            #expect(params.start_minutely_15 == [])
            #expect(params.end_minutely_15 == [])
        }
        try await withApp { app in
            let body = """
            {
                "latitude": [52.52],
                "longitude": [13.41],
            }
            """
            var headers = HTTPHeaders()
            headers.add(name: .contentType, value: "application/json")
            let request = Request(
                application: app,
                method: .POST,
                url: URI(path: "/forecast"),
                headers: headers,
                collectedBody: .init(buffer: ByteBuffer(string: body)),
                on: app.eventLoopGroup.next()
            )

            let params = try request.parseApiParams()

            #expect(params.latitude == [52.52])
            #expect(params.longitude == [13.41])
            #expect(params.start_date == [])
            #expect(params.end_date == [])
            #expect(params.bounding_box == [])
            #expect(params.start_hour == [])
            #expect(params.end_hour == [])
            #expect(params.start_minutely_15 == [])
            #expect(params.end_minutely_15 == [])
        }
    }
}
