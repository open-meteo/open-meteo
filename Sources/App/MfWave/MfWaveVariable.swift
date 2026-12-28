import Foundation

enum MfWaveVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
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
}

enum MfCurrentVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case ocean_u_current
    case ocean_v_current
    case sea_level_height_msl
    case invert_barometer_height
}

enum MfSSTVariable: String, SingleCaseStringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case sea_surface_temperature
}
