import Foundation
import Vapor

/**
 List of all integrated domains
 */
enum DomainRegistry: String, CaseIterable {
    case meteofrance_arome_france0025
    case meteofrance_arome_france_hd
    case meteofrance_arome_france0025_15min
    case meteofrance_arome_france_hd_15min
    case meteofrance_arpege_europe
    case meteofrance_arpege_world025
    /// Deprecated 2026-01-18. MeteoFrance does not provide this data anymore
    case meteofrance_arpege_europe_probabilities
    /// Deprecated 2026-01-18. MeteoFrance does not provide this data anymore
    case meteofrance_arpege_world025_probabilities
    case meteofrance_wave
    case meteofrance_currents
    case meteofrance_sea_surface_temperature

    case cams_europe
    case cams_global
    case cams_global_greenhouse_gases
    case cams_europe_reanalysis_interim
    case cams_europe_reanalysis_validated
    case cams_europe_reanalysis_validated_pre2020
    case cams_europe_reanalysis_validated_pre2018

    case copernicus_dem90
    case copernicus_cerra
    case copernicus_era5
    case copernicus_era5_ensemble
    case copernicus_era5_daily
    case copernicus_era5_land
    case copernicus_era5_land_daily
    case copernicus_era5_ocean

    /// retired 2026-05-27
    case cmc_gem_gdps
    case cmc_gem_geps
    case cmc_gem_geps_ensemble_mean
    case cmc_gem_hrdps
    case cmc_gem_hrdps_west
    /// retired 2026-05-27
    case cmc_gem_rdps
    case cmc_gem_rdps_10km
    case cmc_gem_gdps_15km
    case cmc_gem_gdps_15km_upper_level

    case ncep_gfs013
    case ncep_gfs025
    case ncep_gfswave025
    case ncep_gfswave016
    case ncep_gefswave025
    case ncep_gefswave025_ensemble_mean
    case ncep_gefs025
    case ncep_gefs025_ensemble_mean
    case ncep_gefs05
    case ncep_gefs05_ensemble_mean
    case ncep_hrrr_conus
    case ncep_hrrr_conus_15min
    case ncep_cfsv2
    case ncep_gfs_graphcast025
    case ncep_nbm_conus
    case ncep_nbm_alaska
    case ncep_nam_conus
    case ncep_rrfs_conus
    case ncep_rrfs_north_america
    case ncep_rrfs_conus_15min
    case ncep_rrfs_conus_ensemble
    case ncep_aigefs025
    case ncep_aigfs025
    case ncep_hgefs025_ensemble_mean
    case ncep_aigefs025_ensemble_mean
    

    case glofas_consolidated_v4
    case glofas_consolidated_v3
    case glofas_forecast_v4
    case glofas_forecast_v3
    case glofas_intermediate_v4
    case glofas_intermediate_v3
    case glofas_seasonal_v3
    case glofas_seasonal_v4

    case dwd_icon
    case dwd_icon_eu
    case dwd_icon_d2
    case dwd_icon_d2_15min
    case dwd_icon_global_native
    case dwd_icon_global_native_model_level
    case dwd_icon_eu_native
    case dwd_icon_eu_native_model_level
    case dwd_icon_d2_ruc_native
    case dwd_icon_d2_ruc_native_15min
    case dwd_icon_d2_ruc_native_model_level
    case dwd_icon_d2_native
    case dwd_icon_d2_native_model_level
    case dwd_icon_d2_native_15min
    case dwd_icon_global_eps_native
    case dwd_icon_global_eps_native_ensemble_mean
    case dwd_icon_eu_eps_native
    case dwd_icon_eu_eps_native_ensemble_mean
    case dwd_icon_d2_eps_native
    case dwd_icon_d2_eps_native_ensemble_mean
    case dwd_icon_eps
    case dwd_icon_eu_eps
    case dwd_icon_d2_eps
    case dwd_icon_eps_ensemble_mean
    case dwd_icon_eu_eps_ensemble_mean
    case dwd_icon_d2_eps_ensemble_mean
    case dwd_ewam
    case dwd_gwam
    case noaa_goes19
    case dwd_sis_europe_africa_v4
    case dwd_aicon_global_native

