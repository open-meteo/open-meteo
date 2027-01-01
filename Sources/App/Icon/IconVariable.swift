import Foundation

enum IconPressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case relative_humidity
}

struct IconPressureVariable: PressureVariableRespresentable, Hashable, GenericVariableMixable, Sendable {
    let variable: IconPressureVariableType
    let level: Int
}

/**
 Combined surface and pressure level variables with all definitions for the API
 */
typealias IconVariable = SurfaceAndPressureVariable<IconSurfaceVariable, IconPressureVariable>

/**
 Available variables to download from the DWD open data server
 */
enum IconSurfaceVariable: String, StringEnumHashable, CaseIterable, GenericVariableMixable, Sendable {
    case temperature_2m
    case cloud_cover // cloudcover total
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case convective_cloud_top
    case convective_cloud_base

    /// pressure reduced to sea level
    case pressure_msl

    /// Total precipitation accumulated sinve model start. First hour is always 0.
    case precipitation

    /// weather interpretation (WMO) https://www.dwd.de/DWD/forschung/nwv/fepub/icon_database_main.pdf page 47
    /// Significant weather of the last hour. The predicted weather will be diagnosed hourly at each model grid point and coded as a key number. The latter is called ww-code and represents weather phenomena within the last hour. The interpretation of such weather phenomena from raw model output relies on an independent post-processing method. This technique applies a number of thresholding processes based on WMO criteria. Therefore, a couple of ww-codes may differ from the direct model output (e.g. ww-category snow vs. SNOW_GSP/SNOW_CON). Due to limitations in temporal and spatial resolution, not all ww-codes as defined by the WMO criteria can be determined. However, the simulated ww-code is able to take the following values: no significant weather/ cloud cover (0, 1, 2, 3), fog (45, 48), drizzle (51, 53, 55, 56, 57), rain (61, 63, 65, 66, 67), solid precip not in showers (71, 73, 75, 77), showery precip (liquid & solid) (80, 81, 82, 85, 86), thunderstorm (95, 96, 99 (only ICON- D2)) (see also Table 7.1).
    case weather_code

    case wind_v_component_10m

    case wind_u_component_10m

    case wind_v_component_80m
    case wind_u_component_80m
    case wind_v_component_120m
    case wind_u_component_120m
    case wind_v_component_180m
    case wind_u_component_180m

    case temperature_80m
    case temperature_120m
    case temperature_180m

    /// Soil temperature
    case soil_temperature_0cm
    case soil_temperature_6cm
    case soil_temperature_18cm
    case soil_temperature_54cm

    /// Soil moisture
    /// The model soil moisture data was converted from kg/m2 to m3/m3 by using the formula SM[m3/m3] = SM[kg/m2] * 0.001 * 1/d, where d is the thickness of the soil layer in meters. The factor 0.001 is due to the assumption that 1kg of water represents 1000cm3, which is 0.001m3.
    case soil_moisture_0_to_1cm
    case soil_moisture_1_to_3cm
    case soil_moisture_3_to_9cm
    case soil_moisture_9_to_27cm
    case soil_moisture_27_to_81cm

    /// snow depth in meters
    case snow_depth

    /// Ceiling is that height above MSL (in m), where the large scale cloud coverage (more precise: scale and sub-scale, but without the convective contribution) first exceeds 50% when starting from ground.
    // case ceiling // not in global

    /// Sensible heat net flux at surface (average since model start)
    case sensible_heat_flux

    /// Latent heat net flux at surface (average since model start)
    case latent_heat_flux

    /// Convective rain in mm
    case showers

    /// Large scale rain in mm
    case rain

    /// Hail in mm water equivalent.
    case hail

    /// convective snowfall. Note: Only downloaded and then added to `snowfall_water_equivalent`
    case snowfall_convective_water_equivalent

    /// Large-scale snowfall water equivalent, including graupel for D2 models.
    case snowfall_water_equivalent

    /// Convective available potential energy
    case cape

    /// Convective inhibition
    case convective_inhibition
    // case tke

    /// LPI Lightning Potential Index . Only available in icon-d2. Scales form 0 to ~120
    case lightning_potential

    /// vmax has no timstep 0
    /// Maximum wind gust at 10m above ground. It is diagnosed from the turbulence state in the atmospheric boundary layer, including a potential enhancement by the SSO parameterization over mountainous terrain.
    /// In the presence of deep convection, it contains an additional contribution due to convective gusts.
    /// Maxima are collected over hourly intervals on all domains. (Prior to 2015-07-07 maxima were collected over 3-hourly intervals on the global grid.)
    case wind_gusts_10m

    /// Height of snow fall limit above MSL. It is defined as the height where the wet bulb temperature Tw first exceeds 1.3°C (scanning mode from top to bottom).
    /// If this threshold is never reached within the entire atmospheric column, SNOWLMT is undefined (GRIB2 bitmap). Only icon-eu + d2
    case snowfall_height

    /// Height of the 0° C isotherm above MSL. In case of multiple 0° C isotherms, HZEROCL contains the uppermost one.
    /// If the temperature is below 0° C throughout the entire atmospheric column, HZEROCL is set equal to the topography height (fill value).
    case freezing_level_height

    /// Relative humidity on 2 meters
    case relative_humidity_2m

    /// Downward solar diffuse radiation flux at the surface, averaged over forecast time.
    case diffuse_radiation

    /// Downward solar direct radiation flux at the surface, averaged over forecast time. This quantity is not directly provided by the radiation scheme.
    /// Diffuse + direct it still valid as the total shortwave radiation
    case direct_radiation

    /// Maximum updraft within 10 km altitude `W_CTMAX`
    case updraft

    case visibility
}


enum DwdIconEpsGlobalVariable: String, StringEnumHashable, GenericVariable {
    case precipitation
    case shortwave_radiation
    // Historical total shortwave values used the `diffuse_radiation` filename.
    // No corresponding legacy `diffuse_radiation_spread` archive exists.
    case legacy_shortwave_radiation
    case direct_radiation
    case pressure_msl
    case wind_v_component_10m
    case wind_u_component_10m
    case temperature_2m
    case cloud_cover
    case relative_humidity_2m
}

enum DwdIconEuEpsGlobalVariable: String, StringEnumHashable, GenericVariable {
    case precipitation
    case direct_radiation
    case diffuse_radiation
    case pressure_msl
    case wind_v_component_10m
    case wind_u_component_10m
    case wind_v_component_80m
    case wind_u_component_80m
    case wind_gusts_10m
    case temperature_2m
    case temperature_80m
    case cloud_cover
    case relative_humidity_2m
    case cape
    case snowfall_water_equivalent
}

enum DwdIconD2EpsGlobalVariable: String, StringEnumHashable, GenericVariable {
    case precipitation
    case rain
    case showers
    case direct_radiation
    case diffuse_radiation
    case pressure_msl
    case wind_v_component_10m
    case wind_u_component_10m
    case wind_v_component_80m
    case wind_u_component_80m
    case wind_v_component_120m
    case wind_u_component_120m
    case wind_v_component_180m
    case wind_u_component_180m
    case wind_gusts_10m
    case temperature_2m
    case temperature_80m
    case temperature_120m
    case temperature_180m
    case cloud_cover
    case relative_humidity_2m
    case cape
    case convective_inhibition
    case snowfall_water_equivalent
    case geopotential_height_850hPa
    case geopotential_height_500hPa
    case temperature_850hPa
    case temperature_500hPa
    case snow_depth
}
