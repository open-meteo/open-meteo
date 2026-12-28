import Foundation
@testable import App
import Testing

@Suite struct PressureVariableRespresentableTests {
    @Test func publicStoredFields() throws {
        for name in ["wind_u_component_70m", "wind_v_component_120m_spread", "temperature_250m",
                     "wind_speed_125m", "wave_mean_zero_crossing_period", "ocean_u_current",
                     "snowfall_water_equivalent_convective", "total_column_integrated_water_vapour_spread"] {
            let field = try #require(ForecastSurfaceVariable(rawValue: name))
            #expect(ForecastVariable(rawValue: name)?.weatherVariable == .surface(field))
            #expect(WeatherVariable(directoryName: name) == .surface(field))
        }
        let spread = VariableAndPreviousDay(.wind_v_component_120m_spread, 2).getFlatBuffersMeta()
        #expect(spread.variable == .windVComponent && spread.aggregation == .spread)
        #expect(spread.altitude == 120 && spread.previousDay == 2)
        #expect(ForecastVariable(rawValue: "legacy_shortwave_radiation") == nil)
        #expect(DwdIconEpsGlobalVariable.fromWeather(.legacyShortwaveRadiation) == .legacy_shortwave_radiation)
    }

    @Test func pressureStorageUnits() throws {
        let key = WeatherVariable.surface(.pressure_msl)
        let ifs = try #require(ReaderSchema.ecmwfIfs.field(key)).metadata(for: .ecmwf_ifs025)
        let ecdps = try #require(ReaderSchema.ecmwfEcdpsIfs.field(key)).metadata(for: .ecmwf_ifs)
        #expect(ifs.unit == .hectopascal)
        #expect(ifs.scalefactor == 10)
        #expect(ecdps.unit == .pascal)
        #expect(ecdps.scalefactor == 0.1)
        let pressure = ecdps.scale(data: [101325, .nan], modelElevation: 0, targetElevation: 100)
        #expect(pressure.unit == .hectopascal)
        #expect(pressure.data[0] == 1013.25)
        #expect(pressure.data[1].isNaN)
    }

    @Test func satelliteRadiationGaps() {
        let shortwave = DwdSisVariable.shortwave_radiation.weatherField
        let direct = DwdSisVariable.direct_radiation.weatherField
        guard case .solar_backwards_missing_not_averaged = shortwave.metadata(for: .noaa_goes19).interpolation,
              case .solar_backwards_missing_not_averaged = shortwave.metadata(for: .jma_jaxa_mtg_fci_10min).interpolation,
              case .solar_direct_backwards_missing_not_averaged = direct.metadata(for: .eumetsat_sarah3_30min).interpolation,
              case .solar_backwards_averaged = shortwave.metadata(for: .ecmwf_ifs025).interpolation,
              case .solar_direct_backwards_averaged = direct.metadata(for: .ecmwf_ifs025).interpolation else {
            Issue.record("Satellite gaps and forecast accumulation require different interpolation")
            return
        }
    }

