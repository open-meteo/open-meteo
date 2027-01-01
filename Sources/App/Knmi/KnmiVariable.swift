import Foundation

/**
 List of all surface Knmi variables
 */
enum KnmiSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case pressure_msl
    case relative_humidity_2m

    case wind_speed_10m
    case wind_speed_50m
    case wind_speed_100m
    case wind_speed_200m
    case wind_speed_300m

    /// Wind direction has been corrected due to grid projection
    case wind_direction_10m
    case wind_direction_50m
    case wind_direction_100m
    case wind_direction_200m
    case wind_direction_300m

    case temperature_50m
    case temperature_100m
    case temperature_200m
    case temperature_300m

    case snowfall_water_equivalent
    case rain
    case precipitation

    case surface_temperature
    case visibility
    case snow_depth
    case snow_depth_water_equivalent

    case wind_gusts_10m

    case shortwave_radiation
}

/**
 Types of pressure level variables
 */
enum KnmiPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_speed
    case wind_direction
    case geopotential_height
    case relative_humidity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct KnmiPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: KnmiPressureVariableType
    let level: Int
}
/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias KnmiVariable = SurfaceAndPressureVariable<KnmiSurfaceVariable, KnmiPressureVariable>
