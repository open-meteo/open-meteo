/// Control fields used to derive the static elevation grid at forecast hour zero.
enum EcmwfStaticVariable: GribMetaResolvable {
    case landSeaMask
    case geopotential

    static func fromGribMeta(_ meta: GribMeta) -> Self? {
        guard meta.interval == nil, meta.wavePeriod == nil else { return nil }
        switch (meta.discipline, meta.category, meta.number, meta.firstSurface.type) {
        case (.landSurface, 0, 0, .groundOrWater): return .landSeaMask
        case (.meteorological, 3, 4, .groundOrWater): return .geopotential
        default: return nil
        }
    }
}

extension EcmwfVariable {
    typealias StaticVariable = EcmwfStaticVariable

    static func fromGribMeta(_ meta: GribMeta) -> Self? {
        // ECMWF's legacy local encoding for six-hour gusts.
        if meta.disciplineCode == 192 && meta.category == 128 && meta.number == 123 { return .wind_gusts_10m }
        guard meta.wavePeriod == nil else { return nil }
        if let interval = meta.interval {
            guard interval.increment == .advancingForecastTime else { return nil }
            switch (meta.discipline, meta.category, meta.number, meta.firstSurface.type, interval.statistic) {
            case (.meteorological, 0, 0, .heightAboveGround, .maximum),
                 (.meteorological, 0, 0, .heightAboveGround, .minimum):
                guard meta.firstSurface.value.integer() == 2,
                      let seconds = interval.duration.seconds, seconds == 3 * 3600 || seconds == 6 * 3600 else { return nil }
                return interval.statistic == .maximum ? .temperature_2m_max : .temperature_2m_min
            case (.meteorological, 2, 22, .heightAboveGround, .maximum):
                return meta.firstSurface.value.integer() == 10 ? .wind_gusts_10m : nil
            case (.meteorological, 1, 193, .groundOrWater, .accumulation),
                 (.meteorological, 1, 52, .groundOrWater, .accumulation): return .precipitation
            case (.meteorological, 1, 195, .groundOrWater, .accumulation),
                 (.meteorological, 1, 37, .groundOrWater, .accumulation): return .showers
            case (.meteorological, 1, 198, .groundOrWater, .accumulation),
                 (.meteorological, 1, 53, .groundOrWater, .accumulation): return .snowfall_water_equivalent
            case (.meteorological, 4, 7, .groundOrWater, .accumulation): return .shortwave_radiation
            case (.landSurface, 0, 201, .groundOrWater, .accumulation): return .runoff
            default: return nil
            }
        }
        switch (meta.discipline, meta.category, meta.number, meta.firstSurface.type) {
        // AIFS describes clouds as layers. Match before the pressure-level branch.
        case (.meteorological, 6, 1, .groundOrWater) where meta.secondSurface.type == .topOfAtmosphere: return .cloud_cover
        case (.meteorological, 6, 3, .groundOrWater) where meta.secondSurface.type == .isobaric: return .cloud_cover_low
        case (.meteorological, 6, 4, .isobaric) where meta.secondSurface.type == .isobaric: return .cloud_cover_mid
        case (.meteorological, 6, 5, .isobaric) where meta.secondSurface.type == .topOfAtmosphere: return .cloud_cover_high
        case (.meteorological, _, _, .isobaric):
            // WMO pressure surfaces use Pa. The IFS variable names use hPa.
            guard let parameter = PressureParameter(meta), let level = meta.firstSurface.value.integer(decimalPlaces: 2) else { return nil }
            return pressureVariable(parameter, level: level)
        case (.meteorological, 0, 0, .heightAboveGround):
            return meta.firstSurface.value.integer() == 2 ? .temperature_2m : nil
        case (.meteorological, 0, 6, .heightAboveGround):
            return meta.firstSurface.value.integer() == 2 ? .relative_humidity_2m : nil
        case (.meteorological, 2, 2, .heightAboveGround):
            switch meta.firstSurface.value.integer() {
            case 10: return .wind_u_component_10m
            case 100: return .wind_u_component_100m
            default: return nil
            }
        case (.meteorological, 2, 3, .heightAboveGround):
            switch meta.firstSurface.value.integer() {
            case 10: return .wind_v_component_10m
            case 100: return .wind_v_component_100m
            default: return nil
            }
        case (.landSurface, 3, 18, .soilLevel), (.landSurface, 0, 25, .soilLevel):
            // IFS encodes layer boundaries as adjacent indices, not depths in metres.
            guard meta.secondSurface.type == .soilLevel,
                  let top = meta.firstSurface.value.integer(), let bottom = meta.secondSurface.value.integer(),
                  (0...3).contains(top), bottom == top + 1 else { return nil }
            switch (meta.category, bottom) {
            case (3, 1): return .soil_temperature_0_to_7cm
            case (3, 2): return .soil_temperature_7_to_28cm
            case (3, 3): return .soil_temperature_28_to_100cm
            case (3, 4): return .soil_temperature_100_to_255cm
            case (0, 1): return .soil_moisture_0_to_7cm
            case (0, 2): return .soil_moisture_7_to_28cm
            case (0, 3): return .soil_moisture_28_to_100cm
            case (0, 4): return .soil_moisture_100_to_255cm
            default: return nil
            }
        case (.meteorological, 0, 17, .groundOrWater): return .surface_temperature
        case (.meteorological, 1, 19, .groundOrWater): return .precipitation_type
        case (.meteorological, 1, 61, .groundOrWater): return .snow_depth
        case (.meteorological, 1, 64, .groundOrWater): return .total_column_integrated_water_vapour
        case (.meteorological, 1, 254, .groundOrWater): return .snow_depth_water_equivalent
        case (.meteorological, 3, 0, .meanSeaLevel): return .pressure_msl
        case (.meteorological, 6, 192, .groundOrWater): return .cloud_cover
        case (.meteorological, 6, 193, .groundOrWater): return .cloud_cover_low
        case (.meteorological, 6, 194, .groundOrWater): return .cloud_cover_mid
        case (.meteorological, 6, 195, .groundOrWater): return .cloud_cover_high
        case (.meteorological, 7, 6, .mostUnstableParcel): return .cape
        case (.oceanographic, 2, 1, .groundOrWater): return .sea_ice_thickness
        case (.oceanographic, 3, 1, .groundOrWater): return .sea_level_height_msl
        case (.oceanographic, 3, 14, .groundOrWater): return .ocean_u_current
        case (.oceanographic, 3, 15, .groundOrWater): return .ocean_v_current
        default: return nil
        }
    }

