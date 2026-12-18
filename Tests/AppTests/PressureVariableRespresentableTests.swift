import Foundation
@testable import App
import Testing

@Suite struct PressureVariableRespresentableTests {
    /// Every pressure level type round-trips through `rawValue`, and parsed values compare and hash equal to constructed ones.
    @Test func pressureVariablesRoundTrip() {
        let levels = [-5, 0, 10, 850, 1000]
        checkPressure(CmaPressureVariable.self, levels: levels)
        checkPressure(ChmiPressureVariable.self, levels: levels)
        checkPressure(DmiPressureVariable.self, levels: levels)
        checkPressure(GemPressureVariable.self, levels: levels)
        checkPressure(GeoSpherePressureVariable.self, levels: levels)
        checkPressure(GfsGraphCastPressureVariable.self, levels: levels)
        checkPressure(GfsPressureField.self, levels: levels)
        checkPressure(IconPressureVariable.self, levels: levels)
        checkPressure(ItaliaMeteoArpaePressureVariable.self, levels: levels)
        checkPressure(JmaPressureVariable.self, levels: levels)
        checkPressure(KmaPressureVariable.self, levels: levels)
        checkPressure(KnmiPressureVariable.self, levels: levels)
        checkPressure(MeteoFrancePressureVariable.self, levels: levels)
        checkPressure(MeteoSwissPressureVariable.self, levels: levels)
        checkPressure(NbmPressureVariable.self, levels: levels)
        checkPressure(UkmoPressureVariable.self, levels: levels)
        checkPressure(WeatherNextPressureVariable.self, levels: levels)

        for variable in NcepRrfsPressureVariableType.allCases {
            for level in levels {
                let name = "\(variable.rawValue)_\(level)hPa"
                #expect(NcepRrfsPressureField(variable: variable, level: level).rawValue == name)
                let parsed = NcepRrfsPressureField(rawValue: name)
                #expect(parsed?.variable == variable && parsed?.level == level)
            }
        }
        for variable in forecastPressureNames {
            for level in levels {
                let name = "\(variable)_\(level)hPa"
                let parsed = ForecastPressureVariable(rawValue: name)
                #expect(parsed?.variable.rawValue == variable && parsed?.level == level)
                #expect(parsed?.rawValue == name)
            }
        }
    }

    /// Every height level type round-trips through `rawValue`, and parsed values compare and hash equal to constructed ones.
    @Test func heightVariablesRoundTrip() {
        let levels = [20, 100, 1000]
        checkHeight(UkmoHeightVariable.self, levels: levels)
        checkHeight(MeteoSwissHeightVariable.self, levels: levels + [-5, 0, 2])
        for variable in forecastHeightNames {
            for level in levels {
                let name = "\(variable)_\(level)m"
                let parsed = ForecastHeightVariable(rawValue: name)
                #expect(parsed?.variable.rawValue == variable && parsed?.level == level)
                #expect(parsed?.rawValue == name)
            }
        }
        // `valid(level:)` is still applied
        #expect(UkmoHeightVariable(rawValue: "temperature_2m") == nil)
        #expect(UkmoHeightVariable(rawValue: "temperature_21m") == nil)
    }

    @Test func nonPressureNamesAreRejected() {
        #expect(ForecastPressureVariable(rawValue: "temperature_2m") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_2m") == nil)
        #expect(IconPressureVariable(rawValue: "temperature") == nil)
        #expect(IconPressureVariable(rawValue: "") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_hPa") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_850") == nil)
        #expect(IconPressureVariable(rawValue: "temperature850hPa") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_8 50hPa") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_850hpa") == nil)
        #expect(IconPressureVariable(rawValue: "unknown_850hPa") == nil)
        #expect(IconPressureVariable(rawValue: "temperature_850hPa_previous_day1") == nil)
        #expect(ForecastHeightVariable(rawValue: "temperature_850hPa") == nil)
        #expect(ForecastHeightVariable(rawValue: "temperature_2m_previous_day1") == nil)
    }

