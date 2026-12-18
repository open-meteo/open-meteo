import Vapor
import OmFileFormat
import Synchronization
@_exported import OmTime
import OmFileIO

/// Application environment settings. Remote backend, cache, and prefetch configuration
/// is documented in `docs/remote-data.md` at the repository root.
enum OpenMeteo {
    static let remotePressureLevelsOnly = Environment.get("REMOTE_PRESSURE_LEVELS_ONLY") == "true"

    /// HTTP/1 connection limit per remote host, with headroom for metadata and health checks.
    static let remoteDataHTTPConnections: Int = {
        guard let value = Int(Environment.get("REMOTE_DATA_HTTP_CONNECTIONS") ?? "16"), value > 0 else {
            fatalError("REMOTE_DATA_HTTP_CONNECTIONS must be a positive integer")
        }
        return value
    }()

    /// Explicit override for `PREFETCH_LOOK_AHEAD`, or `nil` when unset.
    static let prefetchLookAheadOverride: Int? = {
        guard let raw = Environment.get("PREFETCH_LOOK_AHEAD") else {
            return nil
        }
        guard let value = Int(raw), value >= 0 else {
            fatalError("PREFETCH_LOOK_AHEAD must be a non-negative integer")
        }
        return value
    }()

    /// Number of locations to prefetch ahead while writing API responses. Zero disables prefetching.
    static let prefetchLookAhead: Int = prefetchLookAheadOverride ?? 3

    /// Resolve location look-ahead for a request weight.
    /// Explicit `PREFETCH_LOOK_AHEAD` always applies; remote backends default to 3;
    /// local-only servers default to prefetching low-weight queries (`weight < 10`).
    static func prefetchLookAhead(
        forWeight weight: Float,
        hasRemoteData: Bool = remoteDataDirectory != nil,
        override: Int? = prefetchLookAheadOverride
    ) -> Int {
        if let override {
            return override
        }
        if hasRemoteData {
            return 3
        }
        return weight < 10 ? 3 : 0
    }

    /// Only preload blocks accessed within this many seconds. Zero disables preloading.
    static let remoteDataPreloadMaxAgeSeconds: UInt = {
        guard let value = UInt(Environment.get("REMOTE_DATA_PRELOAD_MAX_AGE_SECONDS") ?? "900") else {
            fatalError("REMOTE_DATA_PRELOAD_MAX_AGE_SECONDS must be a non-negative integer")
        }
        return value
    }()

    /// Preload blocks accessed at least this many times within the maximum age.
    static let remoteDataPreloadMinimumReads: UInt16 = {
        let maximum = AtomicBlockCache<MmapFile>.maximumAccessCount
        guard let value = UInt16(Environment.get("REMOTE_DATA_PRELOAD_MINIMUM_READS") ?? "16"), value <= maximum else {
            fatalError("REMOTE_DATA_PRELOAD_MINIMUM_READS must be an integer between 0 and \(maximum)")
        }
        return value
    }()

    /// Scheduling allowance for replacement-file preloads. Defaults to 10 minutes.
    static let remoteDataPreloadDeadlineSeconds: Int = {
        guard let value = Int(Environment.get("REMOTE_DATA_PRELOAD_DEADLINE_SECONDS") ?? "600"), value >= 0 else {
            fatalError("REMOTE_DATA_PRELOAD_DEADLINE_SECONDS must be a non-negative integer")
        }
        return value
    }()

    /// Data directory with trailing slash
    static let dataDirectory = {
        if let dir = Environment.get("DATA_DIRECTORY") {
            guard dir.last == "/" else {
                fatalError("DATA_DIRECTORY must end with a trailing slash")
            }
            return dir
        }
        return  "./data/"
    }()

    /// Set `DATA_READ_BACKEND=pread` (default mmap) when the data directory is on a network file system (NFS)
    static let dataReadBackendPread = Environment.get("DATA_READ_BACKEND") == "pread"
    
    /// Remote data directory like `https://openmeteo.s3.amazonaws.com/data/`. If multiple servers separated by coma are given, requests are hashed between them
    static let remoteDataDirectory: [S3BucketEndpoint]? = {
        return Environment.get("REMOTE_DATA_DIRECTORY")?.split(separator: ",").map { dir in
            guard dir.starts(with: "http") || dir.starts(with: "s3://") else {
                fatalError("REMOTE_DATA_DIRECTORY must start with 'http'")
            }
            guard dir.last == "/" else {
                fatalError("REMOTE_DATA_DIRECTORY must end with a trailing slash")
            }
            guard dir.hasSuffix("/data/") else {
                fatalError("REMOTE_DATA_DIRECTORY must end with '/data/'")
            }
            return S3BucketEndpoint(rawEndpoint: String(dir.dropLast(5)), profile: nil)
        }
    }()
    
