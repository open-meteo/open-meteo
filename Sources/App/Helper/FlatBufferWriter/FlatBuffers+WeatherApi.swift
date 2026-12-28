import Foundation
import FlatBuffers
import OpenMeteoSdk

extension VariableAndPreviousDay: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        let previousDay = Int16(previousDay)
        switch variable {
        case .cloud_cover_p10:
            return .init(variable: .cloudCover, aggregation: .p10, previousDay: previousDay)
        case .cloud_cover_p25:
            return .init(variable: .cloudCover, aggregation: .p25, previousDay: previousDay)
        case .cloud_cover_p50:
            return .init(variable: .cloudCover, aggregation: .median, previousDay: previousDay)
        case .cloud_cover_p75:
            return .init(variable: .cloudCover, aggregation: .p75, previousDay: previousDay)
        case .cloud_cover_p90:
            return .init(variable: .cloudCover, aggregation: .p90, previousDay: previousDay)
        case .cloud_cover_high_p10:
            return .init(variable: .cloudCoverHigh, aggregation: .p10, previousDay: previousDay)
        case .cloud_cover_high_p25:
            return .init(variable: .cloudCoverHigh, aggregation: .p25, previousDay: previousDay)
        case .cloud_cover_high_p50:
            return .init(variable: .cloudCoverHigh, aggregation: .median, previousDay: previousDay)
        case .cloud_cover_high_p75:
            return .init(variable: .cloudCoverHigh, aggregation: .p75, previousDay: previousDay)
        case .cloud_cover_high_p90:
            return .init(variable: .cloudCoverHigh, aggregation: .p90, previousDay: previousDay)
        case .cloud_cover_low_p10:
            return .init(variable: .cloudCoverLow, aggregation: .p10, previousDay: previousDay)
        case .cloud_cover_low_p25:
            return .init(variable: .cloudCoverLow, aggregation: .p25, previousDay: previousDay)
        case .cloud_cover_low_p50:
            return .init(variable: .cloudCoverLow, aggregation: .median, previousDay: previousDay)
        case .cloud_cover_low_p75:
            return .init(variable: .cloudCoverLow, aggregation: .p75, previousDay: previousDay)
        case .cloud_cover_low_p90:
            return .init(variable: .cloudCoverLow, aggregation: .p90, previousDay: previousDay)
        case .cloud_cover_mid_p10:
            return .init(variable: .cloudCoverMid, aggregation: .p10, previousDay: previousDay)
        case .cloud_cover_mid_p25:
            return .init(variable: .cloudCoverMid, aggregation: .p25, previousDay: previousDay)
        case .cloud_cover_mid_p50:
            return .init(variable: .cloudCoverMid, aggregation: .median, previousDay: previousDay)
        case .cloud_cover_mid_p75:
            return .init(variable: .cloudCoverMid, aggregation: .p75, previousDay: previousDay)
        case .cloud_cover_mid_p90:
            return .init(variable: .cloudCoverMid, aggregation: .p90, previousDay: previousDay)
        case .direct_radiation_p10:
            return .init(variable: .directRadiation, aggregation: .p10, previousDay: previousDay)
        case .direct_radiation_p25:
            return .init(variable: .directRadiation, aggregation: .p25, previousDay: previousDay)
        case .direct_radiation_p50:
            return .init(variable: .directRadiation, aggregation: .median, previousDay: previousDay)
        case .direct_radiation_p75:
            return .init(variable: .directRadiation, aggregation: .p75, previousDay: previousDay)
        case .direct_radiation_p90:
            return .init(variable: .directRadiation, aggregation: .p90, previousDay: previousDay)
        case .precipitation_p10:
            return .init(variable: .precipitation, aggregation: .p10, previousDay: previousDay)
        case .precipitation_p25:
            return .init(variable: .precipitation, aggregation: .p25, previousDay: previousDay)
        case .precipitation_p50:
            return .init(variable: .precipitation, aggregation: .median, previousDay: previousDay)
        case .precipitation_p75:
            return .init(variable: .precipitation, aggregation: .p75, previousDay: previousDay)
        case .precipitation_p90:
            return .init(variable: .precipitation, aggregation: .p90, previousDay: previousDay)
        case .pressure_msl_p10:
            return .init(variable: .pressureMsl, aggregation: .p10, previousDay: previousDay)
        case .pressure_msl_p25:
            return .init(variable: .pressureMsl, aggregation: .p25, previousDay: previousDay)
        case .pressure_msl_p50:
            return .init(variable: .pressureMsl, aggregation: .median, previousDay: previousDay)
        case .pressure_msl_p75:
            return .init(variable: .pressureMsl, aggregation: .p75, previousDay: previousDay)
        case .pressure_msl_p90:
            return .init(variable: .pressureMsl, aggregation: .p90, previousDay: previousDay)
        case .sea_surface_temperature_p10:
            return .init(variable: .seaSurfaceTemperature, aggregation: .p10, previousDay: previousDay)
        case .sea_surface_temperature_p25:
            return .init(variable: .seaSurfaceTemperature, aggregation: .p25, previousDay: previousDay)
        case .sea_surface_temperature_p50:
            return .init(variable: .seaSurfaceTemperature, aggregation: .median, previousDay: previousDay)
        case .sea_surface_temperature_p75:
            return .init(variable: .seaSurfaceTemperature, aggregation: .p75, previousDay: previousDay)
        case .sea_surface_temperature_p90:
            return .init(variable: .seaSurfaceTemperature, aggregation: .p90, previousDay: previousDay)
        case .shortwave_radiation_p10:
            return .init(variable: .shortwaveRadiation, aggregation: .p10, previousDay: previousDay)
        case .shortwave_radiation_p25:
            return .init(variable: .shortwaveRadiation, aggregation: .p25, previousDay: previousDay)
        case .shortwave_radiation_p50:
            return .init(variable: .shortwaveRadiation, aggregation: .median, previousDay: previousDay)
        case .shortwave_radiation_p75:
            return .init(variable: .shortwaveRadiation, aggregation: .p75, previousDay: previousDay)
        case .shortwave_radiation_p90:
            return .init(variable: .shortwaveRadiation, aggregation: .p90, previousDay: previousDay)
        case .wind_speed_100m_p10:
            return .init(variable: .windSpeed, aggregation: .p10, altitude: 100, previousDay: previousDay)
        case .wind_speed_100m_p25:
            return .init(variable: .windSpeed, aggregation: .p25, altitude: 100, previousDay: previousDay)
        case .wind_speed_100m_p50:
            return .init(variable: .windSpeed, aggregation: .median, altitude: 100, previousDay: previousDay)
        case .wind_speed_100m_p75:
            return .init(variable: .windSpeed, aggregation: .p75, altitude: 100, previousDay: previousDay)
        case .wind_speed_100m_p90:
            return .init(variable: .windSpeed, aggregation: .p90, altitude: 100, previousDay: previousDay)
        case .wind_speed_10m_p10:
            return .init(variable: .windSpeed, aggregation: .p10, altitude: 10, previousDay: previousDay)
        case .wind_speed_10m_p25:
            return .init(variable: .windSpeed, aggregation: .p25, altitude: 10, previousDay: previousDay)
        case .wind_speed_10m_p50:
            return .init(variable: .windSpeed, aggregation: .median, altitude: 10, previousDay: previousDay)
        case .wind_speed_10m_p75:
            return .init(variable: .windSpeed, aggregation: .p75, altitude: 10, previousDay: previousDay)
        case .wind_speed_10m_p90:
            return .init(variable: .windSpeed, aggregation: .p90, altitude: 10, previousDay: previousDay)
        case .dew_point_2m_p10:
            return .init(variable: .dewPoint, aggregation: .p10, altitude: 2, previousDay: previousDay)
        case .dew_point_2m_p25:
            return .init(variable: .dewPoint, aggregation: .p25, altitude: 2, previousDay: previousDay)
        case .dew_point_2m_p50:
            return .init(variable: .dewPoint, aggregation: .median, altitude: 2, previousDay: previousDay)
        case .dew_point_2m_p75:
            return .init(variable: .dewPoint, aggregation: .p75, altitude: 2, previousDay: previousDay)
        case .dew_point_2m_p90:
            return .init(variable: .dewPoint, aggregation: .p90, altitude: 2, previousDay: previousDay)
        case .temperature_2m_p10:
            return .init(variable: .temperature, aggregation: .p10, altitude: 2, previousDay: previousDay)
        case .temperature_2m_p25:
            return .init(variable: .temperature, aggregation: .p25, altitude: 2, previousDay: previousDay)
        case .temperature_2m_p50:
            return .init(variable: .temperature, aggregation: .median, altitude: 2, previousDay: previousDay)
        case .temperature_2m_p75:
            return .init(variable: .temperature, aggregation: .p75, altitude: 2, previousDay: previousDay)
        case .temperature_2m_p90:
            return .init(variable: .temperature, aggregation: .p90, altitude: 2, previousDay: previousDay)
        case .temperature_250m:
            return .init(variable: .temperature, altitude: 250, previousDay: previousDay)
        case .temperature_300m:
            return .init(variable: .temperature, altitude: 300, previousDay: previousDay)
        case .wind_direction_125m:
            return .init(variable: .windDirection, altitude: 125, previousDay: previousDay)
        case .wind_direction_175m:
            return .init(variable: .windDirection, altitude: 175, previousDay: previousDay)
        case .wind_direction_75m:
            return .init(variable: .windDirection, altitude: 75, previousDay: previousDay)
        case .wind_speed_125m:
            return .init(variable: .windSpeed, altitude: 125, previousDay: previousDay)
        case .wind_speed_175m:
            return .init(variable: .windSpeed, altitude: 175, previousDay: previousDay)
        case .wind_speed_75m:
            return .init(variable: .windSpeed, altitude: 75, previousDay: previousDay)
        case .wind_u_component_120m:
            return .init(variable: .windUComponent, altitude: 120, previousDay: previousDay)
        case .wind_u_component_120m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 120, previousDay: previousDay)
        case .wind_u_component_140m:
            return .init(variable: .windUComponent, altitude: 140, previousDay: previousDay)
        case .wind_u_component_150m:
            return .init(variable: .windUComponent, altitude: 150, previousDay: previousDay)
        case .wind_u_component_160m:
            return .init(variable: .windUComponent, altitude: 160, previousDay: previousDay)
        case .wind_u_component_170m:
            return .init(variable: .windUComponent, altitude: 170, previousDay: previousDay)
        case .wind_u_component_180m:
            return .init(variable: .windUComponent, altitude: 180, previousDay: previousDay)
        case .wind_u_component_200m:
            return .init(variable: .windUComponent, altitude: 200, previousDay: previousDay)
        case .wind_u_component_20m:
            return .init(variable: .windUComponent, altitude: 20, previousDay: previousDay)
        case .wind_u_component_30m:
            return .init(variable: .windUComponent, altitude: 30, previousDay: previousDay)
        case .wind_u_component_40m:
            return .init(variable: .windUComponent, altitude: 40, previousDay: previousDay)
        case .wind_u_component_40m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 40, previousDay: previousDay)
        case .wind_u_component_50m:
            return .init(variable: .windUComponent, altitude: 50, previousDay: previousDay)
        case .wind_u_component_70m:
            return .init(variable: .windUComponent, altitude: 70, previousDay: previousDay)
        case .wind_u_component_80m:
            return .init(variable: .windUComponent, altitude: 80, previousDay: previousDay)
        case .wind_u_component_80m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 80, previousDay: previousDay)
        case .wind_v_component_120m:
            return .init(variable: .windVComponent, altitude: 120, previousDay: previousDay)
        case .wind_v_component_120m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 120, previousDay: previousDay)
        case .wind_v_component_140m:
            return .init(variable: .windVComponent, altitude: 140, previousDay: previousDay)
        case .wind_v_component_150m:
            return .init(variable: .windVComponent, altitude: 150, previousDay: previousDay)
        case .wind_v_component_160m:
            return .init(variable: .windVComponent, altitude: 160, previousDay: previousDay)
        case .wind_v_component_170m:
            return .init(variable: .windVComponent, altitude: 170, previousDay: previousDay)
        case .wind_v_component_180m:
            return .init(variable: .windVComponent, altitude: 180, previousDay: previousDay)
        case .wind_v_component_200m:
            return .init(variable: .windVComponent, altitude: 200, previousDay: previousDay)
        case .wind_v_component_20m:
            return .init(variable: .windVComponent, altitude: 20, previousDay: previousDay)
        case .wind_v_component_30m:
            return .init(variable: .windVComponent, altitude: 30, previousDay: previousDay)
        case .wind_v_component_40m:
            return .init(variable: .windVComponent, altitude: 40, previousDay: previousDay)
        case .wind_v_component_40m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 40, previousDay: previousDay)
        case .wind_v_component_50m:
            return .init(variable: .windVComponent, altitude: 50, previousDay: previousDay)
        case .wind_v_component_70m:
            return .init(variable: .windVComponent, altitude: 70, previousDay: previousDay)
        case .wind_v_component_80m:
            return .init(variable: .windVComponent, altitude: 80, previousDay: previousDay)
        case .wind_v_component_80m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 80, previousDay: previousDay)
        case .total_column_integrated_water_vapour_spread:
            return .init(variable: .totalColumnIntegratedWaterVapour, aggregation: .spread, previousDay: previousDay)
        case .ocean_u_current, .ocean_v_current, .wave_mean_zero_crossing_period,
             .snowfall_convective_water_equivalent, .snowfall_water_equivalent_convective:
            // The SDK has no identifiers for these stored components.
            return .init(variable: .undefined, previousDay: previousDay)
        case .wind_u_component_10m:
            return .init(variable: .windUComponent, altitude: 10, previousDay: previousDay)
        case .wind_u_component_100m:
            return .init(variable: .windUComponent, altitude: 100, previousDay: previousDay)
        case .wind_v_component_10m:
            return .init(variable: .windVComponent, altitude: 10, previousDay: previousDay)
        case .wind_v_component_100m:
            return .init(variable: .windVComponent, altitude: 100, previousDay: previousDay)

        case .soil_moisture_0cm:
            return .init(variable: .soilMoisture, depth: 0, previousDay: previousDay)
        case .soil_moisture_100cm:
            return .init(variable: .soilMoisture, depth: 100, previousDay: previousDay)
        case .soil_moisture_10cm:
            return .init(variable: .soilMoisture, depth: 10, previousDay: previousDay)
        case .soil_moisture_160cm:
            return .init(variable: .soilMoisture, depth: 160, previousDay: previousDay)
        case .soil_moisture_1cm:
            return .init(variable: .soilMoisture, depth: 1, previousDay: previousDay)
        case .soil_moisture_300cm:
            return .init(variable: .soilMoisture, depth: 300, previousDay: previousDay)
        case .soil_moisture_30cm:
            return .init(variable: .soilMoisture, depth: 30, previousDay: previousDay)
        case .soil_moisture_4cm:
            return .init(variable: .soilMoisture, depth: 4, previousDay: previousDay)
        case .soil_moisture_60cm:
            return .init(variable: .soilMoisture, depth: 60, previousDay: previousDay)
        case .soil_temperature_100cm:
            return .init(variable: .soilTemperature, depth: 100, previousDay: previousDay)
        case .soil_temperature_10cm:
            return .init(variable: .soilTemperature, depth: 10, previousDay: previousDay)
        case .soil_temperature_160cm:
            return .init(variable: .soilTemperature, depth: 160, previousDay: previousDay)
        case .soil_temperature_1cm:
            return .init(variable: .soilTemperature, depth: 1, previousDay: previousDay)
        case .soil_temperature_300cm:
            return .init(variable: .soilTemperature, depth: 300, previousDay: previousDay)
        case .soil_temperature_30cm:
            return .init(variable: .soilTemperature, depth: 30, previousDay: previousDay)
        case .soil_temperature_4cm:
            return .init(variable: .soilTemperature, depth: 4, previousDay: previousDay)
        case .soil_temperature_60cm:
            return .init(variable: .soilTemperature, depth: 60, previousDay: previousDay)
        case .temperature_160m:
            return .init(variable: .temperature, altitude: 160, previousDay: previousDay)
        case .temperature_30m:
            return .init(variable: .temperature, altitude: 30, previousDay: previousDay)
        case .temperature_320m:
            return .init(variable: .temperature, altitude: 320, previousDay: previousDay)
        case .wind_direction_320m:
            return .init(variable: .windDirection, altitude: 320, previousDay: previousDay)
        case .wind_speed_320m:
            return .init(variable: .windSpeed, altitude: 320, previousDay: previousDay)

        case .temperature:
            return .init(variable: .temperature, altitude: 2, previousDay: previousDay)
        case .windspeed:
            return .init(variable: .windSpeed, altitude: 10, previousDay: previousDay)
        case .winddirection:
            return .init(variable: .windDirection, altitude: 10, previousDay: previousDay)
        case .wet_bulb_temperature_2m:
            return .init(variable: .wetBulbTemperature, altitude: 2, previousDay: previousDay)
        case .apparent_temperature:
            return .init(variable: .apparentTemperature, altitude: 2, previousDay: previousDay)
        case .cape:
            return .init(variable: .cape, previousDay: previousDay)
        case .cloudcover, .cloud_cover:
            return .init(variable: .cloudCover, previousDay: previousDay)
        case .cloud_cover_2m:
            return .init(variable: .cloudCover, altitude: 2, previousDay: previousDay)
        case .cloudcover_high, .cloud_cover_high:
            return .init(variable: .cloudCoverHigh, previousDay: previousDay)
        case .cloudcover_low, .cloud_cover_low:
            return .init(variable: .cloudCoverLow, previousDay: previousDay)
        case .cloudcover_mid, .cloud_cover_mid:
            return .init(variable: .cloudCoverMid, previousDay: previousDay)
        case .dewpoint_2m, .dew_point_2m:
            return .init(variable: .dewPoint, altitude: 2, previousDay: previousDay)
        case .diffuse_radiation:
            return .init(variable: .diffuseRadiation, previousDay: previousDay)
        case .diffuse_radiation_instant:
            return .init(variable: .diffuseRadiationInstant, previousDay: previousDay)
        case .direct_normal_irradiance:
            return .init(variable: .directNormalIrradiance, previousDay: previousDay)
        case .direct_normal_irradiance_instant:
            return .init(variable: .directNormalIrradianceInstant, previousDay: previousDay)
        case .direct_radiation:
            return .init(variable: .directRadiation, previousDay: previousDay)
        case .direct_radiation_instant:
            return .init(variable: .directRadiationInstant, previousDay: previousDay)
        case .et0_fao_evapotranspiration:
            return .init(variable: .et0FaoEvapotranspiration, previousDay: previousDay)
        case .evapotranspiration:
            return .init(variable: .evapotranspiration, previousDay: previousDay)
        case .freezinglevel_height, .freezing_level_height:
            return .init(variable: .freezingLevelHeight, previousDay: previousDay)
        case .growing_degree_days_base_0_limit_50:
            return .init(variable: .growingDegreeDays, previousDay: previousDay)
        case .is_day:
            return .init(variable: .isDay, previousDay: previousDay)
        case .latent_heatflux, .latent_heat_flux:
            return .init(variable: .latentHeatFlux, previousDay: previousDay)
        case .lifted_index:
            return .init(variable: .liftedIndex, previousDay: previousDay)
        case .leaf_wetness_probability:
            return .init(variable: .leafWetnessProbability, previousDay: previousDay)
        case .lightning_potential:
            return .init(variable: .lightningPotential, previousDay: previousDay)
        case .precipitation:
            return .init(variable: .precipitation, previousDay: previousDay)
        case .precipitation_probability:
            return .init(variable: .precipitationProbability, previousDay: previousDay)
        case .pressure_msl:
            return .init(variable: .pressureMsl, previousDay: previousDay)
        case .rain:
            return .init(variable: .rain, previousDay: previousDay)
        case .relativehumidity_2m, .relative_humidity_2m:
            return .init(variable: .relativeHumidity, altitude: 2, previousDay: previousDay)
        case .runoff:
            return .init(variable: .runoff, previousDay: previousDay)
        case .sensible_heatflux, .sensible_heat_flux:
            return .init(variable: .sensibleHeatFlux, previousDay: previousDay)
        case .shortwave_radiation:
            return .init(variable: .shortwaveRadiation, previousDay: previousDay)
        case .shortwave_radiation_instant:
            return .init(variable: .shortwaveRadiationInstant, previousDay: previousDay)
        case .showers:
            return .init(variable: .showers, previousDay: previousDay)
        case .skin_temperature:
            return .init(variable: .surfaceTemperature, previousDay: previousDay)
        case .snow_depth:
            return .init(variable: .snowDepth, previousDay: previousDay)
        case .snow_height:
            return .init(variable: .snowHeight, previousDay: previousDay)
        case .snowfall:
            return .init(variable: .snowfall, previousDay: previousDay)
        case .snowfall_water_equivalent:
            return .init(variable: .snowfallWaterEquivalent, previousDay: previousDay)
        case .soil_moisture_0_1cm, .soil_moisture_0_to_1cm:
            return .init(variable: .soilMoisture, depth: 0, depthTo: 1, previousDay: previousDay)
        case .soil_moisture_0_to_100cm:
            return .init(variable: .soilMoisture, depth: 0, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_0_to_10cm:
            return .init(variable: .soilMoisture, depth: 0, depthTo: 10, previousDay: previousDay)
        case .soil_moisture_0_to_7cm:
            return .init(variable: .soilMoisture, depth: 0, depthTo: 7, previousDay: previousDay)
        case .soil_moisture_100_to_200cm:
            return .init(variable: .soilMoisture, depth: 100, depthTo: 200, previousDay: previousDay)
        case .soil_moisture_100_to_255cm:
            return .init(variable: .soilMoisture, depth: 100, depthTo: 255, previousDay: previousDay)
        case .soil_moisture_10_to_40cm:
            return .init(variable: .soilMoisture, depth: 10, depthTo: 40, previousDay: previousDay)
        case .soil_moisture_1_3cm, .soil_moisture_1_to_3cm:
            return .init(variable: .soilMoisture, depth: 1, depthTo: 3, previousDay: previousDay)
        case .soil_moisture_27_81cm, .soil_moisture_27_to_81cm:
            return .init(variable: .soilMoisture, depth: 27, depthTo: 81, previousDay: previousDay)
        case .soil_moisture_28_to_100cm:
            return .init(variable: .soilMoisture, depth: 28, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_3_9cm, .soil_moisture_3_to_9cm:
            return .init(variable: .soilMoisture, depth: 3, depthTo: 9, previousDay: previousDay)
        case .soil_moisture_40_to_100cm:
            return .init(variable: .soilMoisture, depth: 40, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_7_to_28cm:
            return .init(variable: .soilMoisture, depth: 7, depthTo: 28, previousDay: previousDay)
        case .soil_moisture_9_27cm:
            return .init(variable: .soilMoisture, depth: 9, depthTo: 27, previousDay: previousDay)
        case .soil_moisture_9_to_27cm:
            return .init(variable: .soilMoisture, depth: 9, depthTo: 27, previousDay: previousDay)
        case .soil_moisture_index_0_to_100cm:
            return .init(variable: .soilMoistureIndex, depth: 0, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_index_0_to_7cm:
            return .init(variable: .soilMoistureIndex, depth: 0, depthTo: 7, previousDay: previousDay)
        case .soil_moisture_index_100_to_255cm:
            return .init(variable: .soilMoistureIndex, depth: 100, depthTo: 255, previousDay: previousDay)
        case .soil_moisture_index_28_to_100cm:
            return .init(variable: .soilMoistureIndex, depth: 28, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_index_7_to_28cm:
            return .init(variable: .soilMoistureIndex, depth: 7, depthTo: 28, previousDay: previousDay)
        case .soil_temperature_0_to_100cm:
            return .init(variable: .soilTemperature, depth: 0, depthTo: 100, previousDay: previousDay)
        case .soil_temperature_0_to_10cm:
            return .init(variable: .soilTemperature, depth: 0, depthTo: 10, previousDay: previousDay)
        case .soil_temperature_0_to_7cm:
            return .init(variable: .soilTemperature, depth: 0, depthTo: 7, previousDay: previousDay)
        case .soil_temperature_0cm:
            return .init(variable: .soilTemperature, depth: 0, previousDay: previousDay)
        case .soil_temperature_100_to_200cm:
            return .init(variable: .soilTemperature, depth: 100, depthTo: 200, previousDay: previousDay)
        case .soil_temperature_100_to_255cm:
            return .init(variable: .soilTemperature, depth: 100, depthTo: 255, previousDay: previousDay)
        case .soil_temperature_10_to_40cm:
            return .init(variable: .soilTemperature, depth: 10, depthTo: 40, previousDay: previousDay)
        case .soil_temperature_18cm:
            return .init(variable: .soilTemperature, depth: 18, previousDay: previousDay)
        case .soil_temperature_28_to_100cm:
            return .init(variable: .soilTemperature, depth: 28, depthTo: 100, previousDay: previousDay)
        case .soil_temperature_40_to_100cm:
            return .init(variable: .soilTemperature, depth: 40, depthTo: 100, previousDay: previousDay)
        case .soil_temperature_54cm:
            return .init(variable: .soilTemperature, depth: 54, previousDay: previousDay)
        case .soil_temperature_6cm:
            return .init(variable: .soilTemperature, depth: 6, previousDay: previousDay)
        case .soil_temperature_7_to_28cm:
            return .init(variable: .soilTemperature, depth: 7, depthTo: 28, previousDay: previousDay)
        case .surface_air_pressure:
            return .init(variable: .surfacePressure, previousDay: previousDay)
        case .snowfall_height:
            return .init(variable: .snowfallHeight, previousDay: previousDay)
        case .surface_pressure:
            return .init(variable: .surfacePressure, previousDay: previousDay)
        case .surface_temperature:
            return .init(variable: .surfaceTemperature, previousDay: previousDay)
        case .temperature_100m:
            return .init(variable: .temperature, altitude: 100, previousDay: previousDay)
        case .temperature_120m:
            return .init(variable: .temperature, altitude: 120, previousDay: previousDay)
        case .temperature_150m:
            return .init(variable: .temperature, altitude: 150, previousDay: previousDay)
        case .temperature_180m:
            return .init(variable: .temperature, altitude: 180, previousDay: previousDay)
        case .temperature_2m:
            return .init(variable: .temperature, altitude: 2, previousDay: previousDay)
        case .temperature_20m:
            return .init(variable: .temperature, altitude: 20, previousDay: previousDay)
        case .temperature_200m:
            return .init(variable: .temperature, altitude: 200, previousDay: previousDay)
        case .temperature_50m:
            return .init(variable: .temperature, altitude: 50, previousDay: previousDay)
        case .temperature_40m:
            return .init(variable: .temperature, altitude: 40, previousDay: previousDay)
        case .temperature_80m:
            return .init(variable: .temperature, altitude: 80, previousDay: previousDay)
        case .terrestrial_radiation:
            return .init(variable: .terrestrialRadiation, previousDay: previousDay)
        case .terrestrial_radiation_instant:
            return .init(variable: .terrestrialRadiationInstant, previousDay: previousDay)
        case .total_column_integrated_water_vapour:
            return .init(variable: .totalColumnIntegratedWaterVapour, previousDay: previousDay)
        case .updraft:
            return .init(variable: .updraft, previousDay: previousDay)
        case .uv_index:
            return .init(variable: .uvIndex, previousDay: previousDay)
        case .uv_index_clear_sky:
            return .init(variable: .uvIndexClearSky, previousDay: previousDay)
        case .vapor_pressure_deficit, .vapour_pressure_deficit:
            return .init(variable: .vapourPressureDeficit, previousDay: previousDay)
        case .visibility:
            return .init(variable: .visibility, previousDay: previousDay)
        case .weathercode, .weather_code:
            return .init(variable: .weatherCode, previousDay: previousDay)
        case .winddirection_100m, .wind_direction_100m:
            return .init(variable: .windDirection, altitude: 100, previousDay: previousDay)
        case .winddirection_10m, .wind_direction_10m:
            return .init(variable: .windDirection, altitude: 10, previousDay: previousDay)
        case .winddirection_120m, .wind_direction_120m:
            return .init(variable: .windDirection, altitude: 120, previousDay: previousDay)
        case .winddirection_150m, .wind_direction_150m:
            return .init(variable: .windDirection, altitude: 150, previousDay: previousDay)
        case .winddirection_180m, .wind_direction_180m:
            return .init(variable: .windDirection, altitude: 180, previousDay: previousDay)
        case .winddirection_200m, .wind_direction_200m:
            return .init(variable: .windDirection, altitude: 200, previousDay: previousDay)
        case .winddirection_20m, .wind_direction_20m:
            return .init(variable: .windDirection, altitude: 20, previousDay: previousDay)
        case .winddirection_40m, .wind_direction_40m:
            return .init(variable: .windDirection, altitude: 40, previousDay: previousDay)
        case .winddirection_50m, .wind_direction_50m:
            return .init(variable: .windDirection, altitude: 50, previousDay: previousDay)
        case .winddirection_80m, .wind_direction_80m:
            return .init(variable: .windDirection, altitude: 80, previousDay: previousDay)
        case .wind_direction_250m:
            return .init(variable: .windDirection, altitude: 250, previousDay: previousDay)
        case .wind_direction_300m:
            return .init(variable: .windDirection, altitude: 300, previousDay: previousDay)
        case .wind_direction_350m:
            return .init(variable: .windDirection, altitude: 350, previousDay: previousDay)
        case .wind_direction_450m:
            return .init(variable: .windDirection, altitude: 450, previousDay: previousDay)
        case .windgusts_10m, .wind_gusts_10m:
            return .init(variable: .windGusts, altitude: 10, previousDay: previousDay)
        case .windspeed_100m, .wind_speed_100m:
            return .init(variable: .windSpeed, altitude: 100, previousDay: previousDay)
        case .windspeed_10m, .wind_speed_10m:
            return .init(variable: .windSpeed, altitude: 10, previousDay: previousDay)
        case .windspeed_120m, .wind_speed_120m:
            return .init(variable: .windSpeed, altitude: 120, previousDay: previousDay)
        case .windspeed_150m, .wind_speed_150m:
            return .init(variable: .windSpeed, altitude: 150, previousDay: previousDay)
        case .windspeed_180m, .wind_speed_180m:
            return .init(variable: .windSpeed, altitude: 180, previousDay: previousDay)
        case .windspeed_200m, .wind_speed_200m:
            return .init(variable: .windSpeed, altitude: 200, previousDay: previousDay)
        case .windspeed_20m, .wind_speed_20m:
            return .init(variable: .windSpeed, altitude: 20, previousDay: previousDay)
        case .windspeed_40m, .wind_speed_40m:
            return .init(variable: .windSpeed, altitude: 40, previousDay: previousDay)
        case .windspeed_50m, .wind_speed_50m:
            return .init(variable: .windSpeed, altitude: 50, previousDay: previousDay)
        case .windspeed_80m, .wind_speed_80m:
            return .init(variable: .windSpeed, altitude: 80, previousDay: previousDay)
        case .wind_speed_250m:
            return .init(variable: .windSpeed, altitude: 250, previousDay: previousDay)
        case .wind_speed_300m:
            return .init(variable: .windSpeed, altitude: 300, previousDay: previousDay)
        case .wind_speed_350m:
            return .init(variable: .windSpeed, altitude: 350, previousDay: previousDay)
        case .wind_speed_450m:
            return .init(variable: .windSpeed, altitude: 450, previousDay: previousDay)
        case .sunshine_duration:
            return .init(variable: .sunshineDuration, previousDay: previousDay)
        case .convective_inhibition:
            return .init(variable: .convectiveInhibition, previousDay: previousDay)
        case .soil_temperature_10_to_35cm:
            return .init(variable: .soilTemperature, depth: 10, depthTo: 35, previousDay: previousDay)
        case .soil_temperature_35_to_100cm:
            return .init(variable: .soilTemperature, depth: 35, depthTo: 100, previousDay: previousDay)
        case .soil_temperature_100_to_300cm:
            return .init(variable: .soilTemperature, depth: 100, depthTo: 300, previousDay: previousDay)
        case .soil_moisture_10_to_35cm:
            return .init(variable: .soilMoisture, depth: 10, depthTo: 35, previousDay: previousDay)
        case .soil_moisture_35_to_100cm:
            return .init(variable: .soilMoisture, depth: 35, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_100_to_300cm:
            return .init(variable: .soilMoisture, depth: 100, depthTo: 300, previousDay: previousDay)
        case .shortwave_radiation_clear_sky:
            return .init(variable: .shortwaveRadiationClearSky, previousDay: previousDay)
        case .wind_direction_140m:
            return .init(variable: .windDirection, altitude: 140, previousDay: previousDay)
        case .wind_direction_160m:
            return .init(variable: .windDirection, altitude: 160, previousDay: previousDay)
        case .wind_direction_30m:
            return .init(variable: .windDirection, altitude: 30, previousDay: previousDay)
        case .wind_direction_70m:
            return .init(variable: .windDirection, altitude: 70, previousDay: previousDay)
        case .wind_speed_140m:
            return .init(variable: .windSpeed, altitude: 140, previousDay: previousDay)
        case .wind_speed_160m:
            return .init(variable: .windSpeed, altitude: 160, previousDay: previousDay)
        case .wind_speed_30m:
            return .init(variable: .windSpeed, altitude: 30, previousDay: previousDay)
        case .wind_speed_70m:
            return .init(variable: .windSpeed, altitude: 70, previousDay: previousDay)
        case .global_tilted_irradiance:
            return .init(variable: .globalTiltedIrradiance, previousDay: previousDay)
        case .global_tilted_irradiance_instant:
            return .init(variable: .globalTiltedIrradianceInstant, previousDay: previousDay)
        case .cloud_ceiling:
            return .init(variable: .cloudCeiling, previousDay: previousDay)
        case .freezing_rain:
            return .init(variable: .freezingRain, previousDay: previousDay)
        case .radar_reflectivity:
            return .init(variable: .radarReflectivity, previousDay: previousDay)
        case .categorical_freezing_rain:
            return .init(variable: .categoricalFreezingRain, previousDay: previousDay)
        case .cloud_base:
            return .init(variable: .cloudBase, previousDay: previousDay)
        case .cloud_top:
            return .init(variable: .cloudTop, previousDay: previousDay)
        case .mass_density_8m:
            return .init(variable: .massDensity, altitude: 8, previousDay: previousDay)
        case .wind_speed_10m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 10, previousDay: previousDay)
        case .wind_speed_40m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 40, previousDay: previousDay)
        case .wind_speed_80m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 80, previousDay: previousDay)
        case .wind_speed_100m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 100, previousDay: previousDay)
        case .wind_speed_120m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 120, previousDay: previousDay)
        case .wind_speed_200m_spread:
            return .init(variable: .windSpeed, aggregation: .spread, altitude: 200, previousDay: previousDay)
        case .wind_direction_10m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 10, previousDay: previousDay)
        case .wind_direction_40m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 40, previousDay: previousDay)
        case .wind_direction_80m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 80, previousDay: previousDay)
        case .wind_direction_100m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 100, previousDay: previousDay)
        case .wind_direction_120m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 120, previousDay: previousDay)
        case .wind_direction_200m_spread:
            return .init(variable: .windDirection, aggregation: .spread, altitude: 200, previousDay: previousDay)
        case .snowfall_spread:
            return .init(variable: .snowfall, aggregation: .spread, previousDay: previousDay)
        case .temperature_2m_spread:
            return .init(variable: .temperature, aggregation: .spread, altitude: 2, previousDay: previousDay)
        case .wind_gusts_10m_spread:
            return .init(variable: .windGusts, aggregation: .spread, altitude: 10, previousDay: previousDay)
        case .dew_point_2m_spread:
            return .init(variable: .dewPoint, aggregation: .spread, altitude: 2, previousDay: previousDay)
        case .cloud_cover_low_spread:
            return .init(variable: .cloudCoverLow, aggregation: .spread, previousDay: previousDay)
        case .cloud_cover_mid_spread:
            return .init(variable: .cloudCoverMid, aggregation: .spread, previousDay: previousDay)
        case .cloud_cover_high_spread:
            return .init(variable: .cloudCoverHigh, aggregation: .spread, previousDay: previousDay)
        case .pressure_msl_spread:
            return .init(variable: .pressureMsl, aggregation: .spread, previousDay: previousDay)
        case .snowfall_water_equivalent_spread:
            return .init(variable: .snowfallWaterEquivalent, aggregation: .spread, previousDay: previousDay)
        case .snow_depth_spread:
            return .init(variable: .snowDepth, aggregation: .spread, previousDay: previousDay)
        case .soil_temperature_0_to_7cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 0, depthTo: 7, previousDay: previousDay)
        case .soil_temperature_7_to_28cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 7, depthTo: 28, previousDay: previousDay)
        case .soil_temperature_28_to_100cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 28, depthTo: 100, previousDay: previousDay)
        case .soil_temperature_100_to_255cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 100, depthTo: 255, previousDay: previousDay)
        case .soil_moisture_0_to_7cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 0, depthTo: 7, previousDay: previousDay)
        case .soil_moisture_7_to_28cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 7, depthTo: 28, previousDay: previousDay)
        case .soil_moisture_28_to_100cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 28, depthTo: 100, previousDay: previousDay)
        case .soil_moisture_100_to_255cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 100, depthTo: 255, previousDay: previousDay)
        case .shortwave_radiation_spread:
            return .init(variable: .shortwaveRadiation, aggregation: .spread, previousDay: previousDay)
        case .precipitation_spread:
            return .init(variable: .precipitation, aggregation: .spread, previousDay: previousDay)
        case .direct_radiation_spread:
            return .init(variable: .directRadiation, aggregation: .spread, previousDay: previousDay)
        case .boundary_layer_height:
            return .init(variable: .boundaryLayerHeight, previousDay: previousDay)
        case .boundary_layer_height_spread:
            return .init(variable: .boundaryLayerHeight, aggregation: .spread, previousDay: previousDay)
        case .thunderstorm_probability:
            return .init(variable: .thunderstormProbability, previousDay: previousDay)
        case .rain_probability:
            return .init(variable: .rainProbability, previousDay: previousDay)
        case .freezing_rain_probability:
            return .init(variable: .freezingRainProbability, previousDay: previousDay)
        case .ice_pellets_probability:
            return .init(variable: .icePelletsProbability, previousDay: previousDay)
        case .snowfall_probability:
            return .init(variable: .snowfallProbability, previousDay: previousDay)
        case .hail:
            return .init(variable: .hail, previousDay: previousDay)
        case .albedo:
            return .init(variable: .albedo, previousDay: previousDay)
        case .precipitation_type:
            return .init(variable: .precipitationType, previousDay: previousDay)
        case .convective_cloud_base:
            return .init(variable: .convectiveCloudBase, previousDay: previousDay)
        case .convective_cloud_top:
            return .init(variable: .convectiveCloudTop, previousDay: previousDay)
        case .snow_depth_water_equivalent:
            return .init(variable: .snowDepthWaterEquivalent, previousDay: previousDay)
        case .temperature_2m_max:
            return .init(variable: .temperature, aggregation: .maximum, altitude: 2, previousDay: previousDay)
        case .temperature_2m_min:
            return .init(variable: .temperature, aggregation: .minimum, altitude: 2, previousDay: previousDay)
        case .soil_moisture_81_to_243cm:
            return .init(variable: .soilMoisture, depth: 81, depthTo: 243, previousDay: previousDay)
        case .soil_moisture_243_to_729cm:
            return .init(variable: .soilMoisture, depth: 243, depthTo: 729, previousDay: previousDay)
        case .soil_moisture_729_to_2187cm:
            return .init(variable: .soilMoisture, depth: 729, depthTo: 2187, previousDay: previousDay)
        case .soil_temperature_162cm:
            return .init(variable: .soilTemperature, depth: 162, previousDay: previousDay)
        case .soil_temperature_486cm:
            return .init(variable: .soilTemperature, depth: 486, previousDay: previousDay)
        case .soil_temperature_1458cm:
            return .init(variable: .soilTemperature, depth: 1458, previousDay: previousDay)
        case .sea_surface_temperature:
            return .init(variable: .seaSurfaceTemperature, previousDay: previousDay)
        case .k_index:
            return .init(variable: .kIndex, previousDay: previousDay)
        case .roughness_length:
            return .init(variable: .roughnessLength, previousDay: previousDay)
        case .potential_evapotranspiration:
            return .init(variable: .potentialEvapotranspiration, previousDay: previousDay)
        case .snow_density:
            return .init(variable: .snowDensity, previousDay: previousDay)
        case .wave_height_10_to_12s, .wave_height_12_to_14s, .wave_height_14_to_17s, .wave_height_17_to_21s, .wave_height_21_to_25s, .wave_height_25_to_30s, .wave_drag_coefficient:
            // TODO: add period-band heights and wave drag to the SDK.
            return .init(variable: .undefined)
        case .wave_height:
            return .init(variable: .waveHeight)
        case .wave_period:
            return .init(variable: .wavePeriod)
        case .wave_direction:
            return .init(variable: .waveDirection)
        case .wind_wave_height:
            return .init(variable: .windWaveHeight)
        case .wind_wave_period:
            return .init(variable: .windWavePeriod)
        case .wind_wave_peak_period:
            return .init(variable: .windWavePeakPeriod)
        case .wind_wave_direction:
            return .init(variable: .windWaveDirection)
        case .swell_wave_height:
            return .init(variable: .swellWaveHeight)
        case .swell_wave_period:
            return .init(variable: .swellWavePeriod)
        case .swell_wave_peak_period:
            return .init(variable: .swellWavePeakPeriod)
        case .swell_wave_direction:
            return .init(variable: .swellWaveDirection)
        case .ocean_current_velocity:
            return .init(variable: .oceanCurrentVelocity)
        case .ocean_current_direction:
            return .init(variable: .oceanCurrentDirection)
        case .wave_peak_period:
            return .init(variable: .wavePeakPeriod)
        case .sea_level_height_msl:
            return .init(variable: .seaLevelHeightMsl)
        case .invert_barometer_height:
            return .init(variable: .invertBarometerHeight)
        case .secondary_swell_wave_height:
            return .init(variable: .secondarySwellWaveHeight)
        case .secondary_swell_wave_period:
            return .init(variable: .secondarySwellWavePeriod)
        case .secondary_swell_wave_direction:
            return .init(variable: .secondarySwellWaveDirection)
        case .tertiary_swell_wave_height:
            return .init(variable: .tertiarySwellWaveHeight)
        case .tertiary_swell_wave_period:
            return .init(variable: .tertiarySwellWavePeriod)
        case .tertiary_swell_wave_direction:
            return .init(variable: .tertiarySwellWaveDirection)
        case .pm10:
            return .init(variable: .pm10)
        case .pm2_5:
            return .init(variable: .pm2p5)
        case .dust:
            return .init(variable: .dust)
        case .aerosol_optical_depth:
            return .init(variable: .aerosolOpticalDepth)
        case .carbon_monoxide:
            return .init(variable: .carbonMonoxide)
        case .nitrogen_dioxide:
            return .init(variable: .nitrogenDioxide)
        case .ammonia:
            return .init(variable: .ammonia)
        case .ozone:
            return .init(variable: .ozone)
        case .sulphur_dioxide:
            return .init(variable: .sulphurDioxide)
        case .alder_pollen:
            return .init(variable: .alderPollen)
        case .birch_pollen:
            return .init(variable: .birchPollen)
        case .grass_pollen:
            return .init(variable: .grassPollen)
        case .mugwort_pollen:
            return .init(variable: .mugwortPollen)
        case .olive_pollen:
            return .init(variable: .olivePollen)
        case .ragweed_pollen:
            return .init(variable: .ragweedPollen)
        case .formaldehyde:
            return .init(variable: .formaldehyde)
        case .glyoxal:
            return .init(variable: .glyoxal)
        case .non_methane_volatile_organic_compounds:
            return .init(variable: .nonMethaneVolatileOrganicCompounds)
        case .pm10_wildfires:
            return .init(variable: .pm10Wildfires)
        case .peroxyacyl_nitrates:
            return .init(variable: .peroxyacylNitrates)
        case .secondary_inorganic_aerosol:
            return .init(variable: .secondaryInorganicAerosol)
        case .residential_elementary_carbon:
            return .init(variable: .residentialElementaryCarbon)
        case .total_elementary_carbon:
            return .init(variable: .totalElementaryCarbon)
        case .pm2_5_total_organic_matter:
            return .init(variable: .pm25TotalOrganicMatter)
        case .sea_salt_aerosol:
            return .init(variable: .seaSaltAerosol)
        case .nitrogen_monoxide:
            return .init(variable: .nitrogenMonoxide)
        case .carbon_dioxide:
            return .init(variable: .carbonDioxide)
        case .methane:
            return .init(variable: .methane)
        case .european_aqi:
            return .init(variable: .europeanAqi)
        case .european_aqi_pm2_5:
            return .init(variable: .europeanAqiPm2p5)
        case .european_aqi_pm10:
            return .init(variable: .europeanAqiPm10)
        case .european_aqi_nitrogen_dioxide, .european_aqi_no2:
            return .init(variable: .europeanAqiNitrogenDioxide)
        case .european_aqi_ozone, .european_aqi_o3:
            return .init(variable: .europeanAqiOzone)
        case .european_aqi_sulphur_dioxide, .european_aqi_so2:
            return .init(variable: .europeanAqiSulphurDioxide)
        case .us_aqi:
            return .init(variable: .usAqi)
        case .us_aqi_pm2_5:
            return .init(variable: .usAqiPm2p5)
        case .us_aqi_pm10:
            return .init(variable: .usAqiPm10)
        case .us_aqi_nitrogen_dioxide, .us_aqi_no2:
            return .init(variable: .usAqiNitrogenDioxide)
        case .us_aqi_ozone, .us_aqi_o3:
            return .init(variable: .usAqiOzone)
        case .us_aqi_sulphur_dioxide, .us_aqi_so2:
            return .init(variable: .usAqiSulphurDioxide)
        case .us_aqi_carbon_monoxide, .us_aqi_co:
            return .init(variable: .usAqiCarbonMonoxide)
        case .lightning_density:
            return .init(variable: .lightningDensity)
        case .sea_ice_thickness:
            return .init(variable: .seaIceThickness)
        case .sea_surface_temperature_spread:
            return .init(variable: .seaSurfaceTemperature, aggregation: .spread)
        case .wind_u_component_10m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 10)
        case .wind_v_component_10m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 10)
        case .cloud_cover_spread:
            return .init(variable: .cloudCover, aggregation: .spread)
        case .wind_u_component_100m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 100)
        case .wind_v_component_100m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 100)
        case .wind_u_component_200m_spread:
            return .init(variable: .windUComponent, aggregation: .spread, altitude: 200)
        case .wind_v_component_200m_spread:
            return .init(variable: .windVComponent, aggregation: .spread, altitude: 200)
        case .temperature_2m_max_spread:
            /// TODO this definition should just be `temperatureMax`
            return .init(variable: .temperatureMax6h, aggregation: .spread, altitude: 2)
        case .temperature_2m_min_spread:
            /// TODO this definition should just be `temperatureMin`
            return .init(variable: .temperatureMin6h, aggregation: .spread, altitude: 2)
        case .showers_spread:
            return .init(variable: .showers, aggregation: .spread)
        case .sunshine_duration_spread:
            return .init(variable: .sunshineDuration, aggregation: .spread)
        case .wave_direction_spread:
            return .init(variable: .waveDirection, aggregation: .spread)
        case .wave_height_spread:
            return .init(variable: .waveHeight, aggregation: .spread)
        case .wave_period_spread:
            return .init(variable: .wavePeriod, aggregation: .spread)
        case .wave_peak_period_spread:
            return .init(variable: .wavePeakPeriod, aggregation: .spread)
        case .shortwave_radiation_clear_sky_instant:
            return .init(variable: .shortwaveRadiationClearSkyInstant)
        case .sea_water_salinity:
            return .init(variable: .seaWaterSalinity)
        case .relative_humidity_2m_spread:
            return .init(variable: .relativeHumidity, aggregation: .spread, altitude: 2)
        case .apparent_temperature_spread:
            return .init(variable: .apparentTemperature, aggregation: .spread, altitude: 2)
        case .soil_temperature_0_to_10cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 0, depthTo: 10)
        case .soil_temperature_10_to_40cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 10, depthTo: 40)
        case .soil_temperature_40_to_100cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 40, depthTo: 100)
        case .soil_temperature_100_to_200cm_spread:
            return .init(variable: .soilTemperature, aggregation: .spread, depth: 100, depthTo: 200)
        case .soil_moisture_0_to_10cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 0, depthTo: 10)
        case .soil_moisture_10_to_40cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 10, depthTo: 40)
        case .soil_moisture_40_to_100cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 40, depthTo: 100)
        case .soil_moisture_100_to_200cm_spread:
            return .init(variable: .soilMoisture, aggregation: .spread, depth: 100, depthTo: 200)
        case .rain_spread:
            return .init(variable: .rain, aggregation: .spread)
        case .surface_pressure_spread:
            return .init(variable: .surfacePressure, aggregation: .spread)
        case .et0_fao_evapotranspiration_spread:
            return .init(variable: .et0FaoEvapotranspiration, aggregation: .spread)
        case .vapour_pressure_deficit_spread:
            return .init(variable: .vapourPressureDeficit, aggregation: .spread)
        case .visibility_spread:
            return .init(variable: .visibility, aggregation: .spread)
        case .surface_temperature_spread:
            return .init(variable: .surfaceTemperature, aggregation: .spread)
        case .uv_index_spread:
            return .init(variable: .uvIndex, aggregation: .spread)
        case .uv_index_clear_sky_spread:
            return .init(variable: .uvIndexClearSky, aggregation: .spread)
        case .wet_bulb_temperature_2m_spread:
            return .init(variable: .wetBulbTemperature, aggregation: .spread, altitude: 2)
        case .cape_spread:
            return .init(variable: .cape, aggregation: .spread)
        case .convective_inhibition_spread:
            return .init(variable: .convectiveInhibition, aggregation: .spread)
        case .freezing_level_height_spread:
            return .init(variable: .freezingLevelHeight, aggregation: .spread)
        case .snowfall_height_spread:
            return .init(variable: .snowfallHeight, aggregation: .spread)
        case .diffuse_radiation_spread:
            return .init(variable: .diffuseRadiation, aggregation: .spread)
        case .shortwave_radiation_instant_spread:
            return .init(variable: .shortwaveRadiationInstant, aggregation: .spread)
        case .direct_radiation_instant_spread:
            return .init(variable: .directRadiationInstant, aggregation: .spread)
        case .diffuse_radiation_instant_spread:
            return .init(variable: .diffuseRadiationInstant, aggregation: .spread)
        case .direct_normal_irradiance_spread:
            return .init(variable: .directNormalIrradiance, aggregation: .spread)
        case .direct_normal_irradiance_instant_spread:
            return .init(variable: .directNormalIrradianceInstant, aggregation: .spread)
        case .global_tilted_irradiance_spread:
            return .init(variable: .globalTiltedIrradiance, aggregation: .spread)
        case .global_tilted_irradiance_instant_spread:
            return .init(variable: .globalTiltedIrradianceInstant, aggregation: .spread)
        case .temperature_80m_spread:
            return .init(variable: .temperature, aggregation: .spread, altitude: 80)
        case .temperature_120m_spread:
            return .init(variable: .temperature, aggregation: .spread, altitude: 120)
        case .snow_depth_water_equivalent_spread:
            return .init(variable: .snowDepthWaterEquivalent, aggregation: .spread)
        case .total_column_water:
            return .init(variable: .totalColumnWater, previousDay: previousDay)
        case .air_density_2m:
            return .init(variable: .airDensity, altitude: 2)
        }
    }
}