    /// Pressure fields in conversion order. Omega and specific humidity
    /// share the temperature group so their inputs arrive together.
    enum PressureParameter: Int, Sendable {
        case geopotentialHeight, relativeHumidity, temperature, omega, specificHumidity, windU, windV

        init?(_ meta: GribMeta) {
            guard meta.discipline == .meteorological, meta.firstSurface.type == .isobaric else { return nil }
            switch (meta.category, meta.number) {
            case (0, 0): self = .temperature
            case (1, 0): self = .specificHumidity
            case (1, 1): self = .relativeHumidity
            case (2, 2): self = .windU
            case (2, 3): self = .windV
            case (2, 8): self = .omega
            case (3, 4...5): self = .geopotentialHeight
            default: return nil
            }
        }

        var group: Self {
            switch self {
            case .omega, .specificHumidity: return .temperature
            default: return self
            }
        }
    }

    static func pressureVariable(_ parameter: PressureParameter, level: Int) -> Self? {
        switch (parameter, level) {
        case (.temperature, 1000): return .temperature_1000hPa
        case (.temperature, 925): return .temperature_925hPa
        case (.temperature, 850): return .temperature_850hPa
        case (.temperature, 700): return .temperature_700hPa
        case (.temperature, 600): return .temperature_600hPa
        case (.temperature, 500): return .temperature_500hPa
        case (.temperature, 400): return .temperature_400hPa
        case (.temperature, 300): return .temperature_300hPa
        case (.temperature, 250): return .temperature_250hPa
        case (.temperature, 200): return .temperature_200hPa
        case (.temperature, 150): return .temperature_150hPa
        case (.temperature, 100): return .temperature_100hPa
        case (.temperature, 50): return .temperature_50hPa
        case (.temperature, 10): return .temperature_10hPa
        case (.specificHumidity, 1000): return .specific_humidity_1000hPa
        case (.specificHumidity, 925): return .specific_humidity_925hPa
        case (.specificHumidity, 850): return .specific_humidity_850hPa
        case (.specificHumidity, 700): return .specific_humidity_700hPa
        case (.specificHumidity, 600): return .specific_humidity_600hPa
        case (.specificHumidity, 500): return .specific_humidity_500hPa
        case (.specificHumidity, 400): return .specific_humidity_400hPa
        case (.specificHumidity, 300): return .specific_humidity_300hPa
        case (.specificHumidity, 250): return .specific_humidity_250hPa
        case (.specificHumidity, 200): return .specific_humidity_200hPa
        case (.specificHumidity, 150): return .specific_humidity_150hPa
        case (.specificHumidity, 100): return .specific_humidity_100hPa
        case (.specificHumidity, 50): return .specific_humidity_50hPa
        case (.specificHumidity, 10): return .specific_humidity_10hPa
        case (.relativeHumidity, 1000): return .relative_humidity_1000hPa
        case (.relativeHumidity, 925): return .relative_humidity_925hPa
        case (.relativeHumidity, 850): return .relative_humidity_850hPa
        case (.relativeHumidity, 700): return .relative_humidity_700hPa
        case (.relativeHumidity, 600): return .relative_humidity_600hPa
        case (.relativeHumidity, 500): return .relative_humidity_500hPa
        case (.relativeHumidity, 400): return .relative_humidity_400hPa
        case (.relativeHumidity, 300): return .relative_humidity_300hPa
        case (.relativeHumidity, 250): return .relative_humidity_250hPa
        case (.relativeHumidity, 200): return .relative_humidity_200hPa
        case (.relativeHumidity, 150): return .relative_humidity_150hPa
        case (.relativeHumidity, 100): return .relative_humidity_100hPa
        case (.relativeHumidity, 50): return .relative_humidity_50hPa
        case (.relativeHumidity, 10): return .relative_humidity_10hPa
        case (.windU, 1000): return .wind_u_component_1000hPa
        case (.windU, 925): return .wind_u_component_925hPa
        case (.windU, 850): return .wind_u_component_850hPa
        case (.windU, 700): return .wind_u_component_700hPa
        case (.windU, 600): return .wind_u_component_600hPa
        case (.windU, 500): return .wind_u_component_500hPa
        case (.windU, 400): return .wind_u_component_400hPa
        case (.windU, 300): return .wind_u_component_300hPa
        case (.windU, 250): return .wind_u_component_250hPa
        case (.windU, 200): return .wind_u_component_200hPa
        case (.windU, 150): return .wind_u_component_150hPa
        case (.windU, 100): return .wind_u_component_100hPa
        case (.windU, 50): return .wind_u_component_50hPa
        case (.windU, 10): return .wind_u_component_10hPa
        case (.windV, 1000): return .wind_v_component_1000hPa
        case (.windV, 925): return .wind_v_component_925hPa
        case (.windV, 850): return .wind_v_component_850hPa
        case (.windV, 700): return .wind_v_component_700hPa
        case (.windV, 600): return .wind_v_component_600hPa
        case (.windV, 500): return .wind_v_component_500hPa
        case (.windV, 400): return .wind_v_component_400hPa
        case (.windV, 300): return .wind_v_component_300hPa
        case (.windV, 250): return .wind_v_component_250hPa
        case (.windV, 200): return .wind_v_component_200hPa
        case (.windV, 150): return .wind_v_component_150hPa
        case (.windV, 100): return .wind_v_component_100hPa
        case (.windV, 50): return .wind_v_component_50hPa
        case (.windV, 10): return .wind_v_component_10hPa
        case (.omega, 1000): return .vertical_velocity_1000hPa
        case (.omega, 925): return .vertical_velocity_925hPa
        case (.omega, 850): return .vertical_velocity_850hPa
        case (.omega, 700): return .vertical_velocity_700hPa
        case (.omega, 600): return .vertical_velocity_600hPa
        case (.omega, 500): return .vertical_velocity_500hPa
        case (.omega, 400): return .vertical_velocity_400hPa
        case (.omega, 300): return .vertical_velocity_300hPa
        case (.omega, 250): return .vertical_velocity_250hPa
        case (.omega, 200): return .vertical_velocity_200hPa
        case (.omega, 150): return .vertical_velocity_150hPa
        case (.omega, 100): return .vertical_velocity_100hPa
        case (.omega, 50): return .vertical_velocity_50hPa
        case (.omega, 10): return .vertical_velocity_10hPa
        case (.geopotentialHeight, 1000): return .geopotential_height_1000hPa
        case (.geopotentialHeight, 925): return .geopotential_height_925hPa
        case (.geopotentialHeight, 850): return .geopotential_height_850hPa
        case (.geopotentialHeight, 700): return .geopotential_height_700hPa
        case (.geopotentialHeight, 600): return .geopotential_height_600hPa
        case (.geopotentialHeight, 500): return .geopotential_height_500hPa
        case (.geopotentialHeight, 400): return .geopotential_height_400hPa
        case (.geopotentialHeight, 300): return .geopotential_height_300hPa
        case (.geopotentialHeight, 250): return .geopotential_height_250hPa
        case (.geopotentialHeight, 200): return .geopotential_height_200hPa
        case (.geopotentialHeight, 150): return .geopotential_height_150hPa
        case (.geopotentialHeight, 100): return .geopotential_height_100hPa
        case (.geopotentialHeight, 50): return .geopotential_height_50hPa
        case (.geopotentialHeight, 10): return .geopotential_height_10hPa
        default: return nil
        }
    }