    /// Cache remote data if `REMOTE_DATA_DIRECTORY` is set. Default 10GB stored in `cache.bin` inside the data directory.
    static let dataBlockCacheInitialized = Atomic(false)

    static let dataBlockCache: AtomicCacheCoordinator<MmapFile> = { () -> AtomicCacheCoordinator<MmapFile> in
        let cacheFile = Environment.get("CACHE_FILE") ?? "\(dataDirectory)/cache.bin"
        let cacheSize = try! ByteSizeParser.parseSizeStringToBytes(Environment.get("CACHE_SIZE") ?? "10GB")
        let blockSize = try! ByteSizeParser.parseSizeStringToBytes(Environment.get("BLOCK_SIZE") ?? "64KB")
        let blockCount = cacheSize / (blockSize + 2 * MemoryLayout<Int64>.size)
        guard let maxConcurrentFetches = Int(Environment.get("REMOTE_DATA_MAX_CONCURRENT_FETCHES") ?? "12"), maxConcurrentFetches > 0 else {
            fatalError("REMOTE_DATA_MAX_CONCURRENT_FETCHES must be a positive integer")
        }
        guard let maxPendingFetches = Int(Environment.get("REMOTE_DATA_MAX_PENDING_FETCHES") ?? "65536"), maxPendingFetches > 0 else {
            fatalError("REMOTE_DATA_MAX_PENDING_FETCHES must be a positive integer")
        }
        guard let preloadQueuePercent = Int(Environment.get("REMOTE_DATA_PRELOAD_QUEUE_PERCENT") ?? "50"), (0...100).contains(preloadQueuePercent) else {
            fatalError("REMOTE_DATA_PRELOAD_QUEUE_PERCENT must be an integer between 0 and 100")
        }
        let cache = AtomicCacheCoordinator(
            cache: try! AtomicBlockCache(file: cacheFile, blockSize: blockSize, blockCount: blockCount),
            maxConcurrentFetches: maxConcurrentFetches,
            maxPendingFetches: maxPendingFetches,
            preloadQueuePercent: preloadQueuePercent
        )
        dataBlockCacheInitialized.store(true, ordering: .relaxed)
        return cache
    }()
    
    /// Data directory with trailing slash
    static let dataSpatialDirectory: String? = {
        if let dir = Environment.get("DATA_SPATIAL_DIRECTORY") {
            guard dir.last == "/" else {
                fatalError("DATA_SPATIAL_DIRECTORY must end with a trailing slash")
            }
            return dir
        }
        return nil
    }()
    
    /// Generate previous day database. Default true
    static let generatePreviousDay = {
        Environment.get("GENERATE_PREVIOUS_DAY") != "false"
    }()
    
    /// Data directory with trailing slash
    static let dataRunDirectory: String? = {
        if let dir = Environment.get("DATA_RUN_DIRECTORY") {
            guard dir.last == "/" else {
                fatalError("DATA_RUN_DIRECTORY must end with a trailing slash")
            }
            return dir
        }
        return nil
    }()

    /// Temporary directory with trailing slash
    static let tempDirectory = {
        if let dir = Environment.get("TEMP_DIRECTORY") {
            guard dir.last == "/" else {
                fatalError("TEMP_DIRECTORY must end with a trailing slash")
            }
            return dir
        }
        return dataDirectory
    }()

    /// Maximum number of locations for multi point requests
    static let numberOfLocationsMaximum: Int = {
        return (Environment.get("LOCATIONS_LIMIT").map(Int.init) ?? 1000) ?? 1000
    }()
    
    /// Cache all data access using spare files in this directory
    /*static var cacheDirectory = {
        return Environment.get("CACHE_DIRECTORY")
    }()*/
}



extension Application {
    fileprivate struct HttpClientKey: StorageKey, LockKey {
        typealias Value = HTTPClient
    }

    /// Get dedicated HTTPClient instance with a dedicated threadpool
    var dedicatedHttpClient: HTTPClient {
        let lock = self.locks.lock(for: HttpClientKey.self)
        lock.lock()
        defer { lock.unlock() }
        if let existing = self.storage[HttpClientKey.self] {
            return existing
        }
        let new = makeNewHttpClient()
        self.storage.set(HttpClientKey.self, to: new) {
            try $0.syncShutdown()
        }
        return new
    }
    
