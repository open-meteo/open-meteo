import Foundation
import AsyncHTTPClient
import Vapor
import OmFileIO

/**
Download the open-meteo weather database from a S3 server.

Arguments:
           models Weather model domains separated by comma. E.g. 'cmc_gem_gdps,dwd_icon'
        variables Weather variables separated by comma. E.g. 'temperature_2m,relative_humidity_2m'

Options:
           apikey Sync API key for accessing Open-Meteo servers directly. Not required for AWS open-data.
           server Server groups separated by semicolons; comma-separated S3 URLs form a shared pool. Default 'https://openmeteo.s3.amazonaws.com/'
        past-days Maximum age of synchronised files. Default 7 days.
  repeat-interval If set, check for new files every specified amount of minutes.

Example to download from a local endpoint
DATA_DIRECTORY=/Volumes/2TB_1GBs/data/ API_SYNC_APIKEYS=123 openmeteo-api
DATA_DIRECTORY=/Volumes/2TB_1GBs/data2/ openmeteo-api sync cmc_gem_gdps,dwd_icon_d2,dwd_icon temperature_2m --server http://127.0.0.1:8080/ --apikey 123 --past-days 30 --repeat-interval 5
*/
struct SyncCommand: AsyncCommand {
    /// A failed model marks the process as failed, so the command ends non-zero after the other models synced
    var exitStatus: ProcessExitStatus = .shared

    var help: String {
        return "Download the open-meteo weather database from a S3 server."
    }

    struct Signature: CommandSignature {
        @Argument(name: "models", help: "Weather model domains separated by comma. E.g. 'cmc_gem_gdps,dwd_icon'. 'best_match' expands to all models used by the forecast best-match selection.")
        var models: String

        @Argument(name: "variables", help: "Weather variables separated by comma. E.g. 'temperature_2m,relative_humidity_2m'")
        var variables: String

        @Option(name: "apikey", help: "Sync API key for accessing Open-Meteo servers directly. Not required for AWS open-data.")
        var apikey: String?

        @Option(name: "server", help: "Server groups separated by semicolons; comma-separated S3 URLs form a shared pool. Default 'https://openmeteo.s3.amazonaws.com/'")
        var server: String?

        @Option(name: "past-days", help: "Maximum age of synchronised files. Default 7 days.")
        var pastDays: Int?

        @Option(name: "repeat-interval", help: "If set, check for new files every specified amount of minutes.")
        var repeatInterval: Int?

        @Option(name: "concurrent", short: "c", help: "Number of concurrent files per model download. Default 2, range 1-32. Product with max-concurrent-reads must not exceed 128.")
        var concurrent: Int?
        
        @Option(name: "concurrent-models", short: "c", help: "Number of concurrent models to download. Default 2")
        var concurrentModels: Int?

        @Option(name: "year", help: "Download one year or a range of years (e.g. 2000-2005)")
        var year: String?

        @Option(name: "bounding-box", help: "Only keep data inside a box 'lat1,lon1,lat2,lon2'. Chunks holding no cell inside the box are written as NaN")
        var boundingBox: String?

        @Option(name: "polygon", help: "Only keep data inside a WGS84 polygon like --bounding-box, as a GeoJSON MultiPolygon coordinates array '[[[[lon,lat],...]],...]' (outer rings counter-clockwise, holes clockwise), or @path to a file holding it. Cannot be combined with --bounding-box")
        var polygon: String?

        @Option(name: "max-merge-gap-bytes", help: "Maximum gap to merge into a regional HTTP read, with KB/MB/GB/TB suffix. Default 128KB (128 KiB), maximum 1MB (1 MiB). Use 0KB to merge only adjacent chunks.")
        var maxMergeGapBytes: String?

        @Option(name: "max-concurrent-reads", help: "Maximum concurrent regional HTTP reads per file. Default 8, range 1-32. Product with concurrent must not exceed 128.")
        var maxConcurrentReads: Int?
    }

