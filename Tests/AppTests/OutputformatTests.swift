import Foundation
import Synchronization

@testable import App
import Testing
import VaporTesting
@preconcurrency import SwiftEccodes
import OpenMeteoSdk


struct DummyDataProvider: ForecastModel, ModelFlatbufferSerialisable {
    typealias HourlyVariable = ForecastVariable

    typealias DailyVariable = ForecastVariableDaily

    typealias WeeklyVariable = ForecastVariableDaily
    typealias MonthlyVariable = ForecastVariableDaily

    var flatBufferModel: OpenMeteoSdk.openmeteo_sdk_Model = .bestMatch
    var modelName: String = "beest_match"

    var onPrefetch: (() async -> Void)?
    var onHourly: (() async -> Void)?
    var onDaily: (() async -> Void)?
    var onRelease: (@Sendable () -> Void)?

    var latitude: Float = 41
    var longitude: Float = 2
    var elevation: Float? = nil

    func prepare(variables: ForecastapiResult<Self>.RequestVariables, in batch: ReadBatch) async throws -> Self {
        await onPrefetch?()
        return self
    }

    func releaseCache() {
        onRelease?()
    }

    func current() async throws -> App.ApiSectionSingle<App.ForecastVariable>? {
        ApiSectionSingle(name: "current_weather", time: Timestamp(2022, 7, 12, 1, 15), dtSeconds: 3600 / 4, columns: [
            ApiColumnSingle(variable: .surface(.init(.temperature_20m, 0)), unit: .celsius, value: 20),
            ApiColumnSingle(variable: .surface(.init(.windspeed_100m, 0)), unit: .kilometresPerHour, value: 10)
        ])
    }

    func hourly() async throws -> App.ApiSection<App.ForecastVariable>? {
        await onHourly?()
        return ApiSection(name: "hourly", time: TimerangeDt(start: Timestamp(2022, 7, 12, 0), nTime: 48, dtSeconds: 3600), columns: [
            ApiColumn(variable: .surface(.init(.temperature_2m, 0)), unit: .celsius, variables: [.float(.init(repeating: 20, count: 48))]),
            ApiColumn(variable: .surface(.init(.windspeed_10m, 0)), unit: .kilometresPerHour, variables: [.float(.init(repeating: 10, count: 48))])
        ])
    }

    func minutely15() async throws -> App.ApiSection<App.ForecastVariable>? {
        nil
    }

    func daily() async throws -> App.ApiSection<App.ForecastVariableDaily>? {
        await onDaily?()
        return ApiSection<ForecastVariableDaily>(name: "daily", time: TimerangeDt(start: Timestamp(2022, 7, 12, 0), nTime: 2, dtSeconds: 86400), columns: [
            ApiColumn(variable: .temperature_2m_mean, unit: .celsius, variables: [.float(.init(repeating: 20, count: 2))]),
            ApiColumn(variable: .windspeed_10m_mean, unit: .kilometresPerHour, variables: [.float(.init(repeating: 10, count: 2))])
        ])
    }

    func monthly() async throws -> ApiSection<MonthlyVariable>? {
        ApiSection<ForecastVariableDaily>(name: "monthly", time: TimerangeDt(start: Timestamp(2022, 7, 1, 0), nTime: 2, dtSeconds: .dtSecondsMonthly), columns: [
            ApiColumn(variable: .apparent_temperature_mean, unit: .celsius, variables: [.float(.init(repeating: 20, count: 2))]),
            ApiColumn(variable: .cloud_cover_mean, unit: .percentage, variables: [.float(.init(repeating: 10, count: 2))])
        ])
    }
    func weekly() async throws -> ApiSection<WeeklyVariable>? {
        return nil
    }

    static func makeData(timeformat: Timeformat, locationCount: Int, firstLocation: Self = .init()) -> ForecastapiResult<Self>  {
        let locations = (0..<locationCount).map {
            ForecastapiResult<DummyDataProvider>.PerLocation(timezone: .init(utcOffsetSeconds: 3600, identifier: "GMT", abbreviation: "GMT"), time: TimerangeLocal(range: TimerangeDt(start: Timestamp(2022, 7, 12, 0), nTime: 2, dtSeconds: 86400).range, utcOffsetSeconds: 0), locationId: $0, results: [$0 == 0 ? firstLocation : .init()])
        }
        let data = ForecastapiResult<DummyDataProvider>(
            timeformat: timeformat,
            results: locations,
            currentVariables: [.surface(.init(.temperature_2m, 0)), .surface(.init(.windspeed_100m, 0))],
            minutely15Variables: nil,
            hourlyVariables: [.surface(.init(.temperature_2m, 0)), .surface(.init(.windspeed_100m, 0))],
            dailyVariables: [.temperature_2m_mean, .windspeed_10m_mean],
            weeklyVariables: [],
            monthlyVariables: [.apparent_temperature_mean, .cloud_cover_mean]
        )
        return data
    }
}

