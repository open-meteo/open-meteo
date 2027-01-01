import Foundation
import Vapor
import OmFileFormat
import OmFileIO
@preconcurrency import SwiftEccodes

struct DmiDownload: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "domain")
        var domain: String

        @Option(name: "run")
        var run: String?

        @Flag(name: "create-netcdf")
        var createNetcdf: Bool

        @Option(name: "upload-s3-bucket", help: "Upload open-meteo database to an S3 bucket after processing")
        var uploadS3Bucket: String?

        @Option(name: "max-forecast-hour", help: "Only download data until this forecast hour")
        var maxForecastHour: Int?

        @Option(name: "concurrent", short: "c", help: "Numer of concurrent download/conversion jobs")
        var concurrent: Int?
    }

    var help: String {
        "Download Dmi models"
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let uploadQueues = await context.application.s3SyncManager.getQueues(bucketsOpt: signature.uploadS3Bucket)
        let start = DispatchTime.now()
        let logger = context.application.logger
        let domain = try DmiDomain.load(rawValue: signature.domain)

        let run = try signature.run.flatMap(Timestamp.fromRunHourOrYYYYMMDD) ?? domain.lastRun

        let nConcurrent = signature.concurrent ?? System.coreCount

        logger.info("Downloading domain '\(domain.rawValue)' run '\(run.iso8601_YYYY_MM_dd_HH_mm)'")

        let handles = try await download(application: context.application, domain: domain, run: run, concurrent: nConcurrent, maxForecastHour: signature.maxForecastHour, uploadQueues: uploadQueues)

        try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: run, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues)
        logger.info("Finished in \(start.timeElapsedPretty())")
    }

    /// Temporarily keep those varibles to derive others
    enum DmiVariableTemporary: String, StringEnumHashable {
        case landmask
        case elevation

        static func getVariable(shortName: String, levelStr: String, parameterName: String, typeOfLevel: String) -> Self? {
            if parameterName == "Land cover (0 = sea, 1 = land)" {
                return .landmask
            }
            switch (shortName, typeOfLevel, levelStr) {
            case ("z", "heightAboveGround", "0"):
                return .elevation
            default:
                return nil
            }
        }
    }

    /**
     Download GRIB file for each timestamp, decode, generate some derived variables.
     Important: Wind U/V components are defined on a Lambert CC projection. They need to be corrected for true north.
     */
    func download(application: Application, domain: DmiDomain, run: Timestamp, concurrent: Int, maxForecastHour: Int?, uploadQueues: [S3UploadQueue]) async throws -> [GenericVariableHandle] {
        let logger = application.logger
        let deadLineHours = Double(4)
        Process.alarm(seconds: Int(deadLineHours + 0.5) * 3600)
        defer { Process.alarm(seconds: 0) }

        guard let grid = domain.grid as? ProjectionGrid<LambertConformalConicProjection> else {
            fatalError("Wrong grid")
        }
        let nx = grid.nx
        let ny = grid.ny

        let curl = Curl(logger: logger, client: application.dedicatedHttpClient, deadLineHours: deadLineHours, waitAfterLastModified: TimeInterval(2 * 60))

        let dataset: String
        switch domain {
        case .harmonie_arome_europe:
            dataset = "HARMONIE_DINI_SF"
        }

        let generateElevationFile = !FileManager.default.fileExists(atPath: domain.surfaceElevationFileOm.getFilePath())
        // Important: Wind U/V components are defined on a Lambert CC projection. They need to be corrected for true north.
        let trueNorth = grid.getTrueNorthDirection()
        var previous = GribDeaverager()
        let timestamps = TimerangeDt(start: run, nTime: maxForecastHour ?? 60, dtSeconds: 3600).map{$0}
        
        /// Domain elevation field. Used to calculate sea level pressure from surface level pressure in ICON EPS and ICON EU EPS
        let domainElevation = await {
            guard let elevation = try? await domain.getStaticFile(type: .elevation)?.read() else {
                fatalError("cannot read elevation for domain \(domain)")
            }
            return elevation
        }()

        let handles = try await timestamps.enumerated().asyncFlatMap { (i,t) -> [GenericVariableHandle] in
            // https://dmigw.govcloud.dk/v1/forecastdata/collections/harmonie_dini_sf/items/HARMONIE_DINI_SF_2025-01-15T090000Z_2025-01-17T210000Z.grib -> assets
            // https://download.dmi.dk/public/opendata/HARMONIE_DINI_SF_2025-01-15T090000Z_2025-01-17T210000Z.grib
            // let url = "https://dmigw.govcloud.dk/v1/forecastdata/download/\(dataset)_\(run.iso8601_YYYY_MM_dd_HHmm)00Z_\(t.iso8601_YYYY_MM_dd_HHmm)00Z.grib"
            // let url = "https://download.dmi.dk/public/opendata/\(dataset)_\(run.iso8601_YYYY_MM_dd_HHmm)00Z_\(t.iso8601_YYYY_MM_dd_HHmm)00Z.grib"
            let url = "https://dmi-opendata.s3-eu-north-1.amazonaws.com/forecastdata/\(dataset)/\(dataset)_\(run.iso8601_YYYY_MM_dd_HHmm)00Z_\(t.iso8601_YYYY_MM_dd_HHmm)00Z.grib"

            return try await curl.withGribStream(url: url, bzip2Decode: false) { stream in
                /// In case the stream is restarted, keep the old version the deaverager
                let previousScoped = await previous.copy()
                let inMemory = VariablePerMemberStorage<DmiVariableTemporary>()
                let inMemorySurface = VariablePerMemberStorage<DmiSurfaceVariable>()
                let windSpeedCalculator = WindSpeedCalculator<DmiSurfaceVariable>(trueNorth: trueNorth)
                let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: t, storeOnDisk: true, realm: nil, logger: logger)

                // process sequentialy, as precipitation need to be in order for deaveraging
                try await stream.foreachConcurrent(nConcurrent: concurrent) { message in
                    guard let shortName = message.get(attribute: "shortName"),
                          let stepRange = message.get(attribute: "stepRange"),
                          let stepType = message.get(attribute: "stepType"),
                          let levelStr = message.get(attribute: "level"),
                          let typeOfLevel = message.get(attribute: "typeOfLevel"),
                          let parameterName = message.get(attribute: "parameterName"),
                          let parameterUnits = message.get(attribute: "parameterUnits"),
                          let validityTime = message.get(attribute: "validityTime"),
                          let validityDate = message.get(attribute: "validityDate"),
                          let unit = message.get(attribute: "units"),
                          let paramId = message.getLong(attribute: "paramId")
                          // let parameterCategory = message.getLong(attribute: "parameterCategory"),
                          // let parameterNumber = message.getLong(attribute: "parameterNumber")
                    else {
                        logger.warning("could not get attributes")
                        return
                    }
                    let member = message.getLong(attribute: "perturbationNumber") ?? 0
                    let timestamp = try Timestamp.from(yyyymmdd: "\(validityDate)\(Int(validityTime)!.zeroPadded(len: 4))")
                    
                    if ["ugst", "vgst", "v", "u", "100u", "100v"].contains(shortName) {
                        var grib2d = GribArray2D(nx: nx, ny: ny)
                        try grib2d.load(message: message)
                        switch (shortName, typeOfLevel, levelStr) {
                        case ("ugst", "heightAboveGround", "10"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_gusts_10m, outDirection: nil, writer: writer)
                        case ("vgst", "heightAboveGround", "10"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_gusts_10m, outDirection: nil, writer: writer)
                        case ("u", "heightAboveGround", "50"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_50m, outDirection: .wind_direction_50m, writer: writer)
                        case ("v", "heightAboveGround", "50"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_50m, outDirection: .wind_direction_50m, writer: writer)
                        case ("100u", "heightAboveGround", "100"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_100m, outDirection: .wind_direction_100m, writer: writer)
                        case ("100v", "heightAboveGround", "100"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_100m, outDirection: .wind_direction_100m, writer: writer)
                        case ("u", "heightAboveGround", "150"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_150m, outDirection: .wind_direction_150m, writer: writer)
                        case ("v", "heightAboveGround", "150"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_150m, outDirection: .wind_direction_150m, writer: writer)
                        case ("u", "heightAboveGround", "250"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_250m, outDirection: .wind_direction_250m, writer: writer)
                        case ("v", "heightAboveGround", "250"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_250m, outDirection: .wind_direction_250m, writer: writer)
                        case ("u", "heightAboveGround", "350"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_350m, outDirection: .wind_direction_350m, writer: writer)
                        case ("v", "heightAboveGround", "350"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_350m, outDirection: .wind_direction_350m, writer: writer)
                        case ("u", "heightAboveGround", "450"):
                            try await windSpeedCalculator.ingest(.u(grib2d.array), member: member, outSpeed: .wind_speed_450m, outDirection: .wind_direction_450m, writer: writer)
                        case ("v", "heightAboveGround", "450"):
                            try await windSpeedCalculator.ingest(.v(grib2d.array), member: member, outSpeed: .wind_speed_450m, outDirection: .wind_direction_450m, writer: writer)
                        default:
                            break
                        }
                        return
                    }

                    if let temporary = DmiVariableTemporary.getVariable(shortName: shortName, levelStr: levelStr, parameterName: parameterName, typeOfLevel: typeOfLevel) {
                        if !generateElevationFile && [DmiVariableTemporary.elevation, .landmask].contains(temporary) {
                            return
                        }
                        logger.info("Keep in memory: \(shortName) level=\(levelStr) [\(typeOfLevel)] \(stepRange) \(stepType) '\(parameterName)' \(parameterUnits)  id=\(paramId) unit=\(unit) member=\(member)")
                        var grib2d = GribArray2D(nx: nx, ny: ny)
                        try grib2d.load(message: message)
                        switch unit {
                        case "m**2 s**-2": // gph to metre
                            grib2d.array.data.multiplyAdd(multiply: 1 / 9.80665, add: 0)
                        default:
                            break
                        }
                        await inMemory.set(variable: temporary, timestamp: timestamp, member: member, data: grib2d.array)
                        return
                    }

                    guard let variable = getVariable(shortName: shortName, levelStr: levelStr, parameterName: parameterName, typeOfLevel: typeOfLevel, stepType: stepType) else {
                        logger.warning("Unmapped GRIB message \(shortName) level=\(levelStr) [\(typeOfLevel)] \(stepRange) \(stepType) '\(parameterName)' \(parameterUnits)  id=\(paramId) unit=\(unit) member=\(member)")
                        return
                    }
                    logger.info("Processing \(timestamp.format_YYYYMMddHH) \(variable) [\(unit)]")

                    if stepType == "accum" && timestamp == run {
                        return // skip precipitation at timestep 0
                    }
                    
                    if timestamp == run, let variable = variable as? DmiSurfaceVariable, [DmiSurfaceVariable.direct_radiation, .shortwave_radiation, .precipitation, .snowfall_water_equivalent].contains(variable) {
                        /// Make absolutely sure to skip accumulated variables. Direct radiation was not skipped correctly using `stepType == "accum"`
                        return
                    }

                    var grib2d = GribArray2D(nx: nx, ny: ny)
                    try grib2d.load(message: message)

                    // try message.debugGrid(grid: domain.grid, flipLatidude: false, shift180Longitude: false)
                    // fatalError()

                    if let variable = variable as? DmiSurfaceVariable {
                        switch variable {
                        case .shortwave_radiation, .direct_radiation:
                            // GRIB unit says W/m2, but it's J/s
                            grib2d.array.data.multiplyAdd(multiply: 1 / 3600, add: 0)
                        case .cloud_top, .cloud_base:
                            // Cloud base and top mark "no clouds" as NaN
                            // Set it to 0 to work with conversion
                            for i in grib2d.array.data.indices {
                                if grib2d.array.data[i].isNaN {
                                    grib2d.array.data[i] = 0
                                }
                            }
                        case .convective_inhibition:
                            /// CIN is set to +1000 for no convection. Set to 0.
                            for i in grib2d.array.data.indices {
                                if grib2d.array.data[i] == 1000 {
                                    grib2d.array.data[i] = 0
                                }
                            }
                        default:
                            break
                        }
                    }

                    switch unit {
                    case "K":
                        grib2d.array.data.multiplyAdd(multiply: 1, add: -273.15)
                    case "m**2 s**-2": // gph to metre
                        grib2d.array.data.multiplyAdd(multiply: 1 / 9.80665, add: 0)
                    case "(0 - 1)", "(0-1)":
                        if variable.unit == .percentage {
                            grib2d.array.data.multiplyAdd(multiply: 100, add: 0)
                        }
                    case "Pa":
                        grib2d.array.data.multiplyAdd(multiply: 1 / 100, add: 0) // to hPa
                    // case "J m**-2":
                        // grib2d.array.data.multiplyAdd(multiply: 1/3600, add: 0) // to W/m2
                    default:
                        break
                    }
                    
                    if let variable = variable as? DmiSurfaceVariable {
                        /// Lower freezing level height below grid-cell elevation to adjust data to mixed terrain
                        /// Use temperature to estimate freezing level height below ground. This is consistent with GFS
                        /// https://github.com/open-meteo/open-meteo/issues/518#issuecomment-1827381843
                        /// Note: snowfall height is NaN if snowfall height is at ground level
                        if variable == .freezing_level_height || variable == .temperature_2m {
                            await inMemorySurface.set(variable: variable, timestamp: timestamp, member: member, data: grib2d.array)
                            if let (t2m, frz, member) = await inMemorySurface.getTwoRemoving(first: .temperature_2m, second: .freezing_level_height, timestamp: timestamp) {
                                var frz = frz
                                for i in t2m.data.indices {
                                    let freezingLevelHeight = (frz.data[i].isNaN || frz.data[i] <= -999) ? max(0, domainElevation[i]) : frz.data[i]
                                    let temperature_2m = t2m.data[i]
                                    let newHeight = freezingLevelHeight - abs(-1 * temperature_2m) * 0.7 * 100
                                    if newHeight <= domainElevation[i] {
                                        frz.data[i] = newHeight
                                    }
                                }
                                try await writer.write(member: member, variable: DmiSurfaceVariable.freezing_level_height, data: frz.data)
                            }
                            if variable == .freezing_level_height {
                                return
                            }
                        }
                    }

                    // Deaccumulate precipitation
                    guard await previousScoped.deaccumulateIfRequired(variable: "\(variable)", member: 0, stepType: stepType, stepRange: stepRange, grib2d: &grib2d) else {
                        return
                    }
                    try await writer.write(member: member, variable: variable, data: grib2d.array.data)
                }

                previous = previousScoped
                
                if generateElevationFile {
                    try await inMemory.generateElevationFile(elevation: .elevation, landmask: .landmask, domain: domain, application: application, uploadQueues: uploadQueues)
                }
                let completed = i == timestamps.count - 1
                return try await writer.finalise(application: application, completed: completed, validTimes: Array(timestamps[0...i]), uploadQueues: uploadQueues)
            }
        }
        await curl.printStatistics()
        return handles
    }

    /// https://opendatadocs.dmi.govcloud.dk/Data/Forecast_Data_Weather_Model_HARMONIE_DINI_EDR
    func getVariable(shortName: String, levelStr: String, parameterName: String, typeOfLevel: String, stepType: String) -> (any GenericVariable)? {
        // if parameterName == "Direct solar exposure" {
            // This contains DNI
            // return DmiSurfaceVariable.shortwave_radiation
        // }

        switch parameterName {
        case "Cloud base":
            return DmiSurfaceVariable.cloud_base
        case "Cloud top":
            return DmiSurfaceVariable.cloud_top
        case "Downward short-wave radiation flux":
            return DmiSurfaceVariable.direct_radiation
//        case "Direct solar exposure": // Seems to be DNI
//            return DmiSurfaceVariable.direct_radiation
        case "Total solid precipitation rate" where stepType == "accum":
            // HARMONIE DINI field 40 includes graupel. Field 86 (TSRWE) contains snow alone.
            return DmiSurfaceVariable.snowfall_water_equivalent
        default:
            break
        }

        // Note: Pressure level wind requires U/V projection direction correction
        /*if typeOfLevel == "isobaricInhPa" {
            guard let level = Int(levelStr) else {
                fatalError("Could not parse level str \(levelStr)")
            }
            if level < 10 {
                return nil
            }
            switch shortName {
            case "t":
                return DmiPressureVariable(variable: .temperature, level: level)
            case "u":
                return DmiPressureVariable(variable: .wind_u_component, level: level)
            case "v":
                return DmiPressureVariable(variable: .wind_v_component, level: level)
            case "r":
                return DmiPressureVariable(variable: .relative_humidity, level: level)
            case "z":
                return DmiPressureVariable(variable: .geopotential_height, level: level)
            default:
                break
            }
        }*/

        switch (shortName, typeOfLevel, levelStr) {
        case ("tp", "surface", "0"):
            return DmiSurfaceVariable.precipitation
        case ("vis", "heightAboveGround", "0"):
            return DmiSurfaceVariable.visibility
        case ("t", "heightAboveGround", "0"):
            return DmiSurfaceVariable.surface_temperature
        case ("2t", "heightAboveGround", "2"):
            return DmiSurfaceVariable.temperature_2m // ok
        case ("10fg", "heightAboveGround", "10"):
            return DmiSurfaceVariable.wind_gusts_10m // ok
        case ("10wdir", "heightAboveGround", "10"): // testing wdir
            return DmiSurfaceVariable.wind_direction_10m // ok
        case ("10si", "heightAboveGround", "10"): // testing wdir
            return DmiSurfaceVariable.wind_speed_10m // ok
        case ("2r", "heightAboveGround", "2"):
            return DmiSurfaceVariable.relative_humidity_2m // ok
        case ("pres", "heightAboveSea", "0"):
            return DmiSurfaceVariable.pressure_msl // ok
        case ("t", "heightAboveGround", "50"):
            return DmiSurfaceVariable.temperature_50m // ok
        case ("t", "heightAboveGround", "100"):
            return DmiSurfaceVariable.temperature_100m // ok
        case ("t", "heightAboveGround", "150"):
            return DmiSurfaceVariable.temperature_150m
        case ("t", "heightAboveGround", "250"):
            return DmiSurfaceVariable.temperature_250m
        // case ("sd", "heightAboveGround", "0"):
            // return DmiSurfaceVariable.snow_depth_water_equivalent // ok
        case ("grad", "heightAboveGround", "0"):
            return DmiSurfaceVariable.shortwave_radiation // ok
        case ("dswrf", "heightAboveGround", "0"):
            return DmiSurfaceVariable.direct_radiation
        case ("h", "isothermZero", "0"):
            return DmiSurfaceVariable.freezing_level_height
        case ("cape", "entireAtmosphere", "0"):
            return DmiSurfaceVariable.cape
        case ("cin", "entireAtmosphere", "0"):
            return DmiSurfaceVariable.convective_inhibition
        case ("cc", "heightAboveGround", "2"):
            return DmiSurfaceVariable.cloud_cover_2m
        case ("cc", "heightAboveGround", "0"):
            return DmiSurfaceVariable.cloud_cover
        case ("lcc", "heightAboveGround", "0"):
            return DmiSurfaceVariable.cloud_cover_low // ok
        case ("mcc", "heightAboveGround", "0"):
            return DmiSurfaceVariable.cloud_cover_mid // ok
        case ("hcc", "heightAboveGround", "0"):
            return DmiSurfaceVariable.cloud_cover_high // ok
        default:
            break
        }

        switch (shortName, levelStr) {
        case ("sd", "0"):
            return DmiSurfaceVariable.snow_depth_water_equivalent
        case ("rain", "0"):
            return DmiSurfaceVariable.precipitation
        case ("titspf", "0"), ("tsprate", "0"):
            return stepType == "accum" ? DmiSurfaceVariable.snowfall_water_equivalent : nil
        default: return nil
        }
    }
}