    case ecmwf_ifs
    case ecmwf_ifs_europe_ensemble
    case ecmwf_ifs_europe_ensemble_mean
    case ecmwf_ifs04
    case ecmwf_ifs04_ensemble
    case ecmwf_ifs01
    case ecmwf_ifs01_pressure_levels
    case ecmwf_ifs01_ensemble
    case ecmwf_ifs01_ensemble_pressure_levels
    case ecmwf_ifs01_ensemble_mean
    case ecmwf_ifs01_ensemble_pressure_levels_mean
    case ecmwf_ifs025
    case ecmwf_ifs025_ensemble
    case ecmwf_ifs025_ensemble_mean
    case ecmwf_aifs025
    case ecmwf_aifs025_single
    case ecmwf_aifs025_ensemble
    case ecmwf_aifs025_ensemble_mean
    case ecmwf_aifs_europe_ensemble
    case ecmwf_aifs_europe_ensemble_mean
    case ecmwf_wam
    case ecmwf_wam01
    case ecmwf_wam01_ensemble
    case ecmwf_wam01_ensemble_mean
    case ecmwf_wam025
    case ecmwf_wam025_ensemble
    case ecmwf_wam025_ensemble_mean
    case ecmwf_ifs_analysis
    case ecmwf_ifs_analysis_long_window
    case ecmwf_ifs_long_window
    case ecmwf_seas5
    case ecmwf_seas5_ensemble_mean
    case ecmwf_seas5_12hourly
    case ecmwf_seas5_daily
    case ecmwf_seas5_daily_ensemble_mean
    case ecmwf_seas5_monthly_upper_level
    case ecmwf_seas5_monthly
    case ecmwf_ec46
    case ecmwf_ec46_ensemble_mean
    case ecmwf_ec46_weekly

    case jma_msm
    case jma_gsm
    case jma_msm_upper_level

    case metno_nordic_pp

    case geosphere_arome_austria
    case geosphere_claef_austria

    case chmi_aladin_cz_1km
    case chmi_aladin_central_europe_2km

    case nasa_imerg_daily

    case cma_grapes_global

    case bom_access_global
    case bom_access_global_ensemble
    case google_weathernext3_ensemble_mean
    case google_weathernext3_station_ensemble_mean
    case google_weathernext2_ensemble
    case google_weathernext2_ensemble_mean

    case cmip_CMCC_CM2_VHR4
    case cmip_EC_Earth3P_HR
    case cmip_FGOALS_f3_H
    case cmip_HiRAM_SIT_HR
    case cmip_MPI_ESM1_2_XR
    case cmip_MRI_AGCM3_2_S
    case cmip_NICAM16_8S

    case arpae_cosmo_2i
    case arpae_cosmo_2i_ruc
    case arpae_cosmo_5m

    case knmi_harmonie_arome_europe
    case knmi_harmonie_arome_netherlands
    case dmi_harmonie_arome_europe

    case ukmo_global_deterministic_10km
    case ukmo_global_ensemble_20km
    case ukmo_global_ensemble_mean_20km
    case ukmo_uk_deterministic_2km
    case ukmo_uk_ensemble_2km
    case ukmo_uk_ensemble_mean_2km

    case eumetsat_sarah3_30min
    case jma_jaxa_himawari_10min
    case jma_jaxa_himawari_70e_10min
    case jma_jaxa_mtg_fci_10min
    case eumetsat_lsa_saf_msg_15min
    case eumetsat_lsa_saf_iodc_15min

    case kma_gdps
    case kma_ldps

    case italia_meteo_arpae_icon_2i
    
    case meteoswiss_icon_ch1
    case meteoswiss_icon_ch2
    case meteoswiss_icon_ch1_ensemble
    case meteoswiss_icon_ch2_ensemble
    case meteoswiss_icon_ch1_ensemble_mean
    case meteoswiss_icon_ch2_ensemble_mean

    var directory: String {
        return "\(OpenMeteo.dataDirectory)\(rawValue)/"
    }
    
    var directorySpatial: String? {
        return OpenMeteo.dataSpatialDirectory.map { "\($0)\(rawValue)/" }
    }
    
