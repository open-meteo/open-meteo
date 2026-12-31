import Foundation
import Vapor
import OmFileFormat
import SwiftNetCDF
import OmFileIO

/**
NCEP NBM downloader
 
 Note: Depending on the run, different variables are available. See: https://vlab.noaa.gov/web/mdl/nbm-v4.2-weather-elements and  https://vlab.noaa.gov/web/mdl/nbm-data-availability-v4.2
 */
struct NbmDownload: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "domain")
        var domain: String

        @Option(name: "run")
        var run: String?

        @Flag(name: "create-netcdf")
        var createNetcdf: Bool

        @Option(name: "only-variables")
        var onlyVariables: String?

        @Flag(name: "upper-level", help: "Download upper-level variables on pressure levels")
        var upperLevel: Bool

        @Flag(name: "surface-level", help: "Download surface-level variables")
        var surfaceLevel: Bool

        @Option(name: "max-forecast-hour", help: "Only download data until this forecast hour")
        var maxForecastHour: Int?

        @Option(name: "timeinterval", short: "t", help: "Timeinterval to download past forecasts. Format 20220101-20220131")
        var timeinterval: String?

        @Option(name: "concurrent", short: "c", help: "Numer of concurrent download/conversion jobs")
        var concurrent: Int?

        @Option(name: "upload-s3-bucket", help: "Upload open-meteo database to an S3 bucket after processing")
        var uploadS3Bucket: String?

        @Option(name: "lsm-file", help: "Path to LSM GRIB file")
        var lsmFile: String?

        @Option(name: "hgt-file", help: "Path to domain elevation height GRIB file")
        var hgtFile: String?

        @Flag(name: "upload-s3-only-probabilities", help: "Only upload probabilities files to S3")
        var uploadS3OnlyProbabilities: Bool
        
        @Flag(name: "skip-timeseries")
        var skipTimeseries: Bool
    }

    var help: String {
        "Download GFS from NOAA NCEP"
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let uploadQueues = await context.application.s3SyncManager.getQueues(bucketsOpt: signature.uploadS3Bucket, onlyProbabilityTimeSeries: signature.uploadS3OnlyProbabilities)
        let domain = try NbmDomain.load(rawValue: signature.domain)
        disableIdleSleep()

        if let lsm = signature.lsmFile, let hgt = signature.hgtFile {
            try await DownloadEra5Command.processElevationLsmGrib(domain: domain, files: [lsm, hgt], createNetCdf: true, application: context.application, uploadQueues: uploadQueues)
            return
        }

        let start = DispatchTime.now()
        let logger = context.application.logger
        disableIdleSleep()

        if signature.onlyVariables != nil && signature.upperLevel {
            fatalError("Parameter 'onlyVariables' and 'upperLevel' must not be used simultaneously")
        }

        let onlyVariables: [any NbmVariableDownloadable]? = try signature.onlyVariables.map {
            try $0.split(separator: ",").map {
                if let variable = NbmPressureVariable(rawValue: String($0)) {
                    return variable
                }
                return try NbmSurfaceVariable.load(rawValue: String($0))
            }
        }

        let pressureVariables = domain.levels.reversed().flatMap { level in
            NbmPressureVariableType.allCases.map { variable in
                NbmPressureVariable(variable: variable, level: level)
            }
        }
        let surfaceVariables = NbmSurfaceVariable.allCases

        let variables: [any NbmVariableDownloadable] = onlyVariables ?? (signature.upperLevel ? (signature.surfaceLevel ? surfaceVariables + pressureVariables : pressureVariables) : surfaceVariables)

        let nConcurrent = signature.concurrent ?? 1

        let domainElevation = try await loadElevation(application: context.application, domain: domain)

        if let timeinterval = signature.timeinterval {
            var handles = [GenericVariableHandle]()
            for run in try Timestamp.parseRange(yyyymmdd: timeinterval).toRange(dt: 86400).with(dtSeconds: 86400 / domain.runsPerDay) {
                let h = try await downloadNbm(application: context.application, domain: domain, domainElevation: domainElevation, run: run, variables: variables, maxForecastHour: signature.maxForecastHour, uploadQueues: [])
                handles.append(contentsOf: h)
            }
            try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: nil, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues)
            return
        }

        let run = try signature.run.flatMap(Timestamp.fromRunHourOrYYYYMMDD) ?? domain.lastRun
        let handles = try await downloadNbm(application: context.application, domain: domain, domainElevation: domainElevation, run: run, variables: variables, maxForecastHour: signature.maxForecastHour, uploadQueues: uploadQueues)

        try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: run, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues, generateTimeSeries: !signature.skipTimeseries)
        logger.info("Finished in \(start.timeElapsedPretty())")
    }

    private func loadElevation(application: Application, domain: NbmDomain) async throws -> [Float] {
        let file = domain.surfaceElevationFileOm
        try await Self.downloadElevationIfMissing(domain: domain, destination: file.getFilePath()) { url, path in
            let curl = Curl(logger: application.logger, client: application.dedicatedHttpClient, deadLineHours: 1, retryError4xx: false)
            try await curl.download(url: url, toFile: path, bzip2Decode: false, minSize: 1, cacheDirectory: nil)
            await OmFileSystemManager.instance.publishedFile(at: file.getRelativeFilePathWithData()[...])
        }
        guard let elevation = try await OmFileSystemManager.instance.getStaticFile(domain: domain.domainRegistry, variable: .elevation)?.reader.read(),
              elevation.count == domain.grid.count else {
            throw Abort(.failedDependency, reason: "Missing or invalid NBM elevation grid at \(file.getFilePath())")
        }
        return elevation
    }

    static func downloadElevationIfMissing(domain: NbmDomain, destination: String, download: (String, String) async throws -> Void) async throws {
        guard !FileManager.default.fileExists(atPath: destination) else { return }
        let directory = URL(fileURLWithPath: destination).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = domain.surfaceElevationFileOm.getRelativeFilePathWithData()
        try await download("https://openmeteo.s3.amazonaws.com/\(path)", destination)
    }

    func downloadNbm(application: Application, domain: NbmDomain, domainElevation: [Float], run: Timestamp, variables: [any NbmVariableDownloadable], maxForecastHour: Int?, uploadQueues: [S3UploadQueue]) async throws -> [GenericVariableHandle] {
        let logger = application.logger

        let deadLineHours: Double = 4
        let waitAfterLastModified: TimeInterval = 120
        let curl = Curl(logger: logger, client: application.dedicatedHttpClient, deadLineHours: deadLineHours, waitAfterLastModified: waitAfterLastModified)
        Process.alarm(seconds: Int(deadLineHours + 2) * 3600)
        defer { Process.alarm(seconds: 0) }

        let includePrecipitation = variables.contains { $0 as? NbmSurfaceVariable == .precipitation }
        let includeSnowDepth = variables.contains { $0 as? NbmSurfaceVariable == .snow_depth }
        var forecastHours = domain.forecastHours(run: run.hour, includePrecipitation: includePrecipitation, includeSnowDepth: includeSnowDepth)
        if includeSnowDepth && variables.count == 1 {
            forecastHours.removeAll { !domain.hasSnowDepth(forecastHour: $0, run: run.hour) }
        }
        if let maxForecastHour {
            forecastHours = forecastHours.filter({ $0 <= maxForecastHour })
        }
        let timestamps = forecastHours.map { run.add(hours: $0) }

        var grib2d = GribArray2D(nx: domain.grid.nx, ny: domain.grid.ny)
        
        let solarConverter = InstantaneousSolarRadiationConverter<NbmSurfaceVariable>()
        let splitSnow = domain.hasExtendedHourlyPrecipitation(run: run.hour) && includePrecipitation
            && variables.contains { $0 as? NbmSurfaceVariable == .snowfall_water_equivalent }
        var window = NbmSnowWindow()
        var pending = [OmSpatialTimestepWriter]()
        var handles = [GenericVariableHandle]()
        for (i, timestamp) in timestamps.enumerated() {
            let forecastHour = (timestamp.timeIntervalSince1970 - run.timeIntervalSince1970) / 3600
            logger.info("Downloading forecastHour \(forecastHour)")

            let url = domain.getGribUrl(run: run, forecastHour: forecastHour, member: 0)
            let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: timestamp, storeOnDisk: true, realm: nil, logger: logger)
            let inMemory = VariablePerMemberStorage<NbmSurfaceVariable>()
            let hourly = splitSnow && forecastHour > domain.sharedHourlyHorizon
            pending.append(writer)

            let fields = NbmGribField.select(variables: variables, domain: domain, timestep: forecastHour, run: run.hour)
            for (field, message) in try await curl.downloadIndexedGrib(url: url, variables: fields, errorOnMissing: false) {
                guard let nx = message.get(attribute: "Nx")?.toInt() else {
                    fatalError("Could not get Nx")
                }
                guard let ny = message.get(attribute: "Ny")?.toInt() else {
                    fatalError("Could not get Ny")
                }
                if domain.grid.nx != nx || domain.grid.ny != ny {
                    logger.warning("GRIB dimensions (nx=\(nx), ny=\(ny)) do not match domain grid dimensions (nx=\(domain.grid.nx), ny=\(domain.grid.ny)). Skipping")
                    continue
                }

                try grib2d.load(message: message)
                if domain.isGlobal {
                    grib2d.array.shift180LongitudeAndFlipLatitude()
                }

                /// NBM scan lines are alternating https://github.com/ecmwf/cfgrib/issues/276
                if message.getLong(attribute: "alternativeRowScanning") == 1 {
                    grib2d.array.flipEverySecondScanLine()
                }
                // try message.debugGrid(grid: domain.grid, flipLatidude: domain.isGlobal, shift180Longitude: domain.isGlobal)

                // Interpolation redistributes the mean over the full solar interval, including
                // daylight before sunset when the instantaneous endpoint is already dark.
                if let variable = field.variable as? NbmSurfaceVariable, variable == .shortwave_radiation {
                    guard let hours = NbmDomain.solarIntervalHours(forecastHour: forecastHour, run: run.hour) else { continue }
                    grib2d.array.data = await solarConverter.convert(data: grib2d.array.data, variable: variable, member: 0,
                        grid: domain.grid, time: timestamp, dtSeconds: hours * domain.dtSeconds)
                }

                // Scaling before compression with scalefactor
                if let fma = field.variable.multiplyAdd(domain: domain) {
                    grib2d.array.data.multiplyAdd(multiply: fma.multiply, add: fma.add)
                }
                
                if field.useForSnow, let variable = field.variable as? NbmSurfaceVariable {
                    await inMemory.set(variable: variable, timestamp: timestamp, member: 0, data: grib2d.array)
                }
                if field.writeOutput {
                    if hourly && field.variable as? NbmSurfaceVariable == .precipitation {
                        window.precipitation.append(grib2d.array.data)
                    }
                    try await writer.write(member: 0, variable: field.variable, data: grib2d.array.data)
                }
            }

            // Keep at most six writers open. Flush a partial last window even
            // when the forecast ends before the next UTC accumulation boundary.
            let completed = i == timestamps.count - 1
            if hourly && timestamp.hour % 6 != 0 && !completed { continue }

            if let snow = await inMemory.takeSnowfallWaterEquivalent(
                snowfall: .snowfall, liquidRatio: .snowfall_water_equivalent, precipitation: .precipitation,
                snowfallHeight: .snowfall_height, domainElevation: domainElevation, timestamp: timestamp
            ) {
                if hourly {
                    let water = window.distribute(snow: snow.water, total: snow.precipitation, hours: pending.count)
                    for (step, data) in zip(pending.suffix(water.count), water) {
                        try await step.write(member: snow.member, variable: NbmSurfaceVariable.snowfall_water_equivalent, data: data)
                    }
                } else {
                    try await writer.write(member: snow.member, variable: NbmSurfaceVariable.snowfall_water_equivalent, data: snow.water)
                }
                if splitSnow && forecastHour >= domain.sharedHourlyHorizon {
                    window = NbmSnowWindow(previousSnow: snow.water)
                }
            } else if hourly {
                window = NbmSnowWindow()
            }
            for (offset, step) in pending.enumerated() {
                let index = i + 1 - pending.count + offset
                handles += try await step.finalise(application: application, completed: index == timestamps.count - 1, validTimes: Array(timestamps[0...index]), uploadQueues: uploadQueues)
            }
            pending.removeAll(keepingCapacity: true)
        }
        await curl.printStatistics()
        return handles
    }
}

