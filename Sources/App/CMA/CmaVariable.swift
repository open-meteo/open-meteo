import Foundation

/// Required additions to a GFS variable to make it downloadable
protocol CmaVariableDownloadable: GenericVariable, Hashable {
    var multiplyAdd: (multiply: Float, add: Float)? { get }
}

enum CmaSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariableMixable, CmaVariableDownloadable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case pressure_msl
    case relative_humidity_2m

    case shortwave_radiation
    case shortwave_radiation_clear_sky

    case wind_v_component_10m
    case wind_u_component_10m
    case wind_v_component_30m
    case wind_u_component_30m
    case wind_v_component_50m
    case wind_u_component_50m
    case wind_v_component_70m
    case wind_u_component_70m
    case wind_v_component_100m
    case wind_u_component_100m
    case wind_v_component_120m
    case wind_u_component_120m
    case wind_v_component_140m
    case wind_u_component_140m
    case wind_v_component_160m
    case wind_u_component_160m
    case wind_v_component_180m
    case wind_u_component_180m
    case wind_v_component_200m
    case wind_u_component_200m
    case wind_gusts_10m

    case precipitation
    case precipitation_type
    case showers
    case snowfall
    case surface_temperature
    case snow_depth
    case cape
    case convective_inhibition
    case lifted_index
    case visibility

    case soil_temperature_0_to_10cm
    case soil_temperature_10_to_40cm
    case soil_temperature_40_to_100cm
    case soil_temperature_100_to_200cm

    case soil_moisture_0_to_10cm
    case soil_moisture_10_to_40cm
    case soil_moisture_40_to_100cm
    case soil_moisture_100_to_200cm

    var multiplyAdd: (multiply: Float, add: Float)? {
        switch self {
        case .temperature_2m, .surface_temperature, .soil_temperature_0_to_10cm, .soil_temperature_10_to_40cm, .soil_temperature_40_to_100cm, .soil_temperature_100_to_200cm:
            return (1, -273.15)
        case .snowfall:
            return (100, 0)
        case .shortwave_radiation, .shortwave_radiation_clear_sky:
            return (1 / 10000, 0)
        case .pressure_msl:
            return (1 / 100, 0)
        default:
            return nil
        }
    }
}

/**
 Types of pressure level variables
 */
enum CmaPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case vertical_velocity
    case relative_humidity
    case cloud_cover
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct CmaPressureVariable: PressureVariableRespresentable, Hashable, GenericVariableMixable, CmaVariableDownloadable {
    let variable: CmaPressureVariableType
    let level: Int

    var multiplyAdd: (multiply: Float, add: Float)? {
        switch variable {
        case .temperature:
            return (1, -273.15)
        default:
            return nil
        }
    }
}

/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias CmaVariable = SurfaceAndPressureVariable<CmaSurfaceVariable, CmaPressureVariable>
