import Foundation

/**
 List of all surface MeteoSwiss variables
 */
enum MeteoSwissSurfaceVariable: String, StringEnumHashable, CaseIterable, MeteoSwissVariableDownloadable, GenericVariableMixable {
    
    case temperature_2m
    //case albedo
    //case latent_heat_flux
    //case sensible_heat_flux
    ///
    case shortwave_radiation
    case direct_radiation
    //case longwave_radiation
    /// using most unstable
    case cape
    /// ceiling
    case cloud_base
    /// using most unstable
    case convective_inhibition
    case cloud_cover
    /// 800 hPa to ground
    case cloud_cover_low
    /// 400 - 800 hpa
    case cloud_cover_mid
    /// 0-400 hpa
    case cloud_cover_high
    
    case sunshine_duration
    case freezing_level_height
    case snow_depth
    case pressure_msl
    case snowfall_height
    case relative_humidity_2m
    
    //case temperature_2m_max
    //case temperature_2m_min
    case precipitation
    //case snow_temperature
    case surface_temperature
    case wind_u_component_10m
    case wind_v_component_10m
    case wind_gusts_10m
    
    /// z0 surface
    //case roughness_length

    

    var skipHour0: Bool {
        switch self {
        case .precipitation:
            return true
        default:
            return false
        }
    }

    var multiplyAdd: (offset: Float, scalefactor: Float)? {
        switch self {
        case .temperature_2m, .surface_temperature, .relative_humidity_2m:
            // RH is dewpoint initially
            return (-273.15, 1) // kelvin to celsius
        case .pressure_msl:
            return (0, 1 / 100)
        default:
            return nil
        }
    }

    
    var gribName: String {
        switch self {
        case .shortwave_radiation:
            // Diffuse radiation is selected here. Direct radiation is added in the downloader
            return "ASWDIFD_S"
        case .direct_radiation:
            return "ASWDIR_S"
        case .cape:
            return "CAPE_ML"
        case .cloud_base:
            return "CEILING"
        case .convective_inhibition:
            return "CIN_ML"
        case .cloud_cover:
            return "CLCT"
        case .cloud_cover_low:
            return "CLCL"
        case .cloud_cover_mid:
            return "CLCM"
        case .cloud_cover_high:
            return "CLCH"
        case .sunshine_duration:
            return "DURSUN"
        case .freezing_level_height:
            return "HZEROCL"
        case .snow_depth:
            return "H_SNOW"
        case .pressure_msl:
            return "PMSL"
        case .snowfall_height:
            return "SNOWLMT"
        case .relative_humidity_2m:
            // dewpoint selected, converted to RH later
            return "TD_2M"
        case .temperature_2m:
            return "T_2M"
        case .precipitation:
            return "TOT_PREC"
        case .surface_temperature:
            return "T_G"
        case .wind_u_component_10m:
            return "U_10M"
        case .wind_v_component_10m:
            return "V_10M"
        case .wind_gusts_10m:
            return "VMAX_10M"
        }
    }
}

/**
 Types of pressure level variables
 */
enum MeteoSwissPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_speed
    case wind_direction
    case geopotential_height
    case relative_humidity
    case vertical_velocity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct MeteoSwissPressureVariable: PressureVariableRespresentable, MeteoSwissVariableDownloadable, Hashable, GenericVariableMixable {
    var gribName: String {
        fatalError()
    }
    
    
    
    let variable: MeteoSwissPressureVariableType
    let level: Int

    var skipHour0: Bool {
        return false
    }

    var multiplyAdd: (offset: Float, scalefactor: Float)? {
        switch variable {
        case .temperature:
            return (-273.15, 1) // kelvin to celsius
        case .relative_humidity:
            return (0, 100) // fraction to %
        default:
            return nil
        }
    }

    func withLevel(level: Float) -> MeteoSwissPressureVariable {
        return MeteoSwissPressureVariable(variable: variable, level: Int(level))
    }
}

/**
 Types of height level variables
 */
enum MeteoSwissHeightVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case pressure
}

/**
 A height level variable on a given metre above ground
 */
struct MeteoSwissHeightVariable: HeightVariableRespresentable, MeteoSwissVariableDownloadable, Hashable, GenericVariableMixable {
    let variable: MeteoSwissHeightVariableType
    let level: Int

    
    var gribName: String {
        fatalError()
    }
    

    var skipHour0: Bool {
        return false
    }

    var multiplyAdd: (offset: Float, scalefactor: Float)? {
        switch variable {
        case .temperature:
            return (-273.15, 1) // kelvin to celsius
        default:
            return nil
        }
    }
}

/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias MeteoSwissVariable = SurfacePressureAndHeightVariable<MeteoSwissSurfaceVariable, MeteoSwissPressureVariable, MeteoSwissHeightVariable>

protocol MeteoSwissVariableDownloadable: GenericVariable {
    var skipHour0: Bool { get }
    var multiplyAdd: (offset: Float, scalefactor: Float)? { get }
    var gribName: String { get }
}
