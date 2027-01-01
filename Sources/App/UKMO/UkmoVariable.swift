import Foundation

/**
 List of all surface Ukmo variables
 */
enum UkmoSurfaceVariable: String, StringEnumHashable, CaseIterable, UkmoVariableDownloadable, GenericVariableMixable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cloud_cover_2m
    case cloud_base
    // case cloud_top

    case pressure_msl
    case relative_humidity_2m

    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m

    case precipitation
    case snowfall_water_equivalent
    case rain
    case hail
    case showers
    case freezing_level_height

    case cape
    case convective_inhibition

    case surface_temperature
    case visibility
    case snow_depth_water_equivalent

    case shortwave_radiation
    case direct_radiation
    case uv_index

    func getNcFileName(domain: UkmoDomain, forecastHour: Int, run: Timestamp) -> String? {
        switch domain {
        case .global_deterministic_10km:
            switch self {
            case .showers, .snowfall_water_equivalent, .hail:
                // Global has only instantaneous rates for snow and showers
                return nil
            case .cloud_base:
                return nil
            case .uv_index:
                return nil
            case .freezing_level_height:
                return nil
            default:
                break
            }
        case .global_ensemble_20km:
            if forecastHour == 0 {
                switch self {
                case .precipitation, .rain, .hail, .snowfall_water_equivalent, .showers:
                    return nil
                default:
                    break
                }
            }
            switch self {
            case .temperature_2m:
                return "temperature_at_screen_level"
            case .surface_temperature:
                return "temperature_at_surface"
            case .cloud_cover:
                return "cloud_amount_of_total_cloud"
            case .relative_humidity_2m:
                return "relative_humidity_at_screen_level"
            case .precipitation:
                return forecastHour <= 132 ? "precipitation_accumulation-PT01H" : "precipitation_accumulation-PT03H"
            case .showers:
                return forecastHour <= 132 ? "rainfall_accumulation_from_convection-PT01H" : "rainfall_accumulation_from_convection-PT03H"
            case .wind_gusts_10m:
                return "wind_gust_at_10m"
            case .pressure_msl:
                return "pressure_at_mean_sea_level"
            case .shortwave_radiation:
                // Solar radiation is instant. De-averaging only produces acceptable results for 1-hourly data.
                // Data after 132 hours is 3 hourly
                return forecastHour <= 132 ? "radiation_flux_in_shortwave_total_downward_at_surface" : nil
            case .direct_radiation:
                // Solar radiation is instant. De-averaging only produces acceptable results for 1-hourly data.
                // Data after 132 hours is 3 hourly
                return forecastHour <= 132 ? "radiation_flux_in_shortwave_direct_downward_at_surface" : nil
            case .snowfall_water_equivalent:
                return forecastHour <= 132 ? "snowfall_accumulation-PT01H" : "snowfall_accumulation-PT03H"
            case .wind_speed_10m:
                return "wind_speed_at_10m"
            case .snow_depth_water_equivalent:
                return "snow_depth_water_equivalent"
            case .wind_direction_10m:
                return "wind_direction_at_10m"
            case .visibility:
                return "visibility_at_screen_level"
            case .cape:
                return "CAPE_surface"
            default:
                return nil
            }
        case .uk_deterministic_2km:
            switch self {
            case .convective_inhibition:
                return nil
            default:
                break
            }
        case .uk_ensemble_2km:
            if forecastHour == 0 {
                switch self {
                case .precipitation, .rain, .hail, .snowfall_water_equivalent, .showers, .shortwave_radiation, .direct_radiation, .wind_gusts_10m, .cape, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high, .surface_temperature, .snow_depth_water_equivalent:
                    return nil
                default:
                    break
                }
            }
            switch self {
            case .temperature_2m:
                return "temperature_at_screen_level"
            case .surface_temperature:
                return "temperature_at_surface"
            case .cloud_cover:
                return "cloud_amount_of_total_cloud"
            case .cloud_cover_low:
                return "cloud_amount_of_low_cloud"
            case .cloud_cover_mid:
                return "cloud_amount_of_medium_cloud"
            case .cloud_cover_high:
                return "cloud_amount_of_high_cloud"
            case .relative_humidity_2m:
                return "relative_humidity_at_screen_level"
            case .precipitation:
                return "precipitation_accumulation-PT01H"
            case .rain:
                return "rainfall_accumulation-PT01H"
            case .wind_gusts_10m:
                return "wind_gust_at_10m"
            case .pressure_msl:
                return "pressure_at_mean_sea_level"
            case .shortwave_radiation:
                return "radiation_flux_in_shortwave_total_downward_at_surface"
            case .direct_radiation:
                return "radiation_flux_in_shortwave_direct_downward_at_surface"
            case .snowfall_water_equivalent:
                return "snowfall_accumulation-PT01H"
            case .wind_speed_10m:
                return "wind_speed_at_10m"
            case .snow_depth_water_equivalent:
                return "snow_depth_water_equivalent"
            case .wind_direction_10m:
                return "wind_direction_at_10m"
            case .visibility:
                return "visibility_at_screen_level"
            case .cape:
                return "CAPE_surface"
            default:
                return nil
            }
        case .uk_ensemble_mean_2km, .global_ensemble_mean_20km:
            fatalError()
        }

        switch self {
        case .cape:
            return "CAPE_surface"
        case .convective_inhibition:
            return "CIN_surface"
        case .cloud_cover_high:
            return "cloud_amount_of_high_cloud"
        case .temperature_2m:
            return "temperature_at_screen_level"
        case .cloud_cover:
            return "cloud_amount_of_total_cloud"
        case .cloud_cover_low:
            return  "cloud_amount_of_low_cloud"
        case .cloud_cover_mid:
            return  "cloud_amount_of_medium_cloud"
        case .cloud_cover_2m:
            return "fog_fraction_at_screen_level"
        case .cloud_base:
            return "height_AGL_at_cloud_base_where_cloud_cover_2p5_oktas"
        case .pressure_msl:
            return "pressure_at_mean_sea_level"
        case .relative_humidity_2m:
            return "relative_humidity_at_screen_level"
        case .wind_speed_10m:
            return "wind_speed_at_10m"
        case .wind_direction_10m:
            return "wind_direction_at_10m"
        case .wind_gusts_10m:
            return "wind_gust_at_10m"
        case .precipitation:
            // return "precipitation_rate"
            // hourly until 57
            if domain == .global_deterministic_10km {
                if forecastHour >= 150 {
                    return "precipitation_accumulation-PT06H"
                }
                if forecastHour >= 57 {
                    return forecastHour % 3 == 0 ? "precipitation_accumulation-PT03H" : nil
                }
            }
            return "precipitation_accumulation-PT01H" // "precipitation_rate"
        case .snowfall_water_equivalent:
            return "snowfall_accumulation-PT01H"
        case .rain:
            // NOTE "rainfall_rate" is instantanous -> therefore the sum would be wrong
            // hourly until 57
            if forecastHour >= 150 {
                return "rainfall_accumulation-PT06H"
            }
            if forecastHour >= 57 && [UkmoDomain.global_deterministic_10km, .global_ensemble_20km].contains(domain) {
                return "rainfall_accumulation-PT03H"
            }
            return "rainfall_accumulation-PT01H" // "rainfall_rate"
        case .hail:
            return "hail_fall_accumulation-PT01H"
        case .showers:
            return nil // "rainfall_rate_from_convection"
        case .freezing_level_height:
            return "height_AGL_at_freezing_level"
        case .surface_temperature:
            return "temperature_at_surface"
        case .visibility:
            return "visibility_at_screen_level"
        case .snow_depth_water_equivalent:
            return "snow_depth_water_equivalent"
        case .shortwave_radiation:
            if forecastHour > 54 && [UkmoDomain.global_deterministic_10km, .global_ensemble_20km].contains(domain) {
                return nil
            }
            return "radiation_flux_in_shortwave_total_downward_at_surface"
        case .direct_radiation:
            // Solar radiation is instant. Deaveraging only procudes acceptable results for 1-hourly data.
            // Data after 54 hours is 3 hourly
            if forecastHour > 54 && [UkmoDomain.global_deterministic_10km, .global_ensemble_20km].contains(domain) {
                return nil
            }
            return "radiation_flux_in_shortwave_direct_downward_at_surface"
        case .uv_index:
            return "radiation_flux_in_uv_downward_at_surface"
        }
    }

    var skipHour0: Bool {
        switch self {
        case .precipitation, .rain, .hail, .snowfall_water_equivalent, .showers:
            return true
        default:
            return false
        }
    }

    var multiplyAdd: (offset: Float, scalefactor: Float)? {
        switch self {
        case .temperature_2m, .surface_temperature:
            return (-273.15, 1) // kelvin to celsius
        case .cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high, .cloud_cover_2m:
            return (0, 100) // fraction to %
        case .relative_humidity_2m:
            return (0, 100) // fraction to %
        case .precipitation, .rain, .snowfall_water_equivalent, .showers, .hail:
            return (0, 1000) // m to mm
        case .uv_index:
            // 0.025 m2/W to get the uv index
            // compared to https://www.aemet.es/es/eltiempo/prediccion/radiacionuv
            return (0, 1 / 0.25)
        case .pressure_msl:
            return (0, 1 / 100)
        default:
            return nil
        }
    }

    func withLevel(level: Float) -> UkmoSurfaceVariable {
        return self
    }
}

