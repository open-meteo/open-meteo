

enum EcmwfEcdpsIfsVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case wind_u_component_10m
    case wind_v_component_10m
    case wind_u_component_100m
    case wind_v_component_100m
    case wind_u_component_200m
    case wind_v_component_200m
    case cape
    case potential_evapotranspiration
    case convective_inhibition
    case precipitation_type
    case soil_temperature_0_to_7cm
    case soil_temperature_7_to_28cm
    case soil_temperature_28_to_100cm
    case soil_temperature_100_to_255cm
    case soil_moisture_0_to_7cm
    case soil_moisture_7_to_28cm
    case soil_moisture_28_to_100cm
    case soil_moisture_100_to_255cm
    case surface_temperature
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case showers
    case visibility
    case roughness_length
    
    /// Snow depth is retrieved as snow water equivalent and converted using snow density to the actual depth
    case snow_depth
    case direct_radiation
    case albedo
    case temperature_2m
    case wind_gusts_10m
    case dew_point_2m
    case pressure_msl
    case k_index
    case runoff
    case temperature_2m_min
    case temperature_2m_max
    case snowfall_water_equivalent
    case shortwave_radiation
    case precipitation
    case total_column_integrated_water_vapour
    
    case sea_surface_temperature
    case sea_water_salinity
    case boundary_layer_height
    case snow_density
    
    case ocean_u_current
    case ocean_v_current
    
    case sea_ice_thickness
    case sea_level_height_msl
    
    case lightning_density
    case shortwave_radiation_clear_sky

    var omFileName: (file: String, level: Int) {
        return (rawValue, 0)
    }

    /// Scale-factor to compress data
    var scalefactor: Float {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m: return 20 // 0.05 m/s resolution. Typically 10, but want to have sligthly higher resolution
        case .cloud_cover: return 1
        case .cloud_cover_low: return 1
        case .cloud_cover_mid: return 1
        case .cloud_cover_high: return 1
        case .wind_gusts_10m: return 10
        case .dew_point_2m: return 20
        case .temperature_2m, .temperature_2m_max, .temperature_2m_min, .surface_temperature: return 20
        case .pressure_msl: return 0.1 // stored in pascal for historical reasons
        case .snowfall_water_equivalent: return 10
        case .soil_temperature_0_to_7cm: return 20
        case .soil_temperature_7_to_28cm: return 20
        case .soil_temperature_28_to_100cm: return 20
        case .soil_temperature_100_to_255cm: return 20
        case .shortwave_radiation, .shortwave_radiation_clear_sky: return 1
        case .precipitation, .runoff, .showers: return 10
        case .direct_radiation: return 1
        case .soil_moisture_0_to_7cm: return 1000
        case .soil_moisture_7_to_28cm: return 1000
        case .soil_moisture_28_to_100cm: return 1000
        case .soil_moisture_100_to_255cm: return 1000
        case .snow_depth: return 100
        case .boundary_layer_height: return 0.2 // 5m resolution
        case .total_column_integrated_water_vapour: return 10
        case .sea_surface_temperature: return 20
        case .sea_water_salinity: return 50 // 0.02 g/m3 resolution
        case .cape: return 0.1
        case .potential_evapotranspiration: return 10
        case .convective_inhibition: return 1
        case .precipitation_type: return 1
        case .visibility: return 0.05 // 50 meter
        case .roughness_length: return 1 // CHECK SCALE
        case .albedo: return 1
        case .k_index: return 100
        case .snow_density: return 10
        case .ocean_u_current, .ocean_v_current:
            return 20 // 0.05 ms (~0.1 knots)
        case .sea_ice_thickness:
            return 100 // 1cm res
        case .sea_level_height_msl:
            return 100 // 1cm res
        case .lightning_density:
            return 10 // range 0-500
        }
    }

    var interpolation: ReaderInterpolation {
        switch self {
        case .temperature_2m, .surface_temperature:
            return .hermite(bounds: nil)
        case .temperature_2m_max, .temperature_2m_min:
            return .backwards
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m:
            return .hermite(bounds: nil)
        case .wind_gusts_10m:
            return .hermite(bounds: 0...10e9)
        case .dew_point_2m:
            return .hermite(bounds: nil)
        case .cloud_cover:
            return .hermite(bounds: 0...100)
        case .cloud_cover_low:
            return .hermite(bounds: 0...100)
        case .cloud_cover_mid:
            return .hermite(bounds: 0...100)
        case .cloud_cover_high:
            return .hermite(bounds: 0...100)
        case .pressure_msl:
            return .hermite(bounds: nil)
        case .snowfall_water_equivalent:
            return .backwards_sum
        case .snow_depth:
            return .linear
        case .soil_temperature_0_to_7cm:
            return .hermite(bounds: nil)
        case .soil_temperature_7_to_28cm:
            return .hermite(bounds: nil)
        case .soil_temperature_28_to_100cm:
            return .hermite(bounds: nil)
        case .soil_temperature_100_to_255cm:
            return .hermite(bounds: nil)
        case .soil_moisture_0_to_7cm:
            return .hermite(bounds: nil)
        case .soil_moisture_7_to_28cm:
            return .hermite(bounds: nil)
        case .soil_moisture_28_to_100cm:
            return .hermite(bounds: nil)
        case .soil_moisture_100_to_255cm:
            return .hermite(bounds: nil)
        case .shortwave_radiation, .shortwave_radiation_clear_sky:
            return .solar_backwards_averaged
        case .precipitation, .runoff, .showers:
            return .backwards_sum
        case .direct_radiation:
            return .solar_direct_backwards_averaged
        case .boundary_layer_height:
            return .hermite(bounds: 0...10e9)
        case .total_column_integrated_water_vapour:
            return .hermite(bounds: nil)
        case .sea_surface_temperature:
            return .hermite(bounds: nil)
        case .sea_water_salinity:
            return .hermite(bounds: 0...10e9)
        case .cape:
            return .hermite(bounds: 0...10e9)
        case .potential_evapotranspiration:
            return .backwards_sum
        case .convective_inhibition:
            return .hermite(bounds: 0...10e9)
        case .precipitation_type:
            return .backwards
        case .visibility:
            return .linear
        case .roughness_length:
            return .linear
        case .albedo:
            return .linear
        case .k_index:
            return .linear
        case .snow_density:
            return .hermite(bounds: nil)
        case .ocean_u_current, .ocean_v_current:
            return .hermite(bounds: nil)
        case .sea_ice_thickness:
            return .hermite(bounds: 0...10e9)
        case .sea_level_height_msl:
            return .hermite(bounds: nil)
        case .lightning_density:
            return .hermite(bounds: 0...10e9)
        }
    }

    /*var marsGribCode: String {
        switch self {
        case .temperature_2m:
            return "167.128"
        case .wind_u_component_100m:
            return "246.228"
        case .wind_v_component_100m:
            return "247.228"
        case .wind_u_component_10m:
            return "165.128"
        case .wind_v_component_10m:
            return "166.128"
        case .wind_gusts_10m:
            return "49.128"
        case .dew_point_2m:
            return "168.128"
        case .cloud_cover:
            return "164.128"
        case .cloud_cover_low:
            return "186.128"
        case .cloud_cover_mid:
            return "187.128"
        case .cloud_cover_high:
            return "188.128"
        case .pressure_msl:
            return "151.128"
        case .snowfall_water_equivalent:
            return "144.128"
        case .snow_depth_water_equivalent:
            fatalError("Not supported")
        case .soil_temperature_0_to_7cm:
            return "139.128"
        case .soil_temperature_7_to_28cm:
            return "170.128"
        case .soil_temperature_28_to_100cm:
            return "183.128"
        case .soil_temperature_100_to_255cm:
            return "236.128"
        case .soil_moisture_0_to_7cm:
            return "39.128"
        case .soil_moisture_7_to_28cm:
            return "40.128"
        case .soil_moisture_28_to_100cm:
            return "41.128"
        case .soil_moisture_100_to_255cm:
            return "42.128"
        case .shortwave_radiation:
            return "169.128"
        case .precipitation:
            return "228.128"
        case .direct_radiation:
            return "21.228"
        //case .boundary_layer_height:
        //    return "159.128"
        case .total_column_integrated_water_vapour:
            return "137.128"
        //case .sea_surface_temperature:
        //    return "34.128"
        default:
            fatalError("Not supported")
        }
    }*/

    var unit: SiUnit {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m, .wind_gusts_10m: return .metrePerSecond
        case .dew_point_2m: return .celsius
        case .temperature_2m, .temperature_2m_max, .temperature_2m_min, .surface_temperature: return .celsius
        case .cloud_cover: return .percentage
        case .cloud_cover_low: return .percentage
        case .cloud_cover_mid: return .percentage
        case .cloud_cover_high: return .percentage
        case .pressure_msl: return .pascal
        case .snowfall_water_equivalent: return .millimetre
        case .soil_temperature_0_to_7cm: return .celsius
        case .soil_temperature_7_to_28cm: return .celsius
        case .soil_temperature_28_to_100cm: return .celsius
        case .soil_temperature_100_to_255cm: return .celsius
        case .shortwave_radiation, .shortwave_radiation_clear_sky: return .wattPerSquareMetre
        case .precipitation, .runoff, .showers: return .millimetre
        case .direct_radiation: return .wattPerSquareMetre
        case .soil_moisture_0_to_7cm: return .cubicMetrePerCubicMetre
        case .soil_moisture_7_to_28cm: return .cubicMetrePerCubicMetre
        case .soil_moisture_28_to_100cm: return .cubicMetrePerCubicMetre
        case .soil_moisture_100_to_255cm: return .cubicMetrePerCubicMetre
        case .snow_depth: return .metre
        case .boundary_layer_height: return .metre
        case .total_column_integrated_water_vapour: return .kilogramPerSquareMetre
        case .sea_surface_temperature: return .celsius
        case .cape: return .joulePerKilogram
        case .potential_evapotranspiration: return .millimetre
        case .convective_inhibition: return .joulePerKilogram
        case .precipitation_type: return .dimensionless
        case .visibility: return .metre
        case .roughness_length: return .metre
        case .albedo: return .percentage
        case .k_index: return .dimensionless
        case .snow_density: return .kilogramPerCubicMetre
        case .ocean_u_current, .ocean_v_current:
            return .metrePerSecond
        case .sea_ice_thickness:
            return .metre
        case .sea_level_height_msl:
            return .metre
        case .lightning_density:
            // Add unit "strikes per 100 km2 per hour"
            return .dimensionless
        case .sea_water_salinity:
            return .gramPerKilogram
        }
    }

    var isElevationCorrectable: Bool {
        return self == .temperature_2m || self == .dew_point_2m ||
            self == .soil_temperature_0_to_7cm || self == .soil_temperature_7_to_28cm ||
            self == .soil_temperature_28_to_100cm || self == .soil_temperature_100_to_255cm ||
            self == .surface_temperature || self == .temperature_2m_max || self == .temperature_2m_min
    }

    var storePreviousForecast: Bool {
        switch self {
        case .temperature_2m, .dew_point_2m: return true
        case .precipitation, .showers, .snowfall_water_equivalent: return true
        case .pressure_msl: return true
        case .cloud_cover: return true
        case .shortwave_radiation, .shortwave_radiation_clear_sky, .direct_radiation: return true
        case .wind_v_component_10m, .wind_u_component_10m: return true
        case .wind_v_component_100m, .wind_u_component_100m: return true
        case .wind_v_component_200m, .wind_u_component_200m: return true
        default: return false
        }
    }
    
    var gribCode: String {
        switch self {
        case .wind_u_component_10m:
            return "10u"
        case .wind_v_component_10m:
            return "10v"
        case .wind_u_component_100m:
            return "100u"
        case .wind_v_component_100m:
            return "100v"
        case .wind_u_component_200m:
            return "200u"
        case .wind_v_component_200m:
            return "200v"
        case .cape:
            return "mucape"
        case .potential_evapotranspiration:
            return "pev"
        case .convective_inhibition:
            return "mucin"
        case .precipitation_type:
            return "ptype"
        case .soil_temperature_0_to_7cm:
            return "stl1"
        case .soil_temperature_7_to_28cm:
            return "stl2"
        case .soil_temperature_28_to_100cm:
            return "stl3"
        case .soil_temperature_100_to_255cm:
            return "stl4"
        case .soil_moisture_0_to_7cm:
            return "swvl1"
        case .soil_moisture_7_to_28cm:
            return "swvl2"
        case .soil_moisture_28_to_100cm:
            return "swvl3"
        case .soil_moisture_100_to_255cm:
            return "swvl4"
        case .surface_temperature:
            return "skt"
        case .cloud_cover:
            return "tcc"
        case .cloud_cover_low:
            return "lcc"
        case .cloud_cover_mid:
            return "mcc"
        case .cloud_cover_high:
            return "hcc"
        case .showers:
            return "cp"
        case .visibility:
            return "vis"
        case .roughness_length:
            return "fsr"
        case .snow_depth:
            return "sd"
        case .direct_radiation:
            return "fdir"
        case .albedo:
            return "fal"
        case .temperature_2m:
            return "2t"
        case .wind_gusts_10m:
            return "10fg"
        case .dew_point_2m:
            return "2d"
        case .pressure_msl:
            return "msl"
        case .k_index:
            return "kx"
        case .runoff:
            return "ro"
        case .temperature_2m_min:
            return "mn2t"
        case .temperature_2m_max:
            return "mx2t"
        case .snowfall_water_equivalent:
            return "sf"
        case .shortwave_radiation:
            return "ssrd"
        case .shortwave_radiation_clear_sky:
            return "ssrc"
        case .precipitation:
            return "tp"
        case .total_column_integrated_water_vapour:
            return "tcwv"
        case .snow_density:
            return "rsn"
        case .boundary_layer_height:
            return "blh"
        case .ocean_u_current:
            return "ocu" // east wards
        case .ocean_v_current:
            return "ocv" // north wards
        case .sea_ice_thickness:
            return "sithick"
        case .sea_level_height_msl:
            return "zos"
        case .lightning_density:
            return "litota1,litota3,litota6"
        case .sea_surface_temperature:
            return "sst"
        case .sea_water_salinity:
            return "so"
        }
    }
    
    func multiplyAdd(dtSeconds: Int, domain: EcmwfEcpdsDomain) -> (multiply: Float, add: Float)? {
        switch self {
        case .surface_temperature, .soil_temperature_0_to_7cm, .soil_temperature_7_to_28cm, .soil_temperature_28_to_100cm, .soil_temperature_100_to_255cm, .temperature_2m, .temperature_2m_min, .temperature_2m_max, .dew_point_2m, .sea_surface_temperature:
            return (1, -273.15)
        case .cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high:
            if domain == .aifs_europe_ensemble {
                // AIFS already in percent from 0-100
                return nil
            }
            return (100, 0)
       // case .pressure_msl: // for historical backwards compatibility reasons, pressure is stored in pascal
            //return (1 / 100, 0)
        case .albedo:
            return (100, 0)
        case .precipitation, .showers, .snowfall_water_equivalent, .runoff, .snow_depth:
            if domain == .aifs_europe_ensemble {
                return nil
            }
            return (1000, 0) // meters to millimetre
        case .shortwave_radiation, .shortwave_radiation_clear_sky, .direct_radiation:
            return (1 / Float(dtSeconds), 0) // joules to watt
        default:
            return nil
        }
    }
}



