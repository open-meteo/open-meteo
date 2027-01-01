import Foundation

enum WeatherNextPressureLevel: Int, CaseIterable, Sendable {
    case hPa50 = 50
    case hPa100 = 100
    case hPa150 = 150
    case hPa200 = 200
    case hPa250 = 250
    case hPa300 = 300
    case hPa400 = 400
    case hPa500 = 500
    case hPa600 = 600
    case hPa700 = 700
    case hPa850 = 850
    case hPa925 = 925
    case hPa1000 = 1000

    var level: Int {
        rawValue
    }
}

/**
 WeatherNext surface variables.
 */
enum WeatherNextSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariableMixable, GenericVariable {
    case wind_u_component_100m
    case wind_v_component_100m
    case wind_u_component_10m
    case wind_v_component_10m
    case temperature_2m
    case pressure_msl
    case sea_surface_temperature
    case precipitation
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high

    private enum MetadataGroup {
        case temperature
        case pressureMsl
        case precipitation
        case cloudCover
        case windComponent
    }

    private var metadataGroup: MetadataGroup {
        switch self {
        case .temperature_2m, .sea_surface_temperature:
            return .temperature
        case .pressure_msl:
            return .pressureMsl
        case .precipitation:
            return .precipitation
        case .cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high:
            return .cloudCover
        case .wind_u_component_100m,
             .wind_v_component_100m,
             .wind_u_component_10m,
             .wind_v_component_10m:
            return .windComponent
        }
    }
}

enum WeatherNextPressureVariableType: String, StringEnumHashable, CaseIterable, Sendable {
    case geopotential_height
    case relative_humidity
    case specific_humidity
    case temperature
    case wind_u_component
    case wind_v_component
    case vertical_velocity
}

/**
 WeatherNext pressure-level variables.

 `rawValue` and `omFileName.file` are intentionally identical here, so a value like
 `temperature_500hPa` is both:
 - the source OM child name in the upstream WeatherNext file
 - the canonical Open-Meteo storage/API name
 */
struct WeatherNextPressureVariable: PressureVariableRespresentable, Hashable, GenericVariableMixable, GenericVariable {
    let variable: WeatherNextPressureVariableType
    let level: Int

    init(variable: WeatherNextPressureVariableType, level: Int) {
        self.variable = variable
        self.level = level
    }

    init(variable: WeatherNextPressureVariableType, level: WeatherNextPressureLevel) {
        self.init(variable: variable, level: level.level)
    }

    var pressureLevel: WeatherNextPressureLevel? {
        WeatherNextPressureLevel(rawValue: level)
    }
}

typealias WeatherNextVariable = SurfaceAndPressureVariable<WeatherNextSurfaceVariable, WeatherNextPressureVariable>
