import Foundation

protocol EcmwfVariableDownloadable: GenericVariable {
}

enum EcmwfWaveVariable: String, StringEnumHashable, CaseIterable, EcmwfVariableDownloadable, GenericVariableMixable {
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
    case wave_mean_zero_crossing_period // Mean zero-crossing wave period

    var gribName: String? {
        // mp2    Mean zero-crossing wave period
        switch self {
        case .wave_direction:
            return "mwd"
        case .wave_height:
            return "swh" // Significant height of combined wind waves and swell
        case .wave_period:
            return "mwp"
        case .wave_peak_period:
            return "pp1d"
        case .wave_mean_zero_crossing_period:
            return "mp2"
        case .wave_height_10_to_12s:
            return "h1012"
        case .wave_height_12_to_14s:
            return "h1214"
        case .wave_height_14_to_17s:
            return "h1417"
        case .wave_height_17_to_21s:
            return "h1721"
        case .wave_height_21_to_25s:
            return "h2125"
        case .wave_height_25_to_30s:
            return "h2530"
        case .wave_drag_coefficient:
            return "cdww"
        }
    }
}

/// Download union, including ingestion-only inputs and fields from legacy products.
/// Use the product-specific reader schemas for modern IFS and AIFS API readers.
enum EcmwfVariable: String, StringEnumHashable, CaseIterable, EcmwfVariableDownloadable, GenericVariableMixable {
    case precipitation
    /**
     0 = No precipitation
     1 = Rain
     3 = Freezing rain (i.e. supercooled raindrops which freeze on contact with the ground and other surfaces)
     5 = Snow
     6 = Wet snow (i.e. snow particles which are starting to melt)
     7 = Mixture of rain and snow
     8 = Ice pellets
     12 = Freezing drizzle (i.e. supercooled drizzle which freezes on contact with the ground and other surfaces)
     */
    case precipitation_type
    case snowfall_water_equivalent
    /// only in AIFS025_single
    case showers
    /// only in aifs
    //case dew_point_2m
    case snow_depth_water_equivalent
    case snow_depth
    case runoff
    case soil_temperature_0_to_7cm
    case soil_temperature_7_to_28cm
    case soil_temperature_28_to_100cm
    case soil_temperature_100_to_255cm
    case soil_moisture_0_to_7cm
    case soil_moisture_7_to_28cm
    case soil_moisture_28_to_100cm
    case soil_moisture_100_to_255cm
    case cape
    case shortwave_radiation
    case surface_temperature
    case geopotential_height_1000hPa
    case geopotential_height_925hPa
    case geopotential_height_850hPa
    case geopotential_height_700hPa
    case geopotential_height_600hPa
    case geopotential_height_500hPa
    case geopotential_height_400hPa
    case geopotential_height_300hPa
    case geopotential_height_250hPa
    case geopotential_height_200hPa
    case geopotential_height_150hPa
    case geopotential_height_100hPa
    case geopotential_height_50hPa
    case geopotential_height_10hPa
    case wind_v_component_1000hPa
    case wind_v_component_925hPa
    case wind_v_component_850hPa
    case wind_v_component_700hPa
    case wind_v_component_600hPa
    case wind_v_component_500hPa
    case wind_v_component_400hPa
    case wind_v_component_300hPa
    case wind_v_component_250hPa
    case wind_v_component_200hPa
    case wind_v_component_150hPa
    case wind_v_component_100hPa
    case wind_v_component_50hPa
    case wind_v_component_10hPa
    case wind_u_component_1000hPa
    case wind_u_component_925hPa
    case wind_u_component_850hPa
    case wind_u_component_700hPa
    case wind_u_component_600hPa
    case wind_u_component_500hPa
    case wind_u_component_400hPa
    case wind_u_component_300hPa
    case wind_u_component_250hPa
    case wind_u_component_200hPa
    case wind_u_component_150hPa
    case wind_u_component_100hPa
    case wind_u_component_50hPa
    case wind_u_component_10hPa
    case vertical_velocity_1000hPa
    case vertical_velocity_925hPa
    case vertical_velocity_850hPa
    case vertical_velocity_700hPa
    case vertical_velocity_600hPa
    case vertical_velocity_500hPa
    case vertical_velocity_400hPa
    case vertical_velocity_300hPa
    case vertical_velocity_250hPa
    case vertical_velocity_200hPa
    case vertical_velocity_150hPa
    case vertical_velocity_100hPa
    case vertical_velocity_50hPa
    case vertical_velocity_10hPa
    case temperature_1000hPa
    case temperature_925hPa
    case temperature_850hPa
    case temperature_700hPa
    case temperature_600hPa
    case temperature_500hPa
    case temperature_400hPa
    case temperature_300hPa
    case temperature_250hPa
    case temperature_200hPa
    case temperature_150hPa
    case temperature_100hPa
    case temperature_50hPa
    case temperature_10hPa
    case relative_humidity_1000hPa
    case relative_humidity_925hPa
    case relative_humidity_850hPa
    case relative_humidity_700hPa
    case relative_humidity_600hPa
    case relative_humidity_500hPa
    case relative_humidity_400hPa
    case relative_humidity_300hPa
    case relative_humidity_250hPa
    case relative_humidity_200hPa
    case relative_humidity_150hPa
    case relative_humidity_100hPa
    case relative_humidity_50hPa
    case relative_humidity_10hPa
    case pressure_msl
    case total_column_integrated_water_vapour
    case wind_v_component_10m
    case wind_u_component_10m
    case wind_v_component_100m
    case wind_u_component_100m
    case specific_humidity_1000hPa
    case specific_humidity_925hPa
    case specific_humidity_850hPa
    case specific_humidity_700hPa
    case specific_humidity_600hPa
    case specific_humidity_500hPa
    case specific_humidity_400hPa
    case specific_humidity_300hPa
    case specific_humidity_250hPa
    case specific_humidity_200hPa
    case specific_humidity_150hPa
    case specific_humidity_100hPa
    case specific_humidity_50hPa
    case specific_humidity_10hPa
    case temperature_2m
    case temperature_2m_min
    case temperature_2m_max
    /*case relative_vorticity_1000hPa
    case relative_vorticity_925hPa
    case relative_vorticity_850hPa
    case relative_vorticity_700hPa
    case relative_vorticity_600hPa
    case relative_vorticity_500hPa
    case relative_vorticity_400hPa
    case relative_vorticity_300hPa
    case relative_vorticity_250hPa
    case relative_vorticity_200hPa
    case relative_vorticity_100hPa
    case relative_vorticity_50hPa
    case divergence_of_wind_1000hPa
    case divergence_of_wind_925hPa
    case divergence_of_wind_850hPa
    case divergence_of_wind_700hPa
    case divergence_of_wind_600hPa
    case divergence_of_wind_500hPa
    case divergence_of_wind_400hPa
    case divergence_of_wind_300hPa
    case divergence_of_wind_250hPa
    case divergence_of_wind_200hPa
    case divergence_of_wind_100hPa
    case divergence_of_wind_50hPa*/