enum EcmwfEcdpsIfsEuropeEnsembleVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case wind_u_component_10m
    case wind_v_component_10m
    case wind_u_component_100m
    case wind_v_component_100m
    case wind_u_component_200m
    case wind_v_component_200m
    case soil_moisture_0_to_7cm
    case cloud_cover
    case snow_depth_water_equivalent
    case direct_radiation
    case temperature_2m
    case wind_gusts_10m
    case dew_point_2m
    case pressure_msl
    case shortwave_radiation
    case precipitation
    case shortwave_radiation_clear_sky

    var omFileName: (file: String, level: Int) {
        return (rawValue, 0)
    }

    /// Scale-factor to compress data
    var scalefactor: Float {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m: return 20 // 0.05 m/s resolution. Typically 10, but want to have sligthly higher resolution
        case .cloud_cover: return 1
        case .wind_gusts_10m: return 10
        case .dew_point_2m: return 20
        case .temperature_2m: return 20
        case .pressure_msl: return 0.1 // stored in pascal for historical reasons
        case .shortwave_radiation, .shortwave_radiation_clear_sky: return 1
        case .precipitation: return 10
        case .snow_depth_water_equivalent: return 1 // 1mm res
        case .direct_radiation: return 1
        case .soil_moisture_0_to_7cm: return 1000
        }
    }

    var interpolation: ReaderInterpolation {
        switch self {
        case .temperature_2m:
            return .hermite(bounds: nil)
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m:
            return .hermite(bounds: nil)
        case .wind_gusts_10m:
            return .hermite(bounds: 0...10e9)
        case .dew_point_2m:
            return .hermite(bounds: nil)
        case .cloud_cover:
            return .hermite(bounds: 0...100)
        case .pressure_msl:
            return .hermite(bounds: nil)
        case .soil_moisture_0_to_7cm:
            return .hermite(bounds: nil)
        case .shortwave_radiation, .shortwave_radiation_clear_sky:
            return .solar_backwards_averaged
        case .precipitation:
            return .backwards_sum
        case .direct_radiation:
            return .solar_direct_backwards_averaged
        case .snow_depth_water_equivalent:
            return .hermite(bounds: 0...10e9)

        }
    }

    var unit: SiUnit {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m, .wind_u_component_200m, .wind_v_component_200m, .wind_gusts_10m: return .metrePerSecond
        case .dew_point_2m: return .celsius
        case .temperature_2m: return .celsius
        case .cloud_cover: return .percentage
        case .pressure_msl: return .pascal
        case .shortwave_radiation, .shortwave_radiation_clear_sky: return .wattPerSquareMetre
        case .precipitation: return .millimetre
        case .direct_radiation: return .wattPerSquareMetre
        case .soil_moisture_0_to_7cm: return .cubicMetrePerCubicMetre
        case .snow_depth_water_equivalent: return .millimetre
        }
    }

    var isElevationCorrectable: Bool {
        return self == .temperature_2m || self == .dew_point_2m
    }

    var storePreviousForecast: Bool {
        return false
    }
}