    /// Instead of generating time chunks, use a single rolling files and retain a certain number of days inside
    var useRollingDays: Int? {
        switch self {
        case .ecmwf_wam01_ensemble, .ecmwf_ifs01_ensemble, .ecmwf_ifs01_ensemble_pressure_levels:
            return 1
        case .ecmwf_ifs025_ensemble, .ecmwf_aifs025_ensemble, .ecmwf_wam025_ensemble:
            return 3
        case .dwd_icon_eps, .dwd_icon_d2_eps, .dwd_icon_eu_eps,
             .dwd_icon_global_eps_native, .dwd_icon_eu_eps_native, .dwd_icon_d2_eps_native:
            return 3
        case .ncep_gefs05, .ncep_gefs025, .ncep_aigefs025, .ncep_gefswave025:
            return 3
        case .cmc_gem_geps:
            return 3
        case .ukmo_global_ensemble_20km, .ukmo_uk_ensemble_2km:
            return 3
        case .bom_access_global_ensemble:
            return 3
        case .google_weathernext2_ensemble:
            return 3
        case .meteoswiss_icon_ch1_ensemble, .meteoswiss_icon_ch2_ensemble:
            return 3
        case .ecmwf_ec46:
            return 31
        case .ecmwf_seas5, .ecmwf_seas5_daily, .ecmwf_seas5_12hourly:
            return 0
        default:
            return nil
        }
    }

    var nativeDefinition: IconNativeDomains? {
        switch self {
        case .dwd_aicon_global_native: return .aiconNative
        case .dwd_icon_global_native: return .iconNative
        case .dwd_icon_global_native_model_level: return .iconNativeModelLevel
        case .dwd_icon_eu_native: return .iconEuNative
        case .dwd_icon_eu_native_model_level: return .iconEuNativeModelLevel
        case .dwd_icon_d2_ruc_native: return .iconD2RucNative
        case .dwd_icon_d2_ruc_native_15min: return .iconD2RucNative15min
        case .dwd_icon_d2_ruc_native_model_level: return .iconD2RucNativeModelLevel
        case .dwd_icon_d2_native: return .iconD2Native
        case .dwd_icon_d2_native_model_level: return .iconD2NativeModelLevel
        case .dwd_icon_d2_native_15min: return .iconD2Native15min
        case .dwd_icon_global_eps_native: return .iconEpsNative
        case .dwd_icon_global_eps_native_ensemble_mean: return .iconEpsNativeEnsembleMean
        case .dwd_icon_eu_eps_native: return .iconEuEpsNative
        case .dwd_icon_eu_eps_native_ensemble_mean: return .iconEuEpsNativeEnsembleMean
        case .dwd_icon_d2_eps_native: return .iconD2EpsNative
        case .dwd_icon_d2_eps_native_ensemble_mean: return .iconD2EpsNativeEnsembleMean
        default: return nil
        }
    }

    func getDomain() async throws -> (any GenericDomain)? {
        if let nativeDefinition {
            return try await nativeDefinition.load()
        }
        return regularDomain
    }

    /// Used by file scheduling and synchronization without opening grid or elevation files.
    var timeSeriesMetadata: DomainTimeSeriesMetadata? {
        if let nativeDefinition {
            return DomainTimeSeriesMetadata(nativeDefinition)
        }
        return regularDomain.map { DomainTimeSeriesMetadata($0) }
    }