    case wind_gusts_10m

    case cloud_cover
    case cloud_cover_low // Cloudcover low/mid/high are calculated while downloading
    case cloud_cover_mid
    case cloud_cover_high

    /// Generated while downloading
    case relative_humidity_2m
    
    case ocean_u_current
    case ocean_v_current
    
    case sea_ice_thickness
    case sea_level_height_msl
    
    // Since End of 2025, "snow albedo" is available. It always show 85% for non snow. If albedo should be added, calculate it 1-ssrd/ssr
    

    static let pressure_levels = [1000, 925, 850, 700, 600, 500, 400, 300, 250, 200, 150, 100, 50]

    /// Pressure fields use the hPa suffix; soil fields also have a GRIB level.
    var isPressureLevel: Bool {
        switch weatherField.variable {
        case .pressure, .specificHumidity: return true
        default: return false
        }
    }

    /// pressure level in hPa or meter in the grib files
    var level: Int? {
        switch self {
        case .precipitation, .precipitation_type, .snowfall_water_equivalent, .showers, .runoff, .snow_depth_water_equivalent, .snow_depth: return nil
        case .soil_temperature_0_to_7cm: return 1
        case .soil_temperature_7_to_28cm: return 2
        case .soil_temperature_28_to_100cm: return 3
        case .soil_temperature_100_to_255cm: return 4
        case .surface_temperature: return nil
        case .geopotential_height_1000hPa: return 1000
        case .geopotential_height_925hPa: return 925
        case .geopotential_height_850hPa: return 850
        case .geopotential_height_700hPa: return 700
        case .geopotential_height_600hPa: return 600
        case .geopotential_height_500hPa: return 500
        case .geopotential_height_400hPa: return 400
        case .geopotential_height_300hPa: return 300
        case .geopotential_height_250hPa: return 250
        case .geopotential_height_200hPa: return 200
        case .geopotential_height_150hPa: return 150
        case .geopotential_height_100hPa: return 100
        case .geopotential_height_50hPa: return 50
        case .geopotential_height_10hPa: return 10
        case .wind_v_component_1000hPa: return 1000
        case .wind_v_component_925hPa: return 925
        case .wind_v_component_850hPa: return 850
        case .wind_v_component_700hPa: return 700
        case .wind_v_component_600hPa: return 600
        case .wind_v_component_500hPa: return 500
        case .wind_v_component_400hPa: return 400
        case .wind_v_component_300hPa: return 300
        case .wind_v_component_250hPa: return 250
        case .wind_v_component_200hPa: return 200
        case .wind_v_component_150hPa: return 150
        case .wind_v_component_100hPa: return 100
        case .wind_v_component_50hPa: return 50
        case .wind_v_component_10hPa: return 10
        case .wind_u_component_1000hPa: return 1000
        case .wind_u_component_925hPa: return 925
        case .wind_u_component_850hPa: return 850
        case .wind_u_component_700hPa: return 700
        case .wind_u_component_600hPa: return 600
        case .wind_u_component_500hPa: return 500
        case .wind_u_component_400hPa: return 400
        case .wind_u_component_300hPa: return 300
        case .wind_u_component_250hPa: return 250
        case .wind_u_component_200hPa: return 200
        case .wind_u_component_150hPa: return 150
        case .wind_u_component_100hPa: return 100
        case .wind_u_component_50hPa: return 50
        case .wind_u_component_10hPa: return 10
        case .vertical_velocity_1000hPa: return 1000
        case .vertical_velocity_925hPa: return 925
        case .vertical_velocity_850hPa: return 850
        case .vertical_velocity_700hPa: return 700
        case .vertical_velocity_600hPa: return 600
        case .vertical_velocity_500hPa: return 500
        case .vertical_velocity_400hPa: return 400
        case .vertical_velocity_300hPa: return 300
        case .vertical_velocity_250hPa: return 250
        case .vertical_velocity_200hPa: return 200
        case .vertical_velocity_150hPa: return 150
        case .vertical_velocity_100hPa: return 100
        case .vertical_velocity_50hPa: return 50
        case .vertical_velocity_10hPa: return 10
        case .temperature_1000hPa: return 1000
        case .temperature_925hPa: return 925
        case .temperature_850hPa: return 850
        case .temperature_700hPa: return 700
        case .temperature_600hPa: return 600
        case .temperature_500hPa: return 500
        case .temperature_400hPa: return 400
        case .temperature_300hPa: return 300
        case .temperature_250hPa: return 250
        case .temperature_200hPa: return 200
        case .temperature_150hPa: return 150
        case .temperature_100hPa: return 100
        case .temperature_50hPa: return 50
        case .temperature_10hPa: return 10
        case .relative_humidity_1000hPa: return 1000
        case .relative_humidity_925hPa: return 925
        case .relative_humidity_850hPa: return 850
        case .relative_humidity_700hPa: return 700
        case .relative_humidity_600hPa: return 600
        case .relative_humidity_500hPa: return 500
        case .relative_humidity_400hPa: return 400
        case .relative_humidity_300hPa: return 300
        case .relative_humidity_250hPa: return 250
        case .relative_humidity_200hPa: return 200
        case .relative_humidity_150hPa: return 150
        case .relative_humidity_100hPa: return 100
        case .relative_humidity_50hPa: return 50
        case .relative_humidity_10hPa: return 10
        case .pressure_msl: return nil
        case .total_column_integrated_water_vapour: return nil
        case .wind_v_component_10m: return 10
        case .wind_u_component_10m: return 10
        case .specific_humidity_1000hPa: return 1000
        case .specific_humidity_925hPa: return 925
        case .specific_humidity_850hPa: return 850
        case .specific_humidity_700hPa: return 700
        case .specific_humidity_600hPa: return 600
        case .specific_humidity_500hPa: return 500
        case .specific_humidity_400hPa: return 400
        case .specific_humidity_300hPa: return 300
        case .specific_humidity_250hPa: return 250
        case .specific_humidity_200hPa: return 200
        case .specific_humidity_150hPa: return 150
        case .specific_humidity_100hPa: return 100
        case .specific_humidity_50hPa: return 50
        case .specific_humidity_10hPa: return 10
        case .temperature_2m, .temperature_2m_max, .temperature_2m_min: return 2
        /*case .relative_vorticity_1000hPa: return 1000
        case .relative_vorticity_925hPa: return 925
        case .relative_vorticity_850hPa: return 850
        case .relative_vorticity_700hPa: return 700
        case .relative_vorticity_600hPa: return 600
        case .relative_vorticity_500hPa: return 500
        case .relative_vorticity_400hPa: return 400
        case .relative_vorticity_300hPa: return 300
        case .relative_vorticity_250hPa: return 250
        case .relative_vorticity_200hPa: return 200
        case .relative_vorticity_100hPa: return 100
        case .relative_vorticity_50hPa: return 50
        case .divergence_of_wind_1000hPa: return 1000
        case .divergence_of_wind_925hPa: return 925
        case .divergence_of_wind_850hPa: return 850
        case .divergence_of_wind_700hPa: return 700
        case .divergence_of_wind_600hPa: return 600
        case .divergence_of_wind_500hPa: return 500
        case .divergence_of_wind_400hPa: return 400
        case .divergence_of_wind_300hPa: return 300
        case .divergence_of_wind_250hPa: return 250
        case .divergence_of_wind_200hPa: return 200
        case .divergence_of_wind_100hPa: return 100
        case .divergence_of_wind_50hPa: return 50*/
        case .cloud_cover:
            return nil
        case .cloud_cover_low:
            return nil
        case .cloud_cover_mid:
            return nil
        case .cloud_cover_high:
            return nil
//        case .dew_point_2m:
//            return 2
        case .relative_humidity_2m:
            return 2
        case .soil_moisture_0_to_7cm:
            return 1
        case .soil_moisture_7_to_28cm:
            return 2
        case .soil_moisture_28_to_100cm:
            return 3
        case .soil_moisture_100_to_255cm:
            return 4
        case .cape:
            return nil
        case .shortwave_radiation:
            return nil
        case .wind_v_component_100m:
            return nil
        case .wind_u_component_100m:
            return nil
        case .wind_gusts_10m:
            return nil
        case .ocean_u_current, .ocean_v_current: return nil
        case .sea_ice_thickness, .sea_level_height_msl: return nil
        }
    }
    