extension ForecastPressureVariable: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        switch variable {
        case .temperature:
            return .init(variable: .temperature, pressureLevel: Int16(level))
        case .geopotential_height:
            return .init(variable: .geopotentialHeight, pressureLevel: Int16(level))
        case .relativehumidity, .relative_humidity:
            return .init(variable: .relativeHumidity, pressureLevel: Int16(level))
        case .windspeed, .wind_speed:
            return .init(variable: .windSpeed, pressureLevel: Int16(level))
        case .winddirection, .wind_direction:
            return .init(variable: .windDirection, pressureLevel: Int16(level))
        case .dewpoint, .dew_point:
            return .init(variable: .dewPoint, pressureLevel: Int16(level))
        case .cloudcover, .cloud_cover:
            return .init(variable: .cloudCover, pressureLevel: Int16(level))
        case .vertical_velocity:
            return .init(variable: .verticalVelocity, pressureLevel: Int16(level))
        case .wind_u_component:
            return .init(variable: .windUComponent, pressureLevel: Int16(level))
        case .wind_v_component:
            return .init(variable: .windVComponent, pressureLevel: Int16(level))
        }
    }
}

extension ForecastHeightVariable: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        switch variable {
        case .temperature:
            return .init(variable: .temperature, altitude: Int16(level))
        case .relativehumidity, .relative_humidity:
            return .init(variable: .relativeHumidity, altitude: Int16(level))
        case .windspeed, .wind_speed:
            return .init(variable: .windSpeed, altitude: Int16(level))
        case .winddirection, .wind_direction:
            return .init(variable: .windDirection, altitude: Int16(level))
        case .dewpoint, .dew_point:
            return .init(variable: .dewPoint, altitude: Int16(level))
        case .cloudcover, .cloud_cover:
            return .init(variable: .cloudCover, altitude: Int16(level))
        case .vertical_velocity:
            return .init(variable: .verticalVelocity, altitude: Int16(level))
        case .wind_u_component:
            return .init(variable: .windUComponent, altitude: Int16(level))
        case .wind_v_component:
            return .init(variable: .windVComponent, altitude: Int16(level))
        }
    }
}