    @Test func intervalFields() throws {
        let start = Timestamp(2026, 1, 1)
        let hourly = TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)
        let combined = TimerangeDt(start: start.add(hours: 2), nTime: 1, dtSeconds: 10800)
        let gust = try #require(WeatherVariable.surface(.wind_gusts_10m).metadata)
        #expect([Float(5), 20, 8].aggregate(type: gust.interpolation, timeOld: hourly, timeNew: combined) == [20])
        for key in [WeatherVariable.surface(.sunshine_duration), .daily(.sunshine_duration)] {
            let duration = try #require(key.metadata)
            #expect([Float(600), 1200, 0].aggregate(type: duration.interpolation, timeOld: hourly, timeNew: combined) == [1800])
        }
        for key in [WeatherVariable.surface(.temperature_2m_min), .surface(.temperature_2m_max),
                    .daily(.temperature_2m_min), .daily(.temperature_2m_max)] {
            let temperature = try #require(key.metadata)
            guard case .backwards = temperature.interpolation else {
                Issue.record("Expected interval extrema for \(key)")
                continue
            }
        }
    }

    @Test func domainStorageConventions() {
        let omega = JmaPressureVariable(variable: .vertical_velocity, level: 400).weatherField
        for domain in [DomainRegistry.jma_gsm, .jma_msm_upper_level] {
            let metadata = omega.metadata(for: domain)
            #expect(metadata.unit == .undefined)
            #expect(metadata.scalefactor == 12.5)
        }
        #expect(omega.metadata(for: .ecmwf_ifs025).unit == .metrePerSecondNotUnitConverted)

        let pm10 = NcepRrfsSurfaceVariable.pm10.weatherField
        guard case .backwards = pm10.metadata(for: .ncep_rrfs_conus).interpolation,
              case .backwards = pm10.metadata(for: .ncep_rrfs_north_america).interpolation,
              case .hermite = pm10.metadata(for: .cams_global).interpolation else {
            Issue.record("Only RRFS PM10 uses preceding-hour averages")
            return
        }
    }

    @Test func storageOverrides() throws {
        let rain = MeteoFranceDownload.MfVariablePrecipTemporary.tirf
        #expect(rain.omFileName.file == "tirf")
        guard case .backwards_sum = rain.interpolation else {
            Issue.record("Temporary rainfall must accumulate over the interval")
            return
        }
        let height = WeatherVariable.height(.temperature, aboveGround: 70)
        #expect(height.metadata?.scalefactor == 20)
        #expect(UkmoHeightVariable(variable: .wind_speed, level: 300).storePreviousForecast)
        #expect(!UkmoHeightVariable(variable: .wind_speed, level: 350).storePreviousForecast)
        #expect(CamsVariable.pm10.omCompression == .pfor_delta2d)

        let mean = EcmwfVariable.temperature_2m.weatherField
        let spread = try #require(ReaderSchema.ecmwfIfsOrSpread.field(.surface(.temperature_2m_spread)))
        #expect(mean.storageKey != spread.storageKey)
        #expect(mean.ensemble(isSpread: true).storageKey == spread.storageKey)
        #expect(spread.omFileName.file == "temperature_2m_spread")
        #expect(spread.unit == .kelvin)
        #expect(!spread.isElevationCorrectable)
        #expect(spread.storePreviousForecast)
    }

    @Test func typedModelSchemas() throws {
        let pressure = WeatherVariable.pressure(.temperature, hPa: 850, isSpread: true)
        #expect(EcmwfIfsVariable.fromWeather(pressure) == nil)
        let spread = try #require(VariableOrSpread<EcmwfIfsVariable>.fromWeather(pressure))
        #expect(spread.variable == .temperature_850hPa && spread.isSpread)
        #expect(spread.unit == .kelvin)
        #expect(WeatherNextVariable.fromWeather(.specificHumidity(hPa: 850))?.rawValue == "specific_humidity_850hPa")
        #expect(MeteoSwissVariable.fromWeather(.pressureAtHeight(aboveGround: 100))?.rawValue == "pressure_100m")
        #expect(Gfs025Variable.fromWeather(.pressure(.cloud_cover, hPa: 70)) == nil)
        #expect(Gfs025Variable.fromWeather(.pressure(.temperature, hPa: 70))?.rawValue == "temperature_70hPa")
        #expect(UkmoVariable.fromWeather(.surface(.wind_speed_75m))?.rawValue == "wind_speed_75m")
        #expect(UkmoVariable.fromWeather(.height(.wind_speed, aboveGround: 76)) == nil)
        #expect(EcmwfIfsVariable.fromWeather(.surface(.wind_speed_10m)) == nil)
        #expect(EcmwfIfsVariable.fromWeather(.surface(.wind_u_component_10m)) == .wind_u_component_10m)
    }

    @Test func downloadSchemasResolveTypedFieldsOnly() {
        #expect(Gfs013DownloadSurfaceVariable.fromWeather(.frozenPrecipitationPercent) == .frozen_precipitation_percent)
        #expect(Gfs013DownloadSurfaceVariable.fromWeather(.other("temperature_2m")) == nil)
        #expect(NbmPressureVariable.fromWeather(.pressure(.wind_u_component, hPa: 850)) == NbmPressureVariable(variable: .wind_u_component, level: 850))
        #expect(NbmPressureVariable.fromWeather(.pressure(.temperature, hPa: 850, isSpread: true)) == nil)
        #expect(EcmwfSeasVariableUpperLevel.fromWeather(.height(.temperature, aboveGround: 310)) == .temperature_310m)
        #expect(EcmwfSeasVariableUpperLevel.fromWeather(.height(.temperature, aboveGround: 311)) == nil)
        #expect(EcmwfSeasVariableUpperLevel.fromWeather(.pressure(.temperature, hPa: 500)) == .temperature_500hPa)
        #expect(SatelliteVariable.fromWeather(.daily(.precipitation_sum)) == .precipitation_sum)
        #expect(NcepRrfsAuxiliaryVariable.fromWeather(.surface(.shortwave_radiation_instant)) == .shortwave_radiation_instant)
        #expect(MeteoFranceDownload.MfVariablePrecipTemporary.fromWeather(.temporarySnow) == .tsnowp)
    }

    @Test func inventoryKeysPreserveFileIdentity() {
        let files: [WeatherVariable: String] = [
            .surface(.temperature_2m): "temperature_2m",
            .surface(.temperature_2m, previousDay: 3): "temperature_2m_previous_day3",
            .pressure(.temperature, hPa: 850): "temperature_850hPa",
            .pressure(.temperature, hPa: 850, isSpread: true): "temperature_850hPa_spread",
            .height(.temperature, aboveGround: 376): "temperature_376m",
            .riverDischarge(member: 0): "river_discharge",
            .riverDischarge(member: 7): "river_discharge_member07",
            .other("river_discharge_member7"): "river_discharge_member7",
            .other("temperature_0850hPa"): "temperature_0850hPa",
            .other("temperature_850hPa_extra"): "temperature_850hPa_extra",
            .other("unknown_field"): "unknown_field"
        ]
        for (key, name) in files {
            #expect(files[WeatherVariable(directoryName: name)] == name)
            #expect(key.rawValue == name)
        }
        #expect(WeatherVariable.daily(.river_discharge).storageKey.directory(ensembleMember: 7, previousDay: 0) == .riverDischarge(member: 7))
        #expect(WeatherVariable.surface(.temperature_2m).directory(ensembleMember: 0, previousDay: 3) == .surface(.temperature_2m, previousDay: 3))
        #expect(WeatherVariable.daily(.temperature_2m_max).storageKey == .surface(.temperature_2m_max))
        #expect(WeatherVariable.monthly(.snow_depth_mean).storageKey == .daily(.snow_depth_mean))
        #expect(WeatherVariable.legacyShortwaveRadiation.storageKey == .surface(.diffuse_radiation))
    }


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
