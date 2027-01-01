import Foundation

enum BomVariable: String, StringEnumHashable, CaseIterable, GenericVariableMixable, GenericVariable {
    case showers
    case precipitation
    case pressure_msl
    case direct_radiation
    case shortwave_radiation
    case temperature_2m
    case relative_humidity_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case surface_temperature
    case snow_depth
    case snowfall_water_equivalent

    case wind_speed_10m
    case wind_direction_10m
    case wind_speed_40m
    case wind_direction_40m
    case wind_speed_80m
    case wind_direction_80m
    case wind_speed_120m
    case wind_direction_120m

    case soil_temperature_0_to_10cm
    case soil_temperature_10_to_35cm
    case soil_temperature_35_to_100cm
    case soil_temperature_100_to_300cm

    case soil_moisture_0_to_10cm
    case soil_moisture_10_to_35cm
    case soil_moisture_35_to_100cm
    case soil_moisture_100_to_300cm

    case weather_code
    case visibility
    case wind_gusts_10m

    var multiplyAdd: (multiply: Float, add: Float)? {
        switch self {
        case .temperature_2m, .surface_temperature, .soil_temperature_0_to_10cm, .soil_temperature_10_to_35cm, .soil_temperature_35_to_100cm, .soil_temperature_100_to_300cm:
            return (1, -273.15)
        case .soil_moisture_0_to_10cm:
            return (0.001 / 0.1, 0) // 10cm depth
        case .soil_moisture_10_to_35cm:
            return (0.001 / 0.25, 0) // 25cm depth
        case .soil_moisture_35_to_100cm:
            return (0.001 / 0.65, 0) // 65cm depth
        case .soil_moisture_100_to_300cm:
            return (0.001 / 2.00, 0) // 200cm depth
        case .snow_depth:
            return (0.7 / 100, 0)
        case .cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high:
            return (100, 0)
        case .pressure_msl:
            return (1 / 100, 0)
        default:
            return nil
        }
    }
}
