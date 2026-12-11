import Foundation

/// Surface variables published by the ARSO Slovenia ALADIN model.
/// Surface pressure is omitted so the API derives it dynamically from `pressure_msl`,
/// `temperature_2m`, and the target elevation. Wind speed/direction are derived by the API
/// from `wind_u_component_10m` and `wind_v_component_10m`.
enum ArsoSurfaceVariable: String, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case relative_humidity_2m
    case wind_u_component_10m
    case wind_v_component_10m
    case pressure_msl
    case cloud_cover
    case precipitation

    var storePreviousForecast: Bool {
        switch self {
        case .temperature_2m, .relative_humidity_2m: return true
        case .wind_u_component_10m, .wind_v_component_10m: return true
        case .pressure_msl: return true
        case .cloud_cover: return true
        case .precipitation: return true
        }
    }

    var omFileName: (file: String, level: Int) {
        return (rawValue, 0)
    }

    var scalefactor: Float {
        switch self {
        case .temperature_2m:
            return 20
        case .relative_humidity_2m:
            return 1
        case .wind_u_component_10m, .wind_v_component_10m:
            return 10
        case .pressure_msl:
            return 10
        case .cloud_cover:
            return 1
        case .precipitation:
            return 10
        }
    }

    var interpolation: ReaderInterpolation {
        switch self {
        case .temperature_2m:
            return .hermite(bounds: nil)
        case .relative_humidity_2m:
            return .hermite(bounds: 0...100)
        case .wind_u_component_10m, .wind_v_component_10m:
            return .hermite(bounds: nil)
        case .pressure_msl:
            return .hermite(bounds: nil)
        case .cloud_cover:
            return .hermite(bounds: 0...100)
        case .precipitation:
            return .backwards_sum
        }
    }

    var unit: SiUnit {
        switch self {
        case .temperature_2m:
            return .celsius
        case .relative_humidity_2m:
            return .percentage
        case .wind_u_component_10m, .wind_v_component_10m:
            return .metrePerSecond
        case .pressure_msl:
            return .hectopascal
        case .cloud_cover:
            return .percentage
        case .precipitation:
            return .millimetre
        }
    }

    var isElevationCorrectable: Bool {
        return self == .temperature_2m
    }
}

/// Pressure level variables published by the ARSO ALADIN model (925, 850, 700, 500 hPa).
/// Wind speed and direction are derived from U/V components by the API.
enum ArsoPressureVariableType: String, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case relative_humidity
}

/// A pressure level variable on a given level in hPa / mb.
struct ArsoPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: ArsoPressureVariableType
    let level: Int

    var storePreviousForecast: Bool {
        return false
    }

    var omFileName: (file: String, level: Int) {
        return (rawValue, 0)
    }

    var scalefactor: Float {
        switch variable {
        case .temperature:
            return (2..<10).interpolated(atFraction: (300..<1000).fraction(of: Float(level)))
        case .wind_u_component, .wind_v_component:
            return (3..<10).interpolated(atFraction: (500..<1000).fraction(of: Float(level)))
        case .geopotential_height:
            return (0.05..<1).interpolated(atFraction: (0..<500).fraction(of: Float(level)))
        case .relative_humidity:
            return (0.2..<1).interpolated(atFraction: (0..<800).fraction(of: Float(level)))
        }
    }

    var interpolation: ReaderInterpolation {
        switch variable {
        case .temperature:
            return .hermite(bounds: nil)
        case .wind_u_component, .wind_v_component:
            return .hermite(bounds: nil)
        case .geopotential_height:
            return .hermite(bounds: nil)
        case .relative_humidity:
            return .hermite(bounds: 0...100)
        }
    }

    var unit: SiUnit {
        switch variable {
        case .temperature:
            return .celsius
        case .wind_u_component, .wind_v_component:
            return .metrePerSecond
        case .geopotential_height:
            return .metre
        case .relative_humidity:
            return .percentage
        }
    }

    var isElevationCorrectable: Bool {
        return false
    }
}

/// Combined surface and pressure level variables for ARSO ALADIN.
typealias ArsoVariable = SurfaceAndPressureVariable<ArsoSurfaceVariable, ArsoPressureVariable>

/// Variables published by the hourly 1 km ARSO INCA nowcast (`nowcast_yyyyMMdd-HHmm.zip`).
enum ArsoIncaVariable: String, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case wind_u_component_10m
    case wind_v_component_10m

    private var surface: ArsoSurfaceVariable {
        switch self {
        case .temperature_2m: return .temperature_2m
        case .wind_u_component_10m: return .wind_u_component_10m
        case .wind_v_component_10m: return .wind_v_component_10m
        }
    }

    var storePreviousForecast: Bool { surface.storePreviousForecast }
    var omFileName: (file: String, level: Int) { (rawValue, 0) }
    var scalefactor: Float { surface.scalefactor }
    var interpolation: ReaderInterpolation { surface.interpolation }
    var unit: SiUnit { surface.unit }
    var isElevationCorrectable: Bool { surface.isElevationCorrectable }
}

