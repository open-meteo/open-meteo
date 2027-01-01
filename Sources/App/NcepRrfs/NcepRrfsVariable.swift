// See docs/ncep-rrfs/README.md for RRFS products, GRIB inputs and processing details.

import Foundation

enum NcepRrfsSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    /// Fine dry organic aerosol mass concentration at 8 m above ground, in µg/m³.
    case pm2_5_total_organic_matter
    /// Last-hour mean total aerosol concentration at 8 m above ground, in µg/m³.
    case pm2_5
    case pm10
    /// Instantaneous column-integrated aerosol optical depth, dimensionless.
    case aerosol_optical_depth
    case snow_depth_water_equivalent
    /// Lowest detected cloud base, in metres above ground; may include scattered clouds.
    case cloud_base
    /// Ceiling diagnostic: lowest broken/overcast cloud base, in metres above ground.
    case cloud_ceiling
    /// Upper boundary of the cloud layer, in metres above ground; not its ceiling/base.
    case cloud_top
    case temperature_2m
    case relative_humidity_2m
    case pressure_msl
    case precipitation
    case snowfall_water_equivalent
    case snowfall
    case wind_gusts_10m
    /// Instantaneous maximum simulated radar reflectivity over the atmospheric column, in dBZ.
    case radar_reflectivity
    case visibility
    case shortwave_radiation
    case shortwave_radiation_clear_sky
    case diffuse_radiation
    case categorical_freezing_rain
    case surface_temperature
    case snow_depth
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cape
    case convective_inhibition
    case boundary_layer_height
    case total_column_integrated_water_vapour
    case freezing_level_height
    case sensible_heat_flux
    case latent_heat_flux
    case lifted_index
    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_30m
    case wind_direction_30m
    case wind_speed_50m
    case wind_direction_50m
    case wind_speed_80m
    case wind_direction_80m
    case wind_speed_100m
    case wind_direction_100m
    case wind_speed_160m
    case wind_direction_160m
    case wind_speed_320m
    case wind_direction_320m
    case temperature_30m
    case temperature_50m
    case temperature_80m
    case temperature_100m
    case temperature_160m
    case temperature_320m
    case soil_temperature_0cm
    case soil_moisture_0cm
    case soil_temperature_1cm
    case soil_moisture_1cm
    case soil_temperature_4cm
    case soil_moisture_4cm
    case soil_temperature_10cm
    case soil_moisture_10cm
    case soil_temperature_30cm
    case soil_moisture_30cm
    case soil_temperature_60cm
    case soil_moisture_60cm
    case soil_temperature_100cm
    case soil_moisture_100cm
    case soil_temperature_160cm
    case soil_moisture_160cm
    case soil_temperature_300cm
    case soil_moisture_300cm
}

enum NcepRrfs15MinVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    /// Lowest detected cloud base, in metres above ground; may include scattered clouds.
    case cloud_base
    /// Ceiling diagnostic: lowest broken/overcast cloud base, in metres above ground.
    case cloud_ceiling
    /// Upper boundary of the cloud layer, in metres above ground; not its ceiling/base.
    case cloud_top
    case temperature_2m
    case relative_humidity_2m
    case pressure_msl
    case precipitation
    case snowfall_water_equivalent
    case snowfall
    case wind_gusts_10m
    /// Instantaneous maximum simulated radar reflectivity over the atmospheric column, in dBZ.
    case radar_reflectivity
    case visibility
    case shortwave_radiation
    case diffuse_radiation
    case categorical_freezing_rain
    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_80m
    case wind_direction_80m
}

enum NcepRrfsEnsembleSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    /// Instantaneous column-integrated aerosol optical depth, dimensionless.
    case aerosol_optical_depth
    case temperature_2m
    case relative_humidity_2m
    case pressure_msl
    case precipitation
    case snowfall_water_equivalent
    case snowfall
    case wind_gusts_10m
    /// Instantaneous maximum simulated radar reflectivity over the atmospheric column, in dBZ.
    case radar_reflectivity
    case visibility
    case shortwave_radiation
    case categorical_freezing_rain
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cape
    case convective_inhibition
    case total_column_integrated_water_vapour
    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_80m
    case wind_direction_80m
    case wind_speed_160m
    case wind_direction_160m
    case wind_speed_320m
    case wind_direction_320m
}

enum NcepRrfsPressureVariableType: String, StringEnumHashable, CaseIterable, RawRepresentableString {
    case temperature, relative_humidity, geopotential_height, wind_speed, wind_direction, vertical_velocity
}

protocol NcepRrfsPressureSchema {
    static var levels: [Int] { get }
    static var types: [NcepRrfsPressureVariableType] { get }
}

enum NcepRrfsDeterministicPressureSchema: NcepRrfsPressureSchema {
    static let levels = [50, 70, 100] + Array(stride(from: 125, through: 1000, by: 25))
    static let types = NcepRrfsPressureVariableType.allCases
}

enum NcepRrfsEnsemblePressureSchema: NcepRrfsPressureSchema {
    static let levels = [250, 300, 400, 500, 600, 700, 750, 800, 850, 900, 925, 950, 975, 1000]
    static let types: [NcepRrfsPressureVariableType] = [.temperature, .relative_humidity, .geopotential_height, .wind_speed, .wind_direction]
}

struct NcepRrfsPressureField: PressureVariableRespresentable {
    let variable: NcepRrfsPressureVariableType
    let level: Int
}

struct NcepRrfsPressureVariable<Schema: NcepRrfsPressureSchema>: GenericVariable {
    let variable: NcepRrfsPressureVariableType
    let level: Int
    var rawValue: String { "\(variable.rawValue)_\(level)hPa" }
    init(variable: NcepRrfsPressureVariableType, level: Int) {
        self.variable = variable
        self.level = level
    }
    init?(rawValue: String) {
        guard let field = NcepRrfsPressureField(rawValue: rawValue), field.rawValue == rawValue,
              Schema.levels.contains(field.level), Schema.types.contains(field.variable) else { return nil }
        self.init(variable: field.variable, level: field.level)
    }

    static var allVariables: [Self] {
        Schema.levels.flatMap { level in Schema.types.map { Self(variable: $0, level: level) } }
    }
}

typealias NcepRrfsConusPressureVariable = NcepRrfsPressureVariable<NcepRrfsDeterministicPressureSchema>
typealias NcepRrfsEnsemblePressureVariable = NcepRrfsPressureVariable<NcepRrfsEnsemblePressureSchema>
typealias NcepRrfsVariable = SurfaceAndPressureVariable<NcepRrfsSurfaceVariable, NcepRrfsConusPressureVariable>
typealias NcepRrfsEnsembleVariable = SurfaceAndPressureVariable<NcepRrfsEnsembleSurfaceVariable, NcepRrfsEnsemblePressureVariable>
