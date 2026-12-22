import Foundation
import Testing
@testable import App

@Suite struct DailyReaderConverterTests {
    private let start = Timestamp(2026, 1, 1)

    private var dailyTime: TimerangeDtAndSettings {
        TimerangeDt(start: start, to: start.add(hours: 48), dtSeconds: 86400)
            .toSettings(ensembleMember: 2, previousDay: 1)
    }

    @Test(arguments: [3600, 10800, 21600])
    func temperatureMinimumUsesIntervalsEndingWithinDay(modelDt: Int) async throws {
        let reader = FixtureReader(modelDtSeconds: modelDt, start: start)
        let converter = DailyReaderConverter<FixtureReader, ForecastVariableDaily>(reader: reader)

        let result = try #require(await converter.get(variable: .temperature_2m_min, time: dailyTime))
        // The starting midnight belongs to the previous day. Each following midnight
        // supplies the coldest interval of the day that just ended.
        #expect(result.data == [-5, -2])
        #expect(result.unit == .celsius)
        #expect(reader.reads.map(\.variable) == ["temperature_2m_min"])
        let expectedTime = dailyTime.with(time: TimerangeDt(start: start.add(modelDt), to: start.add(hours: 48).add(modelDt), dtSeconds: modelDt))
        #expect(reader.reads.map(\.time) == [expectedTime])

        #expect(reader.prefetches.map(\.variable) == ["temperature_2m_min"])
        #expect(reader.prefetches.map(\.time) == [expectedTime])
    }

    @Test(arguments: [3600, 10800, 21600], [ForecastVariableDaily.precipitation_sum, .shortwave_radiation_sum])
    func sumsUseUnshiftedHoursForBackwardsCompatibility(modelDt: Int, variable: ForecastVariableDaily) async throws {
        let reader = FixtureReader(modelDtSeconds: modelDt, start: start)
        let converter = DailyReaderConverter<FixtureReader, ForecastVariableDaily>(reader: reader)
        let steps = Float(86400 / modelDt)
        let isRadiation = variable == .shortwave_radiation_sum
        let factor: Float = isRadiation ? Float(modelDt) / 1000000 : 1
        let expectedUnit: SiUnit = isRadiation ? .megajoulePerSquareMetre : .millimetre

        let complete = try #require(await converter.get(variable: variable, time: dailyTime))
        #expect(complete.data == [steps + 99, steps + 6].map { $0 * factor }.round(digits: 2))
        #expect(complete.unit == expectedUnit)

        let expectedTime = dailyTime.with(dtSeconds: modelDt)
        #expect(reader.reads.map(\.time) == [expectedTime])
        #expect(reader.prefetches.map(\.time) == [expectedTime])
        #expect(reader.prefetches.map(\.variable) == reader.reads.map(\.variable))

        // The next midnight is outside the aggregation window and may be unavailable.
        reader.missingTimes = [start.add(hours: 48)]
        let missingLast = try #require(await converter.get(variable: variable, time: dailyTime))
        #expect(missingLast.data == complete.data)
        #expect(missingLast.unit == expectedUnit)

        // A missing interval inside the day, including its last interval, invalidates the total.
        reader.missingTimes = [start.add(hours: 48), start.add(hours: 48).add(-modelDt)]
        let missingEarlier = try #require(await converter.get(variable: variable, time: dailyTime))
        #expect(missingEarlier.data[0] == complete.data[0])
        #expect(missingEarlier.data[1].isNaN)

        reader.missingTimes = Array(expectedTime.time)
        let missingAll = try #require(await converter.get(variable: variable, time: dailyTime))
        #expect(missingAll.data.count == 2)
        #expect(missingAll.data.allSatisfy { $0.isNaN })
    }