/// Variables published by the 30-minute 1 km ARSO INCA nowcast (`nowcast_30min_yyyyMMdd-HHmm.zip`).
enum ArsoInca30MinVariable: String, CaseIterable, GenericVariable, GenericVariableMixable {
    case precipitation
    case cloud_cover

    private var surface: ArsoSurfaceVariable {
        switch self {
        case .precipitation: return .precipitation
        case .cloud_cover: return .cloud_cover
        }
    }

    var storePreviousForecast: Bool { surface.storePreviousForecast }
    var omFileName: (file: String, level: Int) { (rawValue, 0) }
    var scalefactor: Float { surface.scalefactor }
    var interpolation: ReaderInterpolation { surface.interpolation }
    var unit: SiUnit { surface.unit }
    var isElevationCorrectable: Bool { surface.isElevationCorrectable }
}

/// GRIB1 parameter mapping metadata for an ARSO ALADIN or INCA message.
struct ArsoGribParameter {
    let variable: ArsoVariable
    let multiplyAdd: (multiply: Float, add: Float)?
    let isAccumulated: Bool

    /// Map GRIB1 `indicatorOfParameter`, `typeOfLevel`, and `level` for the given `ArsoDomain`.
    static func fromGrib(domain: ArsoDomain = .aladin_slovenia_4km, indicatorOfParameter: Int, typeOfLevel: String, level: Int) -> ArsoGribParameter? {
        switch domain {
        case .aladin_slovenia_4km:
            switch (indicatorOfParameter, typeOfLevel, level) {
            case (11, "heightAboveGround", 2):
                return .init(variable: .surface(.temperature_2m), multiplyAdd: (1, -273.15), isAccumulated: false)
            case (52, "heightAboveGround", 2):
                // ALADIN GRIB1 encodes relative humidity as a 0..1 fraction.
                return .init(variable: .surface(.relative_humidity_2m), multiplyAdd: (100, 0), isAccumulated: false)
            case (33, "heightAboveGround", 10):
                return .init(variable: .surface(.wind_u_component_10m), multiplyAdd: nil, isAccumulated: false)
            case (34, "heightAboveGround", 10):
                return .init(variable: .surface(.wind_v_component_10m), multiplyAdd: nil, isAccumulated: false)
            case (2, "meanSea", 0):
                return .init(variable: .surface(.pressure_msl), multiplyAdd: (1.0 / 100.0, 0), isAccumulated: false)
            case (71, "surface", 0):
                // ALADIN GRIB1 encodes total cloud cover as a 0..1 fraction.
                return .init(variable: .surface(.cloud_cover), multiplyAdd: (100, 0), isAccumulated: false)
            case (61, "surface", 0):
                return .init(variable: .surface(.precipitation), multiplyAdd: nil, isAccumulated: true)
            case (_, "isobaricInhPa", _) where ArsoDomain.pressureLevels.contains(level):
                switch indicatorOfParameter {
                case 11:
                    return .init(variable: .pressure(.init(variable: .temperature, level: level)), multiplyAdd: (1, -273.15), isAccumulated: false)
                case 52:
                    return .init(variable: .pressure(.init(variable: .relative_humidity, level: level)), multiplyAdd: (100, 0), isAccumulated: false)
                case 6:
                    return .init(variable: .pressure(.init(variable: .geopotential_height, level: level)), multiplyAdd: (1 / 9.80665, 0), isAccumulated: false)
                case 33:
                    return .init(variable: .pressure(.init(variable: .wind_u_component, level: level)), multiplyAdd: nil, isAccumulated: false)
                case 34:
                    return .init(variable: .pressure(.init(variable: .wind_v_component, level: level)), multiplyAdd: nil, isAccumulated: false)
                default:
                    return nil
                }
            default:
                return nil
            }
        case .inca_slovenia_1km:
            switch (indicatorOfParameter, typeOfLevel, level) {
            case (11, "heightAboveGround", 2):
                return .init(variable: .surface(.temperature_2m), multiplyAdd: (1, -273.15), isAccumulated: false)
            case (33, "heightAboveGround", 10):
                return .init(variable: .surface(.wind_u_component_10m), multiplyAdd: nil, isAccumulated: false)
            case (34, "heightAboveGround", 10):
                return .init(variable: .surface(.wind_v_component_10m), multiplyAdd: nil, isAccumulated: false)
            default:
                return nil
            }
        case .inca_slovenia_1km_30min:
            switch (indicatorOfParameter, typeOfLevel, level) {
            case (61, "surface", 0):
                // INCA 30-min precipitation is already per 30-minute step (not accumulated from run start).
                return .init(variable: .surface(.precipitation), multiplyAdd: nil, isAccumulated: false)
            case (149, "surface", 0):
                // WMO/ARSO table2Version=219 param 149 is clear-sky fraction ("odprtost neba") in 0..100%.
                return .init(variable: .surface(.cloud_cover), multiplyAdd: (-1, 100), isAccumulated: false)
            default:
                return nil
            }
        }
    }
}