@Suite struct OutputformatTests {
    @Test func convertedSeriesUsesOnlySelectedSamples() throws {
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data(#"{"length_unit":"imperial"}"#.utf8))
        let time = TimerangeDt(start: Timestamp(0), nTime: 3, dtSeconds: 3600)
        let data = try ProcessedData(data: [10, 20, 30, 25.4, .nan, 50.8], nLocations: 1, nMembers: 2, time: time, unit: .millimetre)
        let conversion = ApiUnits(query).conversion(from: data.unit)
        let samples = try conversion.series(data, location: 0, member: 1)
        #expect(conversion.unit == .inch)
        #expect(samples.count == 3)
        #expect(samples.first == 1)
        #expect(samples[1].isNaN)
        #expect(samples.last == 2)
    }

    @Test func convertedColumnsKeepLocationsAndMembersSeparate() async throws {
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data(#"{"temperature_unit":"fahrenheit","length_unit":"imperial","precipitation_unit":"mm","windspeed_unit":"kn","wind_speed_unit":"ms"}"#.utf8))
        let units = ApiUnits(query)
        let time = TimerangeDt(start: Timestamp(0), nTime: 1, dtSeconds: 3600)
        let group = PreparedLocations()
        group.append(.source(time: time, members: 2) { _ in DataAndUnit([.nan], .celsius) })
        group.append(.source(time: time, members: 2) { member in DataAndUnit([member == 0 ? 0 : 100], .celsius) })
        let temperature = try #require(ForecastVariable(rawValue: "temperature_2m"))
        let section = PreparedSection<ForecastVariable>(name: "current", display: time, columns: [
            .field(temperature, .group(group, 1)), .field(temperature, .group(group, 0))
        ])
        let current = try await section.current(units: units)
        #expect(current.columns[0].unit == .fahrenheit)
        #expect(current.columns[0].value == 32)
        #expect(current.columns[1].value.isNaN)
        let hourly = try await section.get(units: units)
        guard case .float(let control) = hourly.columns[0].variables[0],
              case .float(let ensemble) = hourly.columns[0].variables[1] else {
            Issue.record("Expected temperature series")
            return
        }
        #expect(control == [32])
        #expect(ensemble == [212])
        #expect(try await group.get().series(location: 1, member: 1) == [100])
        #expect(units.conversion(from: .millimetre).unit == .millimetre)
        #expect(units.conversion(from: .metrePerSecond).unit == .knots)
    }

    private enum StreamFailure: Error {
        case dataRead
        case bufferWrite
    }

    private actor RecordingWriter: AsyncBodyStreamWriter {
        var events: [String] = []
        let failBufferWrite: Bool

        init(failBufferWrite: Bool) {
            self.failBufferWrite = failBufferWrite
        }

        func write(_ result: BodyStreamResult) async throws {
            switch result {
            case .buffer(let buffer):
                events.append(String(buffer: buffer))
                if failBufferWrite {
                    throw StreamFailure.bufferWrite
                }
            case .end:
                events.append("end")
            case .error(let error):
                events.append("error")
                throw error
            }
        }
    }

    @Test(arguments: [false, true])
    func dataReadFailureAbortsStream(failBufferWrite: Bool) async {
        let initialCount = OmMetrics.streamingErrors.snapshot()["StreamFailure", default: 0]
        let writer = RecordingWriter(failBufferWrite: failBufferWrite)
        await #expect(throws: StreamFailure.dataRead) {
            try await writer.submit(concurrencySlot: nil, logger: Logger(label: "OutputformatTests")) {
                throw StreamFailure.dataRead
            }
        }
        let diagnostic = "Unexpected error while streaming data: \(StreamFailure.dataRead)"
        #expect(await writer.events == [diagnostic, "error"])
        #expect(OmMetrics.streamingErrors.snapshot()["StreamFailure", default: 0] > initialCount)
    }

    private actor PrefetchEvents {
        var events: [String] = []

        func record(_ event: String) {
            events.append(event)
        }
    }

    @Test(arguments: [0, 1, 3, 7], [0, 1, 3, 10])
    func batchedPrefetch(locationCount: Int, prefetchLookAhead: Int) async throws {
        for format: ForecastResultFormatWithOptions in [.json(), .csv(), .xlsx(), .flatbuffers()] {
            let events = PrefetchEvents()
            let template = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: 1).results[0]
            let locations = (0..<locationCount).map { index in
                ForecastapiResult<DummyDataProvider>.PerLocation(
                    timezone: template.timezone, time: template.time, locationId: index,
                    results: [DummyDataProvider(
                        onPrefetch: { await events.record("prefetch \(index)") },
                        onHourly: { await events.record("hourly \(index)") }
                    )]
                )
            }
            let data = ForecastapiResult<DummyDataProvider>(
                timeformat: .iso8601, results: locations,
                currentVariables: nil, minutely15Variables: nil,
                hourlyVariables: [.surface(.init(.temperature_2m, 0))],
                dailyVariables: [.temperature_2m_mean], weeklyVariables: nil, monthlyVariables: nil
            )
            let response = try await data.response(format: format, prefetchLookAhead: prefetchLookAhead, logger: Logger(label: "OutputformatTests"))
            if case .xlsx = format {
                // XLSX generates its body eagerly.
            } else {
                let initial = await events.events
                #expect(initial == (prefetchLookAhead > 0 ? (0..<min(prefetchLookAhead, locationCount)).map { "prefetch \($0)" } : []))
            }
            _ = await drainData(response)
            let width = max(1, prefetchLookAhead)
            var expected = [String]()
            for first in stride(from: 0, to: locationCount, by: width) {
                let indices = first..<min(first + width, locationCount)
                for index in indices { expected.append("prefetch \(index)") }
                for index in indices { expected.append("hourly \(index)") }
            }
            switch format {
            case .csv, .xlsx:
                if locationCount > width {
                    expected += (0..<locationCount).map { "prefetch \($0)" }
                }
            default: break
            }
            let actual = await events.events
            #expect(actual == expected)
        }
    }

    private final class SyncEvents: Sendable {
        private let state = Mutex<[String]>([])

        func record(_ event: String) {
            state.withLock { $0.append(event) }
        }

        var events: [String] {
            state.withLock { $0 }
        }
    }

