import OmFileFormat

struct WeatherVariableMetadata: Sendable {
    var unit: SiUnit
    var scalefactor: Float
    var interpolation: ReaderInterpolation
    // Use 32-bit compression for fields exceeding 32766 / scalefactor.
    var omCompression: OmCompressionType = .pfor_delta2d_int16
    var isElevationCorrectable = false
    var storePreviousForecast = false

    /// Scale and apply elevation correction. Must be done after temporal interpolation to preserve scaling
    func scale(data: consuming [Float], modelElevation: Float, targetElevation: Float) -> DataAndUnit {
        if unit == .pascal {
            for i in data.indices { data[i] /= 100 }
            return DataAndUnit(data, .hectopascal)
        }

        if isElevationCorrectable && unit == .celsius && !modelElevation.isNaN && !targetElevation.isNaN && targetElevation != modelElevation {
            for i in data.indices {
                // correct temperature by 0.65° per 100 m elevation
                data[i] += (modelElevation - targetElevation) * 0.0065
            }
        }
        return DataAndUnit(data, unit)
    }
}

extension WeatherVariable {
    var omFileName: (file: String, level: Int) { (storageKey.rawValue, 0) }

    /// Only stored variables have metadata. Model availability is checked separately.
    var metadata: WeatherVariableMetadata? {
        switch self {
        case .temporaryGraupel, .temporaryRain, .temporarySnow,
             .daily(.precipitation_sum),
             .daily(.snowfall_water_equivalent_sum),
             .surface(.potential_evapotranspiration, _),
             .surface(.precipitation_p10, _),
             .surface(.precipitation_p25, _),
             .surface(.precipitation_p50, _),
             .surface(.precipitation_p75, _),
             .surface(.precipitation_p90, _),
             .surface(.precipitation_spread, _),
             .surface(.runoff, _),
             .surface(.snowfall_convective_water_equivalent, _),
             .surface(.snowfall_water_equivalent_convective, _),
             .surface(.snowfall_water_equivalent_spread, _):
            return .init(unit: .millimetre, scalefactor: 10, interpolation: .backwards_sum)
        case .riverDischarge:
            return .init(unit: .cubicMetrePerSecond, scalefactor: 1000, interpolation: .linear)
        case .daily(.cloud_cover_mean), .weekly(.cloud_cover_mean), .monthly(.cloud_cover_mean),
             .monthly(.cloud_cover_low_anomaly),
             .monthly(.cloud_cover_low_mean),
             .surface(.albedo, _),
             .weekly(.cloud_cover_anomaly), .monthly(.cloud_cover_anomaly),
             .weekly(.precipitation_anomaly_gt0),
             .weekly(.precipitation_anomaly_gt10),
             .weekly(.precipitation_anomaly_gt20),
             .weekly(.pressure_msl_anomaly_gt0),
             .weekly(.surface_temperature_anomaly_gt0),
             .weekly(.temperature_2m_anomaly_gt0),
             .weekly(.temperature_2m_anomaly_gt1),
             .weekly(.temperature_2m_anomaly_gt2),
             .weekly(.temperature_2m_anomaly_ltm1),
             .weekly(.temperature_2m_anomaly_ltm2):
            return .init(unit: .percentage, scalefactor: 1, interpolation: .linear)
        case .daily(.dew_point_2m_mean), .weekly(.dew_point_2m_mean), .monthly(.dew_point_2m_mean),
             .monthly(.temperature_max24h_2m_mean),
             .monthly(.temperature_min24h_2m_mean),
             .weekly(.temperature_max6h_2m_mean),
             .weekly(.temperature_min6h_2m_mean),
             .daily(.soil_temperature_0_to_7cm_mean), .weekly(.soil_temperature_0_to_7cm_mean), .monthly(.soil_temperature_0_to_7cm_mean),
             .daily(.temperature_2m_mean), .weekly(.temperature_2m_mean), .monthly(.temperature_2m_mean):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .linear, isElevationCorrectable: true)
        case .daily(.pressure_msl_mean), .weekly(.pressure_msl_mean), .monthly(.pressure_msl_mean),
             .surface(.pressure_msl_p10, _),
             .surface(.pressure_msl_p25, _),
             .surface(.pressure_msl_p50, _),
             .surface(.pressure_msl_p75, _),
             .surface(.pressure_msl_p90, _),
             .weekly(.pressure_msl_anomaly), .monthly(.pressure_msl_anomaly):
            return .init(unit: .hectopascal, scalefactor: 10, interpolation: .linear)
        case .daily(.relative_humidity_2m_max),
             .daily(.relative_humidity_2m_mean),
             .daily(.relative_humidity_2m_min),
             .height(.cloud_cover, _),
             .surface(.cloud_cover_2m, _),
             .surface(.cloud_cover_high_spread, _),
             .surface(.cloud_cover_low_spread, _),
             .surface(.cloud_cover_mid_spread, _),
             .surface(.cloud_cover_spread, _),
             .surface(.cloud_cover_high, _),
             .surface(.cloud_cover_low, _),
             .surface(.cloud_cover_mid, _):
            return .init(unit: .percentage, scalefactor: 1, interpolation: .hermite(bounds: 0...100))
        case .daily(.river_discharge):
            return .init(unit: .cubicMetrePerSecond, scalefactor: 1, interpolation: .hermite(bounds: 0...10000000))
        case .daily(.sea_surface_temperature_mean), .weekly(.sea_surface_temperature_mean), .monthly(.sea_surface_temperature_mean):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .linear)
        case .daily(.shortwave_radiation_sum):
            return .init(unit: .megajoulePerSquareMetre, scalefactor: 10, interpolation: .hermite(bounds: 0...43200))
        case .daily(.soil_moisture_0_to_10cm_mean),
             .surface(.soil_moisture_0_to_10cm, _),
             .surface(.soil_moisture_0_to_1cm, _),
             .surface(.soil_moisture_0_to_7cm, _),
             .surface(.soil_moisture_0_to_7cm_spread, _),
             .surface(.soil_moisture_0cm, _),
             .surface(.soil_moisture_100_to_200cm, _),
             .surface(.soil_moisture_100_to_255cm, _),
             .surface(.soil_moisture_100_to_255cm_spread, _),
             .surface(.soil_moisture_100_to_300cm, _),
             .surface(.soil_moisture_100cm, _),
             .surface(.soil_moisture_10_to_35cm, _),
             .surface(.soil_moisture_10_to_40cm, _),
             .surface(.soil_moisture_10cm, _),
             .surface(.soil_moisture_160cm, _),
             .surface(.soil_moisture_1_to_3cm, _),
             .surface(.soil_moisture_1cm, _),
             .surface(.soil_moisture_243_to_729cm, _),
             .surface(.soil_moisture_27_to_81cm, _),
             .surface(.soil_moisture_28_to_100cm, _),
             .surface(.soil_moisture_28_to_100cm_spread, _),
             .surface(.soil_moisture_300cm, _),
             .surface(.soil_moisture_30cm, _),
             .surface(.soil_moisture_35_to_100cm, _),
             .surface(.soil_moisture_3_to_9cm, _),
             .surface(.soil_moisture_40_to_100cm, _),
             .surface(.soil_moisture_4cm, _),
             .surface(.soil_moisture_60cm, _),
             .surface(.soil_moisture_729_to_2187cm, _),
             .surface(.soil_moisture_7_to_28cm, _),
             .surface(.soil_moisture_7_to_28cm_spread, _),
             .surface(.soil_moisture_81_to_243cm, _),
             .surface(.soil_moisture_9_to_27cm, _),
             .daily(.soil_moisture_0_to_7cm_mean), .monthly(.soil_moisture_0_to_7cm_mean),
             .daily(.soil_moisture_100_to_255cm_mean), .monthly(.soil_moisture_100_to_255cm_mean),
             .daily(.soil_moisture_28_to_100cm_mean), .monthly(.soil_moisture_28_to_100cm_mean),
             .daily(.soil_moisture_7_to_28cm_mean), .monthly(.soil_moisture_7_to_28cm_mean):
            return .init(unit: .cubicMetrePerCubicMetre, scalefactor: 1000, interpolation: .hermite(bounds: nil))
        case .daily(.soil_temperature_100_to_255cm_mean), .monthly(.soil_temperature_100_to_255cm_mean),
             .daily(.soil_temperature_28_to_100cm_mean), .monthly(.soil_temperature_28_to_100cm_mean),
             .daily(.soil_temperature_7_to_28cm_mean), .monthly(.soil_temperature_7_to_28cm_mean),
             .surface(.dew_point_2m, _),
             .surface(.soil_temperature_0_to_10cm, _),
             .surface(.soil_temperature_0_to_7cm, _),
             .surface(.soil_temperature_100_to_200cm, _),
             .surface(.soil_temperature_100_to_255cm, _),
             .surface(.soil_temperature_100_to_300cm, _),
             .surface(.soil_temperature_10_to_35cm, _),
             .surface(.soil_temperature_10_to_40cm, _),
             .surface(.soil_temperature_18cm, _),
             .surface(.soil_temperature_28_to_100cm, _),
             .surface(.soil_temperature_35_to_100cm, _),
             .surface(.soil_temperature_40_to_100cm, _),
             .surface(.soil_temperature_54cm, _),
             .surface(.soil_temperature_6cm, _),
             .surface(.soil_temperature_7_to_28cm, _),
             .surface(.temperature_150m, _),
             .surface(.temperature_200m, _),
             .surface(.temperature_20m, _),
             .surface(.temperature_250m, _),
             .surface(.temperature_300m, _),
             .surface(.temperature_40m, _),
             .surface(.soil_temperature_0cm, _),
             .surface(.temperature_100m, _),
             .surface(.temperature_50m, _),
             .surface(.surface_temperature, _),
             .surface(.temperature_80m, _):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .hermite(bounds: nil), isElevationCorrectable: true)
        case .surface(.temperature_2m_max, _), .daily(.temperature_2m_max),
             .surface(.temperature_2m_min, _), .daily(.temperature_2m_min):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .backwards, isElevationCorrectable: true)
        case .daily(.wind_speed_10m_max),
             .surface(.wind_speed_350m, _),
             .surface(.wind_speed_40m, _),
             .surface(.wind_speed_450m, _),
             .daily(.wind_speed_10m_mean), .weekly(.wind_speed_10m_mean), .monthly(.wind_speed_10m_mean):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+10))
        case .frozenPrecipitationPercent:
            return .init(unit: .percentage, scalefactor: 1, interpolation: .backwards)
        case .height(.relative_humidity, 170),
             .height(.relative_humidity, 310),
             .height(.relative_humidity, 70):
            return .init(unit: .celsius, scalefactor: 1, interpolation: .hermite(bounds: 0...100))
        case .surface(.soil_temperature_100cm, _),
             .surface(.soil_temperature_10cm, _),
             .surface(.soil_temperature_1458cm, _),
             .surface(.soil_temperature_160cm, _),
             .surface(.soil_temperature_162cm, _),
             .surface(.soil_temperature_1cm, _),
             .surface(.soil_temperature_300cm, _),
             .surface(.soil_temperature_30cm, _),
             .surface(.soil_temperature_486cm, _),
             .surface(.soil_temperature_4cm, _),
             .surface(.soil_temperature_60cm, _),
             .surface(.temperature_160m, _),
             .surface(.temperature_30m, _),
             .surface(.temperature_320m, _),
             .height(.temperature, _),
             .surface(.sea_surface_temperature, _):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .hermite(bounds: nil))
        case .height(.wind_direction, let level):
            return .init(unit: .degreeDirection, scalefactor: 0.5, interpolation: .linearDegrees, storePreviousForecast: level <= 300)
        case .height(.wind_speed, let level):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+10), storePreviousForecast: level <= 300)
        case .height(.wind_u_component, _),
             .height(.wind_v_component, _),
             .surface(.wind_gusts_10m_spread, _),
             .surface(.wind_u_component_140m, _),
             .surface(.wind_u_component_160m, _),
             .surface(.wind_u_component_170m, _),
             .surface(.wind_u_component_30m, _),
             .surface(.wind_v_component_140m, _),
             .surface(.wind_v_component_160m, _),
             .surface(.wind_v_component_170m, _),
             .surface(.wind_v_component_30m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: nil))
        case .legacyShortwaveRadiation,
             .surface(.direct_radiation_spread, _),
             .surface(.shortwave_radiation_instant, _),
             .surface(.shortwave_radiation_spread, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 1, interpolation: .solar_backwards_averaged)
        case .monthly(.albedo_anomaly),
             .monthly(.albedo_mean),
             .monthly(.sea_ice_cover_anomaly),
             .monthly(.sea_ice_cover_mean):
            return .init(unit: .fraction, scalefactor: 100, interpolation: .linear)
        case .monthly(.evapotranspiration_anomaly),
             .monthly(.evapotranspiration_mean),
             .monthly(.runoff_anomaly),
             .monthly(.runoff_mean),
             .monthly(.showers_anomaly),
             .weekly(.precipitation_anomaly), .monthly(.precipitation_anomaly),
             .weekly(.precipitation_mean), .monthly(.precipitation_mean),
             .weekly(.showers_mean), .monthly(.showers_mean),
             .weekly(.snowfall_water_equivalent_anomaly), .monthly(.snowfall_water_equivalent_anomaly),
             .weekly(.snowfall_water_equivalent_mean), .monthly(.snowfall_water_equivalent_mean):
            return .init(unit: .millimetre, scalefactor: 10, interpolation: .linear)
        case .monthly(.latent_heat_flux_anomaly),
             .monthly(.latent_heat_flux_mean),
             .monthly(.longwave_radiation_anomaly),
             .monthly(.longwave_radiation_mean),
             .monthly(.sensible_heat_flux_anomaly),
             .monthly(.sensible_heat_flux_mean),
             .monthly(.shortwave_radiation_mean):
            return .init(unit: .megajoulePerSquareMetre, scalefactor: 10, interpolation: .linear)
        case .monthly(.shortwave_radiation_anomaly):
            return .init(unit: .megajoulePerSquareMetre, scalefactor: 1, interpolation: .linear)
        case .monthly(.soil_moisture_0_to_7cm_anomaly),
             .monthly(.soil_moisture_100_to_255cm_anomaly),
             .monthly(.soil_moisture_28_to_100cm_anomaly),
             .monthly(.soil_moisture_7_to_28cm_anomaly):
            return .init(unit: .cubicMetrePerCubicMetre, scalefactor: 1000, interpolation: .linear)
        case .monthly(.soil_temperature_100_to_255cm_anomaly),
             .monthly(.soil_temperature_28_to_100cm_anomaly),
             .monthly(.soil_temperature_7_to_28cm_anomaly),
             .monthly(.temperature_max24h_2m_anomaly),
             .monthly(.temperature_min24h_2m_anomaly),
             .weekly(.dew_point_2m_anomaly), .monthly(.dew_point_2m_anomaly),
             .weekly(.sea_surface_temperature_anomaly), .monthly(.sea_surface_temperature_anomaly),
             .weekly(.soil_temperature_0_to_7cm_anomaly), .monthly(.soil_temperature_0_to_7cm_anomaly),
             .weekly(.temperature_2m_anomaly), .monthly(.temperature_2m_anomaly),
             .weekly(.temperature_max6h_2m_anomaly),
             .weekly(.temperature_min6h_2m_anomaly):
            return .init(unit: .kelvin, scalefactor: 20, interpolation: .linear)
        case .monthly(.wind_gusts_10m_anomaly),
             .weekly(.wind_speed_10m_anomaly), .monthly(.wind_speed_10m_anomaly),
             .weekly(.wind_u_component_100m_anomaly),
             .weekly(.wind_u_component_100m_mean),
             .weekly(.wind_u_component_10m_anomaly), .monthly(.wind_u_component_10m_anomaly),
             .weekly(.wind_u_component_10m_mean), .monthly(.wind_u_component_10m_mean),
             .weekly(.wind_v_component_100m_anomaly),
             .weekly(.wind_v_component_100m_mean),
             .weekly(.wind_v_component_10m_anomaly), .monthly(.wind_v_component_10m_anomaly),
             .weekly(.wind_v_component_10m_mean), .monthly(.wind_v_component_10m_mean):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .linear)
        // Preserve more precision near the surface. Each pressure ramp clamps
        // outside its calibrated hPa range to keep packed values in range.
        case .pressure(.cloud_cover, let level, _):
            return .init(unit: .percentage, scalefactor: (0.2..<1).interpolated(atFraction: (0..<800).fraction(of: Float(level))), interpolation: .linear)
        case .pressure(.geopotential_height, let level, _):
            return .init(unit: .metre, scalefactor: (0.05..<1).interpolated(atFraction: (0..<500).fraction(of: Float(level))), interpolation: .hermite(bounds: nil))
        case .pressure(.relative_humidity, let level, _):
            return .init(unit: .percentage, scalefactor: (0.2..<1).interpolated(atFraction: (0..<800).fraction(of: Float(level))), interpolation: .hermite(bounds: 0...100))
        case .pressure(.temperature, let level, _):
            return .init(unit: .celsius, scalefactor: (2..<10).interpolated(atFraction: (300..<1000).fraction(of: Float(level))), interpolation: .hermite(bounds: nil))
        case .pressure(.vertical_velocity, let level, _):
            return .init(unit: .metrePerSecondNotUnitConverted, scalefactor: (20..<100).interpolated(atFraction: (0..<500).fraction(of: Float(level))), interpolation: .hermite(bounds: nil))
        case .pressure(.wind_direction, let level, _):
            return .init(unit: .degreeDirection, scalefactor: (0.2..<0.5).interpolated(atFraction: (500..<1000).fraction(of: Float(level))), interpolation: .linearDegrees)
        case .pressure(.wind_speed, let level, _):
            return .init(unit: .metrePerSecond, scalefactor: (3..<10).interpolated(atFraction: (500..<1000).fraction(of: Float(level))), interpolation: .hermite(bounds: 0...1e+10))
        case .pressure(.wind_u_component, let level, _),
             .pressure(.wind_v_component, let level, _):
            return .init(unit: .metrePerSecond, scalefactor: (3..<10).interpolated(atFraction: (500..<1000).fraction(of: Float(level))), interpolation: .hermite(bounds: nil))
        case .pressureAtHeight(_):
            return .init(unit: .hectopascal, scalefactor: 1, interpolation: .hermite(bounds: 0...100))
        case .specificHumidity(_):
            return .init(unit: .gramPerKilogram, scalefactor: 100, interpolation: .hermite(bounds: nil))
        case .surface(.aerosol_optical_depth, _),
             .surface(.k_index, _):
            return .init(unit: .dimensionless, scalefactor: 100, interpolation: .linear)
        case .surface(.alder_pollen, _),
             .surface(.birch_pollen, _),
             .surface(.grass_pollen, _),
             .surface(.mugwort_pollen, _),
             .surface(.olive_pollen, _),
             .surface(.ragweed_pollen, _):
            return .init(unit: .grainsPerCubicMetre, scalefactor: 10, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.ammonia, _),
             .surface(.formaldehyde, _),
             .surface(.nitrogen_dioxide, _),
             .surface(.nitrogen_monoxide, _),
             .surface(.peroxyacyl_nitrates, _),
             .surface(.pm10_wildfires, _),
             .surface(.sea_salt_aerosol, _),
             .surface(.secondary_inorganic_aerosol, _),
             .surface(.sulphur_dioxide, _),
             .surface(.pm2_5, _),
             .surface(.pm2_5_total_organic_matter, _):
            return .init(unit: .microgramsPerCubicMetre, scalefactor: 10, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.boundary_layer_height, _),
             .surface(.boundary_layer_height_spread, _):
            return .init(unit: .metre, scalefactor: 0.2, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.cape, _):
            return .init(unit: .joulePerKilogram, scalefactor: 0.1, interpolation: .hermite(bounds: 0...1e+10), storePreviousForecast: true)
        case .surface(.carbon_dioxide, _):
            return .init(unit: .partsPerMillion, scalefactor: 1, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.carbon_monoxide, _),
             .surface(.dust, _),
             .surface(.methane, _),
             .surface(.non_methane_volatile_organic_compounds, _),
             .surface(.ozone, _):
            return .init(unit: .microgramsPerCubicMetre, scalefactor: 1, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.categorical_freezing_rain, _),
             .surface(.precipitation_type, _):
            return .init(unit: .dimensionless, scalefactor: 1, interpolation: .backwards)
        case .surface(.cloud_base, _):
            return .init(unit: .metre, scalefactor: 0.05, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.cloud_ceiling, _),
             .surface(.freezing_level_height, _),
             .surface(.cloud_top, _),
             .surface(.snowfall_height, _):
            return .init(unit: .metre, scalefactor: 0.1, interpolation: .linear)
        case .surface(.cloud_cover, _),
             .surface(.relative_humidity_2m, _):
            return .init(unit: .percentage, scalefactor: 1, interpolation: .hermite(bounds: 0...100), storePreviousForecast: true)
        case .surface(.cloud_cover_high_p10, _),
             .surface(.cloud_cover_high_p25, _),
             .surface(.cloud_cover_high_p50, _),
             .surface(.cloud_cover_high_p75, _),
             .surface(.cloud_cover_high_p90, _),
             .surface(.cloud_cover_low_p10, _),
             .surface(.cloud_cover_low_p25, _),
             .surface(.cloud_cover_low_p50, _),
             .surface(.cloud_cover_low_p75, _),
             .surface(.cloud_cover_low_p90, _),
             .surface(.cloud_cover_mid_p10, _),
             .surface(.cloud_cover_mid_p25, _),
             .surface(.cloud_cover_mid_p50, _),
             .surface(.cloud_cover_mid_p75, _),
             .surface(.cloud_cover_mid_p90, _),
             .surface(.cloud_cover_p10, _),
             .surface(.cloud_cover_p25, _),
             .surface(.cloud_cover_p50, _),
             .surface(.cloud_cover_p75, _),
             .surface(.cloud_cover_p90, _):
            return .init(unit: .percentage, scalefactor: 100, interpolation: .linear)
        case .surface(.convective_cloud_base, _),
             .surface(.convective_cloud_top, _):
            return .init(unit: .metre, scalefactor: 0.1, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.convective_inhibition, _):
            return .init(unit: .joulePerKilogram, scalefactor: 1, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.dew_point_2m_p10, _),
             .surface(.dew_point_2m_p25, _),
             .surface(.dew_point_2m_p50, _),
             .surface(.dew_point_2m_p75, _),
             .surface(.dew_point_2m_p90, _),
             .surface(.sea_surface_temperature_p10, _),
             .surface(.sea_surface_temperature_p25, _),
             .surface(.sea_surface_temperature_p50, _),
             .surface(.sea_surface_temperature_p75, _),
             .surface(.sea_surface_temperature_p90, _),
             .surface(.temperature_2m_p10, _),
             .surface(.temperature_2m_p25, _),
             .surface(.temperature_2m_p50, _),
             .surface(.temperature_2m_p75, _),
             .surface(.temperature_2m_p90, _):
            return .init(unit: .celsius, scalefactor: 100, interpolation: .linear)
        case .surface(.dew_point_2m_spread, _),
             .surface(.sea_surface_temperature_spread, _),
             .surface(.soil_temperature_0_to_7cm_spread, _),
             .surface(.soil_temperature_100_to_255cm_spread, _),
             .surface(.soil_temperature_28_to_100cm_spread, _),
             .surface(.soil_temperature_7_to_28cm_spread, _),
             .surface(.temperature_2m_spread, _):
            return .init(unit: .kelvin, scalefactor: 20, interpolation: .hermite(bounds: nil))
        case .surface(.diffuse_radiation, _),
             .surface(.shortwave_radiation, _),
             .surface(.shortwave_radiation_clear_sky, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 1, interpolation: .solar_backwards_averaged, storePreviousForecast: true)
        case .surface(.direct_radiation, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 1, interpolation: .solar_direct_backwards_averaged, storePreviousForecast: true)
        case .surface(.direct_radiation_p10, _),
             .surface(.direct_radiation_p25, _),
             .surface(.direct_radiation_p50, _),
             .surface(.direct_radiation_p75, _),
             .surface(.direct_radiation_p90, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 10, interpolation: .solar_direct_backwards_averaged)
        case .surface(.freezing_rain_probability, _),
             .surface(.ice_pellets_probability, _),
             .surface(.rain_probability, _),
             .surface(.snowfall_probability, _):
            return .init(unit: .percentage, scalefactor: 1, interpolation: .linear, storePreviousForecast: true)
        case .surface(.glyoxal, _),
             .surface(.residential_elementary_carbon, _),
             .surface(.total_elementary_carbon, _):
            return .init(unit: .microgramsPerCubicMetre, scalefactor: 100, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.hail, _),
             .surface(.precipitation, _),
             .surface(.rain, _),
             .surface(.showers, _),
             .surface(.snowfall_water_equivalent, _):
            return .init(unit: .millimetre, scalefactor: 10, interpolation: .backwards_sum, storePreviousForecast: true)
        case .surface(.invert_barometer_height, _):
            return .init(unit: .metre, scalefactor: 100, interpolation: .hermite(bounds: nil), storePreviousForecast: true)
        case .surface(.latent_heat_flux, _),
             .surface(.sensible_heat_flux, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 0.144, interpolation: .hermite(bounds: nil))
        case .surface(.lifted_index, _):
            return .init(unit: .dimensionless, scalefactor: 10, interpolation: .hermite(bounds: nil), storePreviousForecast: true)
        case .surface(.lightning_density, _):
            return .init(unit: .dimensionless, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.lightning_potential, _):
            return .init(unit: .joulePerKilogram, scalefactor: 10, interpolation: .linear)
        case .surface(.mass_density_8m, _):
            return .init(unit: .microgramsPerCubicMetre, scalefactor: 0.1, interpolation: .linear)
        case .surface(.ocean_u_current, _),
             .surface(.ocean_v_current, _):
            return .init(unit: .metrePerSecond, scalefactor: 20, interpolation: .hermite(bounds: nil))
        case .surface(.pm10, _):
            return .init(unit: .microgramsPerCubicMetre, scalefactor: 10, interpolation: .hermite(bounds: 0...Float.infinity), omCompression: .pfor_delta2d)
        case .surface(.precipitation_probability, _),
             .surface(.thunderstorm_probability, _):
            return .init(unit: .percentage, scalefactor: 1, interpolation: .backwards, storePreviousForecast: true)
        case .surface(.pressure_msl, _):
            return .init(unit: .hectopascal, scalefactor: 10, interpolation: .hermite(bounds: nil), storePreviousForecast: true)
        case .surface(.pressure_msl_spread, _),
             .surface(.surface_pressure, _):
            return .init(unit: .hectopascal, scalefactor: 10, interpolation: .hermite(bounds: nil))
        case .surface(.radar_reflectivity, _):
            return .init(unit: .dbz, scalefactor: 10, interpolation: .linear)
        case .surface(.roughness_length, _):
            return .init(unit: .metre, scalefactor: 1, interpolation: .linear)
        case .surface(.sea_ice_thickness, _),
             .surface(.sea_level_height_msl, _):
            return .init(unit: .metre, scalefactor: 100, interpolation: .hermite(bounds: nil))
        case .surface(.sea_water_salinity, _):
            return .init(unit: .gramPerKilogram, scalefactor: 50, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.secondary_swell_wave_direction, _),
             .surface(.swell_wave_direction, _),
             .surface(.tertiary_swell_wave_direction, _),
             .surface(.wind_direction_160m, _),
             .surface(.wind_direction_30m, _),
             .surface(.wind_direction_320m, _),
             .surface(.wind_direction_350m, _),
             .surface(.wind_direction_40m, _),
             .surface(.wind_direction_450m, _),
             .surface(.wind_wave_direction, _):
            return .init(unit: .degreeDirection, scalefactor: 1, interpolation: .linearDegrees)
        case .surface(.secondary_swell_wave_height, _),
             .surface(.swell_wave_height, _),
             .surface(.tertiary_swell_wave_height, _),
             .surface(.wave_height_10_to_12s, _),
             .surface(.wave_height_12_to_14s, _),
             .surface(.wave_height_14_to_17s, _),
             .surface(.wave_height_17_to_21s, _),
             .surface(.wave_height_21_to_25s, _),
             .surface(.wave_height_25_to_30s, _),
             .surface(.wind_wave_height, _):
            return .init(unit: .metre, scalefactor: 50, interpolation: .linear)
        case .surface(.secondary_swell_wave_period, _),
             .surface(.swell_wave_peak_period, _),
             .surface(.swell_wave_period, _),
             .surface(.tertiary_swell_wave_period, _),
             .surface(.wave_mean_zero_crossing_period, _),
             .surface(.wind_wave_peak_period, _),
             .surface(.wind_wave_period, _):
            return .init(unit: .seconds, scalefactor: 20, interpolation: .hermite(bounds: 0...Float.infinity))
        case .surface(.shortwave_radiation_p10, _),
             .surface(.shortwave_radiation_p25, _),
             .surface(.shortwave_radiation_p50, _),
             .surface(.shortwave_radiation_p75, _),
             .surface(.shortwave_radiation_p90, _):
            return .init(unit: .wattPerSquareMetre, scalefactor: 10, interpolation: .solar_backwards_averaged)
        case .surface(.snow_density, _):
            return .init(unit: .kilogramPerCubicMetre, scalefactor: 10, interpolation: .hermite(bounds: nil))
        case .surface(.snow_depth, _),
             .surface(.snow_depth_spread, _):
            return .init(unit: .metre, scalefactor: 100, interpolation: .linear)
        case .surface(.snow_depth_water_equivalent, _),
             .weekly(.snow_depth_water_equivalent_anomaly), .monthly(.snow_depth_water_equivalent_anomaly),
             .weekly(.snow_depth_water_equivalent_mean), .monthly(.snow_depth_water_equivalent_mean):
            return .init(unit: .millimetre, scalefactor: 1, interpolation: .linear)
        case .surface(.snowfall, _):
            return .init(unit: .centimetre, scalefactor: 100, interpolation: .backwards_sum, storePreviousForecast: true)
        case .surface(.sunshine_duration, _), .daily(.sunshine_duration):
            return .init(unit: .seconds, scalefactor: 1 / 60, interpolation: .backwards_sum)
        case .surface(.temperature_120m, _),
             .surface(.temperature_180m, _):
            return .init(unit: .celsius, scalefactor: 10, interpolation: .hermite(bounds: nil), isElevationCorrectable: true)
        case .surface(.temperature_2m, _):
            return .init(unit: .celsius, scalefactor: 20, interpolation: .hermite(bounds: nil), isElevationCorrectable: true, storePreviousForecast: true)
        case .surface(.total_column_integrated_water_vapour, _),
             .surface(.total_column_integrated_water_vapour_spread, _):
            return .init(unit: .kilogramPerSquareMetre, scalefactor: 10, interpolation: .hermite(bounds: nil))
        case .surface(.total_column_water, _):
            return .init(unit: .kilogramPerSquareMetre, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+10))
        case .surface(.updraft, _):
            return .init(unit: .metrePerSecondNotUnitConverted, scalefactor: 100, interpolation: .backwards_max)
        case .surface(.uv_index, _),
             .surface(.uv_index_clear_sky, _):
            return .init(unit: .dimensionless, scalefactor: 20, interpolation: .solar_backwards_averaged)
        case .surface(.visibility, _):
            return .init(unit: .metre, scalefactor: 0.05, interpolation: .linear, storePreviousForecast: true)
        case .surface(.wave_direction, _),
             .surface(.wind_direction_100m, _),
             .surface(.wind_direction_10m, _),
             .surface(.wind_direction_120m, _),
             .surface(.wind_direction_150m, _),
             .surface(.wind_direction_200m, _),
             .surface(.wind_direction_250m, _),
             .surface(.wind_direction_300m, _),
             .surface(.wind_direction_80m, _),
             .surface(.wind_direction_50m, _):
            return .init(unit: .degreeDirection, scalefactor: 1, interpolation: .linearDegrees, storePreviousForecast: true)
        case .surface(.wave_drag_coefficient, _):
            return .init(unit: .fraction, scalefactor: 100000, interpolation: .linear)
        case .surface(.wave_height, _):
            return .init(unit: .metre, scalefactor: 50, interpolation: .linear, storePreviousForecast: true)
        case .surface(.wave_peak_period, _),
             .surface(.wave_period, _):
            return .init(unit: .seconds, scalefactor: 20, interpolation: .hermite(bounds: 0...Float.infinity), storePreviousForecast: true)
        case .surface(.weather_code, _), .daily(.weather_code):
            return .init(unit: .wmoCode, scalefactor: 1, interpolation: .backwards, storePreviousForecast: true)
        case .surface(.wind_gusts_10m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .backwards_max, storePreviousForecast: true)
        case .surface(.wind_speed_100m, _),
             .surface(.wind_speed_10m, _),
             .surface(.wind_speed_120m, _),
             .surface(.wind_speed_150m, _),
             .surface(.wind_speed_200m, _),
             .surface(.wind_speed_250m, _),
             .surface(.wind_speed_300m, _),
             .surface(.wind_speed_50m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+10), storePreviousForecast: true)
        case .surface(.wind_speed_100m_p10, _),
             .surface(.wind_speed_100m_p25, _),
             .surface(.wind_speed_100m_p50, _),
             .surface(.wind_speed_100m_p75, _),
             .surface(.wind_speed_100m_p90, _),
             .surface(.wind_speed_10m_p10, _),
             .surface(.wind_speed_10m_p25, _),
             .surface(.wind_speed_10m_p50, _),
             .surface(.wind_speed_10m_p75, _),
             .surface(.wind_speed_10m_p90, _):
            return .init(unit: .metrePerSecond, scalefactor: 100, interpolation: .linear)
        case .surface(.wind_speed_160m, _),
             .surface(.wind_speed_30m, _),
             .surface(.wind_speed_320m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+09))
        case .surface(.wind_speed_80m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: 0...1e+09), storePreviousForecast: true)
        case .surface(.wind_u_component_100m, _),
             .surface(.wind_v_component_100m, _),
             .surface(.wind_u_component_10m, _),
             .surface(.wind_v_component_10m, _),
             .surface(.wind_u_component_120m, _),
             .surface(.wind_u_component_180m, _),
             .surface(.wind_v_component_120m, _),
             .surface(.wind_v_component_180m, _),
             .surface(.wind_u_component_150m, _),
             .surface(.wind_u_component_20m, _),
             .surface(.wind_v_component_150m, _),
             .surface(.wind_v_component_20m, _),
             .surface(.wind_u_component_50m, _),
             .surface(.wind_v_component_50m, _),
             .surface(.wind_u_component_70m, _),
             .surface(.wind_v_component_70m, _),
             .surface(.wind_u_component_80m, _),
             .surface(.wind_v_component_80m, _):
            return .init(unit: .metrePerSecond, scalefactor: 10, interpolation: .hermite(bounds: nil), storePreviousForecast: true)
        case .surface(.wind_u_component_100m_spread, _),
             .surface(.wind_u_component_10m_spread, _),
             .surface(.wind_v_component_100m_spread, _),
             .surface(.wind_v_component_10m_spread, _):
            return .init(unit: .metrePerSecond, scalefactor: 50, interpolation: .hermite(bounds: nil))
        case .surface(.wind_u_component_200m, _),
             .surface(.wind_v_component_200m, _):
            return .init(unit: .metrePerSecond, scalefactor: 20, interpolation: .hermite(bounds: nil), storePreviousForecast: true)
        case .weekly(.precipitation_efi),
             .weekly(.precipitation_sot90):
            return .init(unit: .dimensionless, scalefactor: 10, interpolation: .linear)
        case .weekly(.snow_density_anomaly), .monthly(.snow_density_anomaly),
             .weekly(.snow_density_mean), .monthly(.snow_density_mean):
            return .init(unit: .kilogramPerCubicMetre, scalefactor: 10, interpolation: .linear)
        case .weekly(.sunshine_duration_anomaly), .monthly(.sunshine_duration_anomaly):
            return .init(unit: .seconds, scalefactor: 0.016666668, interpolation: .linear)
        case .weekly(.sunshine_duration_mean), .monthly(.sunshine_duration_mean):
            return .init(unit: .seconds, scalefactor: 0.00027777778, interpolation: .linear)
        case .weekly(.temperature_2m_efi),
             .weekly(.temperature_2m_sot10),
             .weekly(.temperature_2m_sot90):
            return .init(unit: .dimensionless, scalefactor: 20, interpolation: .linear)
        case .weekly(.total_column_integrated_water_vapour_anomaly), .monthly(.total_column_integrated_water_vapour_anomaly),
             .weekly(.total_column_integrated_water_vapour_mean), .monthly(.total_column_integrated_water_vapour_mean):
            return .init(unit: .kilogramPerSquareMetre, scalefactor: 10, interpolation: .linear)
        default:
            return nil
        }
    }
}

