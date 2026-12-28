import Foundation

/// Required additions to a GFS variable to make it downloadable
protocol GfsGraphCastVariableDownloadable: GenericVariable {
    var multiplyAdd: (multiply: Float, add: Float)? { get }
}

enum GfsGraphCastSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariableMixable, GfsGraphCastVariableDownloadable {
    case temperature_2m
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high

    case pressure_msl

    case wind_v_component_10m
    case wind_u_component_10m

    case precipitation

    var multiplyAdd: (multiply: Float, add: Float)? {
        switch self {
        case .temperature_2m:
            return (1, -273.15)
        case .pressure_msl:
            return (1 / 100, 0)
        default:
            return nil
        }
    }
}


extension VariableOrSpread: GfsGraphCastVariableDownloadable where Variable: GfsGraphCastVariableDownloadable {
    var multiplyAdd: (multiply: Float, add: Float)? {
        if let variable = variable as? GfsGraphCastSurfaceVariable {
            switch variable {
            case .pressure_msl:
                return (1 / 100, 0)
            default:
                return nil
            }
        }
        return nil
    }
}



/**
 Types of pressure level variables
 */
enum GfsGraphCastPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case vertical_velocity
    case relative_humidity
}

/**
 A pressure level variable on a given level in hPa / mb
 */
struct GfsGraphCastPressureVariable: PressureVariableRespresentable, Hashable, GenericVariableMixable, GfsGraphCastVariableDownloadable {
    let variable: GfsGraphCastPressureVariableType
    let level: Int

    var multiplyAdd: (multiply: Float, add: Float)? {
        switch variable {
        case .temperature:
            return (1, -273.15)
        case .relative_humidity:
            return (1000, 0) // specific humidity is downloaded. this scaled kg to g
        default:
            return nil
        }
    }
}

/**
 Combined surface and pressure level variables with all definitions for downloading and API
 */
typealias GfsGraphCastVariable = SurfaceAndPressureVariable<GfsGraphCastSurfaceVariable, GfsGraphCastPressureVariable>