    static func from(shortName: String, levelhPa: Int) -> Self? {
        return allCases.first(where: { variable in
            if variable == .total_column_integrated_water_vapour && shortName == "tcwv" {
                return true
            }
            if shortName == "max_i10fg" && variable == .wind_gusts_10m {
                return true
            }
            if ["mx2t6", "max_2t", "mx2t3"].contains(shortName) && variable == .temperature_2m_max {
                return true
            }
            if ["mn2t6", "min_2t", "mn2t3"].contains(shortName) && variable == .temperature_2m_min {
                return true
            }
            if variable.gribName == "gh" && shortName == "z" && variable.level == levelhPa {
                return true
            }
            if let level = variable.level {
                return shortName == variable.gribName && levelhPa == level
            }
            return shortName == variable.gribName
        })
    }

    var gribName: String? {
        switch self {
        case .precipitation_type: return "ptype"
        case .precipitation: return "tp"
        case .snowfall_water_equivalent: return "sf"
        case .snow_depth_water_equivalent: return "sd"
        case .snow_depth: return "rsn" // `rsn` is snow density, which will be combined with `sd` to calculate the actual snow depth
        case .showers: return "cp"
        case .runoff: return "ro"
        case .soil_temperature_0_to_7cm, .soil_temperature_7_to_28cm, .soil_temperature_28_to_100cm, .soil_temperature_100_to_255cm: return "sot"
        case .surface_temperature: return "skt"
        case .geopotential_height_1000hPa: return "gh"
        case .geopotential_height_925hPa: return "gh"
        case .geopotential_height_850hPa: return "gh"
        case .geopotential_height_700hPa: return "gh"
        case .geopotential_height_600hPa: return "gh"
        case .geopotential_height_500hPa: return "gh"
        case .geopotential_height_400hPa: return "gh"
        case .geopotential_height_300hPa: return "gh"
        case .geopotential_height_250hPa: return "gh"
        case .geopotential_height_200hPa: return "gh"
        case .geopotential_height_150hPa: return "gh"
        case .geopotential_height_100hPa: return "gh"
        case .geopotential_height_50hPa: return "gh"
        case .geopotential_height_10hPa: return "gh"
        case .wind_v_component_1000hPa: return "v"
        case .wind_v_component_925hPa: return "v"
        case .wind_v_component_850hPa: return "v"
        case .wind_v_component_700hPa: return "v"
        case .wind_v_component_600hPa: return "v"
        case .wind_v_component_500hPa: return "v"
        case .wind_v_component_400hPa: return "v"
        case .wind_v_component_300hPa: return "v"
        case .wind_v_component_250hPa: return "v"
        case .wind_v_component_200hPa: return "v"
        case .wind_v_component_150hPa: return "v"
        case .wind_v_component_100hPa: return "v"
        case .wind_v_component_50hPa: return "v"
        case .wind_v_component_10hPa: return "v"
        case .wind_u_component_1000hPa: return "u"
        case .wind_u_component_925hPa: return "u"
        case .wind_u_component_850hPa: return "u"
        case .wind_u_component_700hPa: return "u"
        case .wind_u_component_600hPa: return "u"
        case .wind_u_component_500hPa: return "u"
        case .wind_u_component_400hPa: return "u"
        case .wind_u_component_300hPa: return "u"
        case .wind_u_component_250hPa: return "u"
        case .wind_u_component_200hPa: return "u"
        case .wind_u_component_150hPa: return "u"
        case .wind_u_component_100hPa: return "u"
        case .wind_u_component_50hPa: return "u"
        case .wind_u_component_10hPa: return "u"
        case .vertical_velocity_1000hPa, .vertical_velocity_925hPa, .vertical_velocity_850hPa, .vertical_velocity_600hPa, .vertical_velocity_700hPa, .vertical_velocity_500hPa, .vertical_velocity_400hPa, .vertical_velocity_300hPa, .vertical_velocity_250hPa, .vertical_velocity_200hPa, .vertical_velocity_150hPa, .vertical_velocity_100hPa, .vertical_velocity_50hPa, .vertical_velocity_10hPa: return "w"
        case .temperature_1000hPa: return "t"
        case .temperature_925hPa: return "t"
        case .temperature_850hPa: return "t"
        case .temperature_700hPa: return "t"
        case .temperature_600hPa: return "t"
        case .temperature_500hPa: return "t"
        case .temperature_400hPa: return "t"
        case .temperature_300hPa: return "t"
        case .temperature_250hPa: return "t"
        case .temperature_200hPa: return "t"
        case .temperature_150hPa: return "t"
        case .temperature_100hPa: return "t"
        case .temperature_50hPa: return "t"
        case .temperature_10hPa: return "t"
        case .relative_humidity_1000hPa: return "r"
        case .relative_humidity_925hPa: return "r"
        case .relative_humidity_850hPa: return "r"
        case .relative_humidity_700hPa: return "r"
        case .relative_humidity_600hPa: return "r"
        case .relative_humidity_500hPa: return "r"
        case .relative_humidity_400hPa: return "r"
        case .relative_humidity_300hPa: return "r"
        case .relative_humidity_250hPa: return "r"
        case .relative_humidity_200hPa: return "r"
        case .relative_humidity_150hPa: return "r"
        case .relative_humidity_100hPa: return "r"
        case .relative_humidity_50hPa: return "r"
        case .relative_humidity_10hPa: return "r"
        case .pressure_msl: return "msl"
        case .total_column_integrated_water_vapour: return "tcwv"
        case .wind_v_component_10m: return "10v"
        case .wind_u_component_10m: return "10u"
        case .specific_humidity_1000hPa: return "q"
        case .specific_humidity_925hPa: return "q"
        case .specific_humidity_850hPa: return "q"
        case .specific_humidity_700hPa: return "q"
        case .specific_humidity_600hPa: return "q"
        case .specific_humidity_500hPa: return "q"
        case .specific_humidity_400hPa: return "q"
        case .specific_humidity_300hPa: return "q"
        case .specific_humidity_250hPa: return "q"
        case .specific_humidity_200hPa: return "q"
        case .specific_humidity_150hPa: return "q"
        case .specific_humidity_100hPa: return "q"
        case .specific_humidity_50hPa: return "q"
        case .specific_humidity_10hPa: return "q"
        case .temperature_2m: return "2t"
        case .temperature_2m_min: return "mn2t3"
        case .temperature_2m_max: return "mx2t3"
        /*case .relative_vorticity_1000hPa: return "vo"
        case .relative_vorticity_925hPa: return "vo"
        case .relative_vorticity_850hPa: return "vo"
        case .relative_vorticity_700hPa: return "vo"
        case .relative_vorticity_600hPa: return "vo"
        case .relative_vorticity_500hPa: return "vo"
        case .relative_vorticity_400hPa: return "vo"
        case .relative_vorticity_300hPa: return "vo"
        case .relative_vorticity_250hPa: return "vo"
        case .relative_vorticity_200hPa: return "vo"
        case .relative_vorticity_100hPa: return "vo"
        case .relative_vorticity_50hPa: return "vo"
        case .divergence_of_wind_1000hPa: return "d"
        case .divergence_of_wind_925hPa: return "d"
        case .divergence_of_wind_850hPa: return "d"
        case .divergence_of_wind_700hPa: return "d"
        case .divergence_of_wind_600hPa: return "d"
        case .divergence_of_wind_500hPa: return "d"
        case .divergence_of_wind_400hPa: return "d"
        case .divergence_of_wind_300hPa: return "d"
        case .divergence_of_wind_250hPa: return "d"
        case .divergence_of_wind_200hPa: return "d"
        case .divergence_of_wind_100hPa: return "d"
        case .divergence_of_wind_50hPa: return "d"*/
        case .cloud_cover:
            return "tcc"
        case .cloud_cover_low:
            return "lcc"
        case .cloud_cover_mid:
            return "mcc"
        case .cloud_cover_high:
            return "hcc"
//        case .dew_point_2m:
//            return "2d"
        case .relative_humidity_2m:
            return "2d" // use dew-point, data is converted while downloading
        case .soil_moisture_0_to_7cm, .soil_moisture_7_to_28cm, .soil_moisture_28_to_100cm, .soil_moisture_100_to_255cm:
            return "vsw"
        // case .soil_moisture_7_to_28cm:
        //    return "swvl2"
        case .cape:
            return "mucape"
        case .shortwave_radiation:
            return "ssrd"
        case .wind_v_component_100m:
            return "100v"
        case .wind_u_component_100m:
            return "100u"
        case .wind_gusts_10m:
            return "10fg"
        case .ocean_u_current:
            return "sve" // east wards
        case .ocean_v_current:
            return "svn" // north wards
        case .sea_ice_thickness:
            return "sithick"
        case .sea_level_height_msl:
            return "zos"
        }
    }

