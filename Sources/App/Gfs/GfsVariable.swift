import Foundation

enum GfsUvIndexVariable: String, StringEnumHashable, CaseIterable, GfsSurfaceVariableMetadataBacked, GenericVariableMixable {
    /// only GFS013
    case uv_index
    case uv_index_clear_sky
}


protocol GfsSurfaceVariableMetadataBacked: GenericVariable {
    var field: GfsSurfaceField { get }
}


/// Semantic identity shared by domain-specific GFS-family variables.
/// This type does not parse API or downloader variables and therefore does not define availability.
enum GfsSurfaceField: String, StringEnumHashable, Sendable {
    case temperature_2m
    case temperature_80m
    case temperature_100m

    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case pressure_msl

    case relative_humidity_2m

    /// accumulated since forecast start
    case precipitation

    case wind_v_component_10m
    case wind_u_component_10m
    case wind_v_component_80m
    case wind_u_component_80m
    case wind_v_component_100m
    case wind_u_component_100m

    case surface_temperature
    case soil_temperature_0_to_10cm
    case soil_temperature_10_to_40cm
    case soil_temperature_40_to_100cm
    case soil_temperature_100_to_200cm

    case soil_moisture_0_to_10cm
    case soil_moisture_10_to_40cm
    case soil_moisture_40_to_100cm
    case soil_moisture_100_to_200cm

    case snow_depth

    /// averaged since model start
    case sensible_heat_flux
    case latent_heat_flux

    case showers

    /// CPOFP Percent frozen precipitation [%]
    /// Download only to calculate `snowfall_water_equivalent` on the fly
    case frozen_precipitation_percent

    /// CFRZR Categorical Freezing Rain (0 or 1)
    case categorical_freezing_rain

    case snowfall_water_equivalent

    /// :CIN:surface: convective inhibition
    case convective_inhibition

    // case rain
    // case snowfall_convective_water_equivalent
    // case snowfall_water_equivalent

    case wind_gusts_10m
    case freezing_level_height
    case shortwave_radiation
    /// Only for HRRR domain. Otherwise diff could be estimated with https://arxiv.org/pdf/2007.01639.pdf 3) method
    case diffuse_radiation
    // case direct_radiation

    /// only GFS
    case uv_index
    case uv_index_clear_sky

    case cape
    case lifted_index

    case visibility

    case boundary_layer_height

    case total_column_integrated_water_vapour

    case mass_density_8m

}

/**
 Types of pressure level variables
 */
enum GfsPressureVariableType: String, StringEnumHashable, CaseIterable, RawRepresentableString {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case cloud_cover
    case relative_humidity
    case vertical_velocity
}

/// Semantic identity of a pressure-level field, independent of domain availability.
struct GfsPressureField: PressureVariableRespresentable, Hashable, Sendable {
    let variable: GfsPressureVariableType
    let level: Int
}

protocol GfsPressureVariableSchema {
    static var levels: [Int] { get }
    static var variableTypes: [GfsPressureVariableType] { get }
    static func supports(variable: GfsPressureVariableType, level: Int) -> Bool
}

extension GfsPressureVariableSchema {
    static func supports(variable: GfsPressureVariableType, level: Int) -> Bool {
        levels.contains(level) && variableTypes.contains(variable)
    }
}

struct GfsPressureVariable<Schema: GfsPressureVariableSchema>: GenericVariable {
    let variable: GfsPressureVariableType
    let level: Int

    init(variable: GfsPressureVariableType, level: Int) {
        self.variable = variable
        self.level = level
    }

    static var allVariables: [Self] {
        Schema.levels.reversed().flatMap { level in
            Schema.variableTypes.compactMap { variable in
                Schema.supports(variable: variable, level: level) ? Self(variable: variable, level: level) : nil
            }
        }
    }