    private var regularDomain: (any GenericDomain)? {
        switch self {
        case .ncep_rrfs_conus, .ncep_rrfs_conus_15min, .ncep_rrfs_conus_ensemble, .ncep_rrfs_north_america:
            return NcepRrfsDomain(rawValue: rawValue)!
        case .meteofrance_arome_france0025:
            return MeteoFranceDomain.arome_france
        case .meteofrance_arome_france_hd:
            return MeteoFranceDomain.arome_france_hd
        case .meteofrance_arpege_europe:
            return MeteoFranceDomain.arpege_europe
        case .meteofrance_arpege_world025:
            return MeteoFranceDomain.arpege_world
        case .meteofrance_arpege_europe_probabilities:
            return MeteoFranceDomain.arpege_europe_probabilities
        case .meteofrance_arpege_world025_probabilities:
            return MeteoFranceDomain.arpege_world_probabilities
        case .meteofrance_wave:
            return MfWaveDomain.mfwave
        case .meteofrance_currents:
            return MfWaveDomain.mfcurrents
        case .cams_europe:
            return CamsDomain.cams_europe
        case .cams_global:
            return CamsDomain.cams_global
        case .cams_global_greenhouse_gases:
            return CamsDomain.cams_global_greenhouse_gases
        case .copernicus_cerra:
            return CdsDomain.cerra
        case .copernicus_dem90:
            return Dem90()
        case .ecmwf_ifs:
            return EcmwfEcpdsDomain.ifs
        case .ecmwf_ifs_europe_ensemble:
            return EcmwfEcpdsDomain.ifs_europe_ensemble
        case .ecmwf_ifs_europe_ensemble_mean:
            return EcmwfEcpdsDomain.ifs_europe_ensemble_mean
        case .ecmwf_aifs_europe_ensemble:
            return EcmwfEcpdsDomain.aifs_europe_ensemble
        case .ecmwf_aifs_europe_ensemble_mean:
            return EcmwfEcpdsDomain.aifs_europe_ensemble_mean
        case .ecmwf_wam:
            return EcmwfEcpdsDomain.wam
        case .ecmwf_ifs_analysis_long_window:
            return CdsDomain.ecmwf_ifs_analysis_long_window
        case .ecmwf_ifs_analysis:
            return CdsDomain.ecmwf_ifs_analysis
        case .ecmwf_ifs_long_window:
            return CdsDomain.ecmwf_ifs_long_window
        case .copernicus_era5:
            return CdsDomain.era5
        case .copernicus_era5_land:
            return CdsDomain.era5_land
        case .copernicus_era5_ocean:
            return CdsDomain.era5_ocean
        case .copernicus_era5_ensemble:
            return CdsDomain.era5_ensemble
        case .dwd_ewam:
            return IconWaveDomain.ewam
        case .cmc_gem_gdps:
            return GemDomain.gem_global
        case .cmc_gem_geps:
            return GemDomain.gem_global_ensemble
        case .cmc_gem_hrdps:
            return GemDomain.gem_hrdps_continental
        case .cmc_gem_hrdps_west:
            return GemDomain.gem_hrdps_west
        case .cmc_gem_rdps:
            return GemDomain.gem_regional
        case .cmc_gem_rdps_10km:
            return GemDomain.gem_rdps_10km
        case .cmc_gem_gdps_15km:
            return GemDomain.gem_gdps_15km
        case .cmc_gem_gdps_15km_upper_level:
            return GemDomain.gem_gdps_15km_upper_level
        case .ncep_gfs013:
            return GfsDomain.gfs013
        case .ncep_gfs025:
            return GfsDomain.gfs025
        case .ncep_aigfs025:
            return GfsGraphCastDomain.aigfs025
        case .ncep_aigefs025:
            return GfsGraphCastDomain.aigefs025
        case .ncep_gefs025:
            return GfsDomain.gfs025_ens
        case .ncep_gefs05:
            return GfsDomain.gfs05_ens
        case .ncep_nam_conus:
            return GfsDomain.nam_conus
        case .glofas_consolidated_v4:
            return GloFasDomain.consolidated
        case .glofas_consolidated_v3:
            return GloFasDomain.consolidatedv3
        case .glofas_forecast_v4:
            return GloFasDomain.forecast
        case .glofas_forecast_v3:
            return GloFasDomain.forecastv3
        case .glofas_intermediate_v4:
            return GloFasDomain.intermediate
        case .glofas_intermediate_v3:
            return GloFasDomain.intermediatev3
        case .glofas_seasonal_v4:
            return GloFasDomain.seasonal
        case .glofas_seasonal_v3:
            return GloFasDomain.seasonalv3
        case .jma_gsm:
            return JmaDomain.gsm
        case .dwd_gwam:
            return IconWaveDomain.gwam
        case .ncep_hrrr_conus:
            return GfsDomain.hrrr_conus
        case .ncep_hrrr_conus_15min:
            return GfsDomain.hrrr_conus_15min
        case .dwd_aicon_global_native:
            return nil
        case .dwd_icon:
            return IconDomains.icon
        case .dwd_icon_d2:
            return IconDomains.iconD2
        case .dwd_icon_d2_15min:
            return IconDomains.iconD2_15min
        case .dwd_icon_d2_ruc_native, .dwd_icon_d2_ruc_native_15min, .dwd_icon_d2_ruc_native_model_level,
             .dwd_icon_global_native_model_level, .dwd_icon_eu_native_model_level, .dwd_icon_d2_native_model_level,
             .dwd_icon_global_native, .dwd_icon_eu_native, .dwd_icon_d2_native, .dwd_icon_d2_native_15min,
             .dwd_icon_global_eps_native, .dwd_icon_eu_eps_native, .dwd_icon_d2_eps_native,
             .dwd_icon_global_eps_native_ensemble_mean, .dwd_icon_eu_eps_native_ensemble_mean, .dwd_icon_d2_eps_native_ensemble_mean:
            return nil
        case .dwd_icon_d2_eps:
            return IconDomains.iconD2Eps
        case .dwd_icon_eps:
            return IconDomains.iconEps
        case .dwd_icon_eu:
            return IconDomains.iconEu
        case .dwd_icon_eu_eps:
            return IconDomains.iconEuEps
        case .ecmwf_ifs04:
            return EcmwfDomain.ifs04
        case .ecmwf_ifs04_ensemble:
            return EcmwfDomain.ifs04_ensemble
        case .ecmwf_ifs01:
            return EcmwfDomain.ifs01
        case .ecmwf_ifs01_pressure_levels:
            return EcmwfDomain.ifs01_pressure_levels
        case .ecmwf_ifs01_ensemble:
            return EcmwfDomain.ifs01_ensemble
        case .ecmwf_ifs01_ensemble_pressure_levels:
            return EcmwfDomain.ifs01_ensemble_pressure_levels
        case .ecmwf_ifs01_ensemble_mean:
            return EcmwfDomain.ifs01_ensemble_mean
        case .ecmwf_ifs01_ensemble_pressure_levels_mean:
            return EcmwfDomain.ifs01_ensemble_pressure_levels_mean
        case .ecmwf_ifs025:
            return EcmwfDomain.ifs025
        case .ecmwf_ifs025_ensemble:
            return EcmwfDomain.ifs025_ensemble
        case .ecmwf_ifs025_ensemble_mean:
            return EcmwfDomain.ifs025_ensemble
        case .ecmwf_aifs025:
            return EcmwfDomain.aifs025
        case .ecmwf_aifs025_single:
            return EcmwfDomain.aifs025_single
        case .ecmwf_aifs025_ensemble:
            return EcmwfDomain.aifs025_ensemble
        case .ecmwf_aifs025_ensemble_mean:
            return EcmwfDomain.aifs025_ensemble
        case .ecmwf_seas5:
            return EcmwfSeasDomain.seas5
        case .ecmwf_seas5_12hourly:
            return EcmwfSeasDomain.seas5_12hourly
        case .ecmwf_seas5_daily:
            return EcmwfSeasDomain.seas5_daily
        case .ecmwf_seas5_monthly_upper_level:
            return EcmwfSeasDomain.seas5_monthly_upper_level
        case .ecmwf_seas5_monthly:
            return EcmwfSeasDomain.seas5_monthly
        case .ecmwf_ec46:
            return EcmwfSeasDomain.ec46
        case .ecmwf_ec46_weekly:
            return EcmwfSeasDomain.ec46_weekly
        case .jma_msm:
            return JmaDomain.msm
        case .jma_msm_upper_level:
            return JmaDomain.msm_upper_level
        case .ncep_cfsv2:
            return nil
        case .metno_nordic_pp:
            return MetNoDomain.nordic_pp
        case .geosphere_arome_austria:
            return GeoSphereDomain.arome_austria
        case .geosphere_claef_austria:
            return GeoSphereDomain.claef_austria
        case .chmi_aladin_cz_1km:
            return ChmiDomain.aladin_cz_1km
        case .chmi_aladin_central_europe_2km:
            return ChmiDomain.aladin_central_europe_2km
        case .nasa_imerg_daily:
            return SatelliteDomain.imerg_daily
        case .cmip_CMCC_CM2_VHR4:
            return Cmip6Domain.CMCC_CM2_VHR4
        case .cmip_EC_Earth3P_HR:
            return Cmip6Domain.EC_Earth3P_HR
        case .cmip_FGOALS_f3_H:
            return Cmip6Domain.FGOALS_f3_H
        case .cmip_HiRAM_SIT_HR:
            return Cmip6Domain.HiRAM_SIT_HR
        case .cmip_MPI_ESM1_2_XR:
            return Cmip6Domain.MPI_ESM1_2_XR
        case .cmip_MRI_AGCM3_2_S:
            return Cmip6Domain.MRI_AGCM3_2_S
        case .cmip_NICAM16_8S:
            return Cmip6Domain.NICAM16_8S
        case .copernicus_era5_daily:
            return CdsDomain.era5_daily
        case .copernicus_era5_land_daily:
            return CdsDomain.era5_land_daily
        case .cma_grapes_global:
            return CmaDomain.grapes_global
        case .bom_access_global:
            return BomDomain.access_global
        case .bom_access_global_ensemble:
            return BomDomain.access_global_ensemble
        case .google_weathernext2_ensemble:
            return WeatherNextDomain.weathernext_global
        case .google_weathernext3_ensemble_mean:
            return WeatherNext3Domain.surface
        case .google_weathernext3_station_ensemble_mean:
            return WeatherNext3Domain.station
        case .google_weathernext2_ensemble_mean:
            return WeatherNextDomain.weathernext_global_ensemble_mean
        case .meteofrance_arome_france0025_15min:
            return MeteoFranceDomain.arome_france_15min
        case .meteofrance_arome_france_hd_15min:
            return MeteoFranceDomain.arome_france_hd_15min
        case .arpae_cosmo_2i, .arpae_cosmo_2i_ruc, .arpae_cosmo_5m:
            /// Deprecated since 2025-04-05
            return nil
        case .ncep_gfs_graphcast025:
            return GfsGraphCastDomain.graphcast025
        case .ncep_hgefs025_ensemble_mean:
            return GfsGraphCastDomain.hgefs025_ensemble_mean
        case .ncep_aigefs025_ensemble_mean:
            return GfsGraphCastDomain.aigefs025_ensemble_mean
        case .ecmwf_wam01:
            return EcmwfDomain.wam01
        case .ecmwf_wam01_ensemble:
            return EcmwfDomain.wam01_ensemble
        case .ecmwf_wam01_ensemble_mean:
            return EcmwfDomain.wam01_ensemble_mean
        case .ecmwf_wam025:
            return EcmwfDomain.wam025
        case .ecmwf_wam025_ensemble:
            return EcmwfDomain.wam025_ensemble
        case .ecmwf_wam025_ensemble_mean:
            return EcmwfDomain.wam025_ensemble_mean
        case .ncep_gfswave025:
            return GfsDomain.gfswave025
        case .ncep_gefswave025:
            return GfsDomain.gfswave025_ens
        case .knmi_harmonie_arome_europe:
            return KnmiDomain.harmonie_arome_europe
        case .knmi_harmonie_arome_netherlands:
            return KnmiDomain.harmonie_arome_netherlands
        case .dmi_harmonie_arome_europe:
            return DmiDomain.harmonie_arome_europe
        case .ukmo_global_deterministic_10km:
            return UkmoDomain.global_deterministic_10km
        case .ukmo_uk_deterministic_2km:
            return UkmoDomain.uk_deterministic_2km
        case .cams_europe_reanalysis_interim:
            return CamsDomain.cams_europe_reanalysis_interim
        case .cams_europe_reanalysis_validated:
            return CamsDomain.cams_europe_reanalysis_validated
        case .cams_europe_reanalysis_validated_pre2020:
            return CamsDomain.cams_europe_reanalysis_validated_pre2020
        case .cams_europe_reanalysis_validated_pre2018:
            return CamsDomain.cams_europe_reanalysis_validated_pre2018
        case .ncep_gfswave016:
            return GfsDomain.gfswave016
        case .ncep_nbm_conus:
            return NbmDomain.nbm_conus
        case .ncep_nbm_alaska:
            return NbmDomain.nbm_alaska
        case .ukmo_global_ensemble_20km:
            return UkmoDomain.global_ensemble_20km
        case .eumetsat_sarah3_30min:
            return EumetsatSarahDomain.sarah3_30min
        case .jma_jaxa_himawari_10min:
            return JaxaHimawariDomain.himawari_10min
        case .jma_jaxa_himawari_70e_10min:
            return JaxaHimawariDomain.himawari_70e_10min
        case .jma_jaxa_mtg_fci_10min:
            return JaxaHimawariDomain.mtg_fci_10min
        case .eumetsat_lsa_saf_msg_15min:
            return EumetsatLsaSafDomain.msg
        case .eumetsat_lsa_saf_iodc_15min:
            return EumetsatLsaSafDomain.iodc
        case .meteofrance_sea_surface_temperature:
            return MfWaveDomain.mfsst
        case .kma_gdps:
            return KmaDomain.gdps
        case .kma_ldps:
            return KmaDomain.ldps
        case .italia_meteo_arpae_icon_2i:
            return ItaliaMeteoArpaeDomain.icon_2i
        case .ukmo_uk_ensemble_2km:
            return UkmoDomain.uk_ensemble_2km
        case .meteoswiss_icon_ch1:
            return MeteoSwissDomain.icon_ch1
        case .meteoswiss_icon_ch2:
            return MeteoSwissDomain.icon_ch2
        case .meteoswiss_icon_ch1_ensemble:
            return MeteoSwissDomain.icon_ch1_ensemble
        case .meteoswiss_icon_ch2_ensemble:
            return MeteoSwissDomain.icon_ch2_ensemble
        case .meteoswiss_icon_ch1_ensemble_mean:
            return MeteoSwissDomain.icon_ch1_ensemble_mean
        case .meteoswiss_icon_ch2_ensemble_mean:
            return MeteoSwissDomain.icon_ch2_ensemble_mean
        case .ecmwf_seas5_ensemble_mean:
            return EcmwfSeasDomain.seas5_ensemble_mean
        case .ecmwf_seas5_daily_ensemble_mean:
            return EcmwfSeasDomain.seas5_daily_ensemble_mean
        case .ecmwf_ec46_ensemble_mean:
            return EcmwfSeasDomain.ec46_ensemble_mean
        case .noaa_goes19:
            return GoesDomain.goes19
        case .dwd_sis_europe_africa_v4:
            return DwdSisDomain.europe_africa_v4
        case .cmc_gem_geps_ensemble_mean:
            return GemDomain.gem_global_ensemble_mean
        case .ncep_gefswave025_ensemble_mean:
            return GfsDomain.gefswave025_ensemble_mean
        case .ncep_gefs025_ensemble_mean:
            return GfsDomain.gefs025_ensemble_mean
        case .ncep_gefs05_ensemble_mean:
            return GfsDomain.gefs05_ensemble_mean
        case .dwd_icon_eps_ensemble_mean:
            return IconDomains.iconEpsEnsembleMean
        case .dwd_icon_eu_eps_ensemble_mean:
            return IconDomains.iconEuEpsEnsembleMean
        case .dwd_icon_d2_eps_ensemble_mean:
            return IconDomains.iconD2EpsEnsembleMean
        case .ukmo_global_ensemble_mean_20km:
            return UkmoDomain.global_ensemble_mean_20km
        case .ukmo_uk_ensemble_mean_2km:
            return UkmoDomain.uk_ensemble_mean_2km
        }
    }
    