    func multiplyAdd(domain: EcmwfDomain, dtSeconds: Int) -> (multiply: Float, add: Float)? {
        switch self {
        case .surface_temperature, .soil_temperature_0_to_7cm, .soil_temperature_7_to_28cm, .soil_temperature_28_to_100cm, .soil_temperature_100_to_255cm, .temperature_1000hPa, .temperature_925hPa, .temperature_850hPa, .temperature_700hPa, .temperature_600hPa, .temperature_500hPa, .temperature_400hPa, .temperature_300hPa, .temperature_250hPa, .temperature_200hPa, .temperature_150hPa, .temperature_100hPa, .temperature_50hPa, .temperature_10hPa, .temperature_2m, .temperature_2m_min, .temperature_2m_max/*, .dew_point_2m*/:
            return (1, -273.15)
        case .pressure_msl:
            return (1 / 100, 0)
        case .precipitation, .showers, .snowfall_water_equivalent, .runoff, .snow_depth_water_equivalent:
            if domain == .aifs025_single || domain == .aifs025_ensemble {
                // AIFS Single is already kg/m2
                return nil
            }
            return (1000, 0) // meters to millimeter
        case .specific_humidity_1000hPa, .specific_humidity_925hPa, .specific_humidity_850hPa, .specific_humidity_700hPa, .specific_humidity_600hPa, .specific_humidity_500hPa, .specific_humidity_400hPa, .specific_humidity_300hPa, .specific_humidity_250hPa, .specific_humidity_200hPa, .specific_humidity_100hPa, .specific_humidity_150hPa, .specific_humidity_50hPa, .specific_humidity_10hPa:
            return (1000, 0)
        case .shortwave_radiation: return (1 / Float(dtSeconds), 0) // joules to watt
        case .cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high:
            if domain == .aifs025_single || domain == .aifs025_ensemble {
                // AIFS Single is already %
                return nil
            }
            return (100, 0)
        default:
            return nil
        }
    }

    /// GRIB packing can make deaccumulated amounts slightly negative. Set those to zero and keep NaN
    func clampNegativeAmounts(_ data: inout [Float]) {
        switch self {
        case .precipitation, .showers, .snowfall_water_equivalent:
            for i in data.indices where data[i] < 0 {
                data[i] = 0
            }
        default:
            break
        }
    }
}
