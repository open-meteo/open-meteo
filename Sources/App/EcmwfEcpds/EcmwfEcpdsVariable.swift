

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
}