    /// The previous parser accepted a sign and ignored text after the unit. Both are kept so that no request changes meaning.
    @Test func legacyEdgeCasesAreKept() throws {
        let plus = try #require(IconPressureVariable(rawValue: "temperature_+850hPa"))
        #expect(plus == IconPressureVariable(variable: .temperature, level: 850))
        #expect(plus.rawValue == "temperature_850hPa")
        let trailing = try #require(IconPressureVariable(rawValue: "temperature_850hPaX"))
        #expect(trailing == IconPressureVariable(variable: .temperature, level: 850))
        let negative = try #require(IconPressureVariable(rawValue: "temperature_-5hPa"))
        #expect(negative.level == -5)
        #expect(negative.rawValue == "temperature_-5hPa")
        let height = try #require(MeteoSwissHeightVariable(rawValue: "temperature_100mX"))
        #expect(height == MeteoSwissHeightVariable(variable: .temperature, level: 100))
    }

    /// Compare against the previous Foundation based parser on names built from tricky parts.
    @Test func sameResultAsPreviousParser() {
        let names = ["temperature", "wind_speed", "relative_humidity", "temperature_2m", "temp", "", "_"]
        let levels = ["850", "+850", "-850", "", "8a", "0850", " 850", "850 ", "99999999999999999999", "1e3"]
        let units = ["hPa", "hPaX", "hPa_", "hPahPa", "m", "mm", "m_", "", "Pa", "hpa", "M", "_previous_day1", "hPa_previous_day1", "m_previous_day1"]
        var count = 0
        for name in names {
            for level in levels {
                for unit in units {
                    for separator in ["_", "", "__"] {
                        let rawValue = "\(name)\(separator)\(level)\(unit)"
                        let pressure = ForecastPressureVariable(rawValue: rawValue)
                        let pressureLegacy = legacyParse(rawValue, unit: "hPa").flatMap { (name, level) in
                            ForecastPressureVariableType(rawValue: name).map { ForecastPressureVariable(variable: $0, level: level) }
                        }
                        #expect(pressure?.rawValue == pressureLegacy?.rawValue, "\(rawValue)")
                        let height = ForecastHeightVariable(rawValue: rawValue)
                        let heightLegacy = legacyParse(rawValue, unit: "m").flatMap { (name, level) in
                            ForecastHeightVariableType(rawValue: name).map { ForecastHeightVariable(variable: $0, level: level) }
                        }
                        #expect(height?.rawValue == heightLegacy?.rawValue, "\(rawValue)")
                        if pressure != nil || height != nil {
                            count += 1
                        }
                    }
                }
            }
        }
        // Make sure the comparison covers accepted names as well
        #expect(count > 50)
    }

    @Test func previousDaySuffix() {
        #expect(VariableAndPreviousDay(rawValue: "wind_speed_10m_previous_day+12") == VariableAndPreviousDay(.wind_speed_10m, 12))
        #expect(VariableAndPreviousDay(rawValue: "temperature_2m_previous_day-1")?.previousDay == -1)
        #expect(VariableAndPreviousDay(rawValue: "temperature_2m_previous_day") == nil)
        #expect(VariableAndPreviousDay(rawValue: "temperature_2m_previous_day1x") == nil)
        #expect(VariableAndPreviousDay(rawValue: "unknown_previous_day1") == nil)
    }

    @Test func fullRunVariableSelection() {
        #expect(FullRunsVariables.includes("temperature_850hPa"))
        #expect(!FullRunsVariables.includes("temperature_800hPa"))
        #expect(FullRunsVariables.includes("wind_speed_200m"))
        #expect(!FullRunsVariables.includes("wind_speed_201m"))
        #expect(FullRunsVariables.includes("pressure_msl"))
    }

    @Test func forecastVariableParsing() {
        guard case .surface(let surface) = ForecastVariable(rawValue: "temperature_2m") else {
            Issue.record("temperature_2m is not a surface variable")
            return
        }
        #expect(surface.variable == .temperature_2m && surface.previousDay == 0)

        guard case .surface(let previous) = ForecastVariable(rawValue: "temperature_2m_previous_day1") else {
            Issue.record("temperature_2m_previous_day1 is not a surface variable")
            return
        }
        #expect(previous.variable == .temperature_2m && previous.previousDay == 1)

        // Surface names that also look like height levels stay surface variables
        guard case .surface(let surface80m) = ForecastVariable(rawValue: "temperature_80m") else {
            Issue.record("temperature_80m is not a surface variable")
            return
        }
        #expect(surface80m.variable == .temperature_80m)

        guard case .pressure(let pressure) = ForecastVariable(rawValue: "temperature_850hPa") else {
            Issue.record("temperature_850hPa is not a pressure variable")
            return
        }
        #expect(pressure.variable.variable == .temperature && pressure.variable.level == 850 && !pressure.isSpread)

        guard case .pressure(let spread) = ForecastVariable(rawValue: "temperature_850hPa_spread") else {
            Issue.record("temperature_850hPa_spread is not a pressure variable")
            return
        }
        #expect(spread.variable.variable == .temperature && spread.variable.level == 850 && spread.isSpread)

        guard case .height(let height) = ForecastVariable(rawValue: "temperature_1000m") else {
            Issue.record("temperature_1000m is not a height variable")
            return
        }
        #expect(height.variable == .temperature && height.level == 1000)

        #expect(ForecastVariable(rawValue: "temperature_850hPa_previous_day1") == nil)
    }