    fileprivate struct Http1ClientKey: StorageKey, LockKey {
        typealias Value = HTTPClient
    }
    /// Get dedicated HTTPClient instance with a dedicated threadpool
    var http1Client: HTTPClient {
        let lock = self.locks.lock(for: Http1ClientKey.self)
        lock.lock()
        defer { lock.unlock() }
        if let existing = self.storage[Http1ClientKey.self] {
            return existing
        }
        var configuration = HTTPClient.Configuration(
            redirectConfiguration: .disallow,
            timeout: .init(connect: .seconds(30), read: .minutes(5)),
            connectionPool: .init(idleTimeout: .minutes(10)))
        configuration.httpVersion = .http1Only
        let new = HTTPClient(
            eventLoopGroupProvider: .shared(eventLoopGroup),
            configuration: configuration,
            backgroundActivityLogger: logger)
        self.storage.set(Http1ClientKey.self, to: new) {
            try $0.syncShutdown()
        }
        return new
    }

    /// Create a new HTTP client instance. `shutdown` must be called after using it
    func makeNewHttpClient(httpVersion: HTTPClient.Configuration.HTTPVersion = .automatic, redirectConfiguration: HTTPClient.Configuration.RedirectConfiguration? = nil) -> HTTPClient {
        // try again with very high timeouts, so only the curl internal timers are used
        var configuration = HTTPClient.Configuration(
            redirectConfiguration: redirectConfiguration ?? .follow(max: 5, allowCycles: false),
            timeout: .init(connect: .seconds(30), read: .minutes(5)),
            connectionPool: .init(idleTimeout: .minutes(10)))
        configuration.httpVersion = httpVersion
        // Keep AsyncHTTPClient's default unless explicitly configured. HTTP/2
        // concurrency is controlled by the peer's stream limit instead.
        let rawLimit = Environment.get("DEDICATED_HTTP_CONNECTIONS") ?? "24"
        guard let limit = Int(rawLimit), limit > 0 else {
            fatalError("DEDICATED_HTTP_CONNECTIONS must be a positive integer")
        }
        configuration.connectionPool.concurrentHTTP1ConnectionsPerHostSoftLimit = limit

        return HTTPClient(
            eventLoopGroupProvider: .shared(eventLoopGroup),
            configuration: configuration,
            backgroundActivityLogger: logger)
    }
}

