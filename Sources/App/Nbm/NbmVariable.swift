import Foundation

/**
 List of all surface NBM variables to download
 */
enum NbmSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case cloud_cover
    case relative_humidity_2m
    case precipitation
    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_80m
    case wind_direction_80m
    case snow_depth
    case snowfall
    case snowfall_water_equivalent
    case snowfall_height
    case wind_gusts_10m
    case shortwave_radiation
    case cape
    case visibility
    case thunderstorm_probability
    case precipitation_probability
    case rain_probability
    case freezing_rain_probability
    case ice_pellets_probability
    case snowfall_probability
    case surface_temperature
}

/**
 Types of pressure level variables
 */
enum NbmPressureVariableType: String, StringEnumHashable, CaseIterable, RawRepresentableString {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case cloud_cover
    case relative_humidity
    case vertical_velocity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct NbmPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: NbmPressureVariableType
    let level: Int
}