extension ForecastVariableDaily: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        switch self {
        case .apparent_temperature_max:
            return .init(variable: .apparentTemperature, aggregation: .maximum, altitude: 2)
        case .apparent_temperature_mean:
            return .init(variable: .apparentTemperature, aggregation: .mean, altitude: 2)
        case .apparent_temperature_min:
            return .init(variable: .apparentTemperature, aggregation: .minimum, altitude: 2)
        case .cape_max:
            return .init(variable: .cape, aggregation: .maximum)
        case .cape_mean:
            return .init(variable: .cape, aggregation: .mean)
        case .cape_min:
            return .init(variable: .cape, aggregation: .minimum)
        case .cloudcover_max, .cloud_cover_max:
            return .init(variable: .cloudCover, aggregation: .maximum)
        case .cloudcover_mean, .cloud_cover_mean:
            return .init(variable: .cloudCover, aggregation: .mean)
        case .cloudcover_min, .cloud_cover_min:
            return .init(variable: .cloudCover, aggregation: .minimum)
        case .dewpoint_2m_max, .dew_point_2m_max:
            return .init(variable: .dewPoint, aggregation: .maximum, altitude: 2)
        case .dewpoint_2m_mean, .dew_point_2m_mean:
            return .init(variable: .dewPoint, aggregation: .mean, altitude: 2)
        case .dewpoint_2m_min, .dew_point_2m_min:
            return .init(variable: .dewPoint, aggregation: .minimum, altitude: 2)
        case .et0_fao_evapotranspiration:
            return .init(variable: .et0FaoEvapotranspiration)
        case .et0_fao_evapotranspiration_sum:
            return .init(variable: .et0FaoEvapotranspiration, aggregation: .sum)
        case .growing_degree_days_base_0_limit_50:
            return .init(variable: .growingDegreeDays)
        case .leaf_wetness_probability_mean:
            return .init(variable: .leafWetnessProbability, aggregation: .mean)
        case .precipitation_hours:
            return .init(variable: .precipitationHours)
        case .precipitation_probability_max:
            return .init(variable: .precipitationProbability, aggregation: .maximum)
        case .precipitation_probability_mean:
            return .init(variable: .precipitationProbability, aggregation: .mean)
        case .precipitation_probability_min:
            return .init(variable: .precipitationProbability, aggregation: .minimum)
        case .precipitation_sum:
            return .init(variable: .precipitation, aggregation: .sum)
        case .pressure_msl_max:
            return .init(variable: .pressureMsl, aggregation: .maximum)
        case .pressure_msl_mean:
            return .init(variable: .pressureMsl, aggregation: .mean)
        case .pressure_msl_min:
            return .init(variable: .pressureMsl, aggregation: .minimum)
        case .rain_sum:
            return .init(variable: .rain, aggregation: .sum)
        case .relative_humidity_2m_max:
            return .init(variable: .relativeHumidity, aggregation: .maximum, altitude: 2)
        case .relative_humidity_2m_mean:
            return .init(variable: .relativeHumidity, aggregation: .mean, altitude: 2)
        case .relative_humidity_2m_min:
            return .init(variable: .relativeHumidity, aggregation: .minimum, altitude: 2)
        case .shortwave_radiation_sum:
            return .init(variable: .shortwaveRadiation, aggregation: .sum)
        case .showers_sum:
            return .init(variable: .showers, aggregation: .sum)
        case .snowfall_sum:
            return .init(variable: .snowfall, aggregation: .sum)
        case .snowfall_water_equivalent_sum:
            return .init(variable: .snowfallWaterEquivalent, aggregation: .sum)
        case .soil_moisture_0_to_100cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 0, depthTo: 100)
        case .soil_moisture_0_to_10cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 0, depthTo: 10)
        case .soil_moisture_0_to_7cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 0, depthTo: 7)
        case .soil_moisture_28_to_100cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 28, depthTo: 100)
        case .soil_moisture_7_to_28cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 7, depthTo: 28)
        case .soil_moisture_index_0_to_100cm_mean:
            return .init(variable: .soilMoistureIndex, aggregation: .mean, depth: 0, depthTo: 100)
        case .soil_moisture_index_0_to_7cm_mean:
            return .init(variable: .soilMoistureIndex, aggregation: .mean, depth: 0, depthTo: 7)
        case .soil_moisture_index_100_to_255cm_mean:
            return .init(variable: .soilMoistureIndex, aggregation: .mean, depth: 100, depthTo: 255)
        case .soil_moisture_index_28_to_100cm_mean:
            return .init(variable: .soilMoistureIndex, aggregation: .mean, depth: 28, depthTo: 100)
        case .soil_moisture_index_7_to_28cm_mean:
            return .init(variable: .soilMoistureIndex, aggregation: .mean, depth: 7, depthTo: 28)
        case .soil_temperature_0_to_100cm_mean:
            return .init(variable: .soilTemperature, aggregation: .mean, depth: 0, depthTo: 100)
        case .soil_temperature_0_to_7cm_mean:
            return .init(variable: .soilTemperature, aggregation: .mean, depth: 0, depthTo: 7)
        case .soil_temperature_28_to_100cm_mean:
            return .init(variable: .soilTemperature, aggregation: .mean, depth: 28, depthTo: 100)
        case .soil_temperature_7_to_28cm_mean:
            return .init(variable: .soilTemperature, aggregation: .mean, depth: 7, depthTo: 28)
        case .sunrise:
            return .init(variable: .sunrise)
        case .sunset:
            return .init(variable: .sunset)
        case .moonrise:
            return .init(variable: .moonrise)
        case .moonset:
            return .init(variable: .moonset)
        case .moon_phase:
            return .init(variable: .moonPhase)
        case .surface_pressure_max:
            return .init(variable: .surfacePressure, aggregation: .maximum)
        case .surface_pressure_mean:
            return .init(variable: .surfacePressure, aggregation: .mean)
        case .surface_pressure_min:
            return .init(variable: .surfacePressure, aggregation: .minimum)
        case .temperature_2m_max:
            return .init(variable: .temperature, aggregation: .maximum, altitude: 2)
        case .temperature_2m_mean:
            return .init(variable: .temperature, aggregation: .mean, altitude: 2)
        case .temperature_2m_min:
            return .init(variable: .temperature, aggregation: .minimum, altitude: 2)
        case .updraft_max:
            return .init(variable: .updraft, aggregation: .maximum)
        case .uv_index_clear_sky_max:
            return .init(variable: .uvIndexClearSky, aggregation: .maximum)
        case .uv_index_max:
            return .init(variable: .uvIndex, aggregation: .maximum)
        case .vapor_pressure_deficit_max, .vapour_pressure_deficit_max:
            return .init(variable: .vapourPressureDeficit, aggregation: .maximum)
        case .visibility_max:
            return .init(variable: .visibility, aggregation: .maximum)
        case .visibility_mean:
            return .init(variable: .visibility, aggregation: .mean)
        case .visibility_min:
            return .init(variable: .visibility, aggregation: .minimum)
        case .weathercode, .weather_code:
            return .init(variable: .weatherCode)
        case .winddirection_10m_dominant, .wind_direction_10m_dominant:
            return .init(variable: .windDirection, aggregation: .dominant, altitude: 10)
        case .windgusts_10m_max, .wind_gusts_10m_max:
            return .init(variable: .windGusts, aggregation: .maximum, altitude: 10)
        case .windgusts_10m_mean, .wind_gusts_10m_mean:
            return .init(variable: .windGusts, aggregation: .mean, altitude: 10)
        case .windgusts_10m_min, .wind_gusts_10m_min:
            return .init(variable: .windGusts, aggregation: .minimum, altitude: 10)
        case .windspeed_10m_max, .wind_speed_10m_max:
            return .init(variable: .windSpeed, aggregation: .maximum, altitude: 10)
        case .windspeed_10m_mean, .wind_speed_10m_mean:
            return .init(variable: .windSpeed, aggregation: .mean, altitude: 10)
        case .windspeed_10m_min, .wind_speed_10m_min:
            return .init(variable: .windSpeed, aggregation: .minimum, altitude: 10)
        case .wet_bulb_temperature_2m_max:
            return .init(variable: .wetBulbTemperature, aggregation: .maximum, altitude: 2)
        case .wet_bulb_temperature_2m_mean:
            return .init(variable: .wetBulbTemperature, aggregation: .mean, altitude: 2)
        case .wet_bulb_temperature_2m_min:
            return .init(variable: .wetBulbTemperature, aggregation: .minimum, altitude: 2)
        case .daylight_duration:
            return .init(variable: .daylightDuration)
        case .sunshine_duration:
            return .init(variable: .sunshineDuration)
        case .snow_depth_min:
            return .init(variable: .snowDepth, aggregation: .minimum)
        case .snow_depth_mean:
            return .init(variable: .snowDepth, aggregation: .mean)
        case .snow_depth_max:
            return .init(variable: .snowDepth, aggregation: .maximum)
        case .river_discharge:
            return .init(variable: .riverDischarge)
        case .river_discharge_mean:
            return .init(variable: .riverDischarge, aggregation: .mean)
        case .river_discharge_min:
            return .init(variable: .riverDischarge, aggregation: .minimum)
        case .river_discharge_max:
            return .init(variable: .riverDischarge, aggregation: .maximum)
        case .river_discharge_median:
            return .init(variable: .riverDischarge, aggregation: .median)
        case .river_discharge_p25:
            return .init(variable: .riverDischarge, aggregation: .p25)
        case .river_discharge_p75:
            return .init(variable: .riverDischarge, aggregation: .p75)
        case .wave_height_max:
            return .init(variable: .waveHeight, aggregation: .maximum)
        case .wind_wave_height_max:
            return .init(variable: .windWaveHeight, aggregation: .maximum)
        case .swell_wave_height_max:
            return .init(variable: .swellWaveHeight, aggregation: .maximum)
        case .wave_direction_dominant:
            return .init(variable: .waveDirection, aggregation: .dominant)
        case .wind_wave_direction_dominant:
            return .init(variable: .windWaveDirection, aggregation: .dominant)
        case .swell_wave_direction_dominant:
            return .init(variable: .swellWaveDirection, aggregation: .dominant)
        case .wave_period_max:
            return .init(variable: .wavePeriod, aggregation: .maximum)
        case .wind_wave_period_max:
            return .init(variable: .windWavePeriod, aggregation: .maximum)
        case .wind_wave_peak_period_max:
            return .init(variable: .windWavePeakPeriod, aggregation: .maximum)
        case .swell_wave_period_max:
            return .init(variable: .swellWavePeriod, aggregation: .maximum)
        case .swell_wave_peak_period_max:
            return .init(variable: .swellWavePeakPeriod, aggregation: .maximum)
        case .wind_direction_100m_dominant:
            return .init(variable: .windDirection, aggregation: .dominant, altitude: 100)
        case .wind_direction_200m_dominant:
            return .init(variable: .windDirection, aggregation: .dominant, altitude: 200)
        case .wind_speed_100m_max:
            return .init(variable: .windSpeed, aggregation: .maximum, altitude: 100)
        case .wind_speed_100m_mean:
            return .init(variable: .windSpeed, aggregation: .mean, altitude: 100)
        case .wind_speed_100m_min:
            return .init(variable: .windSpeed, aggregation: .minimum, altitude: 100)
        case .wind_speed_200m_max:
            return .init(variable: .windSpeed, aggregation: .maximum, altitude: 200)
        case .wind_speed_200m_mean:
            return .init(variable: .windSpeed, aggregation: .mean, altitude: 200)
        case .wind_speed_200m_min:
            return .init(variable: .windSpeed, aggregation: .minimum, altitude: 200)
        case .sea_surface_temperature_min:
            return .init(variable: .seaSurfaceTemperature, aggregation: .minimum)
        case .sea_surface_temperature_max:
            return .init(variable: .seaSurfaceTemperature, aggregation: .maximum)
        case .sea_surface_temperature_mean:
            return .init(variable: .seaSurfaceTemperature, aggregation: .mean)
        case .soil_temperature_100_to_255cm_mean:
            return .init(variable: .soilTemperature, aggregation: .mean, depth: 100, depthTo: 255)
        case .soil_moisture_100_to_255cm_mean:
            return .init(variable: .soilMoisture, aggregation: .mean, depth: 100, depthTo: 255)
        }
    }
}