    /// Get meta information of a specific run
    func getFullRunMeta(run: Timestamp) async throws -> FullRunMetaJson? {
        return try await OmFileSystemManager.instance.get(
            file: FullRunMetaFile.run(self, run)
        )
    }
}

//extension Process {
//    static func awsSync(src: String, dest: String, exclude: [String] = ["*~"], profile: String? = nil) throws {
//        var args = ["s3", "sync", "--no-progress"]
//        for exclude in exclude {
//            args.append(contentsOf: ["--exclude", exclude])
//        }
//        if let profile {
//            args.append(contentsOf: ["--profile", profile])
//        }
//        args.append(contentsOf: [src, dest])
//        try spawnRetriedNoFail(cmd: "aws", args: args)
//    }
//    
//    static func awsCopy(src: String, dest: String, profile: String? = nil) throws {
//        var args = ["s3", "cp", "--no-progress"]
//        if let profile {
//            args.append(contentsOf: ["--profile", profile])
//        }
//        args.append(contentsOf: [src, dest])
//        try spawnRetriedNoFail(cmd: "aws", args: args)
//    }
//}


struct DomainTimeSeriesMetadata {
    let dtSeconds: Int
    let omFileLength: Int
    let updateIntervalSeconds: Int

    init(_ domain: any GenericDomain) {
        self.dtSeconds = domain.dtSeconds
        self.omFileLength = domain.omFileLength
        self.updateIntervalSeconds = domain.updateIntervalSeconds
    }
}

extension DomainRegistry {
    /// Position of the case in the declaration. A payload-free enum is stored as this index.
    var caseIndex: Int {
        withUnsafeBytes(of: self) { bytes in
            bytes.count == 1 ? Int(bytes[0]) : Int(bytes.loadUnaligned(as: UInt16.self))
        }
    }

    /// Compare the case instead of the raw string value. Domains are part of many dictionary keys in the read path.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.caseIndex == rhs.caseIndex
    }

    /// Hash the case instead of the raw string value
    func hash(into hasher: inout Hasher) {
        hasher.combine(caseIndex)
    }
}
