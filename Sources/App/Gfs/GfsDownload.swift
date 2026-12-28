import OmFileIO
import Foundation
import Vapor
import OmFileFormat
import SwiftNetCDF

/**
NCEP GFS downloader
 */
struct GfsDownload: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "domain")
        var domain: String

        @Option(name: "run")
        var run: String?

        @Flag(name: "create-netcdf")
        var createNetcdf: Bool

        @Flag(name: "second-flush", help: "For GFS05 ensemble to download hours 390-840")
        var secondFlush: Bool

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

        @Option(name: "upload-s3-rolling-bucket", help: "Upload generated products, including ensemble rolling.om files but excluding spatial files, to these S3 buckets.")
        var uploadS3RollingBucket: String?

        @Flag(name: "upload-s3-only-probabilities", help: "Only upload probabilities files to S3")
        var uploadS3OnlyProbabilities: Bool

        @Flag(name: "skip-missing", help: "Ignore missing GRIB messages in inventory")
        var skipMissing: Bool

        @Flag(name: "download-from-aws", help: "Download GRIB files from AWS")
        var downloadFromAws: Bool
        
        @Flag(name: "skip-timeseries")
        var skipTimeseries: Bool
    }

    var help: String {
        "Download GFS from NOAA NCEP"
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let resolvedUploadQueues = await context.application.s3SyncManager.getQueues(bucketsOpt: signature.uploadS3Bucket, rollingBucketsOpt: signature.uploadS3RollingBucket, onlyProbabilityTimeSeries: signature.uploadS3OnlyProbabilities)
        let domain = try GfsDomain.load(rawValue: signature.domain)
        disableIdleSleep()

        if let timeinterval = signature.timeinterval {
            for run in try Timestamp.parseRange(yyyymmdd: timeinterval).toRange(dt: 86400).with(dtSeconds: 86400 / domain.runsPerDay) {
                try await downloadRun(using: context, signature: signature, run: run, domain: domain, uploadQueues: resolvedUploadQueues)
            }
            return
        }

        /// 18z run is available the day after starting 05:26
        let run = try signature.run.flatMap(Timestamp.fromRunHourOrYYYYMMDD) ?? domain.lastRun
        try await downloadRun(using: context, signature: signature, run: run, domain: domain, uploadQueues: resolvedUploadQueues)
    }

    func downloadRun(using context: CommandContext, signature: Signature, run: Timestamp, domain: GfsDomain, uploadQueues: [S3UploadQueue]) async throws {
        let start = DispatchTime.now()
        let logger = context.application.logger
        disableIdleSleep()

        if signature.onlyVariables != nil && signature.upperLevel {
            fatalError("Parameter 'onlyVariables' and 'upperLevel' must not be used simultaneously")
        }

        let generateFullRun = !signature.secondFlush && domain.countEnsembleMember == 1

        switch domain {
        case .gfs013, .gfs025, .nam_conus, .hrrr_conus, .hrrr_conus_15min, .gfs025_ens, .gfs05_ens:
            let variables: [any GfsVariableDownloadable]
            switch domain {
            case .gfs013:
                variables = try selectVariables(Gfs013DownloadSurfaceVariable.self, pressure: [], signature: signature)
            case .gfs025:
                variables = try selectVariables(Gfs025SurfaceVariable.self, pressure: Gfs025PressureVariable.allVariables, signature: signature)
            case .nam_conus:
                variables = try selectVariables(NamDownloadSurfaceVariable.self, pressure: [], signature: signature)
            case .hrrr_conus:
                variables = try selectVariables(HrrrDownloadSurfaceVariable.self, pressure: HrrrPressureVariable.allVariables, signature: signature)
            case .hrrr_conus_15min:
                variables = try selectVariables(Hrrr15MinDownloadSurfaceVariable.self, pressure: [], signature: signature)
            case .gfs025_ens:
                variables = try selectVariables(Gefs025DownloadSurfaceVariable.self, pressure: [], signature: signature)
            case .gfs05_ens:
                variables = try selectVariables(Gefs05DownloadSurfaceVariable.self, pressure: Gefs05PressureVariable.allVariables, signature: signature)
            default:
                preconditionFailure("Unhandled atmospheric GFS-family domain")
            }

            // The surface job owns GEFS metadata, including the generated ensemble mean.
            let isPressureOnlyEnsembleDownload = domain == .gfs05_ens && variables.allSatisfy {
                if case .pressure = $0.downloadField { return true }
                return false
            }
            let writeUpdateJson = !isPressureOnlyEnsembleDownload

            let handles = try await downloadGfs(application: context.application, domain: domain, run: run, variables: variables, secondFlush: signature.secondFlush, maxForecastHour: signature.maxForecastHour, skipMissing: signature.skipMissing, downloadFromAws: signature.downloadFromAws, uploadQueues: uploadQueues)

            let nConcurrent = signature.concurrent ?? 4
            try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: run, handles: handles, concurrent: nConcurrent, writeUpdateJson: writeUpdateJson, uploadQueues: uploadQueues, generateFullRun: generateFullRun)
        case .gfswave025, .gfswave025_ens, .gfswave016:
            let variables: [any GfsVariableDownloadable] = GfsWaveVariable.allCases
            let handles = try await downloadGfs(application: context.application, domain: domain, run: run, variables: variables, secondFlush: signature.secondFlush, maxForecastHour: signature.maxForecastHour, skipMissing: signature.skipMissing, downloadFromAws: signature.downloadFromAws, uploadQueues: uploadQueues)
            let nConcurrent = signature.concurrent ?? 1
            try await GenericVariableHandle.convert(application: context.application, domain: domain, createNetcdf: signature.createNetcdf, run: run, handles: handles, concurrent: nConcurrent, writeUpdateJson: true, uploadQueues: uploadQueues, generateFullRun: generateFullRun, generateTimeSeries: !signature.skipTimeseries)
        case .gefs025_ensemble_mean, .gefs05_ensemble_mean, .gefswave025_ensemble_mean:
            fatalError("Ensemble mean domains cannot be downloaded directly")
        }
        logger.info("Finished in \(start.timeElapsedPretty())")
    }

    private func selectVariables<Surface>(
        _ surfaceType: Surface.Type,
        pressure: [any GfsVariableDownloadable],
        signature: Signature
    ) throws -> [any GfsVariableDownloadable]
    where Surface: CaseIterable & GfsVariableDownloadable {
        let surface: [any GfsVariableDownloadable] = Surface.allCases.map { $0 }
        if let onlyVariables = signature.onlyVariables {
            return try onlyVariables.split(separator: ",").map { rawValue in
                let rawValue = String(rawValue)
                if let pressure = pressure.first(where: { $0.rawValue == rawValue }) {
                    return pressure
                }
                guard let surface = Surface(rawValue: rawValue) else {
                    throw RawRepresentableError.invalidValue(
                        value: rawValue,
                        availableValues: (surface + pressure).map(\.rawValue)
                    )
                }
                return surface
            }
        }
        if signature.upperLevel {
            return signature.surfaceLevel ? surface + pressure : pressure
        }
        return surface
    }

    func downloadNcepElevation(application: Application, url: [String], surfaceElevationFileOm: OmFileType, grid: any Gridable, isGlobal: Bool, uploadQueues: [S3UploadQueue]) async throws {
        let logger = application.logger

        /// download seamask and height
        if FileManager.default.fileExists(atPath: surfaceElevationFileOm.getFilePath()) {
            return
        }
        try surfaceElevationFileOm.createDirectory()

        logger.info("Downloading height and elevation data")

        enum ElevationVariable: String, StringEnumHashable, CurlIndexedVariable, CaseIterable {
            case height
            case landmask

            var gribIndexName: String? {
                switch self {
                case .height:
                    return ":HGT:surface:"
                case .landmask:
                    return ":LAND:surface:"
                }
            }

            var exactMatch: Bool {
                return false
            }
        }

        var height: Array2D?
        var landmask: Array2D?
        let curl = Curl(logger: logger, client: application.dedicatedHttpClient)
        var grib2d = GribArray2D(nx: grid.nx, ny: grid.ny)
        for (variable, message) in try await curl.downloadIndexedGrib(url: url, variables: ElevationVariable.allCases) {
            try grib2d.load(message: message)
            if isGlobal {
                grib2d.array.shift180LongitudeAndFlipLatitude()
            }
            switch variable {
            case .height:
                height = grib2d.array
            case .landmask:
                landmask = grib2d.array
            }
        }

        guard var height = height, let landmask = landmask else {
            fatalError("Could not download land and sea mask")
        }
        for i in height.data.indices {
            // landmask: 0=sea, 1=land
            height.data[i] = landmask.data[i] == 1 ? height.data[i] : -999
        }

        try await height.data.writeStaticOmFile(file: surfaceElevationFileOm, grid: grid, application: application, uploadQueues: uploadQueues, createNetCdf: false)
    }

    /// download GFS025 and NAM CONUS
    func downloadGfs(application: Application, domain: GfsDomain, run: Timestamp, variables: [any GfsVariableDownloadable], secondFlush: Bool, maxForecastHour: Int?, skipMissing: Bool, downloadFromAws: Bool, uploadQueues: [S3UploadQueue]) async throws -> [GenericVariableHandle] {
        let logger = application.logger

        // GFS025 ensemble does not have elevation information, use non-ensemble version
        let elevationUrl = (domain == .gfs025_ens ? GfsDomain.gfs025 : domain).getGribUrl(run: run, forecastHour: 0, member: 0, useAws: downloadFromAws)
        if ![GfsDomain.hrrr_conus_15min, .gfswave025, .gfswave025_ens, .gfswave016].contains(domain) {
            // 15min hrrr data uses hrrr domain elevation files
            try await downloadNcepElevation(application: application, url: elevationUrl, surfaceElevationFileOm: domain.surfaceElevationFileOm, grid: domain.grid, isGlobal: domain.isGlobal, uploadQueues: uploadQueues)
        }

        let deadLineHours: Double
        switch domain {
        case .gfs013:
            deadLineHours = 6
        case .gfs025, .gfswave025, .gfswave016:
            deadLineHours = 5
        case .hrrr_conus_15min:
            deadLineHours = 2
        case .hrrr_conus, .nam_conus:
            deadLineHours = 2
        case .gfs025_ens, .gfswave025_ens:
            deadLineHours = 8
        case .gfs05_ens:
            deadLineHours = secondFlush ? 16 : 8
        case .gefs025_ensemble_mean, .gefs05_ensemble_mean, .gefswave025_ensemble_mean:
            fatalError()
        }
        let waitAfterLastModified: TimeInterval = domain == .gfs025 ? 180 : 120
        let curl = Curl(logger: logger, client: application.dedicatedHttpClient, deadLineHours: deadLineHours, waitAfterLastModified: waitAfterLastModified)
        Process.alarm(seconds: Int(deadLineHours + 2) * 3600)
        defer { Process.alarm(seconds: 0) }

        //let storeOnDisk = domain == .gfs013 || domain == .gfs025 || domain == .hrrr_conus
        let isEnsemble = domain.countEnsembleMember > 1
        
        let nx = domain.grid.nx
        let ny = domain.grid.ny
        
        /// Domain elevation field. Used to calculate sea level pressure from surface level pressure in ICON EPS and ICON EU EPS
        let domainElevation = await {
            guard let elevation = try? await domain.getStaticFile(type: .elevation)?.read() else {
                fatalError("cannot read elevation for domain \(domain)")
            }
            return elevation
        }()

        let solarConverter = InstantaneousSolarRadiationConverter<GfsSurfaceField>()

        // Download HRRR 15 minutes data
        if domain == .hrrr_conus_15min {
            let handles = try await (0...(maxForecastHour ?? 18)).asyncFlatMap { forecastHour in
                logger.info("Downloading forecastHour \(forecastHour)")

                /// Keep variables in memory. Precip + Frozen percent + temperature to calculate snowfall
                let inMemory = VariablePerMemberStorage<GfsSurfaceField>()

                let variables: [GfsDownloadVariable] = (variables.flatMap({ v in
                    return forecastHour == 0 ? [GfsDownloadVariable(variable: v, timestep: 0)] : (0..<4).map {
                        GfsDownloadVariable(variable: v, timestep: (forecastHour - 1) * 60 + ($0 + 1) * 15)
                    }
                }))
                
                let writer = OmSpatialMultistepWriter(domain: domain, run: run, storeOnDisk: true, realm: nil, logger: logger)

                let url = domain.getGribUrl(run: run, forecastHour: forecastHour, member: 0, useAws: downloadFromAws)
                let messages = try await curl.downloadIndexedGrib(url: url, variables: variables, errorOnMissing: !skipMissing)
                // Inventories need not order the four subhourly samples chronologically.
                for (variable, message) in messages.sorted(by: { ($0.variable.timestep ?? 0) < ($1.variable.timestep ?? 0) }) {
                    // Timestep 0 contains analysis which is instantaneous
                    if variable.timestep == 0 && variable.variable.downloadField == .surface(.shortwave_radiation) {
                        continue
                    }
                    var grib2d = try message.to2D(nx: nx, ny: ny, shift180LongitudeAndFlipLatitudeIfRequired: false)
                    guard let timestep = variable.timestep else {
                        continue
                    }
                    let timestamp = run.add(timestep * 60)
                    if let fma = variable.variable.multiplyAdd(dtSeconds: domain.dtSeconds) {
                        grib2d.array.data.multiplyAdd(multiply: fma.multiply, add: fma.add)
                    }

                    if case .surface(let surface) = variable.variable.downloadField {
                        if [GfsSurfaceField.precipitation, .frozen_precipitation_percent, .temperature_2m].contains(surface) {
                            await inMemory.set(variable: surface, timestamp: timestamp, member: 0, data: grib2d.array)
                        }
                        if surface == .frozen_precipitation_percent {
                            continue // do not store frozen precip on disk
                        }
                    }

                    // HRRR_15min data has backwards averaged radiation, but diffuse radiation is still instantanous
                    if variable.variable.downloadField == .surface(.diffuse_radiation) {
                        grib2d.array.data = await solarConverter.convert(data: grib2d.array.data, variable: .diffuse_radiation, member: 0,
                            grid: domain.grid, time: timestamp, dtSeconds: domain.dtSeconds)
                        // Analysis seeds KT but has no preceding forecast interval to store.
                        if timestamp == run { continue }
                    }
                    try await writer.write(time: timestamp, member: 0, variable: variable.variable, data: grib2d.array.data)
                }
                for writer in await writer.writer {
                    try await inMemory.calculateSnowfallAmount(precipitation: .precipitation, frozen_precipitation_percent: .frozen_precipitation_percent, temperature_2m: .temperature_2m, outVariable: Hrrr15MinSurfaceVariable.snowfall_water_equivalent, writer: writer)
                }
                let completed = forecastHour == 18
                let validTimes = TimerangeDt(start: run, nTime: (forecastHour+1)*4, dtSeconds: 900).map({$0})
                return try await writer.finalise(application: application, completed: completed, validTimes: validTimes, uploadQueues: uploadQueues)
            }
            await curl.printStatistics()
            return handles
        }

        let variables: [GfsDownloadVariable] = variables.map {
            GfsDownloadVariable(variable: $0, timestep: nil)
        }
        // let variables = variablesAll.filter({ !$0.variable.isLeastCommonlyUsedParameter })

        let variablesHour0 = variables.filter({ !$0.variable.skipHour0 })

        /// Keep values from previous timestep. Actori isolated, because of concurrent data conversion
        let deaverager = GribDeaverager()

        /// Variables that are kept in memory
        /// For GFS013, keep pressure and temperature in memory to convert specific humidity to relative
        let keepVariableInMemory: [GfsSurfaceField] = domain == .gfs013 ? [.temperature_2m, .pressure_msl] : []
        /// Keep pressure level temperature in memory to convert pressure vertical velocity (Pa/s) to geometric velocity (m/s)
        let keepVariableInMemoryPressure: [GfsPressureVariableType] = (domain == .hrrr_conus || domain == .gfs05_ens) ? [.temperature] : []
        let snowfallOutputVariable: (any GenericVariable)? = {
            switch domain {
            case .gfs013: return Gfs013SurfaceVariable.snowfall_water_equivalent
            case .nam_conus: return NamSurfaceVariable.snowfall_water_equivalent
            case .hrrr_conus: return HrrrSurfaceVariable.snowfall_water_equivalent
            case .gfs025_ens: return Gefs025SurfaceVariable.snowfall_water_equivalent
            case .gfs05_ens: return Gefs05SurfaceVariable.snowfall_water_equivalent
            default: return nil
            }
        }()

        var forecastHours = domain.forecastHours(run: run.hour, secondFlush: secondFlush)
        if let maxForecastHour {
            forecastHours = forecastHours.filter({ $0 <= maxForecastHour })
        }
        let timestamps = forecastHours.map { run.add(hours: $0) }
        
        let handles = try await timestamps.enumerated().asyncFlatMap { (i,timestamp) in
            let forecastHour = (timestamp.timeIntervalSince1970 - run.timeIntervalSince1970) / 3600
            let previousHour = (timestamps[max(0, i-1)].timeIntervalSince1970 - run.timeIntervalSince1970) / 3600
            /// Delta time seconds considering irregular timesteps
            let dtSeconds = previousHour == 0 ? domain.dtSeconds : ((forecastHour - previousHour) * 3600)
            logger.info("Downloading forecastHour \(forecastHour)")

            let storePrecipMembers = VariablePerMemberStorage<GfsSurfaceField>()
            
            let writer = OmSpatialTimestepWriter(domain: domain, run: run, time: timestamp, storeOnDisk: !isEnsemble, realm: nil, logger: logger, ensembleMeanDomain: domain.ensembleMeanDomain)
            let writerProbabilities = isEnsemble ? OmSpatialTimestepWriter(domain: domain, run: run, time: timestamp, storeOnDisk: true, realm: nil, logger: logger) : nil

           //for member in 0..<domain.countEnsembleMember {
            try await (0..<domain.countEnsembleMember).foreachConcurrent(nConcurrent: 8) { member in
                let variables = (forecastHour == 0 ? variablesHour0 : variables)
                let url = domain.getGribUrl(run: run, forecastHour: forecastHour, member: member, useAws: downloadFromAws)
                
                /// Keep data from previous timestep in memory to deaverage the next timestep
                var inMemorySurface = [GfsSurfaceField: [Float]]()
                var inMemoryPressure = [GfsPressureField: [Float]]()
                /// Keep variables in memory. Precip + Frozen percent + temperature to calculate snowfall
                let inMemory = VariablePerMemberStorage<GfsSurfaceField>()
                
                for (variable, message) in try await curl.downloadIndexedGrib(url: url, variables: variables, errorOnMissing: !skipMissing) {
                    if skipMissing {
                        // for whatever reason, the `hrrr.t10z.wrfprsf01.grib2` file uses different grib dimensions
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
                    }
                    var grib2d = try message.to2D(nx: nx, ny: ny, shift180LongitudeAndFlipLatitudeIfRequired: false)
                    if domain.isGlobal {
                        grib2d.array.shift180LongitudeAndFlipLatitude()
                    }
                    // try message.debugGrid(grid: domain.grid, flipLatidude: domain.isGlobal, shift180Longitude: domain.isGlobal)
                    
                    guard let shortName = message.get(attribute: "shortName"),
                          let stepRange = message.get(attribute: "stepRange"),
                          let stepType = message.get(attribute: "stepType") else {
                        fatalError("could not get step range or type")
                    }
                    
                    /// Generate land mask from regular data for GFS Wave013
                    if domain == .gfswave016 && !domain.surfaceElevationFileOm.exists() {
                        let height = Array2D(data: grib2d.array.data.map { $0.isNaN ? 0 : -999 }, nx: domain.grid.nx, ny: domain.grid.ny)
                        try await height.data.writeStaticOmFile(file: domain.surfaceElevationFileOm, grid: domain.grid, application: application, uploadQueues: uploadQueues, createNetCdf: false)
                    }
                    
                    // Deaccumulate precipitation
                    guard await deaverager.deaccumulateIfRequired(variable: variable.variable, member: member, stepType: stepType, stepRange: stepRange, grib2d: &grib2d) else {
                        continue
                    }
                    
                    // Convert specific humidity to relative humidity
                    if variable.variable.downloadField == .surface(.relative_humidity_2m),
                       shortName == "2sh" {
                        guard let temperature = inMemorySurface[.temperature_2m] else {
                            fatalError("Could not get temperature 2m to convert specific humidity")
                        }
                        // gfs013 loads surface pressure instead of msl, however we do not use it, because it is not corrected
                        guard let surfacePressure = inMemorySurface[.pressure_msl] else {
                            fatalError("Could not get surface_pressure to convert specific humidity")
                        }
                        grib2d.array.data.multiplyAdd(multiply: 1000, add: 0) // kg/kg to g/kg
                        grib2d.array.data = Meteorology.specificToRelativeHumidity(specificHumidity: grib2d.array.data, temperature: temperature, pressure: surfacePressure)
                    }
                    
                    // Convert pressure vertical velocity to geometric velocity in HRRR
                    if case .pressure(let pressure) = variable.variable.downloadField,
                       pressure.variable == .vertical_velocity,
                       shortName == "w" {
                        guard let temperature = inMemoryPressure[.init(variable: .temperature, level: pressure.level)] else {
                            fatalError("Could not get temperature 2m to convert pressure vertical velocity to geometric velocity")
                        }
                        grib2d.array.data = Meteorology.verticalVelocityPressureToGeometric(omega: grib2d.array.data, temperature: temperature, pressureLevel: Float(pressure.level))
                    }
                    
                    // HRRR contains instantanous values for solar flux. Convert it to backwards averaged.
                    if case .surface(let surface) = variable.variable.downloadField {
                        if domain == .hrrr_conus && [GfsSurfaceField.shortwave_radiation, .diffuse_radiation].contains(surface) {
                            grib2d.array.data = await solarConverter.convert(data: grib2d.array.data, variable: surface, member: member,
                                grid: domain.grid, time: timestamp, dtSeconds: domain.dtSeconds)
                            // Analysis seeds KT but has no preceding forecast interval to store.
                            if timestamp == run { continue }
                        }
                    }
                    
                    // Scaling before compression with scalefactor
                    if let fma = variable.variable.multiplyAdd(dtSeconds: dtSeconds) {
                        grib2d.array.data.multiplyAdd(multiply: fma.multiply, add: fma.add)
                    }
                    
                    if case .surface(let surface) = variable.variable.downloadField {
                        if [GfsSurfaceField.precipitation, .frozen_precipitation_percent, .temperature_2m].contains(surface) {
                            await inMemory.set(variable: surface, timestamp: timestamp, member: member, data: grib2d.array)
                        }
                        if surface == .frozen_precipitation_percent {
                            continue // do not store frozen precip on disk
                        }
                    }
                    
                    /// GFS Waves may show NaN values on water if there are no waves -> set to 0 instead of NaN
                    if domain == .gfswave016 || domain == .gfswave025 {
                        for i in grib2d.array.data.indices {
                            if domainElevation[i] <= -999 && grib2d.array.data[i].isNaN {
                                grib2d.array.data[i] = 0
                            }
                        }
                    }

                    // Keep temperature and pressure in memory to relative humidity conversion
                    if case .surface(let surface) = variable.variable.downloadField,
                        keepVariableInMemory.contains(surface) {
                        inMemorySurface[surface] = grib2d.array.data
                    }
                    if case .pressure(let pressure) = variable.variable.downloadField,
                        keepVariableInMemoryPressure.contains(pressure.variable) {
                        inMemoryPressure[pressure] = grib2d.array.data
                    }

                    if variable.variable.downloadField == .surface(.precipitation) {
                        await storePrecipMembers.set(variable: .precipitation, timestamp: timestamp, member: member, data: grib2d.array)
                    }
                    
                    /// Somehow cloud cover ranges from -0.5 to 100.5
                    if case .surface(let surface) = variable.variable.downloadField,
                       [GfsSurfaceField.cloud_cover, .cloud_cover_low, .cloud_cover_mid, .cloud_cover_high].contains(surface) {
                        for i in grib2d.array.data.indices {
                            if grib2d.array.data[i] > 100 {
                                grib2d.array.data[i] = 100
                            }
                            if grib2d.array.data[i] < 0 {
                                grib2d.array.data[i] = 0
                            }
                        }
                    }
                    
                    if domain == .gfs013 && variable.variable.downloadField == .surface(.pressure_msl) {
                        // do not write pressure to disk
                        continue
                    }
                    // Keep new NAM downloads compatible with historical files containing swapped U/V.
                    let storageVariable: any GenericVariable
                    if let namVariable = variable.variable as? NamDownloadSurfaceVariable {
                        storageVariable = namVariable.legacyStorageVariable
                    } else {
                        storageVariable = variable.variable
                    }
                    try await writer.write(member: member, variable: storageVariable, data: grib2d.array.data)
                }
                if let snowfallOutputVariable {
                    try await inMemory.calculateSnowfallAmount(precipitation: .precipitation, frozen_precipitation_percent: .frozen_precipitation_percent, temperature_2m: .temperature_2m, outVariable: snowfallOutputVariable, writer: writer)
                }
            }
            
            if let writerProbabilities {
                let previousHour = (timestamps[max(0, i-1)].timeIntervalSince1970 - run.timeIntervalSince1970) / 3600
                try await storePrecipMembers.calculatePrecipitationProbability(
                    precipitationVariable: .precipitation,
                    dtHoursOfCurrentStep: forecastHour - previousHour,
                    writer: writerProbabilities
                )
            }
            let completed = i == timestamps.count - 1
            return try await writer.finalise(application: application, completed: completed, validTimes: Array(timestamps[0...i]), uploadQueues: uploadQueues) + (try await writerProbabilities?.finalise(application: application, completed: completed, validTimes: Array(timestamps[0...i]), uploadQueues: uploadQueues) ?? [])
        }
        await curl.printStatistics()
        return handles
    }
}

/// Adds the optional HRRR sub-hourly timestep needed for GRIB index selection.
struct GfsDownloadVariable: CurlIndexedVariable {
    let variable: any GfsVariableDownloadable
    let timestep: Int?

    var exactMatch: Bool {
        return false
    }

    var gribIndexName: String? {
        return variable.gribIndexName(timestep: timestep)
    }
}