    /// All weather variables that may be available for `previous days API`
    static let previousDayVariables = ["temperature_2m", "dew_point_2m", "relative_humidity_2m", "precipitation", "snowfall_water_equivalent", "snowfall", "frozen_precipitation_percent", "pressure_msl", "cloud_cover", "wind_u_component_10m", "wind_v_component_10m", "showers", "shortwave_radiation", "direct_radiation", "diffuse_radiation", "wind_gusts_10m", "wind_speed_10m", "wind_direction_10m", "weather_code", "cape", "lifted_index", "wind_speed_80m", "wind_direction_80m", "wind_speed_120m", "wind_direction_120m", "wind_speed_180m", "wind_direction_180m", "wind_u_component_70m", "wind_v_component_70m", "wind_u_component_80m", "wind_v_component_80m", "wind_u_component_100m", "wind_v_component_100m", "wind_u_component_120m", "wind_v_component_120m", "wind_u_component_180m", "wind_v_component_180m"]

    /// Keep this hardcoded list in sync with MultiDomains.best_match in ForecastapiController,
    /// including its native/model-level companions and 15-minute data.
    static let bestMatchModels: [DomainRegistry] = [
        .ncep_gfs013, .ncep_gfs025,
        .ncep_hrrr_conus, .ncep_hrrr_conus_15min,
        .ecmwf_ifs, .ecmwf_ifs025,
        .dwd_icon, .dwd_icon_eu, .dwd_icon_d2, .dwd_icon_d2_15min,
        .dwd_icon_global_native, .dwd_icon_global_native_model_level,
        .dwd_icon_eu_native, .dwd_icon_eu_native_model_level,
        .dwd_icon_d2_native, .dwd_icon_d2_native_model_level, .dwd_icon_d2_native_15min,
        .dwd_icon_d2_ruc_native, .dwd_icon_d2_ruc_native_model_level, .dwd_icon_d2_ruc_native_15min,
        .knmi_harmonie_arome_netherlands, .metno_nordic_pp, .dmi_harmonie_arome_europe,
        .ukmo_global_deterministic_10km, .ukmo_uk_deterministic_2km,
        .meteofrance_arpege_europe, .meteofrance_arome_france0025, .meteofrance_arome_france_hd,
        .meteofrance_arome_france0025_15min, .meteofrance_arome_france_hd_15min,
        .jma_msm, .jma_msm_upper_level
    ]

    /// Best-match only reads precipitation_probability from these domains, including NBM.
    static let bestMatchProbabilityModels: [DomainRegistry] = [
        .ncep_gefs05, .ncep_gefs025, .ncep_nbm_conus, .ecmwf_ifs025_ensemble,
        .dwd_icon_eps, .dwd_icon_eu_eps, .dwd_icon_global_eps_native, .dwd_icon_eu_eps_native
    ]

    static func variablesForModel(_ model: DomainRegistry, bestMatch: Bool, variables: [String]) -> [String] {
        if bestMatch && bestMatchProbabilityModels.contains(model) {
            return ["precipitation_probability", "static"]
        }
        return variables
    }