/**
 Types of pressure level variables
 */
enum UkmoPressureVariableType: String, StringEnumHashable, CaseIterable {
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
struct UkmoPressureVariable: PressureVariableRespresentable, UkmoVariableDownloadable, Hashable, GenericVariableMixable {
    let variable: UkmoPressureVariableType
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

    func getNcFileName(domain: UkmoDomain, forecastHour: Int, run: Timestamp) -> String? {
        switch domain {
        case .global_deterministic_10km, .global_ensemble_20km:
            break
        case .uk_deterministic_2km, .uk_ensemble_2km:
            if variable == .vertical_velocity {
                return nil
            }
        case .uk_ensemble_mean_2km, .global_ensemble_mean_20km:
            fatalError()
        }

        switch variable {
        case .temperature:
            return "temperature_on_pressure_levels"
        case .wind_speed:
            return "wind_speed_on_pressure_levels"
        case .wind_direction:
            return "wind_direction_on_pressure_levels"
        case .geopotential_height:
            return "geopotential_height_on_pressure_levels"
        case .relative_humidity:
            return "relative_humidity_on_pressure_levels"
        case .vertical_velocity:
            return "wind_vertical_velocity_on_pressure_levels"
        }
    }

    func withLevel(level: Float) -> UkmoPressureVariable {
        return UkmoPressureVariable(variable: variable, level: Int(level))
    }
}

/**
 Types of height level variables
 */
enum UkmoHeightVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_speed
    case wind_direction
    case cloud_cover
}

