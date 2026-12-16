import Foundation
import Testing
@testable import App

@Suite struct SpecialisedHourlyReaderTests {
    /// Answers every call with values derived from its arguments, so forwarding mistakes show up as different values.
    private struct EchoReader: GenericReaderOptionalProtocol {
        typealias VariableOpt = ForecastVariable

        let modelLat: Float = 46.5
        let modelLon: Float = 8.25
        let modelElevation = ElevationOrSea.elevation(1450)
        let targetElevation: Float = .nan
        let modelDtSeconds = 900

        func getStatic(type: ReaderStaticVariable) async throws -> Float? {
            type == .elevation ? 1450 : nil
        }

        func get(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
            guard variable.rawValue != "cape" else { return nil }
            return DataAndUnit([Float(variable.rawValue.count), Float(time.dtSeconds), Float(time.previousDay)], .celsius)
        }

        func prefetchData(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> Bool {
            variable.rawValue == "temperature_2m"
        }
    }

    @Test func forwardsToWrappedReader() async throws {
        let reader = SpecialisedHourlyReader(EchoReader())
        #expect(reader.modelLat == 46.5)
        #expect(reader.modelLon == 8.25)
        #expect(reader.modelElevation.numeric == 1450)
        #expect(reader.targetElevation.isNaN)
        #expect(reader.resolvedTargetElevation == 1450)
        #expect(reader.modelDtSeconds == 900)
        #expect(try await reader.getStatic(type: .elevation) == 1450)
        #expect(try await reader.getStatic(type: .soilType) == nil)

        let time = TimerangeDtAndSettings(time: TimerangeDt(start: Timestamp(2026, 12, 16), nTime: 3, dtSeconds: 3600), ensembleMember: 0, ensembleMemberLevel: 0, previousDay: 2)
        let temperature = try #require(ForecastVariable(rawValue: "temperature_2m"))
        let cape = try #require(ForecastVariable(rawValue: "cape"))
        let data = try #require(await reader.get(variable: temperature, time: time))
        #expect(data.data == [14, 3600, 2])
        #expect(data.unit == .celsius)
        #expect(try await reader.get(variable: cape, time: time) == nil)
        #expect(try await reader.prefetchData(variable: temperature, time: time))
        #expect(try await reader.prefetchData(variable: cape, time: time) == false)
    }
}
