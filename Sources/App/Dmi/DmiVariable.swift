import Foundation

/**
 List of all surface Dmi variables
 */
enum DmiSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cloud_cover_2m
    case pressure_msl
    case relative_humidity_2m

    case cloud_base
    case cloud_top

    case wind_speed_10m
    case wind_speed_50m
    case wind_speed_100m
    case wind_speed_150m
    case wind_speed_250m
    case wind_speed_350m
    case wind_speed_450m

    /// Wind direction has been corrected due to grid projection
    case wind_direction_10m
    case wind_direction_50m
    case wind_direction_100m
    case wind_direction_150m
    case wind_direction_250m
    case wind_direction_350m
    case wind_direction_450m

    case temperature_50m
    case temperature_100m
    case temperature_150m
    case temperature_250m

    case snowfall_water_equivalent
    case precipitation

    // case snow_depth_water_equivalent

    case wind_gusts_10m

    case shortwave_radiation
    case direct_radiation

    case surface_temperature
    case convective_inhibition
    case cape
    case visibility
    case freezing_level_height
    case snow_depth_water_equivalent
}

/**
 Types of pressure level variables
 */
enum DmiPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case relative_humidity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct DmiPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: DmiPressureVariableType
    let level: Int
}
/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias DmiVariable = SurfaceAndPressureVariable<DmiSurfaceVariable, DmiPressureVariable>
