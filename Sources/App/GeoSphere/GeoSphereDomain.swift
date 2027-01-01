import Foundation
import OmFileFormat
import Vapor

/// GeoSphere Austria regional models
/// AROME 2.5km: https://data.hub.geosphere.at/dataset/nwp-v1-1h-2500m (discontinued on 4 November 2026)
/// C-LAEF AlpeAdria 1km (deterministic control run): https://data.hub.geosphere.at/dataset/nwp-v2-1h-1km
enum GeoSphereDomain: String, StringEnumHashable, GenericDomain, CaseIterable {
    case arome_austria
    case claef_austria

    var domainRegistry: DomainRegistry {
        switch self {
        case .arome_austria:
            return .geosphere_arome_austria
        case .claef_austria:
            return .geosphere_claef_austria
        }
    }

    var domainRegistryStatic: DomainRegistry? {
        return domainRegistry
    }

    var countEnsembleMember: Int {
        return 1
    }

    var masterTimeRange: Range<Timestamp>? {
        return nil
    }

    var dtSeconds: Int {
        return 3600
    }

    var isGlobal: Bool {
        return false
    }

    /// Runs every 3 hours (00, 03, 06, 09, 12, 15, 18, 21)
    var lastRun: Timestamp {
        switch self {
        case .arome_austria:
            // 03:20 delay
            return Timestamp.now().add(hours: -3).floor(toNearestHour: 3)
        case .claef_austria:
            // Bulk files are published about 4:10 after the run
            return Timestamp.now().add(hours: -4).floor(toNearestHour: 3)
        }
    }

    /// 60h forecast + 2 days buffer
    var omFileLength: Int {
        return 108
    }

    var grid: any Gridable {
        switch self {
        case .arome_austria:
            // lon=594, lat=492, south-to-north
            return RegularGrid(nx: 594, ny: 492, latMin: 42.981, lonMin: 5.498, dx: 0.028, dy: 0.018)
        case .claef_austria:
            // lon=1300, lat=945; the files are north-to-south and flipped on download
            return RegularGrid(nx: 1300, ny: 945, latitude: 43.002...51.498, longitude: 5.0317...22.5682)
        }
    }

    var updateIntervalSeconds: Int {
        return 10800 // 3 hours
    }
}

/// The weather symbol (AROME `SYMBOL`, C-LAEF `sy`) uses GeoSphere-specific codes 1-32 (not WMO);
/// the downloader maps them to WMO weather codes.
enum GeoSphereVariable: String, StringEnumHashable, CaseIterable, GenericVariable, GenericVariableMixable {
    case temperature_2m
    case relative_humidity_2m
    case temperature_2m_min
    case temperature_2m_max
    case wind_speed_10m
    case wind_direction_10m
    case wind_gusts_10m
    case precipitation
    case rain
    case snowfall_water_equivalent
    case pressure_msl
    case cloud_cover
    case cloud_cover_low
    case cloud_cover_mid
    case cloud_cover_high
    case surface_temperature
    case snow_depth_water_equivalent
    
    case shortwave_radiation
    case cape
    case convective_inhibition
    case snowfall_height
    case sunshine_duration
    case weather_code
}


enum GeoSpherePressureVariableType: String, StringEnumHashable, CaseIterable {
    case temperature
    case wind_u_component
    case wind_v_component
    case geopotential_height
    case relative_humidity
    case vertical_velocity
}

struct GeoSpherePressureVariable: PressureVariableRespresentable, GenericVariable, Hashable, GenericVariableMixable {
    let variable: GeoSpherePressureVariableType
    let level: Int
}

/// C-LAEF adds pressure levels; AROME retains its surface-only schema.
typealias GeoSphereClaefVariable = SurfaceAndPressureVariable<GeoSphereVariable, GeoSpherePressureVariable>