/// A model's storage key plus the product-specific options needed for I/O.
struct WeatherField: WeatherFieldProviding {
    var weatherField: Self { self }

    /// File identity ignores the model schema, just like the OM filename.
    struct StorageKey: Hashable {
        let variable: WeatherVariable
        let isSpread: Bool
    }

    struct MemberKey: Hashable {
        let field: StorageKey
        let member: Int
    }

    var storageKey: StorageKey {
        let key = variable.storageKey
        if let base = key.spreadBase {
            return StorageKey(variable: base, isSpread: true)
        }
        return StorageKey(variable: key, isSpread: isSpread)
    }

    let variable: WeatherVariable
    var isPercentile = false
    var isEnsemble = false
    var isSpread = false

    func ensemble(isSpread: Bool) -> Self {
        var field = self
        field.isEnsemble = true
        field.isSpread = isSpread
        return field
    }

    var omFileName: (file: String, level: Int) {
        let name = variable.omFileName
        return isSpread ? (name.file + "_spread", name.level) : name
    }

    var metadata: WeatherVariableMetadata {
        guard var result = variable.metadata else {
            fatalError("Missing storage metadata for \(variable)")
        }
        if isEnsemble { result.isElevationCorrectable = false }
        if isSpread && result.unit == .celsius { result.unit = .kelvin }
        return result
    }