    @Test func equalValuesHashEqual() {
        let a = IconPressureVariable(variable: .temperature, level: 850)
        let b = IconPressureVariable(rawValue: "temperature_850hPa")
        let c = IconPressureVariable(rawValue: "temperature_+850hPa")
        #expect(a == b && a == c)
        #expect(a.hashValue == b?.hashValue && a.hashValue == c?.hashValue)
        #expect(a != IconPressureVariable(variable: .temperature, level: 500))
        #expect(a != IconPressureVariable(variable: .relative_humidity, level: 850))
        let set: Set = [a, IconPressureVariable(variable: .temperature, level: 500)]
        #expect(set.contains(IconPressureVariable(rawValue: "temperature_850hPa")!))
        #expect(!set.contains(IconPressureVariable(rawValue: "temperature_700hPa")!))

        let h = UkmoHeightVariable(variable: .wind_speed, level: 100)
        #expect(h == UkmoHeightVariable(rawValue: "wind_speed_100m"))
        #expect(h.hashValue == UkmoHeightVariable(rawValue: "wind_speed_100m")?.hashValue)
        #expect(h != UkmoHeightVariable(variable: .wind_speed, level: 200))
    }
}

private let forecastPressureNames = [
    "temperature", "geopotential_height", "relativehumidity", "relative_humidity", "windspeed", "wind_speed", "winddirection",
    "wind_direction", "wind_u_component", "wind_v_component", "dewpoint", "dew_point", "cloudcover", "cloud_cover", "vertical_velocity",
]

private let forecastHeightNames = [
    "temperature", "relativehumidity", "relative_humidity", "windspeed", "wind_speed", "winddirection", "wind_direction",
    "wind_u_component", "wind_v_component", "dewpoint", "dew_point", "cloudcover", "cloud_cover", "vertical_velocity",
]

private func checkPressure<T: PressureVariableRespresentable & Hashable>(_ type: T.Type, levels: [Int]) where T.Variable: CaseIterable & Hashable {
    for variable in T.Variable.allCases {
        for level in levels {
            let value = T(variable: variable, level: level)
            let name = "\(variable.rawValue)_\(level)hPa"
            #expect(value.rawValue == name)
            let parsed = T(rawValue: name)
            #expect(parsed == value, "\(T.self) \(name)")
            #expect(parsed?.hashValue == value.hashValue)
            #expect(parsed?.variable == variable && parsed?.level == level)
        }
    }
}

private func checkHeight<T: HeightVariableRespresentable & Hashable>(_ type: T.Type, levels: [Int]) where T.Variable: CaseIterable & Hashable {
    for variable in T.Variable.allCases {
        for level in levels {
            let value = T(variable: variable, level: level)
            let name = "\(variable.rawValue)_\(level)m"
            #expect(value.rawValue == name)
            let parsed = T(rawValue: name)
            #expect(parsed == value, "\(T.self) \(name)")
            #expect(parsed?.hashValue == value.hashValue)
            #expect(parsed?.variable == variable && parsed?.level == level)
        }
    }
}

/// The parser used before the UTF-8 version, kept as reference.
private func legacyParse(_ rawValue: String, unit: String) -> (name: String, level: Int)? {
    guard let pos = rawValue.lastIndex(of: "_"),
        let posEnd = rawValue[pos..<rawValue.endIndex].range(of: unit)
    else {
        return nil
    }
    let start = rawValue.index(after: pos)
    guard let level = Int(rawValue[start..<posEnd.lowerBound]) else {
        return nil
    }
    return (String(rawValue[rawValue.startIndex..<pos]), level)
}