// configures your application
public func configure(_ app: Application) throws {
    TimeZone.ReferenceType.default = TimeZone.gmt
    app.lifecycle.use(RemoteDataHttpClientLifecycle())

    let corsConfiguration = CORSMiddleware.Configuration(
        allowedOrigin: .all,
        allowedMethods: [.GET, .POST, /*.PUT,*/ .OPTIONS /*, .DELETE, .PATCH*/],
        allowedHeaders: [.accept, .authorization, .contentType, .origin, .xRequestedWith, .userAgent, .accessControlAllowOrigin, .range, .ifMatch, .ifUnmodifiedSince],
        exposedHeaders: ["X-RateLimit-Cost", "X-RateLimit-Limit", "X-RateLimit-Remaining",
                         "X-RateLimit-Reset", "X-RateLimit-Window", "Retry-After"].map { HTTPHeaders.Name($0) }
    )
    app.middleware.use(CORSMiddleware(configuration: corsConfiguration))
    app.middleware.use(ErrorMiddleware.custom(environment: app.environment))
    //app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    app.commands.use(BenchmarkCommand(), as: "benchmark")
    app.commands.use(VersionCommand(), as: "version")
    app.asyncCommands.use(MigrationCommand(), as: "migration")
    app.asyncCommands.use(DownloadIconCommand(), as: "download")
    app.asyncCommands.use(DownloadIconCommand(), as: "download-dwd")
    app.asyncCommands.use(DownloadCmaCommand(), as: "download-cma")
    app.asyncCommands.use(DownloadBomCommand(), as: "download-bom")
    app.asyncCommands.use(DownloadIconWaveCommand(), as: "download-iconwave")
    app.asyncCommands.use(DownloadEcmwfCommand(), as: "download-ecmwf")
    app.asyncCommands.use(DownloadEcmwfEcpdsCommand(), as: "download-ecmwf-ecpds")
    app.asyncCommands.use(DownloadEra5Command(), as: "download-era5")
    app.asyncCommands.use(MfWaveDownload(), as: "download-mfwave")
    app.asyncCommands.use(DownloadDemCommand(), as: "download-dem")
    app.asyncCommands.use(DownloadCamsCommand(), as: "download-cams")
    app.asyncCommands.use(MeteoFranceDownload(), as: "download-meteofrance")
    app.asyncCommands.use(KnmiDownload(), as: "download-knmi")
    app.asyncCommands.use(DmiDownload(), as: "download-dmi")
    app.asyncCommands.use(UkmoDownload(), as: "download-ukmo")
    app.asyncCommands.use(EumetsatSarahDownload(), as: "download-eumetsat-sarah")
    app.asyncCommands.use(EumetsatLsaSafDownload(), as: "download-eumetsat-lsa-saf")
    app.asyncCommands.use(JaxaHimawariDownload(), as: "download-jaxa-himawari")
    app.asyncCommands.use(ItaliaMeteoArpaeDownload(), as: "download-italia-meteo-arpae")
    app.asyncCommands.use(GfsDownload(), as: "download-gfs")
    app.asyncCommands.use(GfsGraphCastDownload(), as: "download-gfs-graphcast")
    app.asyncCommands.use(NbmDownload(), as: "download-nbm")
    app.asyncCommands.use(NcepRrfsDownloader(), as: "download-ncep-rrfs")
    app.asyncCommands.use(JmaDownload(), as: "download-jma")
    app.asyncCommands.use(MetNoDownloader(), as: "download-metno")
    app.asyncCommands.use(GeoSphereDownloader(), as: "download-geosphere")
    app.asyncCommands.use(ChmiDownload(), as: "download-chmi")
    app.asyncCommands.use(KmaDownload(), as: "download-kma")
    app.asyncCommands.use(GloFasDownloader(), as: "download-glofas")
    app.asyncCommands.use(GemDownload(), as: "download-gem")
    app.asyncCommands.use(DownloadCmipCommand(), as: "download-cmip6")
    app.asyncCommands.use(SatelliteDownloadCommand(), as: "download-satellite")
    app.asyncCommands.use(MeteoSwissDownload(), as: "download-meteoswiss")
    app.asyncCommands.use(SyncCommand(), as: "sync")
    app.asyncCommands.use(S3SyncCommand(), as: "s3-sync")
    app.asyncCommands.use(ExportCommand(), as: "export")
    app.asyncCommands.use(MergeYearlyCommand(), as: "merge-yearly")
    app.asyncCommands.use(ConvertOmCommand(), as: "convert-om")
    app.asyncCommands.use(ValidateOmFilesCommand(), as: "validate-om-files")
    app.asyncCommands.use(DownloadEcmwfSeasCommand(), as: "download-ecmwf-seas")
    app.asyncCommands.use(GoesDownloader(), as: "download-goes")
    app.asyncCommands.use(DwdSisDownloader(), as: "download-dwd-sis")
    app.asyncCommands.use(DownloadWeatherNext3Command(), as: "download-weathernext3")
    app.asyncCommands.use(DownloadWeatherNextCommand(), as: "download-weathernext")

    app.http.server.configuration.hostname = "0.0.0.0"

    app.http.server.configuration.responseCompression = .enabled(initialByteBufferCapacity: 4096)

    // Higher backlog value to handle more connections
    app.http.server.configuration.backlog = 4096

    if let defaultMaxBodySize = Environment.get("MAX_BODY_SIZE") {
        app.routes.defaultMaxBodySize = ByteCount(stringLiteral: defaultMaxBodySize)
    }

    // app.logger.logLevel = .debug

    // app.views.use(.leaf)

    app.lifecycle.repeatedTask(
        initialDelay: .seconds(0),
        delay: .seconds(10),
        ApiKeyManager.update
    )
    app.lifecycle.repeatedTask(
        initialDelay: .seconds(60),
        delay: .seconds(60),
        ApiKeyManager.uploadApiKeyMetrics
    )
    // Those background tasks are not executed in parallel. The delay is after the call completes
    app.lifecycle.repeatedTask(
        initialDelay: .seconds(0),
        delay: .seconds(1), { _ in
            guard OmFileSystemManager.isInitialized else { return }
            await OmFileSystemManager.instance.backgroundTaskRemote()
        }
    )
    app.lifecycle.repeatedTask(
        initialDelay: .seconds(0),
        delay: .seconds(1),
        { _ in
            guard OmFileSystemManager.isInitialized else { return }
            await OmFileSystemManager.instance.backgroundTaskLocal()
        }
    )

    app.lifecycle.repeatedTask(
        initialDelay: .seconds(Int64(60 - Timestamp.now().second)),
        delay: .seconds(60)
    ) { _ in
        await RateLimiter.instance.minutelyCallback()
    }

    // register routes
    try routes(app)
}


