import Foundation

/**
 List of all surface Kma variables
 */
enum KmaSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    /// Note: The provided cloud cover total is way too high
    // case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cloud_cover_2m
    case pressure_msl
    case relative_humidity_2m

    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_50m
    case wind_direction_50m

    case snowfall_water_equivalent
    /// Only downloaded and added to regular snow. Not stored on disk
    case snowfall_water_equivalent_convective
    case showers
    case precipitation

    // case snow_depth_water_equivalent

    case wind_gusts_10m

    case shortwave_radiation
    case direct_radiation

    case surface_temperature
    case cape
    case visibility
}

/**
 Types of pressure level variables
 */
enum KmaPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case relative_humidity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct KmaPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: KmaPressureVariableType
    let level: Int
}
/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias KmaVariable = SurfaceAndPressureVariable<KmaSurfaceVariable, KmaPressureVariable>