/**
 A height level variable on a given level in hPa / mb
 */
struct UkmoHeightVariable: HeightVariableRespresentable, UkmoVariableDownloadable, Hashable, GenericVariableMixable {
    let variable: UkmoHeightVariableType
    let level: Int
    
    /// Only instantiate variable it level is valid
    static func valid(level: Int) -> Bool {
        return [20, 30, 50, 75, 100, 150, 200, 250, 300, 400, 500, 600, 700, 800, 1000, 1250, 1500, 1750, 2000,
         2250, 2500, 2750, 3000, 3250, 3500, 3750, 4000, 4500, 5000, 5500, 6000].contains(level)
    }

    var skipHour0: Bool {
        return false
    }

    var multiplyAdd: (offset: Float, scalefactor: Float)? {
        switch variable {
        case .temperature:
            return (-273.15, 1) // kelvin to celsius
        case .cloud_cover:
            return (0, 100) // fraction to %
        default:
            return nil
        }
    }

    func getNcFileName(domain: UkmoDomain, forecastHour: Int, run: Timestamp) -> String? {
        switch domain {
        case .global_deterministic_10km, .global_ensemble_20km:
            return nil
        case .uk_deterministic_2km, .uk_ensemble_2km:
            break
        case .uk_ensemble_mean_2km, .global_ensemble_mean_20km:
            fatalError()
        }
        switch variable {
        case .temperature:
            return "temperature_on_height_levels"
        case .wind_speed:
            return "wind_speed_on_height_levels"
        case .wind_direction:
            return "wind_direction_on_height_levels"
        case .cloud_cover:
            return "cloud_amount_on_height_levels"
        }
    }

    func withLevel(level: Float) -> UkmoHeightVariable {
        return UkmoHeightVariable(variable: variable, level: Int(level))
    }
}

/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias UkmoVariable = SurfacePressureAndHeightVariable<UkmoSurfaceVariable, UkmoPressureVariable, UkmoHeightVariable>

protocol UkmoVariableDownloadable: GenericVariable {
    var skipHour0: Bool { get }
    var multiplyAdd: (offset: Float, scalefactor: Float)? { get }
    func getNcFileName(domain: UkmoDomain, forecastHour: Int, run: Timestamp) -> String?
    func withLevel(level: Float) -> Self
}

enum UkmoGlobalDeterministicSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case cloud_cover_2m
//    case cloud_base
    // case cloud_top

    case pressure_msl
    case relative_humidity_2m

    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m

    case precipitation
//    case snowfall_water_equivalent
    case showers
//    case hail
//    case showers
//    case freezing_level_height

    case cape
    case convective_inhibition

    case surface_temperature
    case visibility
    case snow_depth_water_equivalent

    case shortwave_radiation
    case direct_radiation
//    case uv_index
}



enum UkmoUkvEnsembleVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
//    case cloud_cover_2m
//    case cloud_base
//    // case cloud_top
//
    case pressure_msl
    case relative_humidity_2m
//
    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m
//
//    case precipitation
    case snowfall_water_equivalent
    case precipitation
    case rain
//    case hail
//    case showers
//    case freezing_level_height
//
    case cape
//    case convective_inhibition
//
    case surface_temperature
    case visibility
    case snow_depth_water_equivalent
//
    case shortwave_radiation
    case direct_radiation
////    case uv_index
}


enum UkmoGlobalEnsembleVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case temperature_2m
    case cloud_cover
//    case cloud_cover_low
//    case cloud_cover_mid
//    case cloud_cover_high
//    case cloud_cover_2m
//    case cloud_base
//    // case cloud_top
//
    case pressure_msl
    case relative_humidity_2m
//
    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m
//
//    case precipitation
    case snowfall_water_equivalent
    case precipitation
//    case hail
//    case showers
//    case freezing_level_height
//
    case cape
//    case convective_inhibition
//
    case surface_temperature
    case visibility
    case snow_depth_water_equivalent
//
    case shortwave_radiation
    case direct_radiation
////    case uv_index
}
