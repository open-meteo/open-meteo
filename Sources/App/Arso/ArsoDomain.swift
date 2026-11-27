import Foundation
import OmFileFormat
import Vapor

/// ARSO (Slovenian Environment Agency / Agencija Republike Slovenije za okolje) ALADIN model.
/// Data: https://meteo.arso.gov.si/uploads/probase/www/model/data/
/// Docs: https://meteo.arso.gov.si/uploads/meteo/help/sl/NumericniRezultatiGRIB.html
/// 72h hourly forecast at ~4 km (0.04° x 0.057°) resolution, 4 runs/day (00/06/12/18 UTC).
enum ArsoDomain: String, GenericDomain, CaseIterable {
    case aladin_slovenia_4km

    static let pressureLevels = [925, 850, 700, 500]

    var domainRegistry: DomainRegistry {
        switch self {
        case .aladin_slovenia_4km:
            return .arso_aladin_slovenia_4km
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

    var lastRun: Timestamp {
        // Runs every 6 hours (00, 06, 12, 18 UTC). Files arrive roughly 3h10m after the run.
        return Timestamp.now().subtract(hours: 3, minutes: 15).floor(toNearestHour: 6)
    }

    /// 72h forecast + 2 days buffer
    var omFileLength: Int {
        return 120
    }

    var grid: any Gridable {
        switch self {
        case .aladin_slovenia_4km:
            // regular_ll, Ni=111, Nj=71, south-to-north, west-to-east (scan=0x40).
            // Corner coordinates from the GRIB1 GDS header; dx/dy are derived so the
            // last grid point lands on (47.407, 17.895).
            return RegularGrid(nx: 111, ny: 71, latitude: 44.642...47.407, longitude: 11.625...17.895)
        }
    }

    var updateIntervalSeconds: Int {
        return 21600 // 6 hours
    }

    /// Archive file name for a model run, e.g. `nwp_20261127-1200.zip`.
    func zipFileName(run: Timestamp) -> String {
        return "nwp_\(run.format_YYYYMMdd)-\(run.hh)00.zip"
    }

    /// Public download URL for a model run archive.
    func zipUrl(run: Timestamp) -> String {
        return "https://meteo.arso.gov.si/uploads/probase/www/model/data/\(zipFileName(run: run))"
    }
}
