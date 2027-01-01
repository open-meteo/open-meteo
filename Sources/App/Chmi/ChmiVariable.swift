import Foundation

/// Surface variables provided by the ČHMÚ ALADIN models.
/// ALADIN does not publish a usable WMO weather symbol, so weather_code is omitted
/// and can be derived later via WeatherCode.calculate().
enum ChmiSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case surface_temperature
    case dew_point_2m
    case relative_humidity_2m
    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m
    case pressure_msl
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case precipitation
    case rain
    case snowfall_water_equivalent
    /**
     Most frequent precipitation type over the previous hour (`PRECIP_TYPE`, GRIB parameter 230 `ptypef1h`), stored as published.
     Not available at forecast hour 0. Codes as documented by ČHMÚ in `Popis_obsahu.xlsx`
     (https://opendata.chmi.cz/meteorology/weather/nwp_aladin/):
     0 = No precipitation
     1 = Rain, 201 = Intermittent rain
     3 = Freezing rain
     5 = Dry snow, 205 = Intermittent dry snow
     6 = Wet snow, 206 = Intermittent wet snow
     7 = Mixed precipitation, 207 = Intermittent mixed precipitation
     8 = Ice pellets
     9 = Graupel, small hail
     10 = Hail
     11 = Drizzle
     12 = Freezing drizzle
     193 = Wet snow with rain (sleet), 213 = Intermittent wet snow with rain
     Intermittent: present for less than 5/6 of the hour.
     */
    case precipitation_type
    case snow_depth_water_equivalent
    case shortwave_radiation
    case direct_radiation
    case cape
    case visibility
    case sunshine_duration
}

/// Types of pressure level variables.
/// Wind speed and direction are not stored: they are derived from U/V components by the API.
enum ChmiPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case vertical_velocity
    case geopotential_height
    case relative_humidity
}

/// A pressure level variable on a given level in hPa / mb
struct ChmiPressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: ChmiPressureVariableType
    let level: Int
}

/// Combined surface and pressure level variables
typealias ChmiVariable = SurfaceAndPressureVariable<ChmiSurfaceVariable, ChmiPressureVariable>