    /// Stored variable names across models, including the inputs needed to derive weather_code.
    /// Keep this list hardcoded: only matching directories available on the server are downloaded.
    static let primaryVariables: [String] = [
        "temperature_2m", "temperature_2m_min", "temperature_2m_max", "surface_temperature",
        "temperature_20m", "temperature_50m", "temperature_80m", "temperature_100m", "temperature_120m",
        "temperature_150m", "temperature_180m", "temperature_200m", "temperature_250m", "temperature_300m",
        "relative_humidity_2m", "dew_point_2m", "pressure_msl", "surface_pressure",
        "total_column_integrated_water_vapour",
        "cloud_cover", "cloud_cover_low", "cloud_cover_mid", "cloud_cover_high", "cloud_cover_2m",
        "cloud_base", "cloud_top", "visibility", "weather_code",
        "convective_cloud_base", "convective_cloud_top",
        "precipitation", "precipitation_probability", "rain", "showers", "snowfall",
        "snowfall_water_equivalent", "snowfall_convective_water_equivalent", "snowfall_height",
        "snow_depth", "snow_depth_water_equivalent", "snow_density", "hail",
        "frozen_precipitation_percent", "categorical_freezing_rain", "precipitation_type",
        "cape", "lifted_index", "convective_inhibition", "boundary_layer_height", "freezing_level_height",
        "shortwave_radiation", "direct_radiation", "diffuse_radiation", "shortwave_radiation_clear_sky",
        "sunshine_duration", "uv_index", "uv_index_clear_sky",
        "latent_heat_flux", "sensible_heat_flux", "evapotranspiration", "potential_evapotranspiration",

        "soil_temperature_0cm", "soil_temperature_1cm", "soil_temperature_4cm", "soil_temperature_6cm",
        "soil_temperature_10cm", "soil_temperature_18cm", "soil_temperature_30cm", "soil_temperature_54cm",
        "soil_temperature_60cm", "soil_temperature_100cm", "soil_temperature_160cm", "soil_temperature_162cm",
        "soil_temperature_300cm", "soil_temperature_486cm", "soil_temperature_1458cm",
        "soil_temperature_0_to_7cm", "soil_temperature_7_to_28cm", "soil_temperature_28_to_100cm",
        "soil_temperature_100_to_255cm", "soil_temperature_0_to_10cm", "soil_temperature_10_to_40cm",
        "soil_temperature_40_to_100cm", "soil_temperature_100_to_200cm", "soil_temperature_0_to_100cm",
        "soil_temperature_10_to_35cm", "soil_temperature_35_to_100cm", "soil_temperature_100_to_300cm",
        "soil_moisture_0cm", "soil_moisture_1cm", "soil_moisture_4cm", "soil_moisture_10cm",
        "soil_moisture_30cm", "soil_moisture_60cm", "soil_moisture_100cm", "soil_moisture_160cm", "soil_moisture_300cm",
        "soil_moisture_0_to_1cm", "soil_moisture_1_to_3cm", "soil_moisture_3_to_9cm",
        "soil_moisture_9_to_27cm", "soil_moisture_27_to_81cm", "soil_moisture_81_to_243cm",
        "soil_moisture_243_to_729cm", "soil_moisture_729_to_2187cm",
        "soil_moisture_0_to_7cm", "soil_moisture_7_to_28cm", "soil_moisture_28_to_100cm",
        "soil_moisture_100_to_255cm", "soil_moisture_0_to_10cm", "soil_moisture_10_to_40cm",
        "soil_moisture_40_to_100cm", "soil_moisture_100_to_200cm", "soil_moisture_0_to_100cm",
        "soil_moisture_10_to_35cm", "soil_moisture_35_to_100cm", "soil_moisture_100_to_300cm",
        "soil_moisture_index_0_to_7cm", "soil_moisture_index_7_to_28cm", "soil_moisture_index_28_to_100cm",
        "soil_moisture_index_100_to_255cm", "soil_moisture_index_0_to_100cm",

        "wind_gusts_10m",
        "wind_speed_10m", "wind_direction_10m", "wind_u_component_10m", "wind_v_component_10m",
        "wind_speed_20m", "wind_direction_20m", "wind_u_component_20m", "wind_v_component_20m",
        "wind_speed_30m", "wind_direction_30m", "wind_u_component_30m", "wind_v_component_30m",
        "wind_speed_40m", "wind_direction_40m",
        "wind_speed_50m", "wind_direction_50m", "wind_u_component_50m", "wind_v_component_50m",
        "wind_speed_70m", "wind_direction_70m", "wind_u_component_70m", "wind_v_component_70m",
        "wind_speed_75m", "wind_direction_75m",
        "wind_speed_80m", "wind_direction_80m", "wind_u_component_80m", "wind_v_component_80m",
        "wind_speed_100m", "wind_direction_100m", "wind_u_component_100m", "wind_v_component_100m",
        "wind_speed_120m", "wind_direction_120m", "wind_u_component_120m", "wind_v_component_120m",
        "wind_speed_140m", "wind_direction_140m", "wind_u_component_140m", "wind_v_component_140m",
        "wind_speed_150m", "wind_direction_150m", "wind_u_component_150m", "wind_v_component_150m",
        "wind_speed_160m", "wind_direction_160m", "wind_u_component_160m", "wind_v_component_160m",
        "wind_u_component_170m", "wind_v_component_170m",
        "wind_speed_180m", "wind_direction_180m", "wind_u_component_180m", "wind_v_component_180m",
        "wind_speed_200m", "wind_direction_200m", "wind_u_component_200m", "wind_v_component_200m",
        "wind_speed_250m", "wind_direction_250m", "wind_speed_300m", "wind_direction_300m"
    ]

    static func parseModels(_ value: String) throws -> [DomainRegistry] {
        var models = [DomainRegistry]()
        for name in value.split(separator: ",") {
            let expanded = try name == "best_match" ? bestMatchModels + bestMatchProbabilityModels : [DomainRegistry.load(rawValue: String(name))]
            for model in expanded where !models.contains(model) {
                models.append(model)
            }
        }
        return models
    }

