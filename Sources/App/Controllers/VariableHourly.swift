import Foundation

/// Define all available surface weather variables
enum ForecastSurfaceVariable: String, GenericVariableMixable {
    /// Maps to `temperature_2m`. Used for compatibility with `current_weather` block
    case temperature
    /// Maps to `windspeed_10m`. Used for compatibility with `current_weather` block
    case windspeed
    /// Maps to `winddirection_10m`. Used for compatibility with `current_weather` block
    case winddirection

    // Additional native RRFS surface fields. Soil depths are point levels in centimetres.
    case categorical_freezing_rain
    case soil_moisture_0cm
    case soil_moisture_100cm
    case soil_moisture_10cm
    case soil_moisture_160cm
    case soil_moisture_1cm
    case soil_moisture_300cm
    case soil_moisture_30cm
    case soil_moisture_4cm
    case soil_moisture_60cm
    case soil_temperature_100cm
    case soil_temperature_10cm
    case soil_temperature_160cm
    case soil_temperature_1cm
    case soil_temperature_300cm
    case soil_temperature_30cm
    case soil_temperature_4cm
    case soil_temperature_60cm
    case temperature_160m
    case temperature_30m
    case temperature_320m
    case wind_direction_320m
    case wind_speed_320m

    case wet_bulb_temperature_2m
    case apparent_temperature
    case cape
    case cloudcover
    case cloudcover_high
    case cloudcover_low
    case cloudcover_mid
    case cloud_cover
    case cloud_cover_high
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_2m
    /// Lowest detected cloud base, including scattered clouds, in metres above ground.
    case cloud_base
    /// Lowest broken/overcast cloud base (ceiling diagnostic), in metres above ground.
    case cloud_ceiling
    /// Upper cloud boundary in metres above ground, not the ceiling/base.
    case cloud_top
    case convective_cloud_base
    case convective_cloud_top
    case dewpoint_2m
    case dew_point_2m
    case diffuse_radiation
    case diffuse_radiation_instant
    case direct_normal_irradiance
    case direct_normal_irradiance_instant
    case direct_radiation
    case direct_radiation_instant
    case et0_fao_evapotranspiration
    case evapotranspiration
    case freezinglevel_height
    case freezing_level_height
    case growing_degree_days_base_0_limit_50
    case is_day
    case latent_heatflux
    case latent_heat_flux
    case lifted_index
    case convective_inhibition
    case leaf_wetness_probability
    case lightning_potential
    case mass_density_8m
    case precipitation
    case freezing_rain
    case precipitation_probability
    case precipitation_type
    case pressure_msl
    case rain
    case relativehumidity_2m
    case relative_humidity_2m
    case runoff
    case sensible_heatflux
    case sensible_heat_flux
    case shortwave_radiation
    case shortwave_radiation_instant
    case shortwave_radiation_clear_sky_instant
    case showers
    case skin_temperature
    case snow_density
    case snow_depth
    case snow_depth_water_equivalent
    case snow_height
    case hail
    case snowfall
    case snowfall_water_equivalent
    case sunshine_duration
    case soil_moisture_0_1cm
    case soil_moisture_0_to_1cm
    case soil_moisture_0_to_100cm
    case soil_moisture_0_to_10cm
    case soil_moisture_0_to_7cm
    case soil_moisture_100_to_200cm
    case soil_moisture_100_to_255cm
    case soil_moisture_10_to_40cm
    case soil_moisture_1_3cm
    case soil_moisture_1_to_3cm
    case soil_moisture_27_81cm
    case soil_moisture_27_to_81cm
    case soil_moisture_28_to_100cm
    case soil_moisture_3_9cm
    case soil_moisture_3_to_9cm
    case soil_moisture_40_to_100cm
    case soil_moisture_7_to_28cm
    case soil_moisture_9_27cm
    case soil_moisture_9_to_27cm
    case soil_moisture_81_to_243cm
    case soil_moisture_243_to_729cm
    case soil_moisture_729_to_2187cm
    case soil_moisture_index_0_to_100cm
    case soil_moisture_index_0_to_7cm
    case soil_moisture_index_100_to_255cm
    case soil_moisture_index_28_to_100cm
    case soil_moisture_index_7_to_28cm
    case soil_temperature_0_to_100cm
    case soil_temperature_0_to_10cm
    case soil_temperature_0_to_7cm
    case soil_temperature_0cm
    case soil_temperature_100_to_200cm
    case soil_temperature_100_to_255cm
    case soil_temperature_10_to_40cm
    case soil_temperature_18cm
    case soil_temperature_28_to_100cm
    case soil_temperature_40_to_100cm
    case soil_temperature_54cm
    case soil_temperature_6cm
    case soil_temperature_7_to_28cm
    case soil_temperature_162cm
    case soil_temperature_486cm
    case soil_temperature_1458cm
    case surface_air_pressure
    case air_density_2m
    case snowfall_height
    case surface_pressure
    case surface_temperature
    case temperature_100m
    case temperature_120m
    case temperature_150m
    case temperature_180m
    case temperature_2m
    case temperature_20m
    case temperature_200m
    case temperature_50m
    case temperature_40m
    case temperature_80m
    case temperature_2m_max
    case temperature_2m_min
    case terrestrial_radiation
    case terrestrial_radiation_instant
    case total_column_integrated_water_vapour
    case total_column_water
    case updraft
    case uv_index
    case uv_index_clear_sky
    case vapor_pressure_deficit
    case vapour_pressure_deficit
    /// Instantaneous column-maximum simulated radar reflectivity, in dBZ.
    case radar_reflectivity
    case visibility
    case weathercode
    case weather_code
    case winddirection_100m
    case winddirection_10m
    case winddirection_120m
    case winddirection_150m
    case winddirection_180m
    case winddirection_200m
    case winddirection_20m
    case winddirection_40m
    case winddirection_50m
    case winddirection_80m
    case windgusts_10m
    case windspeed_100m
    case windspeed_10m
    case windspeed_120m
    case windspeed_150m
    case windspeed_180m
    case windspeed_200m
    case windspeed_20m
    case windspeed_40m
    case windspeed_50m
    case windspeed_80m
    case wind_direction_250m
    case wind_direction_300m
    case wind_direction_350m
    case wind_direction_450m
    case wind_direction_100m
    case wind_direction_10m
    case wind_direction_120m
    case wind_direction_140m
    case wind_direction_150m
    case wind_direction_160m
    case wind_direction_180m
    case wind_direction_200m
    case wind_direction_20m
    case wind_direction_40m
    case wind_direction_30m
    case wind_direction_50m
    case wind_direction_80m
    case wind_direction_70m
    case wind_gusts_10m
    case wind_speed_250m
    case wind_speed_300m
    case wind_speed_350m
    case wind_speed_450m
    case wind_speed_100m
    case wind_speed_10m
    case wind_speed_120m
    case wind_speed_140m
    case wind_speed_150m
    case wind_speed_160m
    case wind_speed_180m
    case wind_speed_200m
    case wind_speed_20m
    case wind_speed_40m
    case wind_speed_30m
    case wind_speed_50m
    case wind_speed_70m
    case wind_speed_80m
    case soil_temperature_10_to_35cm
    case soil_temperature_35_to_100cm
    case soil_temperature_100_to_300cm
    case soil_moisture_10_to_35cm
    case soil_moisture_35_to_100cm
    case soil_moisture_100_to_300cm
    case shortwave_radiation_clear_sky
    case global_tilted_irradiance
    case global_tilted_irradiance_instant
    case boundary_layer_height
    case thunderstorm_probability
    case rain_probability
    case freezing_rain_probability
    case ice_pellets_probability
    case snowfall_probability
    case albedo
    case k_index
    case roughness_length
    case potential_evapotranspiration

    // Native ensemble percentiles
    case cloud_cover_p10
    case cloud_cover_p25
    case cloud_cover_p50
    case cloud_cover_p75
    case cloud_cover_p90
    case cloud_cover_high_p10
    case cloud_cover_high_p25
    case cloud_cover_high_p50
    case cloud_cover_high_p75
    case cloud_cover_high_p90
    case cloud_cover_low_p10
    case cloud_cover_low_p25
    case cloud_cover_low_p50
    case cloud_cover_low_p75
    case cloud_cover_low_p90
    case cloud_cover_mid_p10
    case cloud_cover_mid_p25
    case cloud_cover_mid_p50
    case cloud_cover_mid_p75
    case cloud_cover_mid_p90
    case direct_radiation_p10
    case direct_radiation_p25
    case direct_radiation_p50
    case direct_radiation_p75
    case direct_radiation_p90
    case precipitation_p10
    case precipitation_p25
    case precipitation_p50
    case precipitation_p75
    case precipitation_p90
    case pressure_msl_p10
    case pressure_msl_p25
    case pressure_msl_p50
    case pressure_msl_p75
    case pressure_msl_p90
    case sea_surface_temperature_p10
    case sea_surface_temperature_p25
    case sea_surface_temperature_p50
    case sea_surface_temperature_p75
    case sea_surface_temperature_p90
    case shortwave_radiation_p10
    case shortwave_radiation_p25
    case shortwave_radiation_p50
    case shortwave_radiation_p75
    case shortwave_radiation_p90
    case wind_speed_100m_p10
    case wind_speed_100m_p25
    case wind_speed_100m_p50
    case wind_speed_100m_p75
    case wind_speed_100m_p90
    case wind_speed_10m_p10
    case wind_speed_10m_p25
    case wind_speed_10m_p50
    case wind_speed_10m_p75
    case wind_speed_10m_p90
    case dew_point_2m_p10
    case dew_point_2m_p25
    case dew_point_2m_p50
    case dew_point_2m_p75
    case dew_point_2m_p90
    case temperature_2m_p10
    case temperature_2m_p25
    case temperature_2m_p50
    case temperature_2m_p75
    case temperature_2m_p90

    case wind_speed_10m_spread
    case wind_speed_40m_spread
    case wind_speed_80m_spread
    case wind_speed_100m_spread
    case wind_speed_120m_spread
    case wind_speed_200m_spread
    case wind_direction_10m_spread
    case wind_direction_40m_spread
    case wind_direction_80m_spread
    case wind_direction_100m_spread
    case wind_direction_120m_spread
    case wind_direction_200m_spread
    case snowfall_spread
    case temperature_2m_spread
    case temperature_80m_spread
    case temperature_120m_spread
    case wind_gusts_10m_spread
    case dew_point_2m_spread
    case relative_humidity_2m_spread
    case apparent_temperature_spread
    case cloud_cover_low_spread
    case cloud_cover_mid_spread
    case cloud_cover_high_spread
    case pressure_msl_spread
    case snowfall_water_equivalent_spread
    case snow_depth_spread
    case snow_depth_water_equivalent_spread
    case soil_temperature_0_to_7cm_spread
    case soil_temperature_0_to_10cm_spread
    case soil_temperature_10_to_40cm_spread
    case soil_temperature_40_to_100cm_spread
    case soil_temperature_100_to_200cm_spread
    case soil_temperature_7_to_28cm_spread
    case soil_temperature_28_to_100cm_spread
    case soil_temperature_100_to_255cm_spread
    case soil_moisture_0_to_7cm_spread
    case soil_moisture_0_to_10cm_spread
    case soil_moisture_10_to_40cm_spread
    case soil_moisture_40_to_100cm_spread
    case soil_moisture_100_to_200cm_spread
    case soil_moisture_7_to_28cm_spread
    case soil_moisture_28_to_100cm_spread
    case soil_moisture_100_to_255cm_spread
    case shortwave_radiation_spread
    case precipitation_spread
    case direct_radiation_spread
    case boundary_layer_height_spread
    case sea_surface_temperature_spread
    case wind_u_component_10m_spread
    case wind_v_component_10m_spread
    case cloud_cover_spread
    case wind_u_component_100m_spread
    case wind_v_component_100m_spread
    case wind_u_component_200m_spread
    case wind_v_component_200m_spread
    case temperature_2m_max_spread
    case temperature_2m_min_spread
    case showers_spread
    case sunshine_duration_spread
    case wave_direction_spread
    case wave_height_spread
    case wave_period_spread
    case wave_peak_period_spread
    case rain_spread
    case surface_pressure_spread
    case et0_fao_evapotranspiration_spread
    case vapour_pressure_deficit_spread
    case visibility_spread
    case surface_temperature_spread
    case uv_index_spread
    case uv_index_clear_sky_spread
    case wet_bulb_temperature_2m_spread
    case cape_spread
    case convective_inhibition_spread
    case freezing_level_height_spread
    case snowfall_height_spread
    case diffuse_radiation_spread
    case shortwave_radiation_instant_spread
    case direct_radiation_instant_spread
    case diffuse_radiation_instant_spread
    case direct_normal_irradiance_spread
    case direct_normal_irradiance_instant_spread
    case global_tilted_irradiance_spread
    case global_tilted_irradiance_instant_spread
    
