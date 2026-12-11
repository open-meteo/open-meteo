import Foundation
import OmFileFormat
import Vapor

/// ARSO (Slovenian Environment Agency / Agencija Republike Slovenije za okolje) domains:
/// - `aladin_slovenia_4km`: 72h hourly NWP forecast at ~4 km (0.04° × 0.057°), 4 runs/day (00/06/12/18 UTC).
///   Data: https://meteo.arso.gov.si/uploads/probase/www/model/data/
/// - `inca_slovenia_1km`: +6h hourly INCA nowcast (2 m temperature, 10 m wind) at 1 km resolution, updated hourly.
/// - `inca_slovenia_1km_30min`: +1h 30-minute INCA nowcast (precipitation, cloud cover) at 1 km resolution, updated every 30 min.
///   Data: https://meteo.arso.gov.si/uploads/probase/www/nowcast/data/
/// Docs: https://meteo.arso.gov.si/uploads/meteo/help/sl/NumericniRezultatiGRIB.html
enum ArsoDomain: String, GenericDomain, CaseIterable {
    case aladin_slovenia_4km
    case inca_slovenia_1km
    case inca_slovenia_1km_30min

    static let pressureLevels = [925, 850, 700, 500]

    var domainRegistry: DomainRegistry {
        switch self {
        case .aladin_slovenia_4km:
            return .arso_aladin_slovenia_4km
        case .inca_slovenia_1km:
            return .arso_inca_slovenia_1km
        case .inca_slovenia_1km_30min:
            return .arso_inca_slovenia_1km_30min
        }
    }

    var domainRegistryStatic: DomainRegistry? {
        switch self {
        case .aladin_slovenia_4km:
            return domainRegistry
        case .inca_slovenia_1km, .inca_slovenia_1km_30min:
            return nil
        }
    }

    var countEnsembleMember: Int {
        return 1
    }

    var masterTimeRange: Range<Timestamp>? {
        return nil
    }

    var dtSeconds: Int {
        switch self {
        case .aladin_slovenia_4km, .inca_slovenia_1km:
            return 3600
        case .inca_slovenia_1km_30min:
            return 1800
        }
    }

    var isGlobal: Bool {
        return false
    }

    var lastRun: Timestamp {
        switch self {
        case .aladin_slovenia_4km:
            // Runs every 6 hours (00, 06, 12, 18 UTC). Files arrive roughly 3h10m after the run.
            return Timestamp.now().subtract(hours: 3, minutes: 15).floor(toNearestHour: 6)
        case .inca_slovenia_1km:
            // Runs hourly on the hour; zip typically lands around :15 past the hour.
            return Timestamp.now().subtract(minutes: 20).floor(toNearestHour: 1)
        case .inca_slovenia_1km_30min:
            // Runs every 30 minutes (:00, :30); zips typically land around :15 and :45.
            return Timestamp.now().subtract(minutes: 20).floor(toNearest: 1800)
        }
    }

    var omFileLength: Int {
        switch self {
        case .aladin_slovenia_4km:
            // 72h forecast + 2 days buffer
            return 120
        case .inca_slovenia_1km:
            // 6h nowcast + rolling past buffer (48 hours)
            return 48
        case .inca_slovenia_1km_30min:
            // 1h nowcast at 30-min steps + rolling past buffer (48 hours)
            return 96
        }
    }

    var grid: any Gridable {
        switch self {
        case .aladin_slovenia_4km:
            // regular_ll, Ni=111, Nj=71, south-to-north, west-to-east (scan=0x40).
            // Corner coordinates from the GRIB1 GDS header; dx/dy are derived so the
            // last grid point lands on (47.407, 17.895).
            return RegularGrid(nx: 111, ny: 71, latitude: 44.642...47.407, longitude: 11.625...17.895)
        case .inca_slovenia_1km, .inca_slovenia_1km_30min:
            // GRIB1 Lambert Conformal Conic (gridType=lambert, res_flags=0x80 -> Earth radius 6367470 m, Earth-relative U/V).
            return ProjectionGrid(
                nx: 401,
                ny: 301,
                latitude: 44.688,
                longitude: 12.235,
                dx: 1000,
                dy: 1000,
                projection: LambertConformalConicProjection(λ0: 14.815, ϕ0: 46.12, ϕ1: 46.12, ϕ2: 46.12, radius: 6367470)
            )
        }
    }

    var updateIntervalSeconds: Int {
        switch self {
        case .aladin_slovenia_4km:
            return 21600 // 6 hours
        case .inca_slovenia_1km:
            return 3600 // 1 hour
        case .inca_slovenia_1km_30min:
            return 1800 // 30 minutes
        }
    }

    /// Archive file name for a model run (e.g. `nwp_20261127-1200.zip`, `nowcast_20261127-1900.zip`, `nowcast_30min_20261127-1930.zip`).
    func zipFileName(run: Timestamp) -> String {
        let minute = run.minute.zeroPadded(len: 2)
        switch self {
        case .aladin_slovenia_4km:
            return "nwp_\(run.format_YYYYMMdd)-\(run.hh)00.zip"
        case .inca_slovenia_1km:
            return "nowcast_\(run.format_YYYYMMdd)-\(run.hh)00.zip"
        case .inca_slovenia_1km_30min:
            return "nowcast_30min_\(run.format_YYYYMMdd)-\(run.hh)\(minute).zip"
        }
    }

    /// Public download URL for a model run archive.
    func zipUrl(run: Timestamp) -> String {
        switch self {
        case .aladin_slovenia_4km:
            return "https://meteo.arso.gov.si/uploads/probase/www/model/data/\(zipFileName(run: run))"
        case .inca_slovenia_1km, .inca_slovenia_1km_30min:
            return "https://meteo.arso.gov.si/uploads/probase/www/nowcast/data/\(zipFileName(run: run))"
        }
    }
}