    /// Semicolons separate model sources; commas shard requests across replicated S3 endpoints.
    static func parseServerGroups(_ value: String) throws -> [[S3BucketEndpoint]] {
        try value.split(separator: ";", omittingEmptySubsequences: false).map { group in
            let servers = group.split(separator: ",", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard servers.allSatisfy({
                ($0.hasPrefix("s3://") || $0.hasPrefix("https://") || $0.hasPrefix("http://")) && $0.hasSuffix("/")
            }) else {
                throw ForecastApiError.generic(message: "Sync server URLs must start with s3://, https:// or http:// and end with /")
            }
            guard servers.count == 1 || servers.allSatisfy({ $0.hasPrefix("s3://") }) else {
                throw ForecastApiError.generic(message: "Comma-separated sync pools must contain only S3 URLs; separate independent servers with semicolons")
            }
            return servers.map { S3BucketEndpoint(rawEndpoint: $0, profile: nil) }
        }
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        let logger = context.application.logger

        disableIdleSleep()

        let serverSet = try Self.parseServerGroups(signature.server ?? "https://openmeteo.s3.amazonaws.com/")
        let modelGroups = signature.models.split(separator: ";")
        let modelsSet = try modelGroups.map({
            var models = try Self.parseModels(String($0))
            // ICON readers also use variables stored on the native grid.
            for (model, native) in [
                (DomainRegistry.dwd_icon_d2, DomainRegistry.dwd_icon_d2_native),
                (.dwd_icon_eu, .dwd_icon_eu_native),
                (.dwd_icon, .dwd_icon_global_native),
                (.dwd_icon_d2_eps, .dwd_icon_d2_eps_native),
                (.dwd_icon_eu_eps, .dwd_icon_eu_eps_native),
                (.dwd_icon_eps, .dwd_icon_global_eps_native),
                (.dwd_icon_d2_eps_ensemble_mean, .dwd_icon_d2_eps_native_ensemble_mean),
                (.dwd_icon_eu_eps_ensemble_mean, .dwd_icon_eu_eps_native_ensemble_mean),
                (.dwd_icon_eps_ensemble_mean, .dwd_icon_global_eps_native_ensemble_mean)
            ] {
                if models.contains(model) && !models.contains(native) {
                    models.append(native)
                }
            }
            return models
        })
        guard Curl.cacheDirectory == nil else {
            fatalError("HTTP_CACHE enabled")
        }

        guard serverSet.count == modelsSet.count else {
           fatalError("Number of servers and models sets must be the same")
        }

        let variablesSetA = signature.variables.split(separator: ";").map {
            $0.split(separator: ",").map(String.init) + ["static"]
        }
        if variablesSetA.count > 1 && variablesSetA.count != serverSet.count {
            fatalError("Number of servers and variables sets must be the same")
        }
        let variablesSet = variablesSetA.count != serverSet.count ? [[String]](repeating: variablesSetA[0], count: serverSet.count) : variablesSetA

        let pastDays = signature.pastDays ?? 7
        let concurrent = signature.concurrent ?? 2
        guard (1...32).contains(concurrent) else {
            throw ForecastApiError.generic(message: "--concurrent must be between 1 and 32")
        }
        let maxMergeGapBytes = try signature.maxMergeGapBytes.map { try ByteSizeParser.parseSizeStringToBytes($0) } ?? SyncBoundingBox.defaultMaxMergeGapBytes
        guard (0...1024 * 1024).contains(maxMergeGapBytes) else {
            throw ForecastApiError.generic(message: "--max-merge-gap-bytes must be between 0KB and 1MB")
        }
        let maxConcurrentReads = signature.maxConcurrentReads ?? SyncBoundingBox.defaultMaxConcurrentReads
        guard (1...32).contains(maxConcurrentReads) else {
            throw ForecastApiError.generic(message: "--max-concurrent-reads must be between 1 and 32")
        }
        guard concurrent * maxConcurrentReads <= 128 else {
            throw ForecastApiError.generic(message: "--concurrent multiplied by --max-concurrent-reads must not exceed 128")
        }
        let concurrentModels = signature.concurrentModels ?? 2
        guard signature.boundingBox == nil || signature.polygon == nil else {
            throw ForecastApiError.generic(message: "--bounding-box and --polygon cannot be combined")
        }
        let region: (any GeographicRegion)?
        if let polygon = signature.polygon {
            region = try SyncPolygon(argument: polygon)
        } else if let boundingBox = signature.boundingBox {
            region = try BoundingBoxWGS84(commaSeparated: boundingBox)
        } else {
            region = nil
        }

        /// Select all files that contain data within a range of years
        let yearRange = signature.year.map { yearStr in
            if yearStr.contains("-") {
                let split = yearStr.split(separator: "-")
                guard split.count == 2, split[0].count == 4, split[1].count == 4, let start = Int(split[0]), let end = Int(split[1]), start >= 1800, start <= 2200, end >= 1800, end <= 2200 else {
                    fatalError("year invalid")
                }
                return Timestamp(start, 1, 1) ..< Timestamp(end + 1, 1, 1)
            }
            guard yearStr.count == 4, let year = Int(yearStr), year >= 1800, year <= 2200 else {
                fatalError("year invalid")
            }
            return Timestamp(year, 1, 1) ..< Timestamp(year + 1, 1, 1)
        }
        
        if let yearRange {
            let start = yearRange.lowerBound.toComponents().year
            let end = yearRange.upperBound.toComponents().year - 1
            logger.info("Checking for files within year \(start)-\(end)")
        } else {
            logger.info("Checking for files with more than \(pastDays) past days data")
        }
        
        let serverModelVariable: [(server: Int, model: DomainRegistry, variables: [String])] = zip(serverSet.indices, zip(modelsSet, variablesSet)).flatMap { server, arg1 -> [(server: Int, model: DomainRegistry, variables: [String])] in
            let (models, variablesSig) = arg1
            
            return models.map { model in
                let variables = Self.variablesForModel(model, bestMatch: modelGroups[server].split(separator: ",").contains("best_match"), variables: variablesSig)
                return (server, model, variables)
            }
        }.grouped(by: { $0.server }).flatMap( { $0.value })
        
        let endpoints = serverSet.map { servers in
            S3ServerHealth(client: .sharedRemoteData, logger: logger, servers: servers,
                           checksHealth: servers.allSatisfy { $0.uploadServer.hasPrefix("s3://") })
        }
        let modelsChunkLength = max(1, serverModelVariable.count / concurrentModels)

        do {
            /// Download from each server concurrently
            try await serverModelVariable.chunks(ofCount: modelsChunkLength).foreachConcurrent(nConcurrent: serverModelVariable.count) {
                while true {
                    var lastPressureDownloadDate = Timestamp.now().with(hour: 0).add(days: -1)
                    /// Used for `really_download_all_but_pressure_once_per_day` to download pressure data only once per day
                    let downloadPressureNow = lastPressureDownloadDate != Timestamp.now().with(hour: 0)
                    for (server, model, variablesSig) in $0 {
                        do {
                            try await syncModel(
                                application: context.application,
                                concurrent: concurrent,
                                endpoint: endpoints[server],
                                model: model,
                                variablesSig: variablesSig,
                                yearRange: yearRange,
                                pastDays: pastDays,
                                apikey: signature.apikey,
                                downloadPressureNow: downloadPressureNow,
                                region: region,
                                maxMergeGapBytes: maxMergeGapBytes,
                                maxConcurrentReads: maxConcurrentReads
                            )
                        } catch {
                            logger.critical("Error during sync \(error)")
                            exitStatus.markFailure()
                        }
                    }
                    if downloadPressureNow {
                        lastPressureDownloadDate = Timestamp.now().with(hour: 0)
                    }
                    guard let repeatInterval = signature.repeatInterval else {
                        break
                    }
                    logger.info("Repeat in \(repeatInterval) minutes for models \($0.map(\.model.rawValue).joined(separator: ","))")
                    try await Task.sleep(nanoseconds: UInt64(repeatInterval * 60_000_000_000))
                }
            }
        } catch {
            for endpoint in endpoints {
                await endpoint.stopMonitoring()
            }
            throw error
        }
        for endpoint in endpoints {
            await endpoint.stopMonitoring()
        }
    }
    
    func syncModel(application: Application, concurrent: Int, endpoint: S3ServerHealth, model: DomainRegistry, variablesSig: [String], yearRange: Range<Timestamp>?, pastDays: Int, apikey: String?, downloadPressureNow: Bool, region: (any GeographicRegion)?, maxMergeGapBytes: Int = SyncBoundingBox.defaultMaxMergeGapBytes, maxConcurrentReads: Int = SyncBoundingBox.defaultMaxConcurrentReads) async throws {
        let logger = application.logger
        
        /// The digital elevation model has no grid and only static files, which are copied whole
        let keep: SyncBoundingBox?
        if let region, model != .copernicus_dem90 {
            guard let grid = try await model.getDomain()?.grid else {
                throw ForecastApiError.generic(message: "regional sync is not supported for this grid")
            }
            keep = try SyncBoundingBox(grid: grid, region: region, maxMergeGapBytes: maxMergeGapBytes, maxConcurrentReads: maxConcurrentReads)
        } else {
            keep = nil
        }
        
        /// Undocumented switch to download all weather variables. This can generate immense traffic!
        let downloadAllVariables = variablesSig.contains("really_download_all_variables")
        let downloadAllButPressureOncePerDay = variablesSig.contains("really_download_all_but_pressure_once_per_day")
        let downloadAllPreviousDay = variablesSig.contains("really_download_all_previous_day")
        let downloadAllPressureLevel = variablesSig.contains("really_download_all_pressure_levels")
        let downloadAllSurface = variablesSig.contains("really_download_all_surface_levels")
        let variables = downloadAllPreviousDay ? Self.previousDayVariables : variablesSig.flatMap {
            $0 == "really_download_only_primary_variables" ? Self.primaryVariables : [$0]
        }
        
        // Use HTTP/1.1 for every sync endpoint, including S3-compatible servers.
        let client = application.http1Client
        
        let timeRange = yearRange ?? Timestamp.now().add(-24 * 3600 * pastDays) ..< Timestamp(2200, 1, 1)
        
        /// Get a list of all variables from all models
        let modelPrefix = "data/\(model.rawValue)/"
        let modelServer = try await endpoint.getServerFor(hash: modelPrefix.fnv1aHash64)
        let remoteDirectories = try await S3List.s3list(server: modelServer.uploadServer, client: client, logger: logger, prefix: modelPrefix, apikey: apikey, deadLineHours: 0.1).directories
        
        /// Filter variables to download
        let toDownload: [S3List.ListV2File] = try await remoteDirectories.mapConcurrent(nConcurrent: concurrent) { remoteDirectory -> [S3List.ListV2File] in
            guard let variablePos = remoteDirectory.dropLast().lastIndex(of: "/") else {
                fatalError("could not get variable from string")
            }
            let variable = remoteDirectory[remoteDirectory.index(after: variablePos)..<remoteDirectory.index(before: remoteDirectory.endIndex)]
            let isPreviousDay = variable.contains("_previous_day")
            let isPressureLevel = variable.contains("hPa")
            let isSurface = !isPressureLevel && !variable.contains("_previous_day")
            guard downloadAllVariables ||
                    (downloadAllButPressureOncePerDay && (!isPressureLevel || downloadPressureNow)) ||
                    (downloadAllPressureLevel && isPressureLevel) ||
                    (downloadAllSurface && isSurface) ||
                    (downloadAllPreviousDay && isPreviousDay) ||
                    variables.contains(where: { $0 == variable }) else {
                return []
            }
            let server = try await endpoint.getServerFor(hash: remoteDirectory.fnv1aHash64)
            let remote = try await S3List.s3list(server: server.uploadServer, client: client, logger: logger, prefix: remoteDirectory, apikey: apikey, deadLineHours: 0.1)
            let filtered = remote.files.includeFiles(timeRange: timeRange, domain: model).includeFiles(compareLocalDirectory: OpenMeteo.dataDirectory, modificationTimeOnly: keep != nil)
            return Array(filtered)
        }.flatMap({$0})
        
        guard toDownload.count > 0 else {
            return
        }
        
        let totalBytes = toDownload.reduce(0, { $0 + $1.fileSize })
        logger.info("Downloading \(toDownload.count) files (\(totalBytes.bytesHumanReadable))")
        let progress = TransferAmountTracker(logger: logger, totalSize: totalBytes, name: "\(model.rawValue) \(toDownload.count) files")
        try await toDownload.foreachConcurrent(nConcurrent: concurrent) { download in
            let nameStart = download.name.lastIndex(of: "/").map { download.name.index(after: $0) } ?? download.name.startIndex
            let directory = String(download.name[..<nameStart])
            let server = try await endpoint.getServerFor(hash: directory.fnv1aHash64)
            var request = ClientRequest(url: URI(string: server.uploadURL(remotePath: download.name)))
            if apikey != nil {
                try request.query.encode(S3DataController.DownloadParams(apikey: apikey))
            }
            let pathNoData = download.name[download.name.index(download.name.startIndex, offsetBy: 5)..<download.name.endIndex]
            let localFile = "\(OpenMeteo.dataDirectory)/\(pathNoData)"
            let localDir = String(localFile[localFile.startIndex ..< localFile.lastIndex(of: "/")!])
            try FileManager.default.createDirectory(atPath: localDir, withIntermediateDirectories: true)
            // Another process might be updating this file right now. E.g. Second sync operation
            FileManager.default.waitIfFileWasRecentlyModified(at: "\(localFile)~", waitTimeMinutes: 1)
            if localFile.hasSuffix("/meta.json") {
                let body = try await client.executeRetryAndCollect(.init(url: request.url.string), logger: logger, upTo: 2*1024*1024, deadline: .minutes(5))
                if body.readableBytes == 0 {
                    return
                }
                await progress.add(body.readableBytes)
                let json: ModelUpdateMetaJson
                do {
                    guard let decoded = try body.readJSONDecodable(ModelUpdateMetaJson.self) else {
                        logger.error("Not a valid ModelUpdateMetaJson \(pathNoData)")
                        return
                    }
                    json = decoded
                } catch {
                    logger.warning("Invalid sync metadata \(pathNoData) (\(body.readableBytes) bytes): \(error)")
                    throw error
                }
                /// Update the `last_run_availability_time` within meta.json
                try json.with(last_run_availability_time: .now()).writeTo(path: localFile)
            } else {
                // Static files are copied whole and skip the remote metadata reads.
                if let keep, download.name.hasSuffix(".om"), !download.name.contains("/static/") {
                    // The server reads the API key from the URL query.
                    let objectName = String(download.name[nameStart...]) + (request.url.query.map { "?\($0)" } ?? "")
                    if try await downloadBoundingBox(keep: keep, url: request.url.string, endpoint: endpoint, directory: directory, objectName: objectName, download: download, localFile: localFile, logger: logger) != nil {
                        await progress.add(download.fileSize)
                        return
                    }
                }
                let fetched = try await downloadWholeFile(client: client, url: request.url.string, download: download, localFile: localFile, logger: logger)
                await progress.add(fetched)
            }
        }
        await progress.finish()
    }

    /// Restart the complete download if the remote file changes between range requests.
    private func downloadWholeFile(client: HTTPClient, url: String, download: S3List.ListV2File, localFile: String, logger: Logger) async throws -> Int {
        var attempts = 0
        while true {
            try Task.checkCancellation()
            attempts += 1
            do {
                let response = try await client.executeRetryChunked(.init(url: url), logger: logger, file: attempts == 1 ? download : nil)
                let size = try response.contentLength()
                // Download in 8 MiB parts, with four requests in parallel.
                try await response.body.saveTo(file: localFile, size: size, modificationDate: response.headers.lastModified?.value, logger: logger)
                return size ?? 0
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                try FileManager.default.removeItemIfExists(at: localFile)
                guard attempts < 10 else { throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed }
            }
        }
    }

    /// Returns nil for unsupported files so the caller can download them whole.
    private func downloadBoundingBox(keep: SyncBoundingBox, url: String, endpoint: S3ServerHealth, directory: String, objectName: String, download: S3List.ListV2File, localFile: String, logger: Logger) async throws -> Int? {
        var attempts = 0
        var loggedTimeout = false
        while true {
            try Task.checkCancellation()
            attempts += 1
            do {
                // Use listing metadata initially; refresh it when restarting a failed attempt.
                let remote = attempts == 1
                    ? OmHttpReaderBackend(context: endpoint, directory: directory, objectName: objectName, count: download.fileSize, eTag: download.eTag, lastModified: download.modificationTime)
                    : try await OmHttpReaderBackend(context: endpoint, directory: directory, objectName: objectName)
                return try await keep.write(remote: remote, url: url, to: localFile, modificationTime: remote.lastModified, logger: logger)
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                // Bbox writes leave the existing local file untouched until they succeed.
                guard attempts < 10 else { throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed }
            } catch CurlError.timeoutReached {
                guard attempts < 10 else { throw CurlError.timeoutReached }
                if !loggedTimeout {
                    logger.warning("Timeout reading \(download.name) with a bounding box, retrying the file")
                    loggedTimeout = true
                }
            }
        }
    }
}

fileprivate extension URL {
    /// Get the allocated size on disk. Swift implementation reports incorrect sizes on Linx https://github.com/apple/swift-corelibs-foundation/issues/4885
    func getAllocatedSize() -> Int {
        return withUnsafeFileSystemRepresentation({ path in
            guard let path else {
                return 0
            }
            var stats = stat()
            guard lstat(path, &stats) != -1 else {
                let error = String(cString: strerror(errno))
                fatalError("lstat failed. Error \(errno) \(error)")
            }
            // must be 512 https://unix.stackexchange.com/questions/521151/why-is-st-blocks-always-reported-in-512-byte-blocks
            return Int(stats.st_blocks) * 512
        })
    }
}

extension Array where Element == S3List.ListV2File {
    /// Only include files with data newer than a given timestamp. This is based on evaluating the time-chunk in the filename and is not based on the modification time
    func includeFiles(timeRange: Range<Timestamp>, domain registry: DomainRegistry) -> [Element] {
        guard let domain = registry.timeSeriesMetadata else {
            return []
        }
        let omFileLength = domain.omFileLength
        let dtSeconds = domain.dtSeconds
        return self.filter({ file in
            if file.name.contains("/static/") {
                return true
            }
            let last = file.name.lastIndex(of: "/") ?? file.name.startIndex
            let name = file.name[file.name.index(after: last)..<file.name.endIndex]
            if name.starts(with: "master_") || name.starts(with: "linear_bias_seasonal") || name.starts(with: "rolling") {
                return true
            }
            if name.starts(with: "year_"), let year = Int(name[name.index(name.startIndex, offsetBy: 5)..<(name.lastIndex(of: ".") ?? name.endIndex)]) {
                let fileTime = Timestamp(year, 1, 1) ..< Timestamp(year + 1, 1, 1)
                return timeRange.overlaps(fileTime)
            }
            if name.starts(with: "chunk_"), let chunk = Int(name[name.index(name.startIndex, offsetBy: 6)..<(name.lastIndex(of: ".") ?? name.endIndex)]) {
                let fileTime = Timestamp(chunk * omFileLength * dtSeconds) ..< Timestamp((chunk + 1) * omFileLength * dtSeconds)
                return timeRange.overlaps(fileTime)
            }
            return false
        })
    }