    case sea_surface_temperature
    case sea_water_salinity
    
    case wind_u_component_10m
    case wind_v_component_10m
    case wind_u_component_100m
    case wind_v_component_100m
    /*case wind_u_component_200m
    case wind_v_component_200m
    case wind_u_component_70m
    case wind_v_component_70m
    case wind_u_component_170m
    case wind_v_component_170m*/
    
    case pm10
    case pm2_5
    case dust
    case aerosol_optical_depth
    case carbon_monoxide
    case carbon_dioxide
    case nitrogen_dioxide
    case ammonia
    case ozone
    case sulphur_dioxide
    case methane
    case alder_pollen
    case birch_pollen
    case grass_pollen
    case mugwort_pollen
    case olive_pollen
    case ragweed_pollen

    case formaldehyde
    case glyoxal
    case non_methane_volatile_organic_compounds
    case pm10_wildfires
    case peroxyacyl_nitrates
    case secondary_inorganic_aerosol
    case residential_elementary_carbon
    case total_elementary_carbon
    case pm2_5_total_organic_matter
    case sea_salt_aerosol
    case nitrogen_monoxide
    
    case european_aqi
    case european_aqi_pm2_5
    case european_aqi_pm10
    case european_aqi_no2
    case european_aqi_o3
    case european_aqi_so2
    case european_aqi_nitrogen_dioxide
    case european_aqi_ozone
    case european_aqi_sulphur_dioxide

    case us_aqi
    case us_aqi_pm2_5
    case us_aqi_pm10
    case us_aqi_no2
    case us_aqi_o3
    case us_aqi_so2
    case us_aqi_co
    case us_aqi_nitrogen_dioxide
    case us_aqi_ozone
    case us_aqi_sulphur_dioxide
    case us_aqi_carbon_monoxide
    
    case wave_direction
    case wave_height
    case wave_height_10_to_12s
    case wave_height_12_to_14s
    case wave_height_14_to_17s
    case wave_height_17_to_21s
    case wave_height_21_to_25s
    case wave_height_25_to_30s
    case wave_drag_coefficient
    case wave_period
    case wave_peak_period
    case wind_wave_height
    case wind_wave_period
    case wind_wave_peak_period
    case wind_wave_direction
    case swell_wave_height
    case swell_wave_period
    case swell_wave_peak_period
    case swell_wave_direction
    case secondary_swell_wave_height
    case secondary_swell_wave_period
    case secondary_swell_wave_direction
    case tertiary_swell_wave_height
    case tertiary_swell_wave_period
    case tertiary_swell_wave_direction
    case ocean_current_velocity
    case ocean_current_direction
    case sea_level_height_msl
    case invert_barometer_height
    case lightning_density
    case sea_ice_thickness


    /// Some variables are kept for backwards compatibility
    var remapped: Self {
        switch self {
        case .temperature:
            return .temperature_2m
        case .windspeed:
            return .wind_speed_10m
        case .winddirection:
            return .wind_direction_10m
        case .weathercode:
            return .weather_code
        case .surface_air_pressure:
            return .surface_pressure
        case .snow_height:
            return .snow_depth
        case .sensible_heatflux:
            return .sensible_heat_flux
        case .latent_heatflux:
            return .latent_heat_flux
        case .soil_moisture_0_1cm:
            return .soil_moisture_0_to_1cm
        case .soil_moisture_1_3cm:
            return .soil_moisture_1_to_3cm
        case .soil_moisture_3_9cm:
            return .soil_moisture_3_to_9cm
        case .soil_moisture_9_27cm:
            return .soil_moisture_9_to_27cm
        case .soil_moisture_27_81cm:
            return .soil_moisture_27_to_81cm
        default:
            return self
        }
    }
}

/// Available pressure level variables
enum ForecastPressureVariableType: String, GenericVariableMixable {
    case temperature
    case geopotential_height
    case relativehumidity
    case relative_humidity
    case windspeed
    case wind_speed
    case winddirection
    case wind_direction
    case wind_u_component
    case wind_v_component
    case dewpoint
    case dew_point
    case cloudcover
    case cloud_cover
    case vertical_velocity

    /// Normalize compatibility aliases after first giving readers a chance to serve the exact requested name.
    var remapped: Self {
        switch self {
        case .relativehumidity:
            return .relative_humidity
        case .windspeed:
            return .wind_speed
        case .winddirection:
            return .wind_direction
        case .dewpoint:
            return .dew_point
        case .cloudcover:
            return .cloud_cover
        default:
            return self
        }
    }
}

struct ForecastPressureVariable: PressureVariableRespresentable, GenericVariableMixable {
    let variable: ForecastPressureVariableType
    let level: Int
}

/// Available pressure level variables
enum ForecastHeightVariableType: String, GenericVariableMixable {
    case temperature
    case relativehumidity
    case relative_humidity
    case windspeed
    case wind_speed
    case winddirection
    case wind_direction
    case wind_u_component
    case wind_v_component
    case dewpoint
    case dew_point
    case cloudcover
    case cloud_cover
    case vertical_velocity
}

struct ForecastHeightVariable: HeightVariableRespresentable, GenericVariableMixable {
    let variable: ForecastHeightVariableType
    let level: Int
}

typealias ForecastVariable = SurfacePressureAndHeightVariable<VariableAndPreviousDay, VariableOrSpread<ForecastPressureVariable>, ForecastHeightVariable>

extension ForecastVariable {
    var variableAndPreviousDay: (ForecastVariable, Int) {
        switch self {
        case .surface(let surface):
            return (.surface(.init(surface.variable.remapped, 0)), surface.previousDay)
        case .pressure(let pressure):
            return (ForecastVariable.pressure(pressure), 0)
        case .height(let height):
            return (ForecastVariable.height(height), 0)
        }
    }
}