    @Test func controllerPreparesOneGraphPerEnsembleColumn() async throws {
        let reader = FixtureReader(modelDtSeconds: 3600, start: start)
        let hour = TimerangeDt(start: start, nTime: 1, dtSeconds: 3600)
        let day = TimerangeDt(start: start, nTime: 1, dtSeconds: 86400)
        let query = try JSONDecoder().decode(ApiQueryParameter.self, from: Data("{}".utf8))
        let model = MultiDomainsReader(
            domain: .icon_d2_eps, readers: (reader, reader.makeDailyAggregator(), nil, nil),
            output: .init(query), has15minutely: false,
            time: .init(dailyDisplay: day, dailyRead: day, hourlyDisplay: hour, hourlyRead: hour, minutely15: hour),
            timezone: .init(utcOffsetSeconds: 0, identifier: "GMT", abbreviation: "GMT"),
            currentTime: start, temporalResolution: .hourly, gridPoint: nil
        )
        let rain = try #require(ForecastVariable(rawValue: "precipitation"))
        let batch = ReadBatch()
        let output = model.prepare(variables: .init(currentVariables: [rain], minutely15Variables: nil, hourlyVariables: [rain],
                                       dailyVariables: [.precipitation_sum], weeklyVariables: nil, monthlyVariables: nil), in: batch)
        try await batch.prepare()
        #expect(reader.prefetches.map { $0.time.ensemble } == [.none, .all(20), .all(20)])
        #expect(reader.reads.isEmpty)
        #expect(try await output.current()?.columns.first?.value == 100)
        let hourly = try #require(await output.hourly()?.columns.first?.variables)
        let daily = try #require(await output.daily()?.columns.first?.variables)
        try #require(hourly.count == 20 && daily.count == 20)
        for member in 0..<20 {
            guard case .float(let sample) = hourly[member], case .float(let sum) = daily[member] else {
                Issue.record("Expected numeric ensemble output")
                return
            }
            #expect(sample == [Float(100 + member)])
            #expect(sum == [Float(123 + member)])
        }
    }

    private final class FixtureReader: GenericReaderOptionalProtocol {
        let modelLat: Float = 0
        let modelLon: Float = 0
        let modelElevation: ElevationOrSea = .sea
        let targetElevation: Float = 0
        let modelDtSeconds: Int
        let start: Timestamp
        var reads: [(variable: String, time: TimerangeDtAndSettings)] = []
        var prefetches: [(variable: String, time: TimerangeDtAndSettings)] = []
        var missingTimes: [Timestamp] = []

        init(modelDtSeconds: Int, start: Timestamp) {
            self.modelDtSeconds = modelDtSeconds
            self.start = start
        }

        func getStatic(type: ReaderStaticVariable) async throws -> Float? { nil }

        func getPrepared(variable: ForecastVariable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
            prefetches.append((variable.rawValue, time))
            return PreparedRead.source(time: time.time, members: time.ensemble.count) { member in self.read(variable: variable, time: time, member: member) }
        }

        private func read(variable: ForecastVariable, time: TimerangeDtAndSettings, member: Int) -> DataAndUnit {
            reads.append((variable.rawValue, time))
            switch variable.rawValue {
            case "temperature_2m_min":
                let values: [Float] = time.time.map { timestamp in
                    if timestamp == start { return -100 }
                    if timestamp == start.add(hours: 24) { return -5 }
                    if timestamp == start.add(hours: 48) { return -2 }
                    return 10
                }
                return DataAndUnit(values, .celsius)
            case "precipitation", "shortwave_radiation":
                let values: [Float] = time.time.map { timestamp in
                    if missingTimes.contains(timestamp) { return .nan }
                    if timestamp == start { return Float(100 + member) }
                    if timestamp == start.add(hours: 24) { return 7 }
                    if timestamp == start.add(hours: 48) { return 11 }
                    return 1
                }
                return DataAndUnit(values, variable.rawValue == "precipitation" ? .millimetre : .wattPerSquareMetre)
            default:
                Issue.record("Unexpected variable: \(variable.rawValue)")
                return DataAndUnit([], .undefined)
            }
        }
    }
}