    func isAlias(_ meta: GribMeta) -> Bool {
        switch self {
        case .temperature_2m_max, .temperature_2m_min: return meta.interval?.duration.seconds == 6 * 3600
        case .wind_gusts_10m: return meta.disciplineCode == 192 || meta.interval?.duration.seconds == 3 * 3600
        default: return meta.firstSurface.type == .isobaric && meta.isGeopotential
        }
    }

    var skipHourZero: Bool {
        switch self {
        case .wind_gusts_10m, .temperature_2m_max, .temperature_2m_min, .shortwave_radiation,
             .precipitation, .snowfall_water_equivalent, .runoff: return true
        default: return false
        }
    }
}

extension EcmwfWaveVariable {
    typealias StaticVariable = Never

    var skipHourZero: Bool { false }

    static func fromGribMeta(_ meta: GribMeta) -> Self? {
        guard meta.discipline == .oceanographic, meta.category == 0, meta.interval == nil else { return nil }
        if let band = meta.wavePeriod {
            guard meta.number == 3, band.bounds == .bothInclusive else { return nil }
            switch (band.lower.integer(), band.upper.integer()) {
            case (10, 12): return .wave_height_10_to_12s
            case (12, 14): return .wave_height_12_to_14s
            case (14, 17): return .wave_height_14_to_17s
            case (17, 21): return .wave_height_17_to_21s
            case (21, 25): return .wave_height_21_to_25s
            case (25, 30): return .wave_height_25_to_30s
            default: return nil
            }
        }
        switch (meta.number, meta.firstSurface.type) {
        case (3, .groundOrWater): return .wave_height
        case (14, .groundOrWater): return .wave_direction
        case (15, .groundOrWater): return .wave_period
        case (16, .heightAboveGround), (16, .heightAboveMeanSeaLevel):
            return meta.firstSurface.value.integer() == 10 ? .wave_drag_coefficient : nil
        case (28, .groundOrWater): return .wave_mean_zero_crossing_period
        case (34, .groundOrWater): return .wave_peak_period
        default: return nil
        }
    }
}