extension GenericDomain {
    /// Construct a cached hourly deriver, retaining its static type until composition.
    func makeDerivedHourly<Variable: GenericVariable>(variableType: Variable.Type, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> (some GenericReaderOptionalProtocol<ForecastVariable>)? {
        let reader = try await GenericReader<Self, Variable>(domain: self, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
        return reader.map {
            VariableHourlyDeriver(reader: GenericReaderCached(reader: $0), options: options, domainRegistry: domainRegistry)
        }
    }

    func makeWeeklyDeriverCached<Variable: GenericVariable>(variableType: Variable.Type, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> SeasonalForecastDeriverWeekly<GenericReaderCached<Self, Variable>>? {
        guard let reader = try await GenericReader<Self, Variable>(domain: self, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options) else {
            return nil
        }
        return SeasonalForecastDeriverWeekly<GenericReaderCached<Self, Variable>>(reader: GenericReaderCached(reader: reader), options: options)
    }
    
    func makeMonthlyDeriverCached<Variable: GenericVariable>(variableType: Variable.Type, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> SeasonalForecastDeriverMonthly<GenericReaderCached<Self, Variable>>? {
        guard let reader = try await GenericReader<Self, Variable>(domain: self, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options) else {
            return nil
        }
        return SeasonalForecastDeriverMonthly<GenericReaderCached<Self, Variable>>(reader: GenericReaderCached(reader: reader), options: options)
    }
    
    /// Type-erase an uncached raw reader for heterogeneous domain compositions.
    func makeHourlyReader<Variable: GenericVariable>(variableType: Variable.Type, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> (any GenericReaderProtocol)? {
        return try await GenericReader<Self, Variable>(domain: self, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options)
    }
    
    /// Compose daily output from the same cached hourly reader.
    func makeGenericHourlyDaily<Variable: GenericVariable>(variableType: Variable.Type, lat: Float, lon: Float, elevation: Float, mode: GridSelectionMode, options: GenericReaderOptions) async throws -> MultiDomains.ForecastReaderResult {
        guard let hourly = try await makeDerivedHourly(variableType: variableType, lat: lat, lon: lon, elevation: elevation, mode: mode, options: options) else {
            return (nil, nil, nil, nil)
        }
        return (hourly, hourly.makeDailyAggregator(), nil, nil)
    }

    /// Construct a cached hourly deriver at a known grid position.
    func makeDerivedHourly<Variable: GenericVariable>(variableType: Variable.Type, position: Int, modelCoordinates: (latitude: Float, longitude: Float)? = nil, options: GenericReaderOptions) async throws -> some GenericReaderOptionalProtocol<ForecastVariable> {
        let reader = try await GenericReader<Self, Variable>(domain: self, position: position, modelCoordinates: modelCoordinates, options: options)
        return VariableHourlyDeriver(reader: GenericReaderCached(reader: reader), options: options, domainRegistry: domainRegistry)
    }
}

extension GenericReaderOptionalProtocol where Self.VariableOpt == ForecastVariable {
    func makeDailyAggregator() -> DailyReaderConverter<Self, ForecastVariableDaily> {
        return .init(reader: self)
    }
}

extension GenericReaderProtocol {
    var asOptionalReader: any GenericReaderOptionalProtocol<ForecastVariable> {
        return GenericReaderProtocolOptionally(reader: self)
    }
}

struct GenericReaderProtocolOptionally<Reader: GenericReaderProtocol>: GenericReaderOptionalProtocol {
    typealias VariableOpt = ForecastVariable
    
    let reader: Reader
    
    func get(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        try await reader.get(mixed: variable.rawValue, time: time)
    }
    
    func prefetchData(variable: ForecastVariable, time: TimerangeDtAndSettings) async throws -> Bool {
        return try await reader.prefetchData(mixed: variable.rawValue, time: time)
    }
    
    var modelLat: Float {
        reader.modelLat
    }
    
    var modelLon: Float {
        reader.modelLon
    }
    
    var modelElevation: ElevationOrSea {
        reader.modelElevation
    }
    
    var targetElevation: Float {
        reader.targetElevation
    }
    
    var modelDtSeconds: Int {
        reader.modelDtSeconds
    }
    
    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.getStatic(type: type)
    }
}

private typealias SurroundingPressureLevels = (lowerLevel: Int, upperLevel: Int)

/// API pressure levels that must be interpolated because a domain does not store them directly.
private let pressureLevelInterpolationTable: [DomainRegistry: [Int: SurroundingPressureLevels]] = [
    .dwd_icon: [975: (950, 1000)],
    .dwd_icon_global_native: [975: (950, 1000)],
    .dwd_icon_eu: [975: (950, 1000)],
    .dwd_icon_eu_native: [975: (950, 1000)],
    .dwd_icon_d2: [
        800: (700, 850),
        900: (850, 950),
        925: (850, 950),
    ],
    .dwd_icon_d2_ruc_native: [
        800: (700, 850), 
        900: (850, 950), 
        925: (850, 950)
    ],
    .dwd_icon_d2_native: [
        800: (700, 850),
        900: (850, 950),
        925: (850, 950),
    ],
]

private struct VariableHourlyDerivationCompatibility {
    enum ConvectivePrecipitation: Equatable {
        case storedShowers
        case zeroWherePrecipitationIsAvailable
    }

    let aliasesSoilTemperature0To10cmTo0To7cm: Bool
    let supportsEra5SoilMoistureIndices: Bool
    let convectivePrecipitation: ConvectivePrecipitation
    let omitsConvectivePrecipitationFromWeatherCode: Bool
    let shortwaveRadiationScale: Float?
    let pressureLevelGeopotentialHeightScale: Float?
    let convertsPressureLevelVerticalVelocity: Bool
    let usesLegacyIconEpsRadiationStorage: Bool
    let allowsSoilDepthCompatibilityAliases: Bool
    let reversesWaveDirections: Bool
    let estimatesDiffuseRadiationFromShortwave: Bool
    let derivesCloudLayersFromPressureHumidity: Bool
    let derivesSpreadFromPercentiles: Bool
    let swapUVComponents: Bool

    private init(
        aliasesSoilTemperature0To10cmTo0To7cm: Bool = false,
        supportsEra5SoilMoistureIndices: Bool = false,
        convectivePrecipitation: ConvectivePrecipitation = .storedShowers,
        omitsConvectivePrecipitationFromWeatherCode: Bool = false,
        shortwaveRadiationScale: Float? = nil,
        pressureLevelGeopotentialHeightScale: Float? = nil,
        convertsPressureLevelVerticalVelocity: Bool = false,
        usesLegacyIconEpsRadiationStorage: Bool = false,
        allowsSoilDepthCompatibilityAliases: Bool = true,
        reversesWaveDirections: Bool = false,
        estimatesDiffuseRadiationFromShortwave: Bool = false,
        derivesCloudLayersFromPressureHumidity: Bool = false,
        derivesSpreadFromPercentiles: Bool = false,
        swapUVComponents: Bool = false
    ) {
        self.aliasesSoilTemperature0To10cmTo0To7cm = aliasesSoilTemperature0To10cmTo0To7cm
        self.supportsEra5SoilMoistureIndices = supportsEra5SoilMoistureIndices
        self.convectivePrecipitation = convectivePrecipitation
        self.omitsConvectivePrecipitationFromWeatherCode = omitsConvectivePrecipitationFromWeatherCode
        self.shortwaveRadiationScale = shortwaveRadiationScale
        self.pressureLevelGeopotentialHeightScale = pressureLevelGeopotentialHeightScale
        self.convertsPressureLevelVerticalVelocity = convertsPressureLevelVerticalVelocity
        self.usesLegacyIconEpsRadiationStorage = usesLegacyIconEpsRadiationStorage
        self.allowsSoilDepthCompatibilityAliases = allowsSoilDepthCompatibilityAliases
        self.reversesWaveDirections = reversesWaveDirections
        self.estimatesDiffuseRadiationFromShortwave = estimatesDiffuseRadiationFromShortwave
        self.derivesCloudLayersFromPressureHumidity = derivesCloudLayersFromPressureHumidity
        self.derivesSpreadFromPercentiles = derivesSpreadFromPercentiles
        self.swapUVComponents = swapUVComponents
    }

    private static func gfs(
        convectivePrecipitation: ConvectivePrecipitation = .storedShowers,
        swapUVComponents: Bool = false
    ) -> Self {
        return .init(
            convectivePrecipitation: convectivePrecipitation,
            allowsSoilDepthCompatibilityAliases: false,
            swapUVComponents: swapUVComponents
        )
    }

    init(domain: DomainRegistry) {
        switch domain {
        case .ecmwf_ifs01, .ecmwf_ifs01_pressure_levels, .ecmwf_ifs01_ensemble, .ecmwf_ifs01_ensemble_pressure_levels, .ecmwf_ifs01_ensemble_mean, .ecmwf_ifs01_ensemble_pressure_levels_mean, .ecmwf_ifs04, .ecmwf_ifs025, .ecmwf_ifs025_ensemble, .ecmwf_aifs025:
            self = .init(
                aliasesSoilTemperature0To10cmTo0To7cm: true,
                supportsEra5SoilMoistureIndices: true,
                convectivePrecipitation: .zeroWherePrecipitationIsAvailable,
                omitsConvectivePrecipitationFromWeatherCode: true
            )
        case .ecmwf_ifs, .ecmwf_aifs025_single, .ecmwf_aifs025_ensemble:
            self = .init(
                aliasesSoilTemperature0To10cmTo0To7cm: true,
                supportsEra5SoilMoistureIndices: true
            )
        case .copernicus_era5, .copernicus_era5_land, .copernicus_era5_ensemble,
             .ecmwf_ifs_analysis, .ecmwf_ifs_analysis_long_window, .ecmwf_ifs_long_window:
            self = .init(
                supportsEra5SoilMoistureIndices: true,
                convectivePrecipitation: .zeroWherePrecipitationIsAvailable
            )
        case .cmc_gem_gdps, .cmc_gem_gdps_15km, .cmc_gem_gdps_15km_upper_level,
             .cmc_gem_rdps, .cmc_gem_rdps_10km, .cmc_gem_hrdps, .cmc_gem_hrdps_west,
             .cmc_gem_geps:
            self = .init(derivesCloudLayersFromPressureHumidity: true)
        case .kma_gdps:
            self = .init(estimatesDiffuseRadiationFromShortwave: true)
        case .kma_ldps:
            self = .init(
                convectivePrecipitation: .zeroWherePrecipitationIsAvailable,
                omitsConvectivePrecipitationFromWeatherCode: true,
                estimatesDiffuseRadiationFromShortwave: true
            )
        case .ncep_gfs013:
            self = .gfs()
        case .ncep_gfs025:
            self = .gfs(convectivePrecipitation: .zeroWherePrecipitationIsAvailable)
        case .ncep_nam_conus:
            // Historical NAM files store U under the V label and vice versa.
            self = .gfs(
                convectivePrecipitation: .zeroWherePrecipitationIsAvailable,
                swapUVComponents: true
            )
        case .ncep_gefs025,
             .ncep_gefs05,
             .ncep_gefs025_ensemble_mean,
             .ncep_gefs05_ensemble_mean:
            self = .gfs(convectivePrecipitation: .zeroWherePrecipitationIsAvailable)
        case .ncep_hrrr_conus:
            self = .gfs(convectivePrecipitation: .zeroWherePrecipitationIsAvailable)
        case .ncep_hrrr_conus_15min:
            self = .gfs(convectivePrecipitation: .zeroWherePrecipitationIsAvailable)
        case .ncep_nbm_conus:
            self = .init(
                convectivePrecipitation: .zeroWherePrecipitationIsAvailable,
                omitsConvectivePrecipitationFromWeatherCode: true,
                allowsSoilDepthCompatibilityAliases: false
            )
        case .meteofrance_arome_france0025,
             .meteofrance_arome_france_hd,
             .meteofrance_arome_france0025_15min,
             .meteofrance_arome_france_hd_15min,
             .meteofrance_arpege_europe,
             .meteofrance_arpege_world025:
            self = .init(shortwaveRadiationScale: MeteoFranceSurfaceVariable.shortwaveRadiationArchiveCorrectionFactor)
        case .jma_gsm, .jma_msm_upper_level:
            self = .init(
                pressureLevelGeopotentialHeightScale: 9.80665,
                convertsPressureLevelVerticalVelocity: true
            )
        case .dwd_icon_d2_ruc_native, .dwd_icon_d2_ruc_native_15min, .dwd_icon_d2_ruc_native_model_level:
            self = .init(convectivePrecipitation: .zeroWherePrecipitationIsAvailable, omitsConvectivePrecipitationFromWeatherCode: true)
        case .dwd_icon_eps, .dwd_icon_eps_ensemble_mean:
            self = .init(usesLegacyIconEpsRadiationStorage: true)
        case .google_weathernext3_ensemble_mean, .google_weathernext3_station_ensemble_mean:
            self = .init(derivesSpreadFromPercentiles: true)
        case .meteofrance_wave:
            self = .init(reversesWaveDirections: true)
        default:
            self = .init()
        }
    }
}

struct VariableHourlyDeriver<Reader: GenericReaderProtocol>: GenericDeriverProtocol {
    typealias VariableOpt = ForecastVariable

    let reader: Reader
    let options: GenericReaderOptions
    private let settings: VariableHourlyMappingSettings
    /// Mappings shared with other locations and requests. Nil if mappings depend on this location or request.
    private let sharedMappings: DerivedMappingTable<VariableHourlyMappingKey>?

    init(
        reader: Reader,
        options: GenericReaderOptions,
        domainRegistry: DomainRegistry,
        mappingCache: VariableHourlyMappingCache? = variableHourlyMappingCache
    ) {
        self.reader = reader
        self.options = options
        let windGridDomain: GfsDomain?
        switch domainRegistry {
        case .ncep_hrrr_conus: windGridDomain = .hrrr_conus
        case .ncep_hrrr_conus_15min: windGridDomain = .hrrr_conus_15min
        case .ncep_nam_conus: windGridDomain = .nam_conus
        default: windGridDomain = nil
        }
        let trueNorth: Float?
        if let grid = windGridDomain?.grid as? ProjectionGrid<LambertConformalConicProjection> {
            // Stored U/V are grid-relative. HRRR models need to be corrected for true north
            trueNorth = -grid.projection.n * (reader.modelLon - grid.projection.λ0_dec)
        } else {
            trueNorth = nil
        }
        let correctsElevation = abs(reader.modelElevation.numeric - reader.targetElevation) > 100
        self.settings = VariableHourlyMappingSettings(
            domainRegistry: domainRegistry,
            tilt: options.tilt,
            azimuth: options.azimuth,
            trueNorth: trueNorth,
            correctsElevation: correctsElevation
        )
        // `trueNorth` differs for every location. Only share the default panel orientation, which keeps the number of tables bounded.
        if let mappingCache, trueNorth == nil, options.tilt == 0, options.azimuth == 0 {
            self.sharedMappings = mappingCache.table(
                reader: Reader.self,
                configuration: VariableHourlyMappingConfiguration(domain: domainRegistry, correctsElevation: correctsElevation)
            )
        } else {
            self.sharedMappings = nil
        }
    }

    private var mappings: VariableHourlyMappings<Reader> {
        VariableHourlyMappings(settings: settings)
    }

    func getDeriverMap(variable: ForecastVariable) -> DerivedMapping<Reader.MixingVar>? {
        guard let sharedMappings else {
            return mappings.getDeriverMap(variable: variable)
        }
        return sharedMappings.mapping(for: .init(variable)) {
            mappings.getDeriverMap(variable: variable)
        }
    }

    func getDeriverMap(variable: ForecastSurfaceVariable) -> DerivedMapping<Reader.MixingVar>? {
        return mappings.getDeriverMap(variable: variable)
    }
}

/// Key of shared hourly mappings: the variable as resolved by `VariableHourlyMappings.getDeriverMap(variable: ForecastVariable)`
enum VariableHourlyMappingKey: Hashable, Sendable {
    case surface(ForecastSurfaceVariable)
    case pressure(ForecastPressureVariableType, level: Int, isSpread: Bool)
    case height(ForecastHeightVariableType, level: Int)

    init(_ variable: ForecastVariable) {
        switch variable {
        case .surface(let variable):
            self = .surface(variable.variable.remapped)
        case .pressure(let variable):
            self = .pressure(variable.variable.variable, level: variable.variable.level, isSpread: variable.isSpread)
        case .height(let variable):
            self = .height(variable.variable, level: variable.level)
        }
    }
}

/// Settings of shared hourly mappings other than the reader type. Tilt and azimuth are 0 and `trueNorth` is nil.
struct VariableHourlyMappingConfiguration: Hashable, Sendable {
    let domain: DomainRegistry
    let correctsElevation: Bool
}

typealias VariableHourlyMappingCache = DerivedMappingCache<VariableHourlyMappingConfiguration, VariableHourlyMappingKey>

/// Hourly mappings shared by all requests
let variableHourlyMappingCache = VariableHourlyMappingCache()

/// Everything except the reader type that the mappings of `VariableHourlyDeriver` depend on.
struct VariableHourlyMappingSettings {
    fileprivate let compatibility: VariableHourlyDerivationCompatibility
    fileprivate let pressureLevelInterpolations: [Int: SurroundingPressureLevels]
    /// Tilt of a solar panel for GTI calculation
    let tilt: Float
    /// Azimuth of a solar panel for GTI calculation
    let azimuth: Float
    /// Correct wind direction for HRRR and NAM models on the demand
    let trueNorth: Float?
    /// Model and target elevation differ by more than 100 m
    let correctsElevation: Bool

    init(
        domainRegistry: DomainRegistry,
        tilt: Float,
        azimuth: Float,
        trueNorth: Float?,
        correctsElevation: Bool
    ) {
        self.compatibility = .init(domain: domainRegistry)
        self.pressureLevelInterpolations = pressureLevelInterpolationTable[domainRegistry] ?? [:]
        self.tilt = tilt
        self.azimuth = azimuth
        self.trueNorth = trueNorth
        self.correctsElevation = correctsElevation
    }
}

/// Builds the derived variable mappings of `VariableHourlyDeriver`.
///
/// It has no access to the reader. Mappings therefore do not capture a location and can be shared between
/// locations. Values that depend on the location are read in `DerivedMapping.located`. Mappings may only
/// depend on the reader type and `settings`.
struct VariableHourlyMappings<Reader: GenericReaderProtocol> {
    let settings: VariableHourlyMappingSettings

    private var compatibility: VariableHourlyDerivationCompatibility { settings.compatibility }
    private var pressureLevelInterpolations: [Int: SurroundingPressureLevels] { settings.pressureLevelInterpolations }
    private var trueNorth: Float? { settings.trueNorth }
    private var correctsElevation: Bool { settings.correctsElevation }

    private func convectivePrecipitationInput() -> DerivedMapping<Reader.MixingVar>.RawOrMapped? {
        switch compatibility.convectivePrecipitation {
        case .zeroWherePrecipitationIsAvailable:
            guard let precipitation = Reader.variableFromString("precipitation") else {
                return nil
            }
            return .mapped(.one(.raw(precipitation)) { precipitation, _ in
                return Self.zeroPrecipitationComponent(precipitation)
            })
        case .storedShowers:
            return Reader.variableFromString("showers").map { .raw($0) }
        }
    }

    private func weatherCodeConvectivePrecipitationInput() -> DerivedMapping<Reader.MixingVar>.RawOrMapped? {
        // NBM and KMA LDPS deliberately pass nil here, which is not equivalent to a zero
        // value in the thunderstorm confidence calculation.
        guard !compatibility.omitsConvectivePrecipitationFromWeatherCode else {
            return nil
        }
        return convectivePrecipitationInput()
    }

    static func zeroPrecipitationComponent(_ precipitation: DataAndUnit) -> DataAndUnit {
        return DataAndUnit(precipitation.data.map { $0 * 0 }, precipitation.unit)
    }

    private func shortwaveRadiationInput() -> DerivedMapping<Reader.MixingVar>.RawOrMapped? {
        guard let shortwave = Reader.variableFromString("shortwave_radiation") else {
            return nil
        }

        if let scale = compatibility.shortwaveRadiationScale {
            return .mapped(.one(.raw(shortwave)) { shortwave, _ in
                return DataAndUnit(shortwave.data.map { $0 * scale }, shortwave.unit)
            })
        }

        return .raw(shortwave)
    }

    private func maximum(
        _ lhs: DerivedMapping<Reader.MixingVar>,
        _ rhs: DerivedMapping<Reader.MixingVar>
    ) -> DerivedMapping<Reader.MixingVar> {
        return .two(.mapped(lhs), .mapped(rhs)) { lhs, rhs, _ in
            return DataAndUnit(zip(lhs.data, rhs.data).map(Swift.max), lhs.unit)
        }
    }

    /// Resolve a pressure-level field to either its stored raw variable or a finite interpolation graph (only ICON).
    /// This function never calls `getDeriverMap`, keeping pressure-level derivations acyclic.
    private func pressureLevelInput(_ variable: ForecastPressureVariableType, at level: Int) -> DerivedMapping<Reader.MixingVar>.RawOrMapped? {
        func raw() -> DerivedMapping<Reader.MixingVar>.RawOrMapped? {
            return Reader.variableFromString("\(variable.rawValue)_\(level)hPa").map { .raw($0) }
        }

        guard let interpolation = pressureLevelInterpolations[level] else {
            return raw()
        }

        // `variableFromString` validates the name, not whether the domain stores the requested level.
        // Interpolate known missing ICON levels before falling back to the structurally valid raw name.
        let calculate: (DataAndUnit, DataAndUnit) -> DataAndUnit
        switch variable {
        case .temperature, .wind_u_component, .wind_v_component:
            // linear interpolation
            let fraction = Float(level - interpolation.lowerLevel) / Float(interpolation.upperLevel - interpolation.lowerLevel)
            calculate = { lower, upper in
                return DataAndUnit(zip(lower.data, upper.data).map { $0 + fraction * ($1 - $0) }, lower.unit)
            }
        case .relative_humidity:
            // mean interpolation???
            calculate = { lower, upper in
                return DataAndUnit(zip(lower.data, upper.data).map { ($0 + $1) / 2 }, lower.unit)
            }
        case .geopotential_height:
            let fraction = Float(level - interpolation.lowerLevel) / Float(interpolation.upperLevel - interpolation.lowerLevel)
            calculate = { lower, upper in
                let height = zip(lower.data, upper.data).map { lower, upper -> Float in
                    let lowerPressure = Meteorology.pressureLevelHpA(altitudeAboveSeaLevelMeters: lower)
                    let upperPressure = Meteorology.pressureLevelHpA(altitudeAboveSeaLevelMeters: upper)
                    return Meteorology.altitudeAboveSeaLevelMeters(pressureLevelHpA: lowerPressure + fraction * (upperPressure - lowerPressure))
                }
                return DataAndUnit(height, lower.unit)
            }
        case .relativehumidity,
             .windspeed, .wind_speed,
             .winddirection, .wind_direction,
             .dewpoint, .dew_point,
             .cloudcover, .cloud_cover,
             .vertical_velocity:
            return raw()
        }

        guard
            let lower = Reader.variableFromString("\(variable.rawValue)_\(interpolation.lowerLevel)hPa"),
            let upper = Reader.variableFromString("\(variable.rawValue)_\(interpolation.upperLevel)hPa")
        else {
            return nil
        }

        return .mapped(.two(.raw(lower), .raw(upper)) { lower, upper, _ in
            return calculate(lower, upper)
        })
    }

    func getDeriverMap(variable: VariableOrSpread<ForecastPressureVariable>) -> DerivedMapping<Reader.MixingVar>? {
        guard variable.isSpread == false else {
            // TODO implement derived spread variables
            return .direct(Reader.variableFromString(variable.rawValue))
        }

        let pressure = variable.variable
        // Preserve exact stored fields such as ECMWF's legacy `windspeed_*` variables.
        if let input = pressureLevelInput(pressure.variable, at: pressure.level) {
            if compatibility.convertsPressureLevelVerticalVelocity,
               pressure.variable == .vertical_velocity {
                guard let temperature = pressureLevelInput(.temperature, at: pressure.level) else {
                    return nil
                }
                // JMA archives store pressure vertical velocity (omega) in Pa/s.
                // Convert at read time so historical and newly downloaded files use
                // the same on-disk representation.
                return .two(input, temperature) { omega, temperature, _ in
                    let verticalVelocity = Meteorology.verticalVelocityPressureToGeometric(
                        omega: omega.data,
                        temperature: temperature.data,
                        pressureLevel: Float(pressure.level)
                    )
                    return DataAndUnit(verticalVelocity, .metrePerSecondNotUnitConverted)
                }
            }
            if let scale = compatibility.pressureLevelGeopotentialHeightScale,
               pressure.variable == .geopotential_height {
                // Preserve the legacy JMA API conversion applied after download-time scaling.
                return .one(input) { geopotentialHeight, _ in
                    return DataAndUnit(geopotentialHeight.data.map { $0 * scale }, geopotentialHeight.unit)
                }
            }
            return .from(input: input)
        }

        // Only normalize aliases when the exact requested field is unavailable.
        let remapped = pressure.variable.remapped
        if remapped != pressure.variable, let input = pressureLevelInput(remapped, at: pressure.level) {
            return .from(input: input)
        }

        switch remapped {
        case .wind_speed:
            return .windSpeed(
                u: pressureLevelInput(.wind_u_component, at: pressure.level),
                v: pressureLevelInput(.wind_v_component, at: pressure.level)
            )
        case .wind_direction:
            return .windDirection(
                u: pressureLevelInput(.wind_u_component, at: pressure.level),
                v: pressureLevelInput(.wind_v_component, at: pressure.level),
                trueNorth: trueNorth
            )
        case .dew_point:
            guard
                let temperature = pressureLevelInput(.temperature, at: pressure.level),
                let relativeHumidity = pressureLevelInput(.relative_humidity, at: pressure.level)
            else {
                return nil
            }
            return .two(temperature, relativeHumidity) { temperature, relativeHumidity, _ in
                let dewpoint = zip(temperature.data, relativeHumidity.data).map(Meteorology.dewpoint)
                return DataAndUnit(dewpoint, .celsius)
            }
        case .cloud_cover:
            guard let relativeHumidity = pressureLevelInput(.relative_humidity, at: pressure.level) else {
                return nil
            }
            return .one(relativeHumidity) { relativeHumidity, _ in
                let cloudCover = relativeHumidity.data.map {
                    Meteorology.relativeHumidityToCloudCover(relativeHumidity: $0, pressureHPa: Float(pressure.level))
                }
                return DataAndUnit(cloudCover, .percentage)
            }
        default:
            return nil
        }
    }
    
    func getDeriverMap(variable: ForecastHeightVariable) -> DerivedMapping<Reader.MixingVar>? {
        if let variable = Reader.variableFromString(variable.rawValue) {
            return .direct(variable)
        }
        return nil
    }
    
    /// Integrate a piecewise-linear soil profile over a layer. The weights below are
    /// trapezoidal integration weights divided by layer thickness; see docs/ncep-rrfs/README.md.
    private func soilLayerAverage(_ variables: [ForecastSurfaceVariable], weights: [Float]) -> DerivedMapping<Reader.MixingVar>? {
        precondition(variables.count == weights.count && !variables.isEmpty)
        var result: DerivedMapping<Reader.MixingVar>?
        for (variable, weight) in zip(variables, weights) {
            guard let input = Reader.variableFromString(variable.rawValue) else { return nil }
            if let previous = result {
                result = .two(.mapped(previous), .raw(input)) { sum, value, _ in
                    DataAndUnit(zip(sum.data, value.data).map { $0 + $1 * weight }, sum.unit)
                }
            } else {
                result = .one(.raw(input)) { value, _ in
                    DataAndUnit(value.data.map { $0 * weight }, value.unit)
                }
            }
        }
        return result
    }

    func getDeriverMap(variable: ForecastSurfaceVariable) -> DerivedMapping<Reader.MixingVar>? {
        if compatibility.derivesSpreadFromPercentiles, variable.rawValue.hasSuffix("_spread") {
            return weatherNext3SpreadMapping(for: String(variable.rawValue.dropLast("_spread".count)))
        }

        // Historical ICON-EPS archives stored total shortwave radiation as `diffuse_radiation`.
        if compatibility.usesLegacyIconEpsRadiationStorage {
            switch variable {
            case .shortwave_radiation:
                guard
                    let shortwave = Reader.variableFromString("shortwave_radiation"),
                    let legacyShortwave = Reader.variableFromString("legacy_shortwave_radiation")
                else {
                    return nil
                }
                return .two(.raw(shortwave), .raw(legacyShortwave)) { shortwave, legacyShortwave, _ in
                    var data = shortwave.data
                    data.integrateIfNaN(legacyShortwave.data)
                    return DataAndUnit(data, shortwave.unit)
                }
            case .diffuse_radiation:
                guard
                    let shortwave = getDeriverMap(variable: .shortwave_radiation),
                    let direct = getDeriverMap(variable: .direct_radiation)
                else {
                    return nil
                }
                return .two(.mapped(shortwave), .mapped(direct)) { shortwave, direct, _ in
                    return DataAndUnit(zip(shortwave.data, direct.data).map { max($0 - $1, 0) }, shortwave.unit)
                }
            case .diffuse_radiation_spread:
                // Cannot derive a difference spread without covariance or member-level data.
                return nil
            default:
                break
            }
        }

        let rawVariable = Reader.variableFromString(variable.rawValue)

        if variable == .diffuse_radiation, compatibility.estimatesDiffuseRadiationFromShortwave {
            guard let shortwave = shortwaveRadiationInput() else { return nil }
            return .located { reader in
                .one(shortwave) { shortwave, time in
                    let diffuse = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: shortwave.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    return DataAndUnit(diffuse, shortwave.unit)
                }
            }
        }

        if compatibility.reversesWaveDirections, let rawVariable {
            switch variable {
            case .wave_direction, .wind_wave_direction, .swell_wave_direction, .secondary_swell_wave_direction:
                return .one(.raw(rawVariable)) { direction, _ in
                    return DataAndUnit(direction.data.map(Meteorology.oppositeDirection), .degreeDirection)
                }
            default:
                break
            }
        }

        // corrections if elevation difference exceeds 100m
        if correctsElevation {
            switch variable {
            case .snowfall_water_equivalent:
                if let snowfall = rawVariable,
                   let temperature = Reader.variableFromString("temperature_2m") {
                    return .two(.raw(snowfall), .raw(temperature)) { snowfall, temperature, _ in
                        let corrected = zip(snowfall.data, temperature.data).map { $0 * ($1 >= 0 ? 0 : 1) }
                        return DataAndUnit(corrected, snowfall.unit)
                    }
                }
            case .rain:
                if let rain = rawVariable,
                   let snowfall = Reader.variableFromString("snowfall_water_equivalent"),
                   let temperature = Reader.variableFromString("temperature_2m") {
                    return .three(.raw(rain), .raw(snowfall), .raw(temperature)) { rain, snowfall, temperature, _ in
                        let corrected = zip(zip(rain.data, snowfall.data), temperature.data).map {
                            $0.0 + max(0, $0.1 * ($1 >= 0 ? 1 : 0))
                        }
                        return DataAndUnit(corrected, rain.unit)
                    }
                }
            case .weather_code:
                if let weatherCode = rawVariable,
                   let temperature = Reader.variableFromString("temperature_2m") {
                    return .two(.raw(weatherCode), .raw(temperature)) { weatherCode, temperature, _ in
                        let corrected = zip(weatherCode.data, temperature.data).map { value, temperature -> Float in
                            guard value.isFinite, let code = WeatherCode(rawValue: Int(value)) else {
                                return value
                            }
                            return Float(code.correctSnowRainHardCutOff(temperature_2m: temperature).rawValue)
                        }
                        return DataAndUnit(corrected, weatherCode.unit)
                    }
                }
            default:
                break
            }
        }

        // Some domains do not store showers; use their precipitation-component policy.
        if variable == .showers, compatibility.convectivePrecipitation != .storedShowers,
           let convectivePrecipitation = convectivePrecipitationInput() {
            return .from(input: convectivePrecipitation)
        }

        if let rawVariable {
            // variable dependent corrections of raw data
            switch variable {
            case .shortwave_radiation:
                guard let shortwave = shortwaveRadiationInput() else {
                    return nil
                }
                return .from(input: shortwave)
            case .direct_radiation, .diffuse_radiation:
                return .one(.raw(rawVariable)) { radiation, _ in
                    return DataAndUnit(radiation.data.map { max($0, 0) }, radiation.unit)
                }
            default:
                return .direct(rawVariable)
            }
        }

        switch variable {
        case .mass_density_8m:
            // RRFS stores fine organic aerosol under its descriptive API name.
            // Native fields (including HRRR mass_density_8m) take precedence above.
            return .direct(Reader.variableFromString("pm2_5_total_organic_matter"))
        case .temperature_2m_min, .temperature_2m_max:
            guard let temperature = Reader.variableFromString("temperature_2m") else { return nil }
            return .hermiteIntervalExtrema(temperature, minimum: variable == .temperature_2m_min)
        case .european_aqi_pm2_5:
            guard let pm2_5 = Reader.variableFromString("pm2_5") else {
                return nil
            }
            return .one(.raw(pm2_5)) { pm2_5, _ in
                return DataAndUnit(pm2_5.data.map(EuropeanAirQuality.indexPm2_5), .europeanAirQualityIndex)
            }
        case .european_aqi_pm10:
            guard let pm10 = Reader.variableFromString("pm10") else {
                return nil
            }
            return .one(.raw(pm10)) { pm10, _ in
                return DataAndUnit(pm10.data.map(EuropeanAirQuality.indexPm10), .europeanAirQualityIndex)
            }
        case .european_aqi_nitrogen_dioxide, .european_aqi_no2:
            guard let nitrogenDioxide = Reader.variableFromString("nitrogen_dioxide") else {
                return nil
            }
            return .one(.raw(nitrogenDioxide)) { nitrogenDioxide, _ in
                return DataAndUnit(nitrogenDioxide.data.map(EuropeanAirQuality.indexNo2), .europeanAirQualityIndex)
            }
        case .european_aqi_ozone, .european_aqi_o3:
            guard let ozone = Reader.variableFromString("ozone") else {
                return nil
            }
            return .one(.raw(ozone)) { ozone, _ in
                return DataAndUnit(ozone.data.map(EuropeanAirQuality.indexO3), .europeanAirQualityIndex)
            }
        case .european_aqi_sulphur_dioxide, .european_aqi_so2:
            guard let sulphurDioxide = Reader.variableFromString("sulphur_dioxide") else {
                return nil
            }
            return .one(.raw(sulphurDioxide)) { sulphurDioxide, _ in
                return DataAndUnit(sulphurDioxide.data.map(EuropeanAirQuality.indexSo2), .europeanAirQualityIndex)
            }
        case .european_aqi:
            guard
                let pm2_5 = getDeriverMap(variable: .european_aqi_pm2_5),
                let pm10 = getDeriverMap(variable: .european_aqi_pm10),
                let nitrogenDioxide = getDeriverMap(variable: .european_aqi_no2),
                let ozone = getDeriverMap(variable: .european_aqi_o3),
                let sulphurDioxide = getDeriverMap(variable: .european_aqi_so2)
            else {
                return nil
            }
            return maximum(maximum(maximum(maximum(pm2_5, pm10), nitrogenDioxide), ozone), sulphurDioxide)
        case .us_aqi_pm2_5:
            guard let pm2_5 = Reader.variableFromString("pm2_5") else {
                return nil
            }
            return .one(.mapped(.runningMean(pm2_5, windowSeconds: 24 * 3600, maximumStepSeconds: 3600))) { pm2_5, _ in
                return DataAndUnit(pm2_5.data.map(UnitedStatesAirQuality.indexPm2_5), .usAirQualityIndex)
            }
        case .us_aqi_pm10:
            guard let pm10 = Reader.variableFromString("pm10") else {
                return nil
            }
            return .one(.mapped(.runningMean(pm10, windowSeconds: 24 * 3600, maximumStepSeconds: 3600))) { pm10, _ in
                return DataAndUnit(pm10.data.map(UnitedStatesAirQuality.indexPm10), .usAirQualityIndex)
            }
        case .us_aqi_nitrogen_dioxide, .us_aqi_no2:
            guard let nitrogenDioxide = Reader.variableFromString("nitrogen_dioxide") else {
                return nil
            }
            return .one(.raw(nitrogenDioxide)) { nitrogenDioxide, _ in
                return DataAndUnit(nitrogenDioxide.data.map { UnitedStatesAirQuality.indexNo2(no2: $0 / 1.88) }, .usAirQualityIndex)
            }
        case .us_aqi_ozone, .us_aqi_o3:
            guard let ozone = Reader.variableFromString("ozone") else {
                return nil
            }
            return .two(.raw(ozone), .mapped(.runningMean(ozone, windowSeconds: 8 * 3600, maximumStepSeconds: 3600))) { ozone, ozoneMean, _ in
                return DataAndUnit(zip(ozone.data, ozoneMean.data).map {
                    UnitedStatesAirQuality.indexO3(o3: $0 / 1.96, o3_8h_mean: $1 / 1.96)
                }, .usAirQualityIndex)
            }
        case .us_aqi_sulphur_dioxide, .us_aqi_so2:
            guard let sulphurDioxide = Reader.variableFromString("sulphur_dioxide") else {
                return nil
            }
            return .two(.raw(sulphurDioxide), .mapped(.runningMean(sulphurDioxide, windowSeconds: 24 * 3600, maximumStepSeconds: 3600))) { sulphurDioxide, sulphurDioxideMean, _ in
                return DataAndUnit(zip(sulphurDioxide.data, sulphurDioxideMean.data).map {
                    UnitedStatesAirQuality.indexSo2(so2: $0 / 2.62, so2_24h_mean: $1 / 2.62)
                }, .usAirQualityIndex)
            }
        case .us_aqi_carbon_monoxide, .us_aqi_co:
            guard let carbonMonoxide = Reader.variableFromString("carbon_monoxide") else {
                return nil
            }
            return .one(.mapped(.runningMean(carbonMonoxide, windowSeconds: 8 * 3600, maximumStepSeconds: 3600))) { carbonMonoxide, _ in
                return DataAndUnit(carbonMonoxide.data.map {
                    UnitedStatesAirQuality.indexCo(co_8h_mean: $0 / 1.15 / 1000)
                }, .usAirQualityIndex)
            }
        case .us_aqi:
            guard
                let pm2_5 = getDeriverMap(variable: .us_aqi_pm2_5),
                let pm10 = getDeriverMap(variable: .us_aqi_pm10),
                let nitrogenDioxide = getDeriverMap(variable: .us_aqi_no2),
                let ozone = getDeriverMap(variable: .us_aqi_o3),
                let sulphurDioxide = getDeriverMap(variable: .us_aqi_so2),
                let carbonMonoxide = getDeriverMap(variable: .us_aqi_co)
            else {
                return nil
            }
            return maximum(
                maximum(
                    maximum(
                        maximum(pm2_5, maximum(pm10, carbonMonoxide)),
                        nitrogenDioxide
                    ),
                    ozone
                ),
                sulphurDioxide
            )
        case .windspeed_10m:
            return getDeriverMap(variable: .wind_speed_10m)
        case .wind_speed_10m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_10m"), v: Reader.variableFromString("wind_v_component_10m"))
        case .winddirection_10m:
            return getDeriverMap(variable: .wind_direction_10m)
        case .wind_direction_10m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_10m"), v: Reader.variableFromString("wind_v_component_10m"), trueNorth: trueNorth, swapUVComponents: compatibility.swapUVComponents)
        case .windspeed_20m:
            return getDeriverMap(variable: .wind_speed_20m)
        case .wind_speed_20m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_20m"), v: Reader.variableFromString("wind_v_component_20m"))
        case .winddirection_20m:
            return getDeriverMap(variable: .wind_direction_20m)
        case .wind_direction_20m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_20m"), v: Reader.variableFromString("wind_v_component_20m"), trueNorth: trueNorth)
        case .wind_speed_30m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_30m"), v: Reader.variableFromString("wind_v_component_30m"))
        case .wind_direction_30m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_30m"), v: Reader.variableFromString("wind_v_component_30m"), trueNorth: trueNorth)
        case .windspeed_40m:
            return getDeriverMap(variable: .wind_speed_40m)
        case .wind_speed_40m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_40m"), v: Reader.variableFromString("wind_v_component_40m"))
        case .winddirection_40m:
            return getDeriverMap(variable: .wind_direction_40m)
        case .wind_direction_40m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_40m"), v: Reader.variableFromString("wind_v_component_40m"), trueNorth: trueNorth)
        case .windspeed_50m:
            return getDeriverMap(variable: .wind_speed_50m)
        case .wind_speed_50m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_50m"), v: Reader.variableFromString("wind_v_component_50m"))
        case .winddirection_50m:
            return getDeriverMap(variable: .wind_direction_50m)
        case .wind_direction_50m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_50m"), v: Reader.variableFromString("wind_v_component_50m"), trueNorth: trueNorth)
        case .wind_speed_70m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_70m"), v: Reader.variableFromString("wind_v_component_70m"))
        case .wind_direction_70m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_70m"), v: Reader.variableFromString("wind_v_component_70m"), trueNorth: trueNorth)
        case .windspeed_80m:
            return getDeriverMap(variable: .wind_speed_80m)
        case .wind_speed_80m:
            // ukmo uses 75m
            return
                .windSpeed(u: Reader.variableFromString("wind_u_component_80m"), v: Reader.variableFromString("wind_v_component_80m")) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_75m"), levelFrom: 75, levelTo: 80) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_100m"), levelFrom: 100, levelTo: 80) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), levelFrom: 100, levelTo: 80)
        case .winddirection_80m:
            return getDeriverMap(variable: .wind_direction_80m)
        case .wind_direction_80m:
            return
                .windDirection(u: Reader.variableFromString("wind_u_component_80m"), v: Reader.variableFromString("wind_v_component_80m"), trueNorth: trueNorth, swapUVComponents: compatibility.swapUVComponents) ??
                .direct(Reader.variableFromString("wind_direction_75m")) ??
                .direct(Reader.variableFromString("wind_direction_100m")) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), trueNorth: trueNorth)
        case .windspeed_100m:
            return getDeriverMap(variable: .wind_speed_100m)
        case .wind_speed_100m:
            return
                .windSpeed(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m")) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_70m"), v: Reader.variableFromString("wind_v_component_70m"), levelFrom: 70, levelTo: 100) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m"), levelFrom: 120, levelTo: 100)
        case .winddirection_100m:
            return getDeriverMap(variable: .wind_direction_100m)
        case .wind_direction_100m:
            return
                .windDirection(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), trueNorth: trueNorth) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_70m"), v: Reader.variableFromString("wind_v_component_70m"), trueNorth: trueNorth) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m"), trueNorth: trueNorth)
        case .windspeed_120m:
            return getDeriverMap(variable: .wind_speed_120m)
        case .wind_speed_120m:
            // ukmo uses 125m
            return
                .windSpeed(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m")) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_125m"), levelFrom: 125, levelTo: 120) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_150m"), v: Reader.variableFromString("wind_v_component_150m"), levelFrom: 150, levelTo: 120) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_100m"), levelFrom: 100, levelTo: 120) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), levelFrom: 100, levelTo: 120)
        case .winddirection_120m:
            return getDeriverMap(variable: .wind_direction_120m)
        case .wind_direction_120m:
            return
                .windDirection(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m"), trueNorth: trueNorth) ??
                .direct(Reader.variableFromString("wind_direction_125m")) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_150m"), v: Reader.variableFromString("wind_v_component_150m"), trueNorth: trueNorth) ??
                .direct(Reader.variableFromString("wind_direction_100m")) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), trueNorth: trueNorth)
        case .wind_speed_140m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_140m"), v: Reader.variableFromString("wind_v_component_140m"))
        case .wind_direction_140m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_140m"), v: Reader.variableFromString("wind_v_component_140m"), trueNorth: trueNorth)
        case .windspeed_150m:
            return getDeriverMap(variable: .wind_speed_150m)
        case .wind_speed_150m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_150m"), v: Reader.variableFromString("wind_v_component_150m"))
        case .winddirection_150m:
            return getDeriverMap(variable: .wind_direction_150m)
        case .wind_direction_150m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_150m"), v: Reader.variableFromString("wind_v_component_150m"), trueNorth: trueNorth)
        case .wind_speed_160m:
            return .windSpeed(u: Reader.variableFromString("wind_u_component_160m"), v: Reader.variableFromString("wind_v_component_160m"))
        case .wind_direction_160m:
            return .windDirection(u: Reader.variableFromString("wind_u_component_160m"), v: Reader.variableFromString("wind_v_component_160m"), trueNorth: trueNorth)
        case .windspeed_180m:
            return getDeriverMap(variable: .wind_speed_180m)
        case .wind_speed_180m:
            // ukmo uses 175m
            return
                .windSpeed(u: Reader.variableFromString("wind_u_component_180m"), v: Reader.variableFromString("wind_v_component_180m")) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_175m"), levelFrom: 175, levelTo: 180) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_200m"), levelFrom: 200, levelTo: 180) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m"), levelFrom: 200, levelTo: 180) ??
                .windSpeed(speed: Reader.variableFromString("wind_speed_150m"), levelFrom: 150, levelTo: 180)
        case .winddirection_180m:
            return getDeriverMap(variable: .wind_direction_180m)
        case .wind_direction_180m:
            return
                .windDirection(u: Reader.variableFromString("wind_u_component_180m"), v: Reader.variableFromString("wind_v_component_180m"), trueNorth: trueNorth) ??
                .direct(Reader.variableFromString("wind_direction_175m")) ??
                .direct(Reader.variableFromString("wind_direction_200m")) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m"), trueNorth: trueNorth) ??
                .direct(Reader.variableFromString("wind_direction_150m"))
        case .windspeed_200m:
            return getDeriverMap(variable: .wind_speed_200m)
        case .wind_speed_200m:
            return
                .windSpeed(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m")) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_170m"), v: Reader.variableFromString("wind_v_component_170m"), levelFrom: 170, levelTo: 200) ??
                .windSpeed(u: Reader.variableFromString("wind_u_component_180m"), v: Reader.variableFromString("wind_v_component_180m"), levelFrom: 180, levelTo: 200)
        case .winddirection_200m:
            return getDeriverMap(variable: .wind_direction_200m)
        case .wind_direction_200m:
            return
                .windDirection(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m"), trueNorth: trueNorth) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_170m"), v: Reader.variableFromString("wind_v_component_170m"), trueNorth: trueNorth) ??
                .windDirection(u: Reader.variableFromString("wind_u_component_180m"), v: Reader.variableFromString("wind_v_component_180m"), trueNorth: trueNorth)
        case .windgusts_10m:
            return getDeriverMap(variable: .wind_gusts_10m)
        case .wind_speed_10m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_10m"), v: Reader.variableFromString("wind_v_component_10m"), uSpread: Reader.variableFromString("wind_u_component_10m_spread"), vSpread: Reader.variableFromString("wind_v_component_10m_spread"))
        case .wind_speed_40m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_40m"), v: Reader.variableFromString("wind_v_component_40m"), uSpread: Reader.variableFromString("wind_u_component_40m_spread"), vSpread: Reader.variableFromString("wind_v_component_40m_spread"))
        case .wind_speed_80m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_80m"), v: Reader.variableFromString("wind_v_component_80m"), uSpread: Reader.variableFromString("wind_u_component_80m_spread"), vSpread: Reader.variableFromString("wind_v_component_80m_spread"))
        case .wind_speed_100m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), uSpread: Reader.variableFromString("wind_u_component_100m_spread"), vSpread: Reader.variableFromString("wind_v_component_100m_spread"))
        case .wind_speed_120m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m"), uSpread: Reader.variableFromString("wind_u_component_120m_spread"), vSpread: Reader.variableFromString("wind_v_component_120m_spread"))
        case .wind_speed_200m_spread:
            return .windSpeedSpread(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m"), uSpread: Reader.variableFromString("wind_u_component_200m_spread"), vSpread: Reader.variableFromString("wind_v_component_200m_spread"))
        case .wind_direction_10m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_10m"), v: Reader.variableFromString("wind_v_component_10m"), uSpread: Reader.variableFromString("wind_u_component_10m_spread"), vSpread: Reader.variableFromString("wind_v_component_10m_spread"))
        case .wind_direction_40m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_40m"), v: Reader.variableFromString("wind_v_component_40m"), uSpread: Reader.variableFromString("wind_u_component_40m_spread"), vSpread: Reader.variableFromString("wind_v_component_40m_spread"))
        case .wind_direction_80m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_80m"), v: Reader.variableFromString("wind_v_component_80m"), uSpread: Reader.variableFromString("wind_u_component_80m_spread"), vSpread: Reader.variableFromString("wind_v_component_80m_spread"))
        case .wind_direction_100m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_100m"), v: Reader.variableFromString("wind_v_component_100m"), uSpread: Reader.variableFromString("wind_u_component_100m_spread"), vSpread: Reader.variableFromString("wind_v_component_100m_spread"))
        case .wind_direction_120m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_120m"), v: Reader.variableFromString("wind_v_component_120m"), uSpread: Reader.variableFromString("wind_u_component_120m_spread"), vSpread: Reader.variableFromString("wind_v_component_120m_spread"))
        case .wind_direction_200m_spread:
            return .windDirectionSpread(u: Reader.variableFromString("wind_u_component_200m"), v: Reader.variableFromString("wind_v_component_200m"), uSpread: Reader.variableFromString("wind_u_component_200m_spread"), vSpread: Reader.variableFromString("wind_v_component_200m_spread"))
            
        case .apparent_temperature:
            guard
                let wind = getDeriverMap(variable: .wind_speed_10m),
                let temp = Reader.variableFromString("temperature_2m"),
                let relhum = getDeriverMap(variable: .relative_humidity_2m),
                let radiation = getDeriverMap(variable: .shortwave_radiation)
            else {
                return nil
            }
            return .four(.mapped(wind), .raw(temp), .mapped(relhum), .mapped(radiation)) {
                windspeed, temperature, relhum, radiation, time in
                return DataAndUnit(Meteorology.apparentTemperature(temperature_2m: temperature.data, relativehumidity_2m: relhum.data, windspeed_10m: windspeed.data, shortwave_radiation: radiation.data), .celsius)
            }
        case .relativehumidity_2m:
            return getDeriverMap(variable: .relative_humidity_2m)
        case .relative_humidity_2m:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let dew = Reader.variableFromString("dew_point_2m")
            else {
                return nil
            }
            return .two(.raw(temperature), .raw(dew)) { temperature, dew, _ in
                let relativeHumidity = zip(temperature.data, dew.data).map(Meteorology.relativeHumidity)
                return DataAndUnit(relativeHumidity, .percentage)
            }
        case .air_density_2m:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let relhum = getDeriverMap(variable: .relative_humidity_2m),
                let pressure = getDeriverMap(variable: .surface_pressure)
            else {
                return nil
            }
            return .three(.raw(temperature), .mapped(relhum), .mapped(pressure)) { temperature, relhum, pressure, _ in
                let airDensity = zip(temperature.data, zip(relhum.data, pressure.data)).map({Meteorology.airDensity(temperature: $0, relativeHumidity: $1.0, pressure: $1.1)})
                return DataAndUnit(airDensity, .kilogramPerCubicMetre)
            }
        case .dewpoint_2m:
            return getDeriverMap(variable: .dew_point_2m)
        case .dew_point_2m:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let rh = Reader.variableFromString("relative_humidity_2m")
            else {
                return nil
            }
            return .two(.raw(temperature), .raw(rh)) { temperature, rh, _ in
                let dewpoint = zip(temperature.data, rh.data).map(Meteorology.dewpoint)
                return DataAndUnit(dewpoint, .celsius)
            }
        case .vapour_pressure_deficit, .vapor_pressure_deficit:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let dewpoint = self.getDeriverMap(variable: .dew_point_2m)
            else {
                return nil
            }
            return .two(.raw(temperature), .mapped(dewpoint)) { temperature, dewpoint, _ in
                return DataAndUnit(zip(temperature.data, dewpoint.data).map(Meteorology.vaporPressureDeficit), .kilopascal)
            }
        case .evapotranspiration:
            guard let latent = Reader.variableFromString("latent_heat_flux") else {
                return nil
            }
            return .one(.raw(latent)) { latent, time in
                let evapotranspiration = latent.data.map(Meteorology.evapotranspiration)
                return DataAndUnit(evapotranspiration, .millimetre)
            }
        case .et0_fao_evapotranspiration:
            guard
                let wind = getDeriverMap(variable: .wind_speed_10m),
                let temp = Reader.variableFromString("temperature_2m"),
                let dew = getDeriverMap(variable: .dew_point_2m),
                let radiation = getDeriverMap(variable: .shortwave_radiation)
            else {
                return nil
            }
            return .located { reader in
                .four(.mapped(radiation), .raw(temp), .mapped(wind), .mapped(dew)) { swrad, temperature, windspeed, dewpoint, time in
                    let exrad = Zensun.extraTerrestrialRadiationBackwards(latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    let et0 = swrad.data.indices.map { i in
                        return Meteorology.et0Evapotranspiration(temperature2mCelsius: temperature.data[i], windspeed10mMeterPerSecond: windspeed.data[i], dewpointCelsius: dewpoint.data[i], shortwaveRadiationWatts: swrad.data[i], elevation: reader.resolvedTargetElevation, extraTerrestrialRadiation: exrad[i], dtSeconds: time.dtSeconds)
                    }
                    return DataAndUnit(et0, .millimetre)
                }
            }
        case .shortwave_radiation:
            // DWD ICON models store direct_radiation and diffuse_radiation
            guard
                let direct = getDeriverMap(variable: ForecastSurfaceVariable.direct_radiation),
                let diffuse = getDeriverMap(variable: ForecastSurfaceVariable.diffuse_radiation)
            else {
                return nil
            }
            return .two(.mapped(direct), .mapped(diffuse)) { direct, diffuse, _ in
                let ghi = zip(direct.data, diffuse.data).map(+)
                return DataAndUnit(ghi, direct.unit)
            }
        case .shortwave_radiation_spread:
            // DWD ICON models store direct_radiation and diffuse_radiation
            guard
                let direct = Reader.variableFromString("direct_radiation_spread"),
                let diffuse = Reader.variableFromString("diffuse_radiation_spread")
            else {
                return nil
            }
            return .two(.raw(direct), .raw(diffuse)) { direct, diffuse, _ in
                let ghi = zip(direct.data, diffuse.data).map({ sqrt($0*$0 + $1*$1) })
                return DataAndUnit(ghi, direct.unit)
            }
        case .diffuse_radiation:
            guard let swrad = shortwaveRadiationInput() else {
                return nil
            }
            if let direct = Reader.variableFromString("direct_radiation") {
                return .two(swrad, .raw(direct)) { swrad, direct, _ in
                    return DataAndUnit(zip(swrad.data, direct.data).map({max($0-$1, 0)}), swrad.unit)
                }
            }
            return .located { reader in
                .one(swrad) { swrad, time in
                    let diffuse = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: swrad.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    return DataAndUnit(diffuse, swrad.unit)
                }
            }
        case .direct_radiation:
            guard let swrad = shortwaveRadiationInput() else {
                return nil
            }
            if let diffuse = Reader.variableFromString("diffuse_radiation") {
                return .two(swrad, .raw(diffuse)) { swrad, diffuse, _ in
                    return DataAndUnit(zip(swrad.data, diffuse.data).map({max($0-$1, 0)}), swrad.unit)
                }
            }
            return .located { reader in
                .one(swrad) { swrad, time in
                    let diffuse = Zensun.calculateDiffuseRadiationBackwards(shortwaveRadiation: swrad.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    let direct = zip(swrad.data, diffuse).map { max($0 - $1, 0) }
                    return DataAndUnit(direct, swrad.unit)
                }
            }
        case .sunshine_duration:
            guard let directRadiation = getDeriverMap(variable: .direct_radiation) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(directRadiation)) { dhi, time in
                    let sunshine = Zensun.calculateBackwardsSunshineDuration(directRadiation: dhi.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    return DataAndUnit(sunshine, .seconds)
                }
            }
        case .surface_pressure:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let pressure = Reader.variableFromString("pressure_msl")
            else {
                return nil
            }
            return .located { reader in
                .two(.raw(temperature), .raw(pressure)) { temperature, pressure, _ in
                    return DataAndUnit(Meteorology.surfacePressure(temperature: temperature.data, pressure: pressure.data, elevation: reader.targetElevation), pressure.unit)
                }
            }
        case .cloudcover:
            return getDeriverMap(variable: .cloud_cover)
        case .cloud_cover:
            guard let low = Reader.variableFromString("cloud_cover_low"),
                  let mid = Reader.variableFromString("cloud_cover_mid"),
                  let high = Reader.variableFromString("cloud_cover_high") else { return nil }
            return .three(.raw(low), .raw(mid), .raw(high)) { low, mid, high, _ in
                DataAndUnit(Meteorology.cloudCoverTotal(low: low.data, mid: mid.data, high: high.data), .percentage)
            }
        case .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high:
            guard compatibility.derivesCloudLayersFromPressureHumidity else {
                return nil
            }
            let levels: [Int]
            switch variable {
            case .cloud_cover_low: levels = [1000, 950, 850]
            case .cloud_cover_mid: levels = [700, 600, 500]
            default: levels = [400, 300, 200]
            }
            // Preserve GEM's pressure samples and maximum order, including sparse GEPS files.
            // Missing levels stay missing; do not interpolate or substitute other levels.
            let clouds = levels.compactMap { level in
                getDeriverMap(variable: VariableOrSpread<ForecastPressureVariable>(
                    variable: ForecastPressureVariable(variable: .cloud_cover, level: level),
                    isSpread: false
                ))
            }
            guard clouds.count == 3 else {
                return nil
            }
            return maximum(maximum(clouds[0], clouds[1]), clouds[2])
        case .cloudcover_low:
            return getDeriverMap(variable: .cloud_cover_low)
        case .cloudcover_mid:
            return getDeriverMap(variable: .cloud_cover_mid)
        case .cloudcover_high:
            return getDeriverMap(variable: .cloud_cover_high)
        case .snowfall, .snowfall_spread:
            guard let snowWater = getDeriverMap(variable: variable == .snowfall_spread ? .snowfall_water_equivalent_spread : .snowfall_water_equivalent) else {
                return nil
            }
            return .one(.mapped(snowWater)) { snowWater, time in
                let snowfall = snowWater.data.map { $0 * 0.7 }
                return DataAndUnit(snowfall, .centimetre)
            }
        case .direct_normal_irradiance, .direct_normal_irradiance_spread:
            guard let directRadiation  = getDeriverMap(variable: variable == .direct_normal_irradiance ? .direct_radiation : .direct_radiation_spread) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(directRadiation)) { dhi, time in
                    let dni = Zensun.calculateBackwardsDNI(directRadiation: dhi.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time)
                    return DataAndUnit(dni, .wattPerSquareMetre)
                }
            }
        case .snowfall_water_equivalent:
            if let snowline = Reader.variableFromString("snowfall_height"),
               let precip = Reader.variableFromString("precipitation") {
                return .located { reader in
                    .two(.raw(snowline), .raw(precip)) { snowline, precip, _ in
                        let snowWater = zip(snowline.data, precip.data).map {
                            guard $0.isFinite, $1.isFinite else {
                                return Float.nan
                            }
                            return $0 < reader.targetElevation ? $1 : 0
                        }
                        return DataAndUnit(snowWater, precip.unit)
                    }
                }
            }
            // If no snowfall water is available, use precipitation and temperature below 0°C
            if let t2m = Reader.variableFromString("temperature_2m"),
               let precip = Reader.variableFromString("precipitation") {
                return .two(.raw(precip), .raw(t2m)) { precip, t2m, _ in
                    let snowWater = zip(t2m.data, precip.data).map({ $1 * ($0 >= 0 ? 0 : 1) })
                    return DataAndUnit(snowWater, precip.unit)
                }
            }
            return nil
        case .rain:
            guard
                let snowwater = getDeriverMap(variable: .snowfall_water_equivalent),
                let precip = Reader.variableFromString("precipitation")
            else {
                return nil
            }
            if let showers = convectivePrecipitationInput() {
                // ECPDS archives before October 2025 may lack showers; missing values contribute zero.
                return .three(.raw(precip), .mapped(snowwater), showers) { precip, snowwater, showers, _ in
                    let rain = zip(precip.data, zip(snowwater.data, showers.data)).map({
                        return max($0.0 - $0.1.0 - ($0.1.1.isNaN ? 0 : $0.1.1), 0)
                    })
                    return DataAndUnit(rain, precip.unit)
                }

            }
            return .two(.raw(precip), .mapped(snowwater)) { precip, snowwater, _ in
                let rain = zip(precip.data, snowwater.data).map({
                    return max($0.0 - $0.1, 0)
                })
                return DataAndUnit(rain, precip.unit)
            }
        case .showers:
            guard
                let precip = Reader.variableFromString("precipitation"),
                let rain = getDeriverMap(variable: .rain),
                let snowwater = getDeriverMap(variable: .snowfall_water_equivalent)
            else {
                return nil
            }
            return .three(.raw(precip), .mapped(rain), .mapped(snowwater)) { precip, rain, snowwater, _ in
                let showers = zip(zip(precip.data, rain.data), snowwater.data).map {
                    max($0.0 - $0.1 - $1, 0)
                }
                return DataAndUnit(showers, precip.unit)
            }
        case .weather_code:
            guard
                let cloudCover = getDeriverMap(variable: .cloud_cover),
                let snowfall = getDeriverMap(variable: .snowfall),
                let precipitation = Reader.variableFromString("precipitation")
            else {
                return nil
            }
            return .weatherCode(
                cloudcover: .mapped(cloudCover),
                precipitation: precipitation,
                convectivePrecipitation: weatherCodeConvectivePrecipitationInput(),
                snowfallCentimeters: .mapped(snowfall),
                gusts: Reader.variableFromString("wind_gusts_10m"),
                cape: Reader.variableFromString("cape"),
                liftedIndex: Reader.variableFromString("lifted_index"),
                convectiveInhibition: Reader.variableFromString("convective_inhibition"),
                boundaryLayerHeight: Reader.variableFromString("boundary_layer_height"),
                visibilityMeters: Reader.variableFromString("visibility"),
                categoricalFreezingRain: Reader.variableFromString("categorical_freezing_rain")
            )
        case .shortwave_radiation_instant:
            guard let radiation = getDeriverMap(variable: .shortwave_radiation) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(radiation)) { sw, time in
                    let factor = Zensun.backwardsAveragedToInstantFactor(time: time.time, latitude: reader.modelLat, longitude: reader.modelLon)
                    return DataAndUnit(zip(sw.data, factor).map(*), sw.unit)
                }
            }
        case .shortwave_radiation_clear_sky_instant:
            guard let radiation = getDeriverMap(variable: .shortwave_radiation_clear_sky) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(radiation)) { sw, time in
                    let factor = Zensun.backwardsAveragedToInstantFactor(time: time.time, latitude: reader.modelLat, longitude: reader.modelLon)
                    return DataAndUnit(zip(sw.data, factor).map(*), sw.unit)
                }
            }
        case .direct_normal_irradiance_instant:
            guard let directRadiation  = getDeriverMap(variable: .direct_radiation) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(directRadiation)) { direct, time in
                    let dni = Zensun.calculateBackwardsDNI(directRadiation: direct.data, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time, convertToInstant: true)
                    return DataAndUnit(dni, direct.unit)
                }
            }
        case .direct_radiation_instant:
            guard let directRadiation  = getDeriverMap(variable: .direct_radiation) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(directRadiation)) { direct, time in
                    let factor = Zensun.backwardsAveragedToInstantFactor(time: time.time, latitude: reader.modelLat, longitude: reader.modelLon)
                    return DataAndUnit(zip(direct.data, factor).map(*), direct.unit)
                }
            }
        case .diffuse_radiation_instant:
            guard let diffuseRadiation  = getDeriverMap(variable: .diffuse_radiation) else {
                return nil
            }
            return .located { reader in
                .one(.mapped(diffuseRadiation)) { diff, time in
                    let factor = Zensun.backwardsAveragedToInstantFactor(time: time.time, latitude: reader.modelLat, longitude: reader.modelLon)
                    return DataAndUnit(zip(diff.data, factor).map(*), diff.unit)
                }
            }
        case .wet_bulb_temperature_2m:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let rh = self.getDeriverMap(variable: .relativehumidity_2m)
            else {
                return nil
            }
            return .two(.raw(temperature), .mapped(rh)) { temperature, rh, _ in
                return DataAndUnit(zip(temperature.data, rh.data).map(Meteorology.wetBulbTemperature), temperature.unit)

            }
        case .temperature_80m:
            return .direct(Reader.variableFromString("temperature_100m"))
        case .temperature_120m:
            return
                .direct(Reader.variableFromString("temperature_150m")) ??
                .direct(Reader.variableFromString("temperature_100m"))
        case .temperature_180m:
            return .direct(Reader.variableFromString("temperature_200m")) ??
                .direct(Reader.variableFromString("temperature_150m"))
        case .global_tilted_irradiance:
            guard
                let directRadiation = getDeriverMap(variable: .direct_radiation),
                let diffuseRadiation = getDeriverMap(variable: .diffuse_radiation)
            else {
                return nil
            }
            return .located { reader in
                .two(.mapped(directRadiation), .mapped(diffuseRadiation)) { directRadiation, diffuseRadiation, time in
                    let gti = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation.data, diffuseRadiation: diffuseRadiation.data, tilt: settings.tilt, azimuth: settings.azimuth, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time, convertBackwardsToInstant: false)
                    return DataAndUnit(gti, .wattPerSquareMetre)
                }
            }

        case .global_tilted_irradiance_instant:
            guard
                let directRadiation = getDeriverMap(variable: .direct_radiation),
                let diffuseRadiation = getDeriverMap(variable: .diffuse_radiation)
            else {
                return nil
            }
            return .located { reader in
                .two(.mapped(directRadiation), .mapped(diffuseRadiation)) { directRadiation, diffuseRadiation, time in
                    let gti = Zensun.calculateTiltedIrradiance(directRadiation: directRadiation.data, diffuseRadiation: diffuseRadiation.data, tilt: settings.tilt, azimuth: settings.azimuth, latitude: reader.modelLat, longitude: reader.modelLon, timerange: time.time, convertBackwardsToInstant: true)
                    return DataAndUnit(gti, .wattPerSquareMetre)
                }
            }
        case .surface_temperature:
            return getDeriverMap(variable: .soil_temperature_0cm)
        case .freezinglevel_height:
            return getDeriverMap(variable: .freezing_level_height)
            
        case .ocean_current_velocity:
            return .windSpeed(u: Reader.variableFromString("ocean_u_current"), v: Reader.variableFromString("ocean_v_current"))
        case .ocean_current_direction:
            return .oceanCurrentDirection(u: Reader.variableFromString("ocean_u_current"), v: Reader.variableFromString("ocean_v_current"))
            
        case .soil_temperature_0_to_10cm:
            if compatibility.aliasesSoilTemperature0To10cmTo0To7cm {
                return .direct(Reader.variableFromString("soil_temperature_0_to_7cm"))
            }
            return soilLayerAverage([.soil_temperature_0cm, .soil_temperature_1cm, .soil_temperature_4cm, .soil_temperature_10cm], weights: [0.05, 0.2, 0.45, 0.3])
        case .soil_temperature_10_to_40cm:
            return soilLayerAverage([.soil_temperature_10cm, .soil_temperature_30cm, .soil_temperature_60cm], weights: [1.0 / 3, 11.0 / 18, 1.0 / 18])
        case .soil_temperature_40_to_100cm:
            return soilLayerAverage([.soil_temperature_30cm, .soil_temperature_60cm, .soil_temperature_100cm], weights: [1.0 / 9, 5.0 / 9, 1.0 / 3])
        case .soil_temperature_100_to_200cm:
            return soilLayerAverage([.soil_temperature_100cm, .soil_temperature_160cm, .soil_temperature_300cm], weights: [0.3, 9.0 / 14, 2.0 / 35])
        case .soil_moisture_0_to_10cm:
            return soilLayerAverage([.soil_moisture_0cm, .soil_moisture_1cm, .soil_moisture_4cm, .soil_moisture_10cm], weights: [0.05, 0.2, 0.45, 0.3])
        case .soil_moisture_10_to_40cm:
            return soilLayerAverage([.soil_moisture_10cm, .soil_moisture_30cm, .soil_moisture_60cm], weights: [1.0 / 3, 11.0 / 18, 1.0 / 18])
        case .soil_moisture_40_to_100cm:
            return soilLayerAverage([.soil_moisture_30cm, .soil_moisture_60cm, .soil_moisture_100cm], weights: [1.0 / 9, 5.0 / 9, 1.0 / 3])
        case .soil_moisture_100_to_200cm:
            return soilLayerAverage([.soil_moisture_100cm, .soil_moisture_160cm, .soil_moisture_300cm], weights: [0.3, 9.0 / 14, 2.0 / 35])

        case .skin_temperature:
            return .direct(Reader.variableFromString("surface_temperature")) ?? .direct(Reader.variableFromString("soil_temperature_0cm"))
        case .soil_temperature_0cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.skin_temperature.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.surface_temperature.rawValue))
        case .soil_temperature_6cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_0_to_7cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_0_to_10cm.rawValue))
        case .soil_temperature_18cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_7_to_28cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_10_to_40cm.rawValue))
        case .soil_temperature_54cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_28_to_100cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_temperature_40_to_100cm.rawValue))
            
        case .soil_moisture_0_to_1cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_7cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_10cm.rawValue))
        case .soil_moisture_1_to_3cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_7cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_10cm.rawValue))
        case .soil_moisture_3_to_9cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_7cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_0_to_10cm.rawValue))
        case .soil_moisture_9_to_27cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_7_to_28cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_10_to_40cm.rawValue))
        case .soil_moisture_27_to_81cm:
            guard compatibility.allowsSoilDepthCompatibilityAliases else { return nil }
            return .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_28_to_100cm.rawValue)) ?? .direct(Reader.variableFromString(ForecastSurfaceVariable.soil_moisture_40_to_100cm.rawValue))
            
        case .soil_moisture_0_to_100cm:
            guard
                let sm0_7 = self.getDeriverMap(variable: .soil_moisture_0_to_7cm),
                let sm7_28 = self.getDeriverMap(variable: .soil_moisture_7_to_28cm),
                let sm28_100 = self.getDeriverMap(variable: .soil_moisture_28_to_100cm)
            else {
                return nil
            }
            return .three(.mapped(sm0_7), .mapped(sm7_28), .mapped(sm28_100)) { sm0_7, sm7_28, sm28_100, _ in
                return DataAndUnit(zip(sm0_7.data, zip(sm7_28.data, sm28_100.data)).map({
                    let (sm0_7, (sm7_28, sm28_100)) = $0
                    return sm0_7 * 0.07 + sm7_28 * (0.28 - 0.07) + sm28_100 * (1 - 0.28)
                }), sm0_7.unit)
            }
        case .soil_temperature_0_to_100cm:
            guard
                let st0_7 = self.getDeriverMap(variable: .soil_temperature_0_to_7cm),
                let st7_28 = self.getDeriverMap(variable: .soil_temperature_7_to_28cm),
                let st28_100 = self.getDeriverMap(variable: .soil_temperature_28_to_100cm)
            else {
                return nil
            }
            return .three(.mapped(st0_7), .mapped(st7_28), .mapped(st28_100)) { st0_7, st7_28, st28_100, _ in
                return DataAndUnit(zip(st0_7.data, zip(st7_28.data, st28_100.data)).map({
                    let (st0_7, (st7_28, st28_100)) = $0
                    return st0_7 * 0.07 + st7_28 * (0.28 - 0.07) + st28_100 * (1 - 0.28)
                }), st0_7.unit)
            }
        case .leaf_wetness_probability:
            guard
                let temperature = Reader.variableFromString("temperature_2m"),
                let dewpoint = self.getDeriverMap(variable: .dewpoint_2m),
                let precipitation = Reader.variableFromString("precipitation")
            else {
                return nil
            }
            return .three(.raw(temperature), .mapped(dewpoint), .raw(precipitation)) { temperature, dewpoint, precipitation, _ in
                return DataAndUnit(zip(zip(temperature.data, dewpoint.data), precipitation.data).map( {
                    let ((temperature, dewpoint), precipitation) = $0
                    return Meteorology.leafwetnessPorbability(temperature2mCelsius: temperature, dewpointCelsius: dewpoint, precipitation: precipitation)
                }), .percentage)
            }
        case .growing_degree_days_base_0_limit_50:
            guard let temperature = Reader.variableFromString("temperature_2m") else { return nil }
            return .one(.raw(temperature)) { temperature, time in
                let fractionOfDay = Float(time.dtSeconds) / 86400
                return DataAndUnit(temperature.data.map { max(min($0, 50), 0) * fractionOfDay }, .gddCelsius)
            }
        case .soil_moisture_index_0_to_7cm, .soil_moisture_index_7_to_28cm,
             .soil_moisture_index_28_to_100cm, .soil_moisture_index_100_to_255cm,
             .soil_moisture_index_0_to_100cm:
            guard compatibility.supportsEra5SoilMoistureIndices else { return nil }
            let moistureName = variable.rawValue.replacingOccurrences(of: "soil_moisture_index_", with: "soil_moisture_")
            guard let moistureVariable = ForecastSurfaceVariable(rawValue: moistureName),
                  let moisture = getDeriverMap(variable: moistureVariable) else { return nil }
            return .soilMoistureIndex(.mapped(moisture))
        case .snow_depth_water_equivalent:
            // snow depth in metre
            // water equivalent in millimetre, density in kg/m3
            guard
                let depth = Reader.variableFromString("snow_depth"),
                let density = Reader.variableFromString("snow_density")
            else {
                return nil
            }
            return .two(.raw(depth), .raw(density)) { depth, density, _ in
                return DataAndUnit(zip(depth.data, density.data).map({$0*$1}), .millimetre)
            }
        default:
            return nil
        }
    }
    
    
    func getDeriverMap(variable: ForecastVariable) -> DerivedMapping<Reader.MixingVar>? {
        switch variable {
        case .surface(let variable):
            return getDeriverMap(variable: variable.variable.remapped)
        case .pressure(let variable):
            return getDeriverMap(variable: variable)
        case .height(let variable):
            return getDeriverMap(variable: variable)
        }
        
    }
}


extension ForecastVariable {
    var onlySingleMember: Bool {
        switch self {
        case .surface(let surface):
            switch surface.variable {
            case .terrestrial_radiation, .terrestrial_radiation_instant:
                return true
            default:
                return false
            }
        case .pressure(_):
            return false
        case .height(_):
            return false
        }
    }
}