/// CONUS runs at 01, 07, 13 and 19 UTC have hourly precipitation even
/// when snow is only available as a six-hour total. Use the hourly amounts
/// as weights rather than spreading snow evenly into dry hours.
struct NbmSnowWindow {
    var precipitation = [[Float]]()
    var previousSnow: [Float]?

    /// Return one grid per hour, or just the original accumulation at
    /// the endpoint when an hourly field or the preceding endpoint is missing.
    mutating func distribute(snow: [Float], total: [Float], hours: Int) -> [[Float]] {
        guard let previousSnow else { return [snow] }
        // The first six-hour window (f047–053) includes f048, already written.
        var remaining = snow
        if hours == 5 {
            for i in remaining.indices where previousSnow[i].isFinite && snow[i].isFinite {
                remaining[i] = max(0, snow[i] - previousSnow[i])
            }
        }
        guard precipitation.count == hours else { return [remaining] }

        var fraction = [Float](repeating: 0, count: snow.count)
        for hour in precipitation {
            for i in fraction.indices {
                fraction[i] += hour[i]
            }
        }
        for i in fraction.indices {
            // The time series converter spreads the first value after a
            // gap backwards. Give it an accumulation rather than one hour.
            guard previousSnow[i].isFinite, remaining[i].isFinite, total[i].isFinite, fraction[i].isFinite else {
                fraction[i] = .nan
                continue
            }
            // Hourly fields can differ from the six-hour total by rounding.
            // For all snow, keep each hour's exact precipitation amount.
            if remaining[i] <= 0 || fraction[i] <= 0 {
                fraction[i] = 0
            } else if snow[i] == total[i] {
                fraction[i] = 1
            } else {
                fraction[i] = min(1, remaining[i] / fraction[i])
            }
        }
        for hour in precipitation.indices {
            for i in fraction.indices {
                if fraction[i].isNaN {
                    precipitation[hour][i] = hour == hours - 1 ? remaining[i] : .nan
                } else {
                    precipitation[hour][i] *= fraction[i]
                }
            }
        }
        return precipitation
    }
}