    @Test func boundedLocationWindow() async throws {
        let events = SyncEvents()
        let template = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: 1).results[0]
        let locations = (0..<1000).map { index in
            ForecastapiResult<DummyDataProvider>.PerLocation(
                timezone: template.timezone, time: template.time, locationId: index,
                results: [DummyDataProvider(
                    onPrefetch: { events.record("open") },
                    onRelease: { events.record("release") }
                )]
            )
        }
        let data = ForecastapiResult<DummyDataProvider>(
            timeformat: .iso8601, results: locations,
            currentVariables: nil, minutely15Variables: nil,
            hourlyVariables: [.surface(.init(.temperature_2m, 0))],
            dailyVariables: [.temperature_2m_mean], weeklyVariables: nil, monthlyVariables: nil
        )
        let stream = try await ForecastStream(request: data, lookAhead: 3, sectionMajor: false)
        #expect(events.events.count == 3)
        for index in locations.indices {
            let location = try await stream.location(at: index)
            #expect(location.locationId == index)
            stream.release(index)
        }
        var live = 0
        var peak = 0
        for event in events.events {
            live += event == "open" ? 1 : -1
            peak = max(peak, live)
        }
        #expect(peak == 3)
        #expect(live == 0)
        #expect(events.events.count == 2000)
    }

    @Test(arguments: [1, 3])
    func releaseCacheAfterLastSection(locationCount: Int) async throws {
        for format: ForecastResultFormatWithOptions in [.json(), .csv(), .xlsx(), .flatbuffers()] {
            let events = SyncEvents()
            let template = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: 1).results[0]
            let locations = (0..<locationCount).map { index in
                ForecastapiResult<DummyDataProvider>.PerLocation(
                    timezone: template.timezone, time: template.time, locationId: index,
                    results: [DummyDataProvider(
                        onHourly: { events.record("hourly \(index)") },
                        onDaily: { events.record("daily \(index)") },
                        onRelease: { events.record("release \(index)") }
                    )]
                )
            }
            let data = ForecastapiResult<DummyDataProvider>(
                timeformat: .iso8601, results: locations,
                currentVariables: nil, minutely15Variables: nil,
                hourlyVariables: [.surface(.init(.temperature_2m, 0))],
                dailyVariables: [.temperature_2m_mean], weeklyVariables: nil, monthlyVariables: nil
            )
            let response = try await data.response(format: format, prefetchLookAhead: 0, logger: Logger(label: "OutputformatTests"))
            _ = await drainData(response)
            let expected: [String]
            switch format {
            case .csv where locationCount > 1, .xlsx where locationCount > 1:
                expected = (0..<locationCount).flatMap { ["hourly \($0)", "release \($0)"] }
                    + (0..<locationCount).flatMap { ["daily \($0)", "release \($0)"] }
            default:
                expected = (0..<locationCount).flatMap { ["hourly \($0)", "daily \($0)", "release \($0)"] }
            }
            #expect(events.events == expected)
        }
    }

    /*func testBz2Grib() async throws {
        let url = "http://opendata.dwd.de/weather/nwp/icon-d2/grib/06/relhum/icon-d2_germany_regular-lat-lon_pressure-level_2022101306_004_500_relhum.grib2.bz2"
        let curl = Curl(logger: app!.logger)
        let grib = try await curl.downloadBz2Grib(url: url, client: app!.http.client.shared)

        try grib.forEach({message in
            message.iterate(namespace: .ls).forEach({
                print($0)
            })
            message.iterate(namespace: .geography).forEach({
                print($0)
            })
            print(message.get(attribute: "name")!)
            let data = try message.getDouble()
            print(data.count)
            print(data[0..<10])
        })
    }*/

    @Test func hourlyMinMaxFlatBufferAggregation() {
        let minimum = VariableAndPreviousDay(.temperature_2m_min, 0).getFlatBuffersMeta()
        let maximum = VariableAndPreviousDay(.temperature_2m_max, 0).getFlatBuffersMeta()

        #expect(minimum.aggregation == .minimum)
        #expect(maximum.aggregation == .maximum)
    }

    /// Test adjustment of API call weights
    /// "Heavy" API calls are counted more than just 1 API call
    ///
    /// See: https://github.com/open-meteo/open-meteo/issues/438#issuecomment-1722945326
    @Test func apiWeight() {
        func makeResult(ranges: [Range<Timestamp>], nVariablesTimesDomains: Int) -> ForecastapiResult<DummyDataProvider> {
            let locations = ranges.enumerated().map { index, range in
                ForecastapiResult<DummyDataProvider>.PerLocation(
                    timezone: .init(utcOffsetSeconds: 3600, identifier: "GMT", abbreviation: "GMT"),
                    time: TimerangeLocal(range: range, utcOffsetSeconds: 3600),
                    locationId: index,
                    results: []
                )
            }
            return ForecastapiResult<DummyDataProvider>(
                timeformat: .iso8601,
                results: locations,
                currentVariables: nil,
                minutely15Variables: nil,
                hourlyVariables: nil,
                dailyVariables: nil,
                weeklyVariables: nil,
                monthlyVariables: nil,
                nVariablesTimesDomains: nVariablesTimesDomains
            )
        }

        let range20year = Timestamp(2000, 1, 1)..<Timestamp(2021, 1, 1)
        // 20 year data, one location, one variable
        #expect(makeResult(ranges: [range20year], nVariablesTimesDomains: 1).calculateQueryWeight() == 54.79286)
        // 20 year data, one location, two variables
        #expect(makeResult(ranges: [range20year], nVariablesTimesDomains: 2).calculateQueryWeight() == 109.58572)

        let range7day = Timestamp(2000, 1, 1)..<Timestamp(2000, 1, 8)
        // 7 day data, one location, one variable
        #expect(makeResult(ranges: [range7day], nVariablesTimesDomains: 1).calculateQueryWeight() == 1)
        // 7 day data, one location, two variables
        #expect(makeResult(ranges: [range7day], nVariablesTimesDomains: 2).calculateQueryWeight() == 1)
        // 7 day data, one location, 15 variables
        #expect(makeResult(ranges: [range7day], nVariablesTimesDomains: 15).calculateQueryWeight() == 1.5)
        // 7 day data, one location, 30 variables
        #expect(makeResult(ranges: [range7day], nVariablesTimesDomains: 30).calculateQueryWeight() == 3)

        let ranges1month = [
            Timestamp(2000, 1, 1)..<Timestamp(2000, 2, 1),
            Timestamp(2000, 1, 1)..<Timestamp(2000, 2, 1)
        ]
        // 1 month data, two locations, one variable
        #expect(makeResult(ranges: ranges1month, nVariablesTimesDomains: 1).calculateQueryWeight() == 2.0)
        // 1 month data, two locations, two variables
        #expect(makeResult(ranges: ranges1month, nVariablesTimesDomains: 2).calculateQueryWeight() == 2.0)
        // 1 month data, two locations, 15 variables
        #expect(makeResult(ranges: ranges1month, nVariablesTimesDomains: 15).calculateQueryWeight() == 6.6428566)
        // 1 month data, two locations, 30 variables
        #expect(makeResult(ranges: ranges1month, nVariablesTimesDomains: 30).calculateQueryWeight() == 13.285713)
    }

    private func drainString(_ response: Response) async -> String {
        try! await withApp { app in
            guard var buffer = try? await response.body.collect(on: app.eventLoopGroup.next()).get() else {
                fatalError("could not get buffer")
            }
            guard let string = buffer.readString(length: buffer.writerIndex) else {
                fatalError("could not convert to string")
            }
            return string
        }
    }

    private func drainData(_ response: Response) async -> Data {
        try! await withApp { app in
            guard var buffer = try? await response.body.collect(on: app.eventLoopGroup.next()).get() else {
                fatalError("could not get buffer")
            }
            guard let data = buffer.readData(length: buffer.writerIndex) else {
                fatalError("could not convert to data")
            }
            return data
        }
    }

    @Test(arguments: [Float.nan, -Float.nan, Float.infinity, -Float.infinity], [1, 2])
    func jsonNonfiniteCoordinates(value: Float, locationCount: Int) async throws {
        let data = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: locationCount, firstLocation: .init(latitude: value, longitude: value))
        let json = await drainString(try data.response(format: .json(fixedGenerationTime: 12), logger: Logger(label: "OutputformatTests")))
        #expect(json.contains("\"latitude\":null,\"longitude\":null,\"generationtime_ms\":12.0,"))
        if locationCount == 2 {
            #expect(json.contains("},{\"latitude\":41.0,\"longitude\":2.0,\"generationtime_ms\":12.0,"))
        }
    }

    @Test func formats() async throws {
        let logger = Logger(label: "OutputformatTests")
        let data = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: 1)

        let json = await drainString(try data.response(format: .json(fixedGenerationTime: 12), logger: logger))
        #expect(json == """
            {"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","current_weather_units":{"time":"iso8601","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":"2022-07-12T02:15","interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"iso8601","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":["2022-07-12T01:00","2022-07-12T02:00","2022-07-12T03:00","2022-07-12T04:00","2022-07-12T05:00","2022-07-12T06:00","2022-07-12T07:00","2022-07-12T08:00","2022-07-12T09:00","2022-07-12T10:00","2022-07-12T11:00","2022-07-12T12:00","2022-07-12T13:00","2022-07-12T14:00","2022-07-12T15:00","2022-07-12T16:00","2022-07-12T17:00","2022-07-12T18:00","2022-07-12T19:00","2022-07-12T20:00","2022-07-12T21:00","2022-07-12T22:00","2022-07-12T23:00","2022-07-13T00:00","2022-07-13T01:00","2022-07-13T02:00","2022-07-13T03:00","2022-07-13T04:00","2022-07-13T05:00","2022-07-13T06:00","2022-07-13T07:00","2022-07-13T08:00","2022-07-13T09:00","2022-07-13T10:00","2022-07-13T11:00","2022-07-13T12:00","2022-07-13T13:00","2022-07-13T14:00","2022-07-13T15:00","2022-07-13T16:00","2022-07-13T17:00","2022-07-13T18:00","2022-07-13T19:00","2022-07-13T20:00","2022-07-13T21:00","2022-07-13T22:00","2022-07-13T23:00","2022-07-14T00:00"],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"iso8601","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":["2022-07-12","2022-07-13"],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"iso8601","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":["2022-07-01","2022-08-01"],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}}
            """)


        let dataUnix = DummyDataProvider.makeData(timeformat: .unixtime, locationCount: 1)

        let jsonUnix = await drainString(try dataUnix.response(format: .json(fixedGenerationTime: 12), logger: logger))
        #expect(jsonUnix == """
            {"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","current_weather_units":{"time":"unixtime","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":1657588500,"interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"unixtime","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":[1657584000,1657587600,1657591200,1657594800,1657598400,1657602000,1657605600,1657609200,1657612800,1657616400,1657620000,1657623600,1657627200,1657630800,1657634400,1657638000,1657641600,1657645200,1657648800,1657652400,1657656000,1657659600,1657663200,1657666800,1657670400,1657674000,1657677600,1657681200,1657684800,1657688400,1657692000,1657695600,1657699200,1657702800,1657706400,1657710000,1657713600,1657717200,1657720800,1657724400,1657728000,1657731600,1657735200,1657738800,1657742400,1657746000,1657749600,1657753200],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"unixtime","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":[1657584000,1657670400],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"unixtime","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":[1656633600,1659312000],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}}
            """)

        let csv = await drainString(try data.response(format: .csv(locationInformation: .section), logger: logger))
        #expect(csv == """
            latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
            41.0,2.0,NaN,3600,GMT,GMT

            time,temperature_20m (°C),windspeed_100m (km/h)
            2022-07-12T02:15,20.0,10.0

            time,temperature_2m (°C),windspeed_10m (km/h)
            2022-07-12T01:00,20.0,10.0
            2022-07-12T02:00,20.0,10.0
            2022-07-12T03:00,20.0,10.0
            2022-07-12T04:00,20.0,10.0
            2022-07-12T05:00,20.0,10.0
            2022-07-12T06:00,20.0,10.0
            2022-07-12T07:00,20.0,10.0
            2022-07-12T08:00,20.0,10.0
            2022-07-12T09:00,20.0,10.0
            2022-07-12T10:00,20.0,10.0
            2022-07-12T11:00,20.0,10.0
            2022-07-12T12:00,20.0,10.0
            2022-07-12T13:00,20.0,10.0
            2022-07-12T14:00,20.0,10.0
            2022-07-12T15:00,20.0,10.0
            2022-07-12T16:00,20.0,10.0
            2022-07-12T17:00,20.0,10.0
            2022-07-12T18:00,20.0,10.0
            2022-07-12T19:00,20.0,10.0
            2022-07-12T20:00,20.0,10.0
            2022-07-12T21:00,20.0,10.0
            2022-07-12T22:00,20.0,10.0
            2022-07-12T23:00,20.0,10.0
            2022-07-13T00:00,20.0,10.0
            2022-07-13T01:00,20.0,10.0
            2022-07-13T02:00,20.0,10.0
            2022-07-13T03:00,20.0,10.0
            2022-07-13T04:00,20.0,10.0
            2022-07-13T05:00,20.0,10.0
            2022-07-13T06:00,20.0,10.0
            2022-07-13T07:00,20.0,10.0
            2022-07-13T08:00,20.0,10.0
            2022-07-13T09:00,20.0,10.0
            2022-07-13T10:00,20.0,10.0
            2022-07-13T11:00,20.0,10.0
            2022-07-13T12:00,20.0,10.0
            2022-07-13T13:00,20.0,10.0
            2022-07-13T14:00,20.0,10.0
            2022-07-13T15:00,20.0,10.0
            2022-07-13T16:00,20.0,10.0
            2022-07-13T17:00,20.0,10.0
            2022-07-13T18:00,20.0,10.0
            2022-07-13T19:00,20.0,10.0
            2022-07-13T20:00,20.0,10.0
            2022-07-13T21:00,20.0,10.0
            2022-07-13T22:00,20.0,10.0
            2022-07-13T23:00,20.0,10.0
            2022-07-14T00:00,20.0,10.0

            time,temperature_2m_mean (°C),windspeed_10m_mean (km/h)
            2022-07-12,20.0,10.0
            2022-07-13,20.0,10.0

            time,apparent_temperature_mean (°C),cloud_cover_mean (%)
            2022-07-01,20.0,10
            2022-08-01,20.0,10

            """)

        let csvUnix = await drainString(try dataUnix.response(format: .csv(locationInformation: .section), logger: logger))
        #expect(csvUnix == """
            latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
            41.0,2.0,NaN,3600,GMT,GMT

            time,temperature_20m (°C),windspeed_100m (km/h)
            1657588500,20.0,10.0

            time,temperature_2m (°C),windspeed_10m (km/h)
            1657584000,20.0,10.0
            1657587600,20.0,10.0
            1657591200,20.0,10.0
            1657594800,20.0,10.0
            1657598400,20.0,10.0
            1657602000,20.0,10.0
            1657605600,20.0,10.0
            1657609200,20.0,10.0
            1657612800,20.0,10.0
            1657616400,20.0,10.0
            1657620000,20.0,10.0
            1657623600,20.0,10.0
            1657627200,20.0,10.0
            1657630800,20.0,10.0
            1657634400,20.0,10.0
            1657638000,20.0,10.0
            1657641600,20.0,10.0
            1657645200,20.0,10.0
            1657648800,20.0,10.0
            1657652400,20.0,10.0
            1657656000,20.0,10.0
            1657659600,20.0,10.0
            1657663200,20.0,10.0
            1657666800,20.0,10.0
            1657670400,20.0,10.0
            1657674000,20.0,10.0
            1657677600,20.0,10.0
            1657681200,20.0,10.0
            1657684800,20.0,10.0
            1657688400,20.0,10.0
            1657692000,20.0,10.0
            1657695600,20.0,10.0
            1657699200,20.0,10.0
            1657702800,20.0,10.0
            1657706400,20.0,10.0
            1657710000,20.0,10.0
            1657713600,20.0,10.0
            1657717200,20.0,10.0
            1657720800,20.0,10.0
            1657724400,20.0,10.0
            1657728000,20.0,10.0
            1657731600,20.0,10.0
            1657735200,20.0,10.0
            1657738800,20.0,10.0
            1657742400,20.0,10.0
            1657746000,20.0,10.0
            1657749600,20.0,10.0
            1657753200,20.0,10.0

            time,temperature_2m_mean (°C),windspeed_10m_mean (km/h)
            1657584000,20.0,10.0
            1657670400,20.0,10.0

            time,apparent_temperature_mean (°C),cloud_cover_mean (%)
            1656633600,20.0,10
            1659312000,20.0,10

            """)

        let csvUnixNoHeader = await drainString(try dataUnix.response(format: .csv(locationInformation: .omit), logger: logger))
        #expect(csvUnixNoHeader == """
            time,temperature_20m (°C),windspeed_100m (km/h)
            1657588500,20.0,10.0

            time,temperature_2m (°C),windspeed_10m (km/h)
            1657584000,20.0,10.0
            1657587600,20.0,10.0
            1657591200,20.0,10.0
            1657594800,20.0,10.0
            1657598400,20.0,10.0
            1657602000,20.0,10.0
            1657605600,20.0,10.0
            1657609200,20.0,10.0
            1657612800,20.0,10.0
            1657616400,20.0,10.0
            1657620000,20.0,10.0
            1657623600,20.0,10.0
            1657627200,20.0,10.0
            1657630800,20.0,10.0
            1657634400,20.0,10.0
            1657638000,20.0,10.0
            1657641600,20.0,10.0
            1657645200,20.0,10.0
            1657648800,20.0,10.0
            1657652400,20.0,10.0
            1657656000,20.0,10.0
            1657659600,20.0,10.0
            1657663200,20.0,10.0
            1657666800,20.0,10.0
            1657670400,20.0,10.0
            1657674000,20.0,10.0
            1657677600,20.0,10.0
            1657681200,20.0,10.0
            1657684800,20.0,10.0
            1657688400,20.0,10.0
            1657692000,20.0,10.0
            1657695600,20.0,10.0
            1657699200,20.0,10.0
            1657702800,20.0,10.0
            1657706400,20.0,10.0
            1657710000,20.0,10.0
            1657713600,20.0,10.0
            1657717200,20.0,10.0
            1657720800,20.0,10.0
            1657724400,20.0,10.0
            1657728000,20.0,10.0
            1657731600,20.0,10.0
            1657735200,20.0,10.0
            1657738800,20.0,10.0
            1657742400,20.0,10.0
            1657746000,20.0,10.0
            1657749600,20.0,10.0
            1657753200,20.0,10.0

            time,temperature_2m_mean (°C),windspeed_10m_mean (km/h)
            1657584000,20.0,10.0
            1657670400,20.0,10.0

            time,apparent_temperature_mean (°C),cloud_cover_mean (%)
            1656633600,20.0,10
            1659312000,20.0,10

            """
        )

        /// needs to set a timestamp, because of zip compression headers
        let xlsx = await drainData(try data.response(format: .xlsx(timestamp: Timestamp(2022, 7, 13), locationInformation: .section), logger: logger)).sha256
        #expect(xlsx == "6efa5ee262cef5073ef5fb27f05beb235db21db163eca31c4b4175b0c96d9b03")

        let flatbuffers = await drainData(try data.response(format: .flatbuffers(fixedGenerationTime: 12), logger: logger))
        //print(flatbuffers.hex)
        #expect(flatbuffers.count == 912)
        #expect(flatbuffers.sha256 == "319106d7379e730b1f83dcf4e86a79cb25f1dbf25518a402aacfe0efcb2c1039")
    }

    /// Test output formats for 2 locations
    @Test func formatsMultiLocation() async throws {
        let logger = Logger(label: "OutputformatTests")
        let data = DummyDataProvider.makeData(timeformat: .iso8601, locationCount: 2)

        let json = await drainString(try data.response(format: .json(fixedGenerationTime: 12), logger: logger))
        #expect(json == """
            [{"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","current_weather_units":{"time":"iso8601","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":"2022-07-12T02:15","interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"iso8601","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":["2022-07-12T01:00","2022-07-12T02:00","2022-07-12T03:00","2022-07-12T04:00","2022-07-12T05:00","2022-07-12T06:00","2022-07-12T07:00","2022-07-12T08:00","2022-07-12T09:00","2022-07-12T10:00","2022-07-12T11:00","2022-07-12T12:00","2022-07-12T13:00","2022-07-12T14:00","2022-07-12T15:00","2022-07-12T16:00","2022-07-12T17:00","2022-07-12T18:00","2022-07-12T19:00","2022-07-12T20:00","2022-07-12T21:00","2022-07-12T22:00","2022-07-12T23:00","2022-07-13T00:00","2022-07-13T01:00","2022-07-13T02:00","2022-07-13T03:00","2022-07-13T04:00","2022-07-13T05:00","2022-07-13T06:00","2022-07-13T07:00","2022-07-13T08:00","2022-07-13T09:00","2022-07-13T10:00","2022-07-13T11:00","2022-07-13T12:00","2022-07-13T13:00","2022-07-13T14:00","2022-07-13T15:00","2022-07-13T16:00","2022-07-13T17:00","2022-07-13T18:00","2022-07-13T19:00","2022-07-13T20:00","2022-07-13T21:00","2022-07-13T22:00","2022-07-13T23:00","2022-07-14T00:00"],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"iso8601","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":["2022-07-12","2022-07-13"],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"iso8601","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":["2022-07-01","2022-08-01"],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}},{"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","location_id":1,"current_weather_units":{"time":"iso8601","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":"2022-07-12T02:15","interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"iso8601","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":["2022-07-12T01:00","2022-07-12T02:00","2022-07-12T03:00","2022-07-12T04:00","2022-07-12T05:00","2022-07-12T06:00","2022-07-12T07:00","2022-07-12T08:00","2022-07-12T09:00","2022-07-12T10:00","2022-07-12T11:00","2022-07-12T12:00","2022-07-12T13:00","2022-07-12T14:00","2022-07-12T15:00","2022-07-12T16:00","2022-07-12T17:00","2022-07-12T18:00","2022-07-12T19:00","2022-07-12T20:00","2022-07-12T21:00","2022-07-12T22:00","2022-07-12T23:00","2022-07-13T00:00","2022-07-13T01:00","2022-07-13T02:00","2022-07-13T03:00","2022-07-13T04:00","2022-07-13T05:00","2022-07-13T06:00","2022-07-13T07:00","2022-07-13T08:00","2022-07-13T09:00","2022-07-13T10:00","2022-07-13T11:00","2022-07-13T12:00","2022-07-13T13:00","2022-07-13T14:00","2022-07-13T15:00","2022-07-13T16:00","2022-07-13T17:00","2022-07-13T18:00","2022-07-13T19:00","2022-07-13T20:00","2022-07-13T21:00","2022-07-13T22:00","2022-07-13T23:00","2022-07-14T00:00"],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"iso8601","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":["2022-07-12","2022-07-13"],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"iso8601","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":["2022-07-01","2022-08-01"],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}}]
            """)

        let dataUnix = DummyDataProvider.makeData(timeformat: .unixtime, locationCount: 2)

        let jsonUnix = await drainString(try dataUnix.response(format: .json(fixedGenerationTime: 12), logger: logger))
        #expect(jsonUnix == """
            [{"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","current_weather_units":{"time":"unixtime","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":1657588500,"interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"unixtime","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":[1657584000,1657587600,1657591200,1657594800,1657598400,1657602000,1657605600,1657609200,1657612800,1657616400,1657620000,1657623600,1657627200,1657630800,1657634400,1657638000,1657641600,1657645200,1657648800,1657652400,1657656000,1657659600,1657663200,1657666800,1657670400,1657674000,1657677600,1657681200,1657684800,1657688400,1657692000,1657695600,1657699200,1657702800,1657706400,1657710000,1657713600,1657717200,1657720800,1657724400,1657728000,1657731600,1657735200,1657738800,1657742400,1657746000,1657749600,1657753200],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"unixtime","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":[1657584000,1657670400],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"unixtime","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":[1656633600,1659312000],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}},{"latitude":41.0,"longitude":2.0,"generationtime_ms":12.0,"utc_offset_seconds":3600,"timezone":"GMT","timezone_abbreviation":"GMT","location_id":1,"current_weather_units":{"time":"unixtime","interval":"seconds","temperature_20m":"°C","windspeed_100m":"km/h"},"current_weather":{"time":1657588500,"interval":900,"temperature_20m":20.0,"windspeed_100m":10.0},"hourly_units":{"time":"unixtime","temperature_2m":"°C","windspeed_10m":"km/h"},"hourly":{"time":[1657584000,1657587600,1657591200,1657594800,1657598400,1657602000,1657605600,1657609200,1657612800,1657616400,1657620000,1657623600,1657627200,1657630800,1657634400,1657638000,1657641600,1657645200,1657648800,1657652400,1657656000,1657659600,1657663200,1657666800,1657670400,1657674000,1657677600,1657681200,1657684800,1657688400,1657692000,1657695600,1657699200,1657702800,1657706400,1657710000,1657713600,1657717200,1657720800,1657724400,1657728000,1657731600,1657735200,1657738800,1657742400,1657746000,1657749600,1657753200],"temperature_2m":[20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0,20.0],"windspeed_10m":[10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0,10.0]},"daily_units":{"time":"unixtime","temperature_2m_mean":"°C","windspeed_10m_mean":"km/h"},"daily":{"time":[1657584000,1657670400],"temperature_2m_mean":[20.0,20.0],"windspeed_10m_mean":[10.0,10.0]},"monthly_units":{"time":"unixtime","apparent_temperature_mean":"°C","cloud_cover_mean":"%"},"monthly":{"time":[1656633600,1659312000],"apparent_temperature_mean":[20.0,20.0],"cloud_cover_mean":[10,10]}}]
            """)

        let csv = await drainString(try data.response(format: .csv(locationInformation: .section), logger: logger))
        #expect(csv == """
            location_id,latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
            0,41.0,2.0,NaN,3600,GMT,GMT
            1,41.0,2.0,NaN,3600,GMT,GMT

            location_id,time,temperature_20m (°C),windspeed_100m (km/h)
            0,2022-07-12T02:15,20.0,10.0
            1,2022-07-12T02:15,20.0,10.0

            location_id,time,temperature_2m (°C),windspeed_10m (km/h)
            0,2022-07-12T01:00,20.0,10.0
            0,2022-07-12T02:00,20.0,10.0
            0,2022-07-12T03:00,20.0,10.0
            0,2022-07-12T04:00,20.0,10.0
            0,2022-07-12T05:00,20.0,10.0
            0,2022-07-12T06:00,20.0,10.0
            0,2022-07-12T07:00,20.0,10.0
            0,2022-07-12T08:00,20.0,10.0
            0,2022-07-12T09:00,20.0,10.0
            0,2022-07-12T10:00,20.0,10.0
            0,2022-07-12T11:00,20.0,10.0
            0,2022-07-12T12:00,20.0,10.0
            0,2022-07-12T13:00,20.0,10.0
            0,2022-07-12T14:00,20.0,10.0
            0,2022-07-12T15:00,20.0,10.0
            0,2022-07-12T16:00,20.0,10.0
            0,2022-07-12T17:00,20.0,10.0
            0,2022-07-12T18:00,20.0,10.0
            0,2022-07-12T19:00,20.0,10.0
            0,2022-07-12T20:00,20.0,10.0
            0,2022-07-12T21:00,20.0,10.0
            0,2022-07-12T22:00,20.0,10.0
            0,2022-07-12T23:00,20.0,10.0
            0,2022-07-13T00:00,20.0,10.0
            0,2022-07-13T01:00,20.0,10.0
            0,2022-07-13T02:00,20.0,10.0
            0,2022-07-13T03:00,20.0,10.0
            0,2022-07-13T04:00,20.0,10.0
            0,2022-07-13T05:00,20.0,10.0
            0,2022-07-13T06:00,20.0,10.0
            0,2022-07-13T07:00,20.0,10.0
            0,2022-07-13T08:00,20.0,10.0
            0,2022-07-13T09:00,20.0,10.0
            0,2022-07-13T10:00,20.0,10.0
            0,2022-07-13T11:00,20.0,10.0
            0,2022-07-13T12:00,20.0,10.0
            0,2022-07-13T13:00,20.0,10.0
            0,2022-07-13T14:00,20.0,10.0
            0,2022-07-13T15:00,20.0,10.0
            0,2022-07-13T16:00,20.0,10.0
            0,2022-07-13T17:00,20.0,10.0
            0,2022-07-13T18:00,20.0,10.0
            0,2022-07-13T19:00,20.0,10.0
            0,2022-07-13T20:00,20.0,10.0
            0,2022-07-13T21:00,20.0,10.0
            0,2022-07-13T22:00,20.0,10.0
            0,2022-07-13T23:00,20.0,10.0
            0,2022-07-14T00:00,20.0,10.0
            1,2022-07-12T01:00,20.0,10.0
            1,2022-07-12T02:00,20.0,10.0
            1,2022-07-12T03:00,20.0,10.0
            1,2022-07-12T04:00,20.0,10.0
            1,2022-07-12T05:00,20.0,10.0
            1,2022-07-12T06:00,20.0,10.0
            1,2022-07-12T07:00,20.0,10.0
            1,2022-07-12T08:00,20.0,10.0
            1,2022-07-12T09:00,20.0,10.0
            1,2022-07-12T10:00,20.0,10.0
            1,2022-07-12T11:00,20.0,10.0
            1,2022-07-12T12:00,20.0,10.0
            1,2022-07-12T13:00,20.0,10.0
            1,2022-07-12T14:00,20.0,10.0
            1,2022-07-12T15:00,20.0,10.0
            1,2022-07-12T16:00,20.0,10.0
            1,2022-07-12T17:00,20.0,10.0
            1,2022-07-12T18:00,20.0,10.0
            1,2022-07-12T19:00,20.0,10.0
            1,2022-07-12T20:00,20.0,10.0
            1,2022-07-12T21:00,20.0,10.0
            1,2022-07-12T22:00,20.0,10.0
            1,2022-07-12T23:00,20.0,10.0
            1,2022-07-13T00:00,20.0,10.0
            1,2022-07-13T01:00,20.0,10.0
            1,2022-07-13T02:00,20.0,10.0
            1,2022-07-13T03:00,20.0,10.0
            1,2022-07-13T04:00,20.0,10.0
            1,2022-07-13T05:00,20.0,10.0
            1,2022-07-13T06:00,20.0,10.0
            1,2022-07-13T07:00,20.0,10.0
            1,2022-07-13T08:00,20.0,10.0
            1,2022-07-13T09:00,20.0,10.0
            1,2022-07-13T10:00,20.0,10.0
            1,2022-07-13T11:00,20.0,10.0
            1,2022-07-13T12:00,20.0,10.0
            1,2022-07-13T13:00,20.0,10.0
            1,2022-07-13T14:00,20.0,10.0
            1,2022-07-13T15:00,20.0,10.0
            1,2022-07-13T16:00,20.0,10.0
            1,2022-07-13T17:00,20.0,10.0
            1,2022-07-13T18:00,20.0,10.0
            1,2022-07-13T19:00,20.0,10.0
            1,2022-07-13T20:00,20.0,10.0
            1,2022-07-13T21:00,20.0,10.0
            1,2022-07-13T22:00,20.0,10.0
            1,2022-07-13T23:00,20.0,10.0
            1,2022-07-14T00:00,20.0,10.0

            location_id,time,temperature_2m_mean (°C),windspeed_10m_mean (km/h)
            0,2022-07-12,20.0,10.0
            0,2022-07-13,20.0,10.0
            1,2022-07-12,20.0,10.0
            1,2022-07-13,20.0,10.0

            location_id,time,apparent_temperature_mean (°C),cloud_cover_mean (%)
            0,2022-07-01,20.0,10
            0,2022-08-01,20.0,10
            1,2022-07-01,20.0,10
            1,2022-08-01,20.0,10

            """)

        let csvUnix = await drainString(try dataUnix.response(format: .csv(locationInformation: .section), logger: logger))
        #expect(csvUnix == """
            location_id,latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
            0,41.0,2.0,NaN,3600,GMT,GMT
            1,41.0,2.0,NaN,3600,GMT,GMT

            location_id,time,temperature_20m (°C),windspeed_100m (km/h)
            0,1657588500,20.0,10.0
            1,1657588500,20.0,10.0

            location_id,time,temperature_2m (°C),windspeed_10m (km/h)
            0,1657584000,20.0,10.0
            0,1657587600,20.0,10.0
            0,1657591200,20.0,10.0
            0,1657594800,20.0,10.0
            0,1657598400,20.0,10.0
            0,1657602000,20.0,10.0
            0,1657605600,20.0,10.0
            0,1657609200,20.0,10.0
            0,1657612800,20.0,10.0
            0,1657616400,20.0,10.0
            0,1657620000,20.0,10.0
            0,1657623600,20.0,10.0
            0,1657627200,20.0,10.0
            0,1657630800,20.0,10.0
            0,1657634400,20.0,10.0
            0,1657638000,20.0,10.0
            0,1657641600,20.0,10.0
            0,1657645200,20.0,10.0
            0,1657648800,20.0,10.0
            0,1657652400,20.0,10.0
            0,1657656000,20.0,10.0
            0,1657659600,20.0,10.0
            0,1657663200,20.0,10.0
            0,1657666800,20.0,10.0
            0,1657670400,20.0,10.0
            0,1657674000,20.0,10.0
            0,1657677600,20.0,10.0
            0,1657681200,20.0,10.0
            0,1657684800,20.0,10.0
            0,1657688400,20.0,10.0
            0,1657692000,20.0,10.0
            0,1657695600,20.0,10.0
            0,1657699200,20.0,10.0
            0,1657702800,20.0,10.0
            0,1657706400,20.0,10.0
            0,1657710000,20.0,10.0
            0,1657713600,20.0,10.0
            0,1657717200,20.0,10.0
            0,1657720800,20.0,10.0
            0,1657724400,20.0,10.0
            0,1657728000,20.0,10.0
            0,1657731600,20.0,10.0
            0,1657735200,20.0,10.0
            0,1657738800,20.0,10.0
            0,1657742400,20.0,10.0
            0,1657746000,20.0,10.0
            0,1657749600,20.0,10.0
            0,1657753200,20.0,10.0
            1,1657584000,20.0,10.0
            1,1657587600,20.0,10.0
            1,1657591200,20.0,10.0
            1,1657594800,20.0,10.0
            1,1657598400,20.0,10.0
            1,1657602000,20.0,10.0
            1,1657605600,20.0,10.0
            1,1657609200,20.0,10.0
            1,1657612800,20.0,10.0
            1,1657616400,20.0,10.0
            1,1657620000,20.0,10.0
            1,1657623600,20.0,10.0
            1,1657627200,20.0,10.0
            1,1657630800,20.0,10.0
            1,1657634400,20.0,10.0
            1,1657638000,20.0,10.0
            1,1657641600,20.0,10.0
            1,1657645200,20.0,10.0
            1,1657648800,20.0,10.0
            1,1657652400,20.0,10.0
            1,1657656000,20.0,10.0
            1,1657659600,20.0,10.0
            1,1657663200,20.0,10.0
            1,1657666800,20.0,10.0
            1,1657670400,20.0,10.0
            1,1657674000,20.0,10.0
            1,1657677600,20.0,10.0
            1,1657681200,20.0,10.0
            1,1657684800,20.0,10.0
            1,1657688400,20.0,10.0
            1,1657692000,20.0,10.0
            1,1657695600,20.0,10.0
            1,1657699200,20.0,10.0
            1,1657702800,20.0,10.0
            1,1657706400,20.0,10.0
            1,1657710000,20.0,10.0
            1,1657713600,20.0,10.0
            1,1657717200,20.0,10.0
            1,1657720800,20.0,10.0
            1,1657724400,20.0,10.0
            1,1657728000,20.0,10.0
            1,1657731600,20.0,10.0
            1,1657735200,20.0,10.0
            1,1657738800,20.0,10.0
            1,1657742400,20.0,10.0
            1,1657746000,20.0,10.0
            1,1657749600,20.0,10.0
            1,1657753200,20.0,10.0

            location_id,time,temperature_2m_mean (°C),windspeed_10m_mean (km/h)
            0,1657584000,20.0,10.0
            0,1657670400,20.0,10.0
            1,1657584000,20.0,10.0
            1,1657670400,20.0,10.0

            location_id,time,apparent_temperature_mean (°C),cloud_cover_mean (%)
            0,1656633600,20.0,10
            0,1659312000,20.0,10
            1,1656633600,20.0,10
            1,1659312000,20.0,10

            """)

        /// needs to set a timestamp, because of zip compression headers
        let xlsx = await drainData(try data.response(format: .xlsx(timestamp: Timestamp(2022, 7, 13), locationInformation: .section), logger: logger)).sha256
        #expect(xlsx == "6e30672c1461d2b1c4196f860e311cb742957392acd66c0e63b76f9c0656d3ce")

        let flatbuffers = await drainData(try data.response(format: .flatbuffers(fixedGenerationTime: 12), logger: logger))
        //print(flatbuffers.hex)
        #expect(flatbuffers.count == 1840)
        #expect(flatbuffers.sha256 == "3b7d3373403f4ccf5f0cb530ec486d80518fd8f784c055df3383c667cb2378ff")
    }

    @Test func xlsxWriter() throws {
        let xlsx = try XlsxWriter()
        xlsx.startRow()
        xlsx.write(5)
        xlsx.writeTimestamp(Timestamp(2022, 07, 10, 5, 6))
        xlsx.write(42.1, significantDigits: 1)
        xlsx.endRow()
        var data = xlsx.write(timestamp: Timestamp(2022, 7, 10))
        // try data.write(to: URL(fileURLWithPath: "/Users/patrick/Downloads/test.xlsx"))

        #expect(data.readData(length: data.writerIndex)!.sha256 == "987fff4d1b6ba45e799e204c55ca03a53794e6479c5c497c0c4fa279f0f6c0f6")
    }

    @Test func gzipStream() throws {
        let hello = try GzipStream(level: 6, chunkCapacity: 512)
        hello.write("Hello")
        let world = try GzipStream(level: 6, chunkCapacity: 512)
        world.write("World")
        let helloGz = hello.finish()
        let worldGz = world.finish()

        var zip = ZipWriter.zip(files: [("hello.txt", helloGz), ("world.txt", worldGz)], timestamp: Timestamp(2000, 1, 1))

        #expect(zip.readData(length: zip.writerIndex)!.sha256 == "443f2602754152053754ff14b49218858bd555e74b5d8dc8d5e16fc85c7cdcce")
    }
}