    /// Apply file format conventions at the I/O boundary. The same weather
    /// variable can be stored in different units on different grids.
    func metadata(for domain: DomainRegistry) -> WeatherVariableMetadata {
        var result = metadata
        switch variable {
        case .surface(.pressure_msl, _), .surface(.pressure_msl_spread, _):
            switch domain {
            case .ecmwf_ifs, .ecmwf_ifs_analysis, .ecmwf_ifs_long_window, .ecmwf_ifs_analysis_long_window,
                 .ecmwf_ifs_europe_ensemble, .ecmwf_ifs_europe_ensemble_mean,
                 .ecmwf_aifs_europe_ensemble, .ecmwf_aifs_europe_ensemble_mean,
                 .copernicus_cerra, .copernicus_era5, .copernicus_era5_ensemble,
                 .copernicus_era5_land, .copernicus_era5_daily, .copernicus_era5_land_daily, .copernicus_era5_ocean:
                // These archives pack Pa at 10 Pa resolution. IFS 0.25° already uses hPa.
                result.unit = .pascal
                result.scalefactor = 0.1
            default: break
            }
        case .pressure(.vertical_velocity, let level, _):
            // JMA stores omega in Pa/s. The hourly deriver converts it to m/s using temperature.
            if domain == .jma_gsm || domain == .jma_msm_upper_level {
                result.unit = .undefined
                result.scalefactor = (10..<15).interpolated(atFraction: (0..<800).fraction(of: Float(level)))
            }
        case .surface(.pm10, _):
            // RRFS reports the mean over the preceding hour.
            if domain == .ncep_rrfs_conus || domain == .ncep_rrfs_north_america {
                result.interpolation = .backwards
            }
        case .surface(.shortwave_radiation, _), .surface(.shortwave_radiation_clear_sky, _), .surface(.direct_radiation, _):
            switch domain {
            case .dwd_sis_europe_africa_v4, .eumetsat_sarah3_30min, .eumetsat_lsa_saf_msg_15min,
                 .eumetsat_lsa_saf_iodc_15min, .noaa_goes19, .jma_jaxa_himawari_10min, .jma_jaxa_himawari_70e_10min,
                 .jma_jaxa_mtg_fci_10min:
                // A missing satellite sample leaves a gap in the observation interval.
                if case .surface(.direct_radiation, _) = variable {
                    result.interpolation = .solar_direct_backwards_missing_not_averaged
                } else {
                    result.interpolation = .solar_backwards_missing_not_averaged
                }
            default: break
            }
        default: break
        }
        return result
    }

    func supportsTimeRange(_ time: TimerangeDt, interpolation: ReaderInterpolation) -> Bool {
        guard isPercentile else { return true }
        let nativeStep = WeatherNext3Domain.nativeStepSeconds
        guard time.range.lowerBound.timeIntervalSince1970.isMultiple(of: nativeStep) else { return false }
        switch interpolation {
        case .backwards_sum, .solar_backwards_averaged, .solar_direct_backwards_averaged:
            // Interval percentiles require member-level data to calculate at a different resolution.
            return time.dtSeconds == nativeStep
        default:
            // Coarser requests can select instantaneous percentiles at native timestamps.
            return time.dtSeconds.isMultiple(of: nativeStep)
        }
    }
}