struct NbmGribField: CurlIndexedVariable {
    let variable: any NbmVariableDownloadable
    let gribIndexName: String?
    let useForSnow: Bool
    let writeOutput: Bool
    var exactMatch: Bool { true }

    static func select(variables: [any NbmVariableDownloadable], domain: NbmDomain, timestep: Int, run: Int) -> [Self] {
        let extended = domain.hasExtendedHourlyPrecipitation(run: run) && timestep > domain.sharedHourlyHorizon
        let regular = domain.isRegularForecastHour(timestep, run: run)
        // Extra Alaska steps through f048 are scheduled only for snow depth.
        let extraVariable: NbmSurfaceVariable = extended ? .precipitation : .snow_depth
        let needsSnow = regular && variables.contains { $0 as? NbmSurfaceVariable == .snowfall_water_equivalent }
        var fields = [Self]()
        fields.reserveCapacity(regular ? variables.count + 1 : 1)
        for variable in variables {
            let surface = variable as? NbmSurfaceVariable
            if !regular && surface != extraVariable { continue }
            guard let name = variable.gribIndexName(for: domain, timestep: timestep, run: run) else { continue }
            let snowInput = surface == .snowfall || surface == .snowfall_water_equivalent || surface == .snowfall_height || (surface == .precipitation && !extended)
            fields.append(Self(variable: variable, gribIndexName: name, useForSnow: needsSnow && snowInput, writeOutput: surface != .snowfall_water_equivalent))
        }
        // Six-hour snowfall must be capped by precipitation over the same interval.
        // Keep that total separate from the hourly amount written to the database.
        if extended && needsSnow && (timestep + run) % 6 == 0 {
            fields.append(Self(variable: NbmSurfaceVariable.precipitation, gribIndexName: ":APCP:surface:\(timestep - 6)-\(timestep) hour acc fcst:", useForSnow: true, writeOutput: false))
        }
        return fields
    }
}
