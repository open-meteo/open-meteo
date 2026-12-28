/// Required additions to a GFS variable to make it downloadable
protocol NbmVariableDownloadable: GenericVariable {
    func gribIndexName(for domain: NbmDomain, timestep: Int, run: Int) -> String?
    func multiplyAdd(domain: NbmDomain) -> (multiply: Float, add: Float)?
}

extension NbmSurfaceVariable: NbmVariableDownloadable {
    func gribIndexName(for domain: NbmDomain, timestep: Int, run: Int) -> String? {
        // Six-hour accumulations end at 00, 06, 12 and 18 UTC.
        let relTime = timestep + run % 6
        // CAPE, visibility and surface temperature keep their UTC-aligned
        // three-hour schedule during the CONUS hourly extension.
        let isExtraHourlyStep = domain == .nbm_conus && timestep > 36 && relTime % 3 != 0

        switch self {
        case .temperature_2m:
            return ":TMP:2 m above ground:\(timestep) hour fcst:"
        case .surface_temperature:
            if isExtraHourlyStep { return nil }
            return ":TMP:surface:\(timestep) hour fcst:"
        case .cape:
            if isExtraHourlyStep { return nil }
            return ":CAPE:surface:\(timestep) hour fcst:"
        case .shortwave_radiation:
            guard NbmDomain.solarIntervalHours(forecastHour: timestep, run: run) != nil else { return nil }
            return ":DSWRF:surface:\(timestep) hour fcst:"
        case .precipitation:
            if timestep > domain.sharedHourlyHorizon && !domain.hasExtendedHourlyPrecipitation(run: run) {
                return relTime % 6 != 0 ? nil : ":APCP:surface:\(timestep - 6)-\(timestep) hour acc fcst:"
            }
            return ":APCP:surface:\(timestep - 1)-\(timestep) hour acc fcst:"
        case .relative_humidity_2m:
            return ":RH:2 m above ground:\(timestep) hour fcst:"
        case .cloud_cover:
            return ":TCDC:surface:\(timestep) hour fcst:"
        case .wind_speed_10m:
            return ":WIND:10 m above ground:\(timestep) hour fcst:"
        case .wind_speed_80m:
            return ":WIND:80 m above ground:\(timestep) hour fcst:"
        case .wind_direction_10m:
            return ":WDIR:10 m above ground:\(timestep) hour fcst:"
        case .wind_direction_80m:
            return ":WDIR:80 m above ground:\(timestep) hour fcst:"
        case .snow_depth:
            guard domain.hasSnowDepth(forecastHour: timestep, run: run) else { return nil }
            return ":SNOD:surface:\(timestep) hour fcst:"
        case .snowfall_water_equivalent:
            // This is liquid ratio which is converted to snowfall water equivalent while downloading
            return ":SNOWLR:surface:\(timestep) hour fcst:"
        case .snowfall_height:
            return ":SNOWLVL:0 m above mean sea level:\(timestep) hour fcst:"
        case .snowfall:
            if timestep > domain.sharedHourlyHorizon {
                return relTime % 6 != 0 ? nil : ":ASNOW:surface:\(timestep - 6)-\(timestep) hour acc fcst:"
            }
            return ":ASNOW:surface:\(timestep - 1)-\(timestep) hour acc fcst:"
        case .wind_gusts_10m:
            return ":GUST:10 m above ground:\(timestep) hour fcst:"
        case .visibility:
            // CONUS VIS ends at the last six-hour UTC boundary at or before forecast hour 80.
            let lastVisibilityHour = domain == .nbm_conus ? 80 - (run + 80) % 6 : 78
            return isExtraHourlyStep || timestep > lastVisibilityHour ? nil : ":VIS:surface:\(timestep) hour fcst:"
        case .thunderstorm_probability:
            // Prefer the shortest available window. Longer windows end on UTC boundaries.
            let hours: Int
            if timestep <= 36 {
                hours = 1
            } else if timestep <= 84 {
                guard relTime % 3 == 0 else { return nil }
                hours = 3
            } else {
                guard relTime <= 192, relTime % 6 == 0 else { return nil }
                hours = 6
            }
            return ":TSTM:surface:\(timestep - hours)-\(timestep) hour acc fcst:probability forecast"
        case .precipitation_probability:
            if timestep > domain.sharedHourlyHorizon {
                return relTime % 6 != 0 ? nil : ":APCP:surface:\(timestep - 6)-\(timestep) hour acc fcst:prob >0.254:prob fcst 255/255"
            }
            return ":APCP:surface:\(timestep - 1)-\(timestep) hour acc fcst:prob >0.254:prob fcst 255/255"
        case .rain_probability:
            // PTYPE codes: https://www.nco.ncep.noaa.gov/pmb/docs/grib2/grib2_doc/grib2_table4-201.shtml
            return ":PTYPE:surface:\(timestep) hour fcst:prob >=1 <2:prob fcst 1/1"
        case .freezing_rain_probability:
            return ":PTYPE:surface:\(timestep) hour fcst:prob >=3 <4:prob fcst 1/1"
        case .ice_pellets_probability:
            return ":PTYPE:surface:\(timestep) hour fcst:prob >=8 <9:prob fcst 1/1"
        case .snowfall_probability:
            return ":PTYPE:surface:\(timestep) hour fcst:prob >=5 <7:prob fcst 1/1"
        }
    }

    func multiplyAdd(domain: NbmDomain) -> (multiply: Float, add: Float)? {
        switch self {
        case .temperature_2m, .surface_temperature:
            return (1, -273.15)
        case .snowfall:
            return (100, 0)
        default:
            return nil
        }
    }
}

extension NbmPressureVariable: NbmVariableDownloadable {
    func gribIndexName(for domain: NbmDomain, timestep: Int, run: Int) -> String? {
        return nil
    }

    func skipHour0(for domain: NbmDomain) -> Bool {
        return false
    }

    func multiplyAdd(domain: NbmDomain) -> (multiply: Float, add: Float)? {
        switch variable {
        case .temperature:
            return (1, -273.15)
        default:
            return nil
        }
    }
}