extension MultiDomains {
    var flatBufferModel: openmeteo_sdk_Model {
        switch self {
        case .best_match:
            return .bestMatch
        case .ncep_rrfs_seamless:
            return .ncepRrfsSeamless
        case .ncep_rrfs_conus:
            return .ncepRrfsConus
        case .ncep_rrfs_conus_15min:
            return .ncepRrfsConus15min
        case .ncep_rrfs_conus_ensemble:
            return .ncepRrfsConusEnsemble
        case .ncep_rrfs_north_america:
            return .ncepRrfsNorthAmerica
        case .gfs_seamless, .ncep_seamless, .ncep_gfs_seamless:
            return .gfsSeamless
        case .gfs_mix, .gfs_global, .ncep_gfs_global:
            return .gfsGlobal
        case .gfs_hrrr, .ncep_hrrr_conus, .ncep_hrrr_conus_15min:
            return .gfsHrrr
        case .meteofrance_seamless:
            return .meteofranceSeamless
        case .meteofrance_mix:
            return .meteofranceSeamless
        case .meteofrance_arpege_world:
            return .meteofranceArpegeWorld
        case .meteofrance_arpege_europe:
            return .meteofranceArpegeEurope
        case .meteofrance_arome_france:
            return .meteofranceAromeFrance
        case .meteofrance_arome_france_hd:
            return .meteofranceAromeFranceHd
        case .jma_seamless, .jma_mix:
            return .jmaSeamless
        case .jma_msm, .jma_msm_upper_level:
            return .jmaMsm
        case .jms_gsm, .jma_gsm:
            return .jmaGsm
        case .gem_seamless, .cmc_gem_seamless:
            return .gemSeamless
        case .gem_global, .cmc_gem_gdps:
            return .gemGlobal
        case .gem_regional, .cmc_gem_rdps:
            return .gemRegional
        case .gem_hrdps_continental, .cmc_gem_hrdps:
            return .gemHrdpsContinental
        case .gem_hrdps_west, .cmc_gem_hrdps_west:
            return .gemHrdpsWest
        case .icon_mix, .icon_seamless, .dwd_icon_seamless:
            return .iconSeamless
        case .icon_global, .dwd_icon_global, .dwd_icon:
            return .iconGlobal
        case .dwd_aicon_global_native:
            return .dwdAiconGlobalNative
        case .dwd_icon_global_native, .dwd_icon_global_native_model_level:
            return .dwdIconGlobalNative
        case .icon_eu, .dwd_icon_eu:
            return .iconEu
        case .dwd_icon_eu_native, .dwd_icon_eu_native_model_level:
            return .dwdIconEuNative
        case .dwd_icon_global_eps_native:
            return .dwdIconGlobalEpsNative
        case .dwd_icon_eu_eps_native:
            return .dwdIconEuEpsNative
        case .dwd_icon_d2_eps_native:
            return .dwdIconD2EpsNative
        case .icon_d2, .dwd_icon_d2, .dwd_icon_d2_15min:
            return .iconD2
        case .dwd_icon_d2_ruc_native, .dwd_icon_d2_ruc_native_15min, .dwd_icon_d2_ruc_native_model_level:
            return .dwdIconD2RucNative
        case .dwd_icon_d2_native, .dwd_icon_d2_native_15min, .dwd_icon_d2_native_model_level:
            return .dwdIconD2Native
        case .ecmwf_ifs04:
            return .ecmwfIfs04
        case .metno_nordic:
            return .metnoNordic
        case .geosphere_arome_austria:
            return .geosphereAromeAustria
        case .geosphere_claef_austria:
            return .geosphereClaefAustria
        case .chmi_aladin_cz_1km:
            return .chmiAladinCz1km
        case .chmi_aladin_central_europe_2km:
            return .chmiAladinCentralEurope2km
        case .chmi_aladin_seamless:
            return .chmiAladinSeamless
        case .era5_seamless, .copernicus_era5_seamless:
            return .era5Seamless
        case .era5, .copernicus_era5:
            return .era5
        case .cerra, .copernicus_cerra:
            return .cerra
        case .era5_land, .copernicus_era5_land:
            return .era5Land
        case .ecmwf_ifs:
            return .ecmwfIfs
        case .meteofrance_arpege_seamless:
            return .meteofranceArpegeSeamless
        case .meteofrance_arome_seamless:
            return .meteofranceAromeSeamless
        case .arpege_seamless:
            return .meteofranceArpegeSeamless
        case .arpege_world, .meteofrance_arpege_world025:
            return .meteofranceArpegeEurope
        case .arpege_europe:
            return .meteofranceArpegeEurope
        case .arome_seamless:
            return .meteofranceAromeSeamless
        case .arome_france, .meteofrance_arome_france0025:
            return .meteofranceAromeFrance
        case .arome_france_hd:
            return .meteofranceAromeFranceHd
        case .archive_best_match:
            return .bestMatch
        case .cma_grapes_global:
            return .cmaGrapesGlobal
        case .bom_access_global:
            return .bomAccessGlobal
        case .arpae_cosmo_seamless:
            return .arpaeCosmoSeamless
        case .arpae_cosmo_2i:
            return .arpaeCosmo2i
        case .arpae_cosmo_2i_ruc:
            return .arpaeCosmo2iRuc
        case .arpae_cosmo_5m:
            return .arpaeCosmo5m
        case .ecmwf_ifs01, .ecmwf_ifs01_ensemble:
            // TODO: add to sdk — use an IFS 0.1° model identifier.
            return .ecmwfIfs025
        case .ecmwf_ifs01_ensemble_mean:
            // TODO: add to sdk — use an IFS 0.1° ensemble mean identifier.
            return .ecmwfIfs025EnsembleMean
        case .ecmwf_ifs025:
            return .ecmwfIfs025
        case .ecmwf_aifs025:
            return .ecmwfAifs025
        case .ecmwf_ifs_europe_ensemble:
            return .ecmwfIfsEuropeEnsemble
        case .ecmwf_ifs_europe_ensemble_mean:
            return .ecmwfIfsEuropeEnsembleMean
        case .ecmwf_aifs_europe_ensemble:
            return .ecmwfAifsEuropeEnsemble
        case .ecmwf_aifs_europe_ensemble_mean:
            return .ecmwfAifsEuropeEnsembleMean
        case .gfs_graphcast025, .ncep_gfs_graphcast025:
            return .gfsGraphcast025
        case .gfs025, .ncep_gfs025:
            return .gfs025
        case .gfs013, .ncep_gfs013:
            return .gfs013
        case .knmi_harmonie_arome_europe:
            return .knmiHarmonieAromeEurope
        case .knmi_harmonie_arome_netherlands:
            return .knmiHarmonieAromeNetherlands
        case .dmi_harmonie_arome_europe:
            return .dmiHarmonieAromeEurope
        case .knmi_seamless:
            return .knmiSeamless
        case .dmi_seamless:
            return .dmiSeamless
        case .metno_seamless:
            return .metnoSeamless
        case .ecmwf_ifs_analysis_long_window:
            return .ecmwfIfsAnalysisLongWindow
        case .ecmwf_ifs_analysis:
            return .ecmwfIfsAnalysis
        case .ecmwf_ifs_long_window:
            return .ecmwfIfsLongWindow
        case .era5_ensemble, .copernicus_era5_ensemble:
            return .era5Ensemble
        case .ukmo_seamless:
            return .ukmoSeamless
        case .ukmo_global_deterministic_10km:
            return .ukmoGlobalDeterministic10km
        case .ukmo_uk_deterministic_2km:
            return .ukmoUkDeterministic2km
        case .ncep_nbm_conus:
            return .ncepNbmConus
        case .ecmwf_aifs025_single:
            return .ecmwfAifs025Single
        case .eumetsat_sarah3:
            return .eumetsatSarah3
        case .jma_jaxa_himawari:
            return .jmaJaxaHimawari
        case .eumetsat_lsa_saf_msg:
            return .eumetsatLsaSafMsg
        case .eumetsat_lsa_saf_iodc:
            return .eumetsatLsaSafIodc
        case .satellite_radiation_seamless:
            return .satelliteRadiationSeamless
        case .kma_seamless:
            return .kmaSeamless
        case .kma_gdps:
            return .kmaGdps
        case .kma_ldps:
            return .kmaLdps
        case .italia_meteo_arpae_icon_2i:
            return .italiaMeteoArpaeIcon2i
        case .meteofrance_arome_france_hd_15min:
            return .meteofranceAromeFranceHd15min
        case .meteofrance_arome_france_15min:
            return .meteofranceAromeFrance15min
        case .meteoswiss_icon_ch1:
            return .meteoswissIconCh1
        case .meteoswiss_icon_ch2:
            return .meteoswissIconCh2
        case .meteoswiss_icon_seamless:
            return .meteoswissIconSeamless
        case .ncep_nam_conus:
            return .ncepNamConus
        case .icon_seamless_eps, .dwd_icon_seamless_eps:
            return .iconSeamless
        case .icon_global_eps, .dwd_icon_global_eps:
            return .iconGlobal
        case .icon_eu_eps, .dwd_icon_eu_eps:
            return .iconEu
        case .icon_d2_eps, .dwd_icon_d2_eps:
            return .iconD2
        case .ecmwf_ifs025_ensemble:
            return .ecmwfIfs025
        case .gem_global_ensemble, .cmc_gem_geps:
            return .gemGlobal
        case .ncep_gefs_seamless:
            return .gfsSeamless
        case .ncep_gefs025:
            return .gfs025
        case .ncep_gefs05, .gfs05:
            return .gfs05
        case .bom_access_global_ensemble:
            return .bomAccessGlobalEnsemble
        case .google_weathernext2_ensemble:
            return .googleWeathernext2Ensemble
        case .ukmo_global_ensemble_20km:
            return .ukmoGlobalEnsemble20km
        case .ukmo_uk_ensemble_2km:
            return .ukmoUkEnsemble2km
        case .ecmwf_aifs025_ensemble:
            return .ecmwfAifs025
        case .meteoswiss_icon_ch1_ensemble:
            return .meteoswissIconCh1Ensemble
        case .meteoswiss_icon_ch2_ensemble:
            return .meteoswissIconCh2Ensemble
        case .jma_jaxa_mtg_fci:
            return .jmaJaxaMtgFci
        case .ecmwf_seasonal_seamless, .ecmwf_seasonal_ensemble_mean_seamless:
            return .ecmwfSeasonalSeamless
        case .ecmwf_seas5, .ecmwf_seas5_ensemble_mean:
            return .ecmwfSeas5
        case .ecmwf_ec46, .ecmwf_ec46_ensemble_mean:
            return .ecmwfEc46
        case .marine_best_match:
            return .bestMatch
        case .gwam, .dwd_gwam:
            return .gwam
        case .ewam, .dwd_ewam:
            return .ewam
        case .era5_ocean:
            return .era5Ocean
        // TODO: add WAM 0.1° model identifiers to the SDK.
        case .ecmwf_wam01, .ecmwf_wam025:
            return .ecmwfWam025
        case .ecmwf_wam01_ensemble, .ecmwf_wam025_ensemble:
            return .ecmwfWam025Ensemble
        case .meteofrance_wave:
            return .meteofranceWave
        case .meteofrance_currents:
            return .meteofranceCurrents
        case .ncep_gfswave025:
            return .ncepGfswave025
        case .ncep_gfswave016:
            return .ncepGfswave016
        case .ncep_gefswave025:
            return .ncepGefswave025
        case .air_quality_best_match:
            return .bestMatch
        case .cams_global:
            return .camsGlobal
        case .cams_europe:
            return .camsEurope
        case .CMCC_CM2_VHR4:
            return .cmccCm2Vhr4
        case .FGOALS_f3_H:
            return .fgoalsF3H
        case .HiRAM_SIT_HR:
            return .hiramSitHr
        case .MRI_AGCM3_2_S:
            return .mriAgcm32S
        case .EC_Earth3P_HR:
            return .ecEarth3pHr
        case .MPI_ESM1_2_XR:
            return .mpiEsm12Xr
        case .NICAM16_8S:
            return .nicam168s
        case .flood_best_match:
            return .bestMatch
        case .seamless_v3:
            return .glofasSeamlessV3
        case .forecast_v3:
            return .glofasForecastV3
        case .consolidated_v3:
            return .glofasConsolidatedV3
        case .seamless_v4:
            return .glofasSeamlessV4
        case .forecast_v4:
            return .glofasForecastV4
        case .consolidated_v4:
            return .glofasConsolidatedV4
        case .ecmwf_wam:
            return .ecmwfWam
        case .ncep_aigfs025:
            return .ncepAigfs025
        case .ncep_aigefs025:
            return .ncepAigefs025
        case .ncep_hgefs025_ensemble_mean:
            return .ncepHgefs025EnsembleMean
        case .ncep_aigefs025_ensemble_mean:
            return .ncepAigefs025
        case .noaa_goes19:
            // The SDK has not assigned a GOES-19 model identifier yet.
            return .undefined
        case .dwd_sis_europe_africa_v4:
            return .dwdSisEuropeAfricaV4
        case .dwd_icon_eps_ensemble_mean_seamless:
            return .dwdIconEpsEnsembleMeanSeamless
        case .dwd_icon_eps_ensemble_mean:
            return .dwdIconEpsEnsembleMean
        case .dwd_icon_eu_eps_ensemble_mean:
            return .dwdIconEuEpsEnsembleMean
        case .dwd_icon_d2_eps_ensemble_mean:
            return .dwdIconD2EpsEnsembleMean
        case .ecmwf_ifs025_ensemble_mean:
            return .ecmwfIfs025EnsembleMean
        case .ecmwf_aifs025_ensemble_mean:
            return .ecmwfAifs025EnsembleMean
        case .ncep_gefs025_ensemble_mean:
            return .ncepGefs025EnsembleMean
        case .ncep_gefs05_ensemble_mean:
            return .ncepGefs05EnsembleMean
        case .ncep_gefs_ensemble_mean_seamless:
            return .ncepGefsEnsembleMeanSeamless
        case .cmc_gem_geps_ensemble_mean:
            return .cmcGemGepsEnsembleMean
        case .bom_access_global_ensemble_mean:
            return .bomAccessGlobalEnsembleMean
        case .google_weathernext3_ensemble_mean:
            return .googleWeathernext3EnsembleMean
        case .google_weathernext2_ensemble_mean:
            return .googleWeathernext2EnsembleMean
        case .ukmo_global_ensemble_mean_20km:
            return .ukmoGlobalEnsembleMean20km
        case .ukmo_uk_ensemble_mean_2km:
            return .ukmoUkEnsembleMean2km
        case .meteoswiss_icon_ch1_ensemble_mean:
            return .meteoswissIconCh1EnsembleMean
        case .meteoswiss_icon_ch2_ensemble_mean:
            return .meteoswissIconCh2EnsembleMean
        case .ecmwf_wam01_ensemble_mean, .ecmwf_wam025_ensemble_mean:
            return .ecmwfWam025EnsembleMean
        case .ncep_gefswave025_ensemble_mean:
            return .ncepGefswave025EnsembleMean
        case .geosphere_seamless:
            return .geosphereSeamless
        }
    }
}