    /// Compare remote files to local files. Only keep files that are not available locally or older.
    /// With `modificationTimeOnly`, sizes are not compared, because files synced with a bounding box differ in size from the remote file
    func includeFiles(compareLocalDirectory: String, modificationTimeOnly: Bool) -> [Element] {
        let resourceKeys = Set<URLResourceKey>([.contentModificationDateKey, .fileSizeKey])
        return self.filter({ remoteFile in
            let pathNoData = remoteFile.name[remoteFile.name.index(remoteFile.name.startIndex, offsetBy: 5)..<remoteFile.name.endIndex]
            let fileURL = URL(fileURLWithPath: "\(compareLocalDirectory)\(pathNoData)")
            guard let resourceValues = try? fileURL.resourceValues(forKeys: resourceKeys),
                  let size = resourceValues.fileSize,
                  let modificationTime = resourceValues.contentModificationDate else {
                return true
            }
            if remoteFile.name.contains("meta.json") || (modificationTimeOnly && remoteFile.name.hasSuffix(".om") && !remoteFile.name.contains("/static/")) {
                /// meta.json is modified during sync to replace the `last_run_availability_time`.
                /// Size might be different. Only check for modification time.
                return remoteFile.modificationTime > modificationTime.addingTimeInterval(1).toTimestamp()
            }
            // Add one seconds delay due to inaccuracy in timestamps
            return remoteFile.fileSize != size || remoteFile.modificationTime > modificationTime.addingTimeInterval(1).toTimestamp()
        })
    }
}