    init?(rawValue: String) {
        guard
            let field = GfsPressureField(rawValue: rawValue),
            Schema.supports(variable: field.variable, level: field.level)
        else {
            return nil
        }
        self.init(variable: field.variable, level: field.level)
    }

    var rawValue: String { GfsPressureField(variable: variable, level: level).rawValue }
}

enum Gfs025PressureVariableSchema: GfsPressureVariableSchema {
    static let levels = [10, 15, 20, 30, 40, 50, 70, 100, 125, 150, 175, 200, 225, 250, 275, 300, 325, 350, 375, 400, 425, 450, 475, 500, 525, 550, 575, 600, 625, 650, 675, 700, 725, 750, 775, 800, 825, 850, 875, 900, 925, 950, 975, 1000]
    static let variableTypes = GfsPressureVariableType.allCases

    static func supports(variable: GfsPressureVariableType, level: Int) -> Bool {
        guard levels.contains(level), variableTypes.contains(variable) else {
            return false
        }
        return variable != .cloud_cover || (level >= 50 && level != 70)
    }
}

enum HrrrPressureVariableSchema: GfsPressureVariableSchema {
    static let levels = [50, 75, 100, 125, 150, 175, 200, 225, 250, 275, 300, 325, 350, 375, 400, 425, 450, 475, 500, 525, 550, 575, 600, 625, 650, 675, 700, 725, 750, 775, 800, 825, 850, 875, 900, 925, 950, 975, 1000]
    static let variableTypes: [GfsPressureVariableType] = [.temperature, .wind_u_component, .wind_v_component, .geopotential_height, .relative_humidity, .vertical_velocity]
}

enum Gefs05PressureVariableSchema: GfsPressureVariableSchema {
    static let levels = [50, 100, 150, 200, 250, 300, 400, 500, 600, 700, 850, 925, 1000]
    static let variableTypes: [GfsPressureVariableType] = [.temperature, .wind_u_component, .wind_v_component, .geopotential_height, .relative_humidity, .vertical_velocity]
}

typealias Gfs025PressureVariable = GfsPressureVariable<Gfs025PressureVariableSchema>
typealias HrrrPressureVariable = GfsPressureVariable<HrrrPressureVariableSchema>
typealias Gefs05PressureVariable = GfsPressureVariable<Gefs05PressureVariableSchema>

/// Product-specific enums explicitly define availability while sharing GFS metadata.
enum Gfs013SurfaceVariable: String, StringEnumHashable, CaseIterable, GfsSurfaceVariableMetadataBacked {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case relative_humidity_2m
    case precipitation
    case wind_v_component_10m
    case wind_u_component_10m
    case surface_temperature
    case soil_temperature_0_to_10cm
    case soil_temperature_10_to_40cm
    case soil_temperature_40_to_100cm
    case soil_temperature_100_to_200cm
    case soil_moisture_0_to_10cm
    case soil_moisture_10_to_40cm
    case soil_moisture_40_to_100cm
    case soil_moisture_100_to_200cm
    case snow_depth
    case sensible_heat_flux
    case latent_heat_flux
    case showers
    case snowfall_water_equivalent
    case shortwave_radiation
    case diffuse_radiation
    case uv_index
    case uv_index_clear_sky
    case boundary_layer_height
    case total_column_integrated_water_vapour

}

enum Gfs025SurfaceVariable: String, StringEnumHashable, CaseIterable, GfsSurfaceVariableMetadataBacked {
    case temperature_80m
    case temperature_100m
    case pressure_msl
    case wind_v_component_80m
    case wind_u_component_80m
    case wind_v_component_100m
    case wind_u_component_100m
    case categorical_freezing_rain
    case convective_inhibition
    case wind_gusts_10m
    case freezing_level_height
    case cape
    case lifted_index
    case visibility

}

typealias Gfs013Variable = Gfs013SurfaceVariable
typealias Gfs025Variable = SurfaceAndPressureVariable<Gfs025SurfaceVariable, Gfs025PressureVariable>
