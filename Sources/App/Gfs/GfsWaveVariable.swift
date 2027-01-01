import Foundation

enum GfsWaveVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case wave_height
    case wave_period
    case wave_direction
    case wind_wave_height
    case wind_wave_period
    case wind_wave_direction
    case swell_wave_height
    case swell_wave_period
    case swell_wave_direction
    case secondary_swell_wave_height
    case secondary_swell_wave_period
    case secondary_swell_wave_direction
    case tertiary_swell_wave_height
    case tertiary_swell_wave_period
    case tertiary_swell_wave_direction
}

extension GfsWaveVariable: GfsVariableDownloadable {
    var downloadField: GfsDownloadField { .wave }

    func gribIndexName(timestep: Int?) -> String? {
        switch self {
        case .wave_height:
            return ":HTSGW:surface:"
        case .wave_period:
            return ":PERPW:surface:"
        case .wave_direction:
            return ":DIRPW:surface:"
        case .wind_wave_height:
            return ":WVHGT:surface:"
        case .wind_wave_period:
            return ":WVPER:surface:"
        case .wind_wave_direction:
            return ":WVDIR:surface:"
        case .swell_wave_height:
            return ":SWELL:1 in sequence:"
        case .swell_wave_period:
            return ":SWPER:1 in sequence:"
        case .swell_wave_direction:
            return "SWDIR:1 in sequence:"
        case .secondary_swell_wave_height:
            return ":SWELL:2 in sequence:"
        case .secondary_swell_wave_period:
            return ":SWPER:2 in sequence:"
        case .secondary_swell_wave_direction:
            return "SWDIR:2 in sequence:"
        case .tertiary_swell_wave_height:
            return ":SWELL:3 in sequence:"
        case .tertiary_swell_wave_period:
            return ":SWPER:3 in sequence:"
        case .tertiary_swell_wave_direction:
            return "SWDIR:3 in sequence:"
        }
    }

    var skipHour0: Bool { false }

    func multiplyAdd(dtSeconds: Int) -> (multiply: Float, add: Float)? {
        return nil
    }
}