enum EcmwfEcdpsAifsEuropeEnsembleVariable: String, StringEnumHashable, CaseIterable, GenericVariable {
    case wind_u_component_10m
    case wind_v_component_10m
    case wind_u_component_100m
    case wind_v_component_100m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case temperature_2m
    case dew_point_2m
    case pressure_msl
    case snowfall_water_equivalent
    case shortwave_radiation
    case precipitation
    case total_column_water

    var omFileName: (file: String, level: Int) {
        return (rawValue, 0)
    }

    /// Scale-factor to compress data
    var scalefactor: Float {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m: return 20 // 0.05 m/s resolution. Typically 10, but want to have sligthly higher resolution
        case .cloud_cover: return 1
        case .cloud_cover_low: return 1
        case .cloud_cover_mid: return 1
        case .cloud_cover_high: return 1
        case .dew_point_2m: return 20
        case .temperature_2m: return 20
        case .pressure_msl: return 0.1 // stored in pascal for historical reasons
        case .shortwave_radiation: return 1
        case .precipitation: return 10
        case .total_column_water: return 10 // TODO check scaling
        case .snowfall_water_equivalent: return 10
        }
    }

    var interpolation: ReaderInterpolation {
        switch self {
        case .temperature_2m:
            return .hermite(bounds: nil)
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m:
            return .hermite(bounds: nil)
        case .dew_point_2m:
            return .hermite(bounds: nil)
        case .cloud_cover:
            return .hermite(bounds: 0...100)
        case .cloud_cover_low:
            return .hermite(bounds: 0...100)
        case .cloud_cover_mid:
            return .hermite(bounds: 0...100)
        case .cloud_cover_high:
            return .hermite(bounds: 0...100)
        case .pressure_msl:
            return .hermite(bounds: nil)
        case .snowfall_water_equivalent:
            return .backwards_sum
        case .shortwave_radiation:
            return .solar_backwards_averaged
        case .precipitation:
            return .backwards_sum
        case .total_column_water:
            return .hermite(bounds: 0...10e9)
        }
    }
    
    var unit: SiUnit {
        switch self {
        case .wind_u_component_100m, .wind_v_component_100m, .wind_u_component_10m, .wind_v_component_10m: return .metrePerSecond
        case .dew_point_2m: return .celsius
        case .temperature_2m: return .celsius
        case .cloud_cover: return .percentage
        case .cloud_cover_low: return .percentage
        case .cloud_cover_mid: return .percentage
        case .cloud_cover_high: return .percentage
        case .pressure_msl: return .pascal
        case .snowfall_water_equivalent: return .millimetre
        case .shortwave_radiation: return .wattPerSquareMetre
        case .precipitation: return .millimetre
        case .total_column_water: return .kilogramPerSquareMetre
        }
    }

    var isElevationCorrectable: Bool {
        return self == .temperature_2m || self == .dew_point_2m
    }

    var storePreviousForecast: Bool {
       return false
    }
}
