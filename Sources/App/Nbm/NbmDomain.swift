import Foundation
import OmFileFormat

/**
National Blend of Models domains
 */
enum NbmDomain: String, StringEnumHashable, GenericDomain, CaseIterable {
    case nbm_conus
    case nbm_alaska

    var domainRegistry: DomainRegistry {
        switch self {
        case .nbm_conus:
            return .ncep_nbm_conus
        case .nbm_alaska:
            return .ncep_nbm_alaska
        }
    }

    var domainRegistryStatic: DomainRegistry? {
        return domainRegistry
    }

    var masterTimeRange: Range<Timestamp>? {
        return nil
    }

    var runsPerDay: Int {
        return (24 * 3600) / updateIntervalSeconds
    }

    var updateIntervalSeconds: Int {
        return 3600
    }

    var dtSeconds: Int {
        return 3600
    }

    var isGlobal: Bool {
        return false
    }

    /// Based on the current time , guess the current run that should be available soon on the open-data server
    var lastRun: Timestamp {
        let t = Timestamp.now()
        // NBM has a delay of 55 minutes after initlisation. Cronjob starts at xx:55
        return t.with(hour: t.hour)
    }

    var countEnsembleMember: Int {
        return 1
    }

    /// NBM v5 publishes hourly precipitation through hour 48 over CONUS.
    var lastHourlyPrecipitationHour: Int {
        switch self {
        case .nbm_conus: return 48
        case .nbm_alaska: return 36
        }
    }

    /// DSWRF switches to UTC-aligned three-hour samples after hour 36 on both grids.
    /// The first interval can be shorter on off-cycle runs. Skip six-hour samples.
    static func solarIntervalHours(forecastHour: Int, run: Int) -> Int? {
        if forecastHour <= 36 { return 1 }
        guard forecastHour <= 192 - run % 6, (forecastHour + run) % 3 == 0 else { return nil }
        return min(3, forecastHour - 36)
    }

    func forecastHours(run: Int) -> [Int] {
        // Longer steps are aligned to UTC, not to the cycle's initialization hour.
        let hourly = lastHourlyPrecipitationHour
        let firstThreeHourly = hourly + 3 - run % 3
        let firstSixHourly = 192 - run % 6
        return Array(1...hourly)
            + Array(stride(from: firstThreeHourly, to: firstSixHourly, by: 3))
            + Array(stride(from: firstSixHourly, through: 264 - run % 6, by: 6))
    }

    var levels: [Int] {
        return []
    }

    var omFileLength: Int {
        return 264 + 1 + 2 * 24 // 313
    }

    var grid: any Gridable {
        switch self {
        case .nbm_conus:
            /** grib dump
             Nx = 2345;
             Ny = 1597;
             latitudeOfFirstGridPointInDegrees = 19.229;
             longitudeOfFirstGridPointInDegrees = 233.723;
             LaDInDegrees = 25;
             LoVInDegrees = 265;    -360 => -95
             DxInMetres = 2539.7;
             DyInMetres = 2539.7;
             Latin1InDegrees = 25;
             Latin2 = 25000000;
             Latin2InDegrees = 25;
             */
            let proj = LambertConformalConicProjection(λ0: 265 - 360, ϕ0: 0, ϕ1: 25, ϕ2: 25, radius: 6371200)
            return ProjectionGrid(nx: 2345, ny: 1597, latitude: 19.229, longitude: 233.723 - 360, dx: 2539.7, dy: 2539.7, projection: proj)
        case .nbm_alaska:
            /**
             Nx = 1649;
             Ny = 1105;
             latitudeOfFirstGridPointInDegrees = 40.53;
             longitudeOfFirstGridPointInDegrees = 181.429;
             LaDInDegrees = 60;
             orientationOfTheGridInDegrees = 210;
             DxInMetres = 2976.56;
             DyInMetres = 2976.56;
             iScansNegatively = 0;
             jScansPositively = 1;
             jPointsAreConsecutive = 0;
             alternativeRowScanning = 1;
             gridType = polar_stereographic;
             */
            let proj = StereographicProjection(latitude: 90, longitude: 210, radius: 6371200)
            // Note dx/dy would need to be scaled, because they are defined as 60° latitude
            // ProjectionGrid(nx: 1649, ny: 1105, latitude: 40.53, longitude: 181.429-360, dx: 2976.56, dy: 2976.56, projection: proj)
            return ProjectionGrid(nx: 1649, ny: 1105, latitude: 40.53...63.97579, longitude: (181.429 - 360)...(-93.689514), projection: proj)
        }
    }

    /// Returns two grib files, in case grib messages are split in two differnent files
    func getGribUrl(run: Timestamp, forecastHour: Int, member: Int) -> [String] {
        let fHHH = forecastHour.zeroPadded(len: 3)
        // Files older than 48 hours are not available anymore on nomads
        let useArchive = (Timestamp.now().timeIntervalSince1970 - run.timeIntervalSince1970) > 36 * 3600

        let yyyymmdd = run.format_YYYYMMdd
        let hh = run.hh

        let nbmNomads = "https://nomads.ncep.noaa.gov/pub/data/nccf/com/blend/prod/"
        let nbmAws = "https://noaa-nbm-grib2-pds.s3.amazonaws.com/"
        let nbmServer = useArchive ? nbmAws : nbmNomads

        let nameShort: String
        switch self {
        case .nbm_conus:
            nameShort = "co"
        case .nbm_alaska:
            nameShort = "ak"
        }
        // /blend.20241007/12/core/blend.t12z.core.f001.co.grib2.idx
        return ["\(nbmServer)blend.\(yyyymmdd)/\(hh)/core/blend.t\(hh)z.core.f\(fHHH).\(nameShort).grib2"]
    }
}
