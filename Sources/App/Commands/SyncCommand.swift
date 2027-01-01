import Foundation
import AsyncHTTPClient
import Vapor
import OmFileIO
import OmFileFormat
#if os(Linux)
import Glibc
#endif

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

        @Option(name: "concurrent", short: "c", help: "Shared number of whole-file HTTP requests. Default 4, range 1-32. Models are synced sequentially.")
        var concurrent: Int?

        @Option(name: "concurrent-models", help: "Deprecated and ignored. Models are synced sequentially; use --concurrent to control HTTP request concurrency.")
        var concurrentModels: Int?
        
        @Option(name: "year", help: "Download one year or a range of years (e.g. 2000-2005)")
        var year: String?

        @Option(name: "bounding-box", help: "Only keep data inside a box 'lat1,lon1,lat2,lon2'. If lat1 is negative, quote the box with a leading space, e.g. ' -56.5,-76.5,-17.0,-66.0'. Chunks holding no cell inside the box are written as NaN")
        var boundingBox: String?

        @Option(name: "polygon", help: "Only keep data inside a WGS84 polygon like --bounding-box, as a GeoJSON MultiPolygon coordinates array '[[[[lon,lat],...]],...]' (outer rings counter-clockwise, holes clockwise), or @path to a file holding it. Cannot be combined with --bounding-box")
        var polygon: String?

        @Option(name: "max-merge-gap-bytes", help: "Maximum gap to merge into a regional HTTP read, with KB/MB/GB/TB suffix. Default 128KB (128 KiB), maximum 1MB (1 MiB). Use 0KB to merge only adjacent chunks.")
        var maxMergeGapBytes: String?

        @Option(name: "max-concurrent-reads", help: "Maximum concurrent regional HTTP reads per file. Default 8, range 1-32. Regional files are synced sequentially.")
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
        "temperature_80m", "temperature_100m", "temperature_120m",  "temperature_180m", "temperature_200m",
        "relative_humidity_2m", "dew_point_2m", "pressure_msl", "surface_pressure",
        "cloud_cover", "cloud_cover_low", "cloud_cover_mid", "cloud_cover_high",
        "visibility", "weather_code",
        "precipitation", "precipitation_probability", "rain", "showers", "snowfall",
        "snowfall_water_equivalent", "snowfall_convective_water_equivalent", "snowfall_height",
        "snow_depth", "snow_depth_water_equivalent", "snow_density", "hail",
        "frozen_precipitation_percent", "categorical_freezing_rain",
        "cape", "lifted_index", "convective_inhibition", "boundary_layer_height", "freezing_level_height",
        "shortwave_radiation", "direct_radiation", "diffuse_radiation", "shortwave_radiation_clear_sky",
        "sunshine_duration", "uv_index", "uv_index_clear_sky",

        // Soil levels used by GFS/HRRR, RRFS, DWD ICON and ECMWF IFS.
        "soil_temperature_0cm", "soil_temperature_1cm", "soil_temperature_4cm", "soil_temperature_6cm",
        "soil_temperature_10cm", "soil_temperature_18cm", "soil_temperature_30cm", "soil_temperature_54cm",
        "soil_temperature_60cm", "soil_temperature_100cm", "soil_temperature_160cm", "soil_temperature_300cm",
        "soil_temperature_0_to_7cm", "soil_temperature_7_to_28cm", "soil_temperature_28_to_100cm",
        "soil_temperature_100_to_255cm", "soil_temperature_0_to_10cm", "soil_temperature_10_to_40cm",
        "soil_temperature_40_to_100cm", "soil_temperature_100_to_200cm",
        "soil_moisture_0cm", "soil_moisture_1cm", "soil_moisture_4cm", "soil_moisture_10cm",
        "soil_moisture_30cm", "soil_moisture_60cm", "soil_moisture_100cm", "soil_moisture_160cm", "soil_moisture_300cm",
        "soil_moisture_0_to_1cm", "soil_moisture_1_to_3cm", "soil_moisture_3_to_9cm",
        "soil_moisture_9_to_27cm", "soil_moisture_27_to_81cm",
        "soil_moisture_0_to_7cm", "soil_moisture_7_to_28cm", "soil_moisture_28_to_100cm",
        "soil_moisture_100_to_255cm", "soil_moisture_0_to_10cm", "soil_moisture_10_to_40cm",
        "soil_moisture_40_to_100cm", "soil_moisture_100_to_200cm",

        "wind_gusts_10m",
        "wind_speed_10m", "wind_direction_10m", "wind_u_component_10m", "wind_v_component_10m",
        "wind_speed_80m", "wind_direction_80m", "wind_u_component_80m", "wind_v_component_80m",
        "wind_speed_100m", "wind_direction_100m", "wind_u_component_100m", "wind_v_component_100m",
        "wind_speed_120m", "wind_direction_120m", "wind_u_component_120m", "wind_v_component_120m",
        "wind_speed_160m", "wind_direction_160m", "wind_u_component_160m", "wind_v_component_160m",
        "wind_speed_180m", "wind_direction_180m", "wind_u_component_180m", "wind_v_component_180m",
        "wind_speed_200m", "wind_direction_200m", "wind_u_component_200m", "wind_v_component_200m",
    ]

    static func parseModels(_ value: String) throws -> [DomainRegistry] {
        var models = [DomainRegistry]()
        for name in value.split(separator: ",") {
            let expanded = try name == "best_match" ? bestMatchModels + bestMatchProbabilityModels : [DomainRegistry.load(rawValue: String(name))]
            for model in expanded where !models.contains(model) {
                models.append(model)
            }
        }
        // Prioritize IFS within each server group, preserving the order of the other models.
        if let index = models.firstIndex(of: .ecmwf_ifs) {
            models.insert(models.remove(at: index), at: 0)
        }
        // Legacy ICON domains now split surface and model-level data across native domains.
        for model in models {
            guard let fallback = domainFallbacks[model] else { continue }
            if !models.contains(fallback) {
                models.append(fallback)
            }
            if let modelLevel = fallback.nativeDefinition?.modelLevelDomain?.domainRegistry, !models.contains(modelLevel) {
                models.append(modelLevel)
            }
        }
        return models
    }

    /// Newer domains to also sync when their older counterparts are selected.
    static let domainFallbacks: [DomainRegistry: DomainRegistry] = [
        .dwd_icon: .dwd_icon_global_native,
        .dwd_icon_eu: .dwd_icon_eu_native,
        .dwd_icon_d2: .dwd_icon_d2_native,
        .dwd_icon_d2_15min: .dwd_icon_d2_native_15min,
        .dwd_icon_eps: .dwd_icon_global_eps_native,
        .dwd_icon_eu_eps: .dwd_icon_eu_eps_native,
        .dwd_icon_d2_eps: .dwd_icon_d2_eps_native,
        .dwd_icon_eps_ensemble_mean: .dwd_icon_global_eps_native_ensemble_mean,
        .dwd_icon_eu_eps_ensemble_mean: .dwd_icon_eu_eps_native_ensemble_mean,
        .dwd_icon_d2_eps_ensemble_mean: .dwd_icon_d2_eps_native_ensemble_mean
    ]

    /// Additional grids used by probability readers. D2-EPS shares the deterministic D2 mesh.
    static let probabilityGridCompanions: [DomainRegistry: DomainRegistry] = [
        .dwd_icon_global_native: .dwd_icon_global_eps_native,
        .dwd_icon_eu_native: .dwd_icon_eu_eps_native
    ]

    static func addingGridDependencies(
        to selections: [(server: Int, model: DomainRegistry, variables: [String])], regional: Bool
    ) -> [(server: Int, model: DomainRegistry, variables: [String])] {
        let sources = Dictionary(selections.map { ($0.model, $0.server) }, uniquingKeysWith: { first, _ in first })
        return selections.flatMap { selection in
            let domain = domainFallbacks[selection.model] ?? selection.model
            guard let gridOwner = domain.nativeDefinition?.nativeGridFile.registry else { return [selection] }
            let dependencies = [gridOwner] + (probabilityGridCompanions[domain].map { [$0] } ?? [])
            // Regional sync opens the shared grid before downloading forecast data.
            let grids = dependencies.filter { $0 == selection.model || sources[$0] == nil || (regional && $0 == gridOwner) }
                .map { ($0 == selection.model ? selection.server : sources[$0] ?? selection.server, $0, ["static/grid.bin"]) }
            return grids + [selection]
        }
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

        if signature.concurrentModels != nil {
            logger.warning("--concurrent-models is deprecated and ignored. Models are synced sequentially; use --concurrent to control HTTP request concurrency.")
        }

        disableIdleSleep()

        let serverSet = try Self.parseServerGroups(signature.server ?? "https://openmeteo.s3.amazonaws.com/")
        let modelGroups = signature.models.split(separator: ";")
        let modelsSet = try modelGroups.map { try Self.parseModels(String($0)) }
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
        }
        
        let endpoints = serverSet.map { servers in
            S3ServerHealth(client: .sharedRemoteData, logger: logger, servers: servers,
                           checksHealth: servers.allSatisfy { $0.uploadServer.hasPrefix("s3://") })
        }
        let selections = Self.addingGridDependencies(to: serverModelVariable, regional: region != nil)
        var lastPressureDownloadDate = Timestamp.now().with(hour: 0).add(days: -1)
        do {
            while true {
                let today = Timestamp.now().with(hour: 0)
                let downloadPressureNow = lastPressureDownloadDate != today
                for (server, model, variablesSig) in selections {
                    try Task.checkCancellation()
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
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        logger.critical("Error during sync \(error)")
                        exitStatus.markFailure()
                    }
                }
                if downloadPressureNow {
                    lastPressureDownloadDate = today
                }
                guard let repeatInterval = signature.repeatInterval else { break }
                logger.info("Repeat in \(repeatInterval) minutes")
                try await Task.sleep(nanoseconds: UInt64(repeatInterval * 60_000_000_000))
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

        // Static-only selections are copied whole and can install grids before regional sync.
        let keep: SyncBoundingBox?
        if let region, model != .copernicus_dem90, variablesSig.contains(where: { $0 != "static" && !$0.hasPrefix("static/") }) {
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
        var toDownload = [S3List.ListV2File]()
        for remoteDirectory in remoteDirectories {
            try Task.checkCancellation()
            guard let variablePos = remoteDirectory.dropLast().lastIndex(of: "/") else {
                fatalError("could not get variable from string")
            }
            let variable = remoteDirectory[remoteDirectory.index(after: variablePos)..<remoteDirectory.index(before: remoteDirectory.endIndex)]
            let isPreviousDay = variable.rangeFast(of: "_previous_day") != nil
            let isPressureLevel = variable.rangeFast(of: "hPa") != nil
            let isSurface = !isPressureLevel && !isPreviousDay
            let wholeDirectory = downloadAllVariables ||
                    (downloadAllButPressureOncePerDay && (!isPressureLevel || downloadPressureNow)) ||
                    (downloadAllPressureLevel && isPressureLevel) ||
                    (downloadAllSurface && isSurface) ||
                    (downloadAllPreviousDay && isPreviousDay) ||
                    variables.contains(String(variable))
            guard wholeDirectory || variables.contains(where: { $0.hasPrefix(variable + "/") }) else {
                continue
            }
            let server = try await endpoint.getServerFor(hash: remoteDirectory.fnv1aHash64)
            let remote = try await S3List.s3list(server: server.uploadServer, client: client, logger: logger, prefix: remoteDirectory, apikey: apikey, deadLineHours: 0.1)
            let files = wholeDirectory ? remote.files : remote.files.filter { file in
                variables.contains(String(file.name.dropFirst(modelPrefix.count)))
            }
            let filtered = files.includeFiles(timeRange: timeRange, domain: model).includeFiles(compareLocalDirectory: OpenMeteo.dataDirectory, modificationTimeOnly: keep != nil)
            toDownload.append(contentsOf: filtered)
        }

        for path in variablesSig where path.hasPrefix("static/") {
            if !toDownload.contains(where: { $0.name == modelPrefix + path }),
               (try? URL(fileURLWithPath: model.directory + path).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
                logger.warning("Required sync file \(modelPrefix + path) is missing from the source and local storage")
                exitStatus.markFailure()
            }
        }
        
        guard toDownload.count > 0 else {
            return
        }
        
        let totalBytes = toDownload.reduce(0, { $0 + $1.fileSize })
        logger.info("Downloading \(toDownload.count) files (\(totalBytes.bytesHumanReadable))")
        let progress = TransferAmountTracker(logger: logger, totalSize: totalBytes, name: "\(model.rawValue) \(toDownload.count) files")
        var wholeFiles = [SyncFileDownload]()
        var metadataFiles = [(url: String, path: String)]()
        for download in toDownload {
            try Task.checkCancellation()
            let nameStart = download.name.lastIndex(of: "/").map { download.name.index(after: $0) } ?? download.name.startIndex
            let directory = String(download.name[..<nameStart])
            let server = try await endpoint.getServerFor(hash: directory.fnv1aHash64)
            let url = server.uploadURL(remotePath: download.name).appendingApiKey(apikey)
            let pathNoData = download.name[download.name.index(download.name.startIndex, offsetBy: 5)..<download.name.endIndex]
            let localFile = "\(OpenMeteo.dataDirectory)/\(pathNoData)"
            let localDir = String(localFile[localFile.startIndex ..< localFile.lastIndex(of: "/")!])
            try FileManager.default.createDirectory(atPath: localDir, withIntermediateDirectories: true)
            // Another process might be updating this file right now. E.g. Second sync operation
            FileManager.default.waitIfFileWasRecentlyModified(at: "\(localFile)~", waitTimeMinutes: 1)
            if localFile.hasSuffix("/meta.json") {
                metadataFiles.append((url, localFile))
            } else {
                // Static files are copied whole and skip the remote metadata reads.
                if let keep, download.name.hasSuffix(".om"), !download.name.contains("/static/") {
                    // The server reads the API key from the URL query.
                    let objectName = String(download.name[nameStart...]).appendingApiKey(apikey)
                    if try await downloadBoundingBox(keep: keep, url: url, endpoint: endpoint, directory: directory, objectName: objectName, download: download, localFile: localFile, logger: logger) != nil {
                        await progress.add(download.fileSize)
                        continue
                    }
                }
                wholeFiles.append(SyncFileDownload(url: url, path: localFile,
                                                   size: download.fileSize, eTag: download.eTag,
                                                   lastModified: download.modificationTime.lastModifiedHttpDateFormat))
            }
        }
        try await downloadFiles(client: client, files: wholeFiles, nConcurrent: concurrent, logger: logger, progress: progress)
        // Publish model availability only after the data files have finished downloading.
        for file in metadataFiles {
            let body = try await client.executeRetryAndCollect(.init(url: file.url), logger: logger, upTo: 2*1024*1024, deadline: .minutes(5))
            if body.readableBytes == 0 { continue }
            guard let json = try body.readJSONDecodable(ModelUpdateMetaJson.self) else {
                throw ForecastApiError.generic(message: "Not a valid ModelUpdateMetaJson \(file.path)")
            }
            try json.with(last_run_availability_time: .now()).writeTo(path: file.path)
            await progress.add(body.readableBytes)
        }
        await progress.finish()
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

extension SyncCommand {
    struct SyncFileDownload: Sendable {
        let url: String
        let path: String
        let size: Int
        let eTag: String?
        let lastModified: String?
    }

    private struct DownloadState {
        let handle: FileHandle
        let file: SyncFileDownload
        var nextOffset = 0
        var written = 0
    }

    private enum DownloadResult: Sendable {
        case prepared(index: Int, file: SyncFileDownload)
        case chunk(index: Int, size: Int)
    }

    private enum FileWriteError: NonRetryError {
        case failed(errno: Int32)
    }

    /// Like Curl.downloadChunked(files:), share one request budget across up to three files
    /// and write response fragments directly to disjoint offsets. Sync must replace stale
    /// destinations, preserve modification times and protect against changing remote files.
    func downloadFiles(client: HTTPClient, files: [SyncFileDownload], nConcurrent: Int,
                       logger: Logger, progress: TransferAmountTracker, chunkSize: Int = 8 * 1024 * 1024) async throws {
        precondition(nConcurrent > 0 && chunkSize > 0)
        precondition(Set(files.map(\.path)).count == files.count, "Download destinations must be unique")
        var completed = Set<Int>()
        for attempt in 0..<10 {
            var states = [Int: DownloadState]()
            var preparing = Set<Int>()
            var nextFile = 0
            var active = 0
            // The task group drains all workers before these handles are closed or removed.
            defer {
                for state in states.values {
                    try? state.handle.close()
                    try? FileManager.default.removeItem(atPath: state.file.path + "~")
                }
            }
            do {
                try await withThrowingTaskGroup(of: DownloadResult.self) { group in
                    while true {
                        try Task.checkCancellation()
                        while active < nConcurrent {
                            while nextFile < files.count && completed.contains(nextFile) { nextFile += 1 }
                            if nextFile < files.count && states.count + preparing.count < 3 {
                                let index = nextFile
                                let file = files[index]
                                nextFile += 1
                                preparing.insert(index)
                                active += 1
                                group.addTask {
                                    try Task.checkCancellation()
                                    // S3 listing metadata avoids HEAD requests on the normal path.
                                    if attempt == 0 { return .prepared(index: index, file: file) }
                                    var request = HTTPClientRequest(url: file.url)
                                    request.method = .HEAD
                                    let response = try await client.executeRetry(request, logger: logger)
                                    guard let size = try response.contentLength(), size >= 0 else {
                                        throw CurlError.couldNotGetContentLengthForConcurrentDownload
                                    }
                                    return .prepared(index: index, file: SyncFileDownload(
                                        url: file.url, path: file.path, size: size,
                                        eTag: response.headers.first(name: "ETag"),
                                        lastModified: response.headers.first(name: "Last-Modified")))
                                }
                                continue
                            }
                            guard let index = states.keys.sorted().first(where: { states[$0]!.nextOffset < states[$0]!.file.size }),
                                  !preparing.contains(where: { $0 < index }) else { break }
                            var state = states[index]!
                            let range = state.nextOffset..<min(state.nextOffset + chunkSize, state.file.size)
                            state.nextOffset = range.upperBound
                            states[index] = state
                            let file = state.file
                            let handle = state.handle
                            active += 1
                            group.addTask {
                                var request = HTTPClientRequest(url: file.url)
                                request.headers.add(name: "Range", value: "bytes=\(range.lowerBound)-\(range.upperBound - 1)")
                                request.headers.add(name: "Accept-Encoding", value: "identity")
                                if let eTag = file.eTag { request.headers.add(name: "If-Match", value: eTag) }
                                if let modified = file.lastModified { request.headers.add(name: "If-Unmodified-Since", value: modified) }
                                let deadline = Date.minutes(60)
                                do {
                                    return try await client.executeMapRetry(request, logger: logger, deadline: deadline) { response in
                                        try CurlMemoryDownloadError.validateRange(status: Int(response.status.code), contentRange: response.headers.first(name: "Content-Range"), expected: range)
                                        if let total = response.headers.first(name: "Content-Range")?.split(separator: "/").last.flatMap({ Int($0) }), total != file.size {
                                            throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
                                        }
                                        if let expected = file.eTag, let actual = response.headers.first(name: "ETag"), actual != expected {
                                            throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
                                        }
                                        if let length = try response.contentLength(), length != range.count {
                                            throw CurlErrorNonRetry.chunkSizeMismatch
                                        }
                                        // Retrying overwrites this range from its start; no chunk-sized buffer.
                                        var received = 0
                                        let writebackBlockSize = 1024 * 1024
                                        let chunkDeadline = min(deadline, Date.minutes(5))
                                        var iterator = response.body.makeAsyncIterator()
                                        while let fragment = try await iterator.next() {
                                            try Task.checkCancellation()
                                            guard Date() <= chunkDeadline else { throw CurlError.timeoutReached }
                                            try CurlMemoryDownloadError.validateSize(current: received, additional: fragment.readableBytes, limit: range.count)
                                            try handle.write(fragment, atOffset: range.lowerBound + received)
                                            let writebackStart = received / writebackBlockSize * writebackBlockSize
                                            received += fragment.readableBytes
                                            let writebackEnd = received / writebackBlockSize * writebackBlockSize
                                            if writebackEnd > writebackStart {
                                                try handle.requestWriteback(offset: range.lowerBound + writebackStart, count: writebackEnd - writebackStart)
                                            }
                                        }
                                        guard received == range.count else { throw CurlError.sizeTooSmall }
                                        let remainder = received % writebackBlockSize
                                        if remainder > 0 {
                                            try handle.requestWriteback(offset: range.lowerBound + received - remainder, count: remainder)
                                        }
                                        return .chunk(index: index, size: received)
                                    }
                                } catch CurlErrorNonRetry.other(.rangeNotSatisfiable) {
                                    throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
                                }
                            }
                        }
                        guard let result = try await group.next() else { break }
                        active -= 1
                        let index: Int
                        switch result {
                        case .prepared(let i, let file):
                            index = i
                            preparing.remove(index)
                            guard file.size >= 0 else { throw CurlError.couldNotGetContentLengthForConcurrentDownload }
                            let handle = try FileHandle.createNewFile(file: file.path, overwrite: true, temporary: true)
                            states[index] = DownloadState(handle: handle, file: file)
                        case .chunk(let i, let size):
                            index = i
                            states[index]!.written += size
                        }
                        let state = states[index]!
                        if state.written == state.file.size {
                            try Task.checkCancellation()
                            if let modified = state.file.lastModified.flatMap({ HTTPHeaders([("Last-Modified", $0)]).lastModified?.value }) {
                                let times = [timespec](repeating: timespec(tv_sec: Int(modified.timeIntervalSince1970), tv_nsec: 0), count: 2)
                                guard futimens(state.handle.fileDescriptor, times) == 0 else { throw FileWriteError.failed(errno: errno) }
                            }
                            try state.handle.synchronize()
                            try state.handle.linkTemporary(file: state.file.path)
                            try state.handle.close()
                            states.removeValue(forKey: index)
                            completed.insert(index)
                            await progress.add(state.file.size)
                        }
                    }
                }
                return
            } catch CurlErrorNonRetry.fileModifiedOrPrevalidationFailed {
                guard attempt < 9 else { throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed }
                // Completed files stay published. Restart only incomplete files with fresh metadata;
                // their old destinations remain intact until successful atomic replacement.
                logger.info("Remote file changed during sync; refreshing incomplete downloads")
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
            if name == "master_0.om" || name.starts(with: "linear_bias_seasonal") || name.starts(with: "rolling") {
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
