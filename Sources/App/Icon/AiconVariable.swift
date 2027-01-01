/// AICON surface and single-level output variables.
enum AiconSurfaceVariable: String, StringEnumHashable, CaseIterable, IconVariableDownloadable {
    case temperature_2m
    case relative_humidity_2m
    case pressure_msl
    case surface_pressure
    case precipitation
    case wind_u_component_10m
    case wind_v_component_10m

    /// Name of the variable directory on the AICON open-data server
    var gribVariableName: String {
        switch self {
        case .temperature_2m:       return "T_2M"
        case .relative_humidity_2m: return "RELHUM_2M"
        case .pressure_msl:         return "PMSL"
        case .surface_pressure:     return "PS"
        case .precipitation:        return "TOT_PREC"
        case .wind_u_component_10m: return "U_10M"
        case .wind_v_component_10m: return "V_10M"
        }
    }

    /// Unit-conversion multiplier/offset applied after GRIB decoding.
    var multiplyAdd: (multiply: Float, add: Float)? {
        switch self {
        case .temperature_2m:
            return (1, -273.15)   // Kelvin → °C
        case .pressure_msl, .surface_pressure:
            return (1 / 100, 0)  // Pa → hPa
        default:
            return nil
        }
    }
}