extension ErrorMiddleware {
    internal struct ErrorResponse2: Codable {
        /// Always `true` to indicate this is a non-typical JSON response.
        var error: Bool

        /// The reason for the error.
        var reason: String
    }

    public static func custom(environment: Environment) -> ErrorMiddleware {
        return .init { req, error in
            response(for: error, on: req, environment: environment)
        }
    }

    static func response(for error: Error, on req: Request, environment: Environment) -> Response {
        let status: HTTPResponseStatus, reason: String, source: ErrorSource
        var headers: HTTPHeaders

        // Inspect the error type and extract what data we can.
        switch error {
        case let rateLimitError as RateLimitError:
            (reason, status, headers, source) = (rateLimitError.reason, rateLimitError.status, [:], .capture())
            switch rateLimitError {
            case .minutelyExceeded(let quota, let retryAfter), .hourlyExceeded(let quota, let retryAfter), .dailyExceeded(let quota, let retryAfter):
                quota.applyHeaders(to: &headers)
                headers.replaceOrAdd(name: "Retry-After", value: String(retryAfter))
            case .tooManyConcurrentRequests, .serviceOverloaded:
                break
            }

        case let decodingError as DecodingError:
            (reason, status, headers, source) = (decodingError.readableDescription, .badRequest, [:], .capture())

        case let debugAbort as (DebuggableError & AbortError):
            (reason, status, headers, source) = (debugAbort.reason, debugAbort.status, debugAbort.headers, debugAbort.source ?? .capture())

        case let abort as AbortError:
            (reason, status, headers, source) = (abort.reason, abort.status, abort.headers, .capture())

        case let debugErr as DebuggableError:
            (reason, status, headers, source) = (debugErr.reason, .internalServerError, [:], debugErr.source ?? .capture())

        default:
            // In debug mode, provide the error description; otherwise hide it to avoid sensitive data disclosure.
            reason = environment.isRelease ? "Something went wrong." : String(describing: error)
            (status, headers, source) = (.internalServerError, [:], .capture())
        }

        switch error {
        case _ as DecodingError:
            req.logger.info("\(reason)",
                            metadata: ["method" : "\(req.method.rawValue)",
                                       "url" : "\(req.url.string)",
                                       "userAgent" : .array(req.headers["User-Agent"].map { "\($0)" })])
        case _ as RateLimitError:
            fallthrough
        case _ as ApiKeyManagerError, _ as TimeError, _ as ForecastApiError:
            // Do not log errors
            break
        default:
            // Report the error
            req.logger.report(error: error,
                              metadata: ["method" : "\(req.method.rawValue)",
                                         "url" : "\(req.url.string)",
                                         "userAgent" : .array(req.headers["User-Agent"].map { "\($0)" })],
                              file: source.file,
                              function: source.function,
                              line: source.line)
        }


        // attempt to serialize the error to json
        let body: Response.Body
        do {
            let encoder = try ContentConfiguration.global.requireEncoder(for: .json)
            var byteBuffer = req.byteBufferAllocator.buffer(capacity: 0)
            try encoder.encode(ErrorResponse2(error: true, reason: reason), to: &byteBuffer, headers: &headers)

            body = .init(
                buffer: byteBuffer,
                byteBufferAllocator: req.byteBufferAllocator
            )
        } catch {
            body = .init(string: "Oops: \(String(describing: error))\nWhile encoding error: \(reason)", byteBufferAllocator: req.byteBufferAllocator)
            headers.contentType = .plainText
        }

        // create a Response with appropriate status
        return Response(status: status, headers: headers, body: body)
    }
}

extension DecodingError {
    /// A concise description suitable for API responses and request logs.
    var readableDescription: String {
        let context: Context
        let summary: String

        switch self {
        case .dataCorrupted(let errorContext):
            context = errorContext
            summary = "Invalid value"
        case .keyNotFound(let key, let errorContext):
            context = errorContext
            summary = "Missing required field '\(key.stringValue)'"
        case .typeMismatch(let type, let errorContext):
            context = errorContext
            summary = "Expected \(type)"
        case .valueNotFound(let type, let errorContext):
            context = errorContext
            summary = "Missing \(type) value"
        @unknown default:
            return "Could not decode the request."
        }

        let path = context.codingPath.readablePath
        let location = path.isEmpty ? "" : " at '\(path)'"
        return "\(summary)\(location): \(context.debugDescription)"
    }
}

private extension Array where Element == any CodingKey {
    var readablePath: String {
        reduce(into: "") { path, key in
            if let index = key.intValue {
                path += "[\(index)]"
            } else {
                path += path.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
    }
}
