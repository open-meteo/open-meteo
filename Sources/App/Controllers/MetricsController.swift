import Vapor
import NIO
import Synchronization
import Atomics
import OmFileIO

/// Counters to hold metrics
enum OmMetrics {
    static let requestsQueued = Atomic(0)
    static let requestsRunning = Atomic(0)
    static let requestsTooManyLocationsTotal = Atomic(0)
    static let requestsErrorThrownTotal = Atomic(0)
    static let requestsForecastApiTotal = Atomic(0)
    /// Immutable lookup with one atomic counter per API model.
    static let requestsPerModelTotal = Dictionary(uniqueKeysWithValues: MultiDomains.allCases.map { ($0, Counter()) })
    static let streamingErrors = StreamingErrorCounts()

    final class Counter: Sendable {
        let value = Atomic(0)
    }

    final class StreamingErrorCounts: Sendable {
        private final class Categories: AtomicReference, Sendable {
            let counters: [String: Counter]

            init(_ counters: [String: Counter]) {
                self.counters = counters
            }
        }

        private let categories = ManagedAtomic(Categories([:]))

        func record(_ error: any Error) {
            let category = String(describing: type(of: error))
            while true {
                let current = categories.load(ordering: .acquiring)
                if let counter = current.counters[category] {
                    counter.value.add(1, ordering: .relaxed)
                    return
                }
                // Publish a new category only if no other stream has updated the dictionary.
                var counters = current.counters
                counters[category] = Counter()
                _ = categories.compareExchange(expected: current, desired: Categories(counters), ordering: .acquiringAndReleasing)
            }
        }

        func snapshot() -> [String: Int] {
            categories.load(ordering: .acquiring).counters.mapValues { $0.value.load(ordering: .relaxed) }
        }
    }

    /// Count requested locations once for each distinct resolved model.
    static func recordModelRequest(models: [MultiDomains], locationCount: Int) {
        for model in Set(models) {
            requestsPerModelTotal[model]?.value.add(locationCount, ordering: .relaxed)
        }
    }

    static let requestsS3ApiTotal = Atomic(0)
    static let requestsElevationApiTotal = Atomic(0)
    static let requestsCloudflareWorkersTotal = Atomic(0)
    static let requestsServiceOverloadedTotal = Atomic(0)
    
    static let memoryReadAllocated = Atomic(0)
    
    static let limiterMinutelyExceededTotal = Atomic(0)
    static let limiterHourlyExceededTotal = Atomic(0)
    static let limiterDailyExceededTotal = Atomic(0)
}


struct MetricsController: RouteCollection {
    func boot(routes: RoutesBuilder) throws {
        routes.get("metrics", use: self.metricsHandler)
    }

    private func streamingErrorSample(category: String, count: Int) -> String {
        let label = category.replacingOccurrences(of: "\\", with: #"\\"#, options: .literal)
            .replacingOccurrences(of: "\"", with: #"\""#, options: .literal)
            .replacingOccurrences(of: "\n", with: #"\n"#, options: .literal)
        return "\nom_streaming_errors_total{category=\"\(label)\"} \(count)"
    }

    @Sendable
    func metricsHandler(_ req: Request) async throws -> Response {
        guard req.remoteAddress?.isLocalhost == true else {
            throw Abort(.forbidden)
        }
        let cacheStats = OpenMeteo.dataBlockCacheInitialized.load(ordering: .relaxed)
            ? OpenMeteo.dataBlockCache.cache.statistics()
            : .zero

        let monitored_ips = await ConcurrencyGroupLimiter.instance.numberOfTrackedSlots()
        let streamingErrorSamples = OmMetrics.streamingErrors.snapshot()
            .sorted { $0.key < $1.key }
            .map(streamingErrorSample)
            .joined()

        let body = """
# TYPE om_file_local_open gauge
# HELP om_file_local_open Number of open local files
om_file_local_open \(OmFileSystemMetrics.fileLocalOpen.load(ordering: .relaxed))
# TYPE om_file_local_modified_total counter
# HELP om_file_local_modified_total Number of local file metadata updates
om_file_local_modified_total \(OmFileSystemMetrics.fileLocalModifiedTotal.load(ordering: .relaxed))
# TYPE om_file_remote_modified_unexpectedly_total counter
# HELP om_file_remote_modified_unexpectedly_total Number of remote file metadata updates thrown while reading data
om_file_remote_modified_unexpectedly_total \(OmFileSystemMetrics.fileRemoteModifiedUnexpectedlyTotal.load(ordering: .relaxed))
# TYPE om_file_local_directories_open gauge
# HELP om_file_local_directories_open Number of open local directories
om_file_local_directories_open \(OmFileSystemMetrics.fileLocalDirectoriesOpen.load(ordering: .relaxed))
# TYPE om_file_local_directory_updated_total counter
# HELP om_file_local_directory_updated_total Number of local directory refreshes
om_file_local_directory_updated_total \(OmFileSystemMetrics.fileLocalDirectoryUpdatedTotal.load(ordering: .relaxed))
# TYPE om_file_local_directory_modified_total counter
# HELP om_file_local_directory_modified_total Number of local directory content changes
om_file_local_directory_modified_total \(OmFileSystemMetrics.fileLocalDirectoryModifiedTotal.load(ordering: .relaxed))
# TYPE om_file_remote_open gauge
# HELP om_file_remote_open Number of open remote files
om_file_remote_open \(OmFileSystemMetrics.fileRemoteOpen.load(ordering: .relaxed))
# TYPE om_file_remote_modified_total counter
# HELP om_file_remote_modified_total Number of remote file metadata updates
om_file_remote_modified_total \(OmFileSystemMetrics.fileRemoteModifiedTotal.load(ordering: .relaxed))
# TYPE om_file_remote_directories_open gauge
# HELP om_file_remote_directories_open Number of open remote directories
om_file_remote_directories_open \(OmFileSystemMetrics.fileRemoteDirectoriesOpen.load(ordering: .relaxed))
# TYPE om_file_remote_directory_updated_total counter
# HELP om_file_remote_directory_updated_total Number of remote directory refreshes
om_file_remote_directory_updated_total \(OmFileSystemMetrics.fileRemoteDirectoryUpdatedTotal.load(ordering: .relaxed))
# TYPE om_file_remote_directory_update_running gauge
# HELP om_file_remote_directory_update_running Number of remote directory loads and revalidations currently running
om_file_remote_directory_update_running \(OmFileSystemMetrics.fileRemoteDirectoryUpdateRunning.load(ordering: .relaxed))
# TYPE om_file_remote_directory_update_waiting gauge
# HELP om_file_remote_directory_update_waiting Number of callers waiting for a remote directory update
om_file_remote_directory_update_waiting \(OmFileSystemMetrics.fileRemoteDirectoryUpdateWaiting.load(ordering: .relaxed))
# TYPE om_file_remote_directory_modified_total counter
# HELP om_file_remote_directory_modified_total Number of remote directory content changes
om_file_remote_directory_modified_total \(OmFileSystemMetrics.fileRemoteDirectoryModifiedTotal.load(ordering: .relaxed))
# TYPE om_file_remote_payload_waiting gauge
# HELP om_file_remote_payload_waiting Number of callers waiting for a remote payload to resolve
om_file_remote_payload_waiting \(OmFileSystemMetrics.fileRemotePayloadWaiting.load(ordering: .relaxed))
# TYPE om_file_remote_payload_update_waiting gauge
# HELP om_file_remote_payload_update_waiting Number of callers waiting for a remote payload update to resolve
om_file_remote_payload_update_waiting \(OmFileSystemMetrics.fileRemotePayloadUpdateWaiting.load(ordering: .relaxed))
# TYPE om_block_cache_fetches_running gauge
# HELP om_block_cache_fetches_running Running remote data fetches
om_block_cache_fetches_running \(OmFileSystemMetrics.blockCacheFetchesRunning.load(ordering: .relaxed))
# TYPE om_block_cache_fetches_queued gauge
# HELP om_block_cache_fetches_queued Queued remote data fetches
om_block_cache_fetches_queued \(OmFileSystemMetrics.blockCacheFetchesQueued.load(ordering: .relaxed))
# TYPE om_block_cache_queue_full_total counter
# HELP om_block_cache_queue_full_total Queue full errors
om_block_cache_queue_full_total \(OmFileSystemMetrics.blockCacheQueueFullTotal.load(ordering: .relaxed))
# TYPE om_block_cache_fetched_bytes_total counter
# UNIT om_block_cache_fetched_bytes_total bytes
# HELP om_block_cache_fetched_bytes_total Remote data fetched bytes
om_block_cache_fetched_bytes_total \(OmFileSystemMetrics.blockCacheFetchedBytesTotal.load(ordering: .relaxed))
# TYPE om_block_cache_preloads_bytes_total counter
# UNIT om_block_cache_preloads_bytes_total bytes
# HELP om_block_cache_preloads_bytes_total Remote data preloaded bytes
om_block_cache_preloads_bytes_total \(OmFileSystemMetrics.blockCachePreloadsBytesTotal.load(ordering: .relaxed))
# TYPE om_block_cache_merged_blocks_total counter
# HELP om_block_cache_merged_blocks_total Merged blocks
om_block_cache_merged_blocks_total \(OmFileSystemMetrics.blockCacheMergedBlocksTotal.load(ordering: .relaxed))
# TYPE om_block_cache_used_bytes gauge
# UNIT om_block_cache_used_bytes bytes
# HELP om_block_cache_used_bytes Used cache bytes
om_block_cache_used_bytes \(cacheStats.used)
# TYPE om_block_cache_free_bytes gauge
# UNIT om_block_cache_free_bytes bytes
# HELP om_block_cache_free_bytes Free cache bytes
om_block_cache_free_bytes \(cacheStats.free)
# HELP om_block_cache_accessed_bytes Block cache accessed data volume over a given window.
# TYPE om_block_cache_accessed_bytes gauge
om_block_cache_accessed_bytes{window="15m"} \(cacheStats.accessed_15min)
om_block_cache_accessed_bytes{window="30m"} \(cacheStats.accessed_30min)
om_block_cache_accessed_bytes{window="60m"} \(cacheStats.accessed_60min)
om_block_cache_accessed_bytes{window="3h"} \(cacheStats.accessed_3hours)
om_block_cache_accessed_bytes{window="24h"} \(cacheStats.accessed_24hours)
# TYPE om_requests_monitored_ips gauge
# HELP om_requests_monitored_ips Distinct IPs currently rate-limited
om_requests_monitored_ips \(monitored_ips)
# TYPE om_requests_total_running gauge
# HELP om_requests_total_running Currently running requests
om_requests_total_running \(OmMetrics.requestsRunning.load(ordering: .relaxed))
# TYPE om_requests_queued_requests gauge
# HELP om_requests_queued_requests Queued requests waiting for slot
om_requests_queued_requests \(OmMetrics.requestsQueued.load(ordering: .relaxed))
# TYPE om_requests_error_thrown_total counter
# HELP om_requests_error_thrown_total Number of API with any error thrown
om_requests_error_thrown_total \(OmMetrics.requestsErrorThrownTotal.load(ordering: .relaxed))
# TYPE om_streaming_errors_total counter
# HELP om_streaming_errors_total Number of failed forecast response streams by Swift error type name\(streamingErrorSamples)
# TYPE om_requests_too_many_locations_total counter
# HELP om_requests_too_many_locations_total Number of API calls with too many locations
om_requests_too_many_locations_total \(OmMetrics.requestsTooManyLocationsTotal.load(ordering: .relaxed))
# TYPE om_requests_service_overloaded_total counter
# HELP om_requests_service_overloaded_total Number of API calls rejected with service overloaded error
om_requests_service_overloaded_total \(OmMetrics.requestsServiceOverloadedTotal.load(ordering: .relaxed))
# TYPE om_requests_cloudflare_workers_total counter
# HELP om_requests_cloudflare_workers_total Number of API calls from CF Workers
om_requests_cloudflare_workers_total \(OmMetrics.requestsCloudflareWorkersTotal.load(ordering: .relaxed))
# TYPE om_requests_forecast_api_total counter
# HELP om_requests_forecast_api_total Number of Forecast API calls
om_requests_forecast_api_total \(OmMetrics.requestsForecastApiTotal.load(ordering: .relaxed))
# TYPE om_requests_model_total counter
# HELP om_requests_model_total Number of requested locations per resolved model, including calls that fail after locations are counted
\(MultiDomains.allCases.map { model in
    "om_requests_model_total{model=\"\(model.rawValue)\"} \(OmMetrics.requestsPerModelTotal[model]!.value.load(ordering: .relaxed))"
}.joined(separator: "\n"))
# TYPE om_requests_s3_api_total counter
# HELP om_requests_s3_api_total Number of S3 API calls
om_requests_s3_api_total \(OmMetrics.requestsS3ApiTotal.load(ordering: .relaxed))
# TYPE om_requests_elevation_api_total counter
# HELP om_requests_elevation_api_total Number of Elevation API calls
om_requests_elevation_api_total \(OmMetrics.requestsElevationApiTotal.load(ordering: .relaxed))
# HELP om_requests_rate_limited_total Block cache accessed data volume over a given window.
# TYPE om_requests_rate_limited_total counter
om_requests_rate_limited_total{window="1m"} \(OmMetrics.limiterMinutelyExceededTotal.load(ordering: .relaxed))
om_requests_rate_limited_total{window="1h"} \(OmMetrics.limiterHourlyExceededTotal.load(ordering: .relaxed))
om_requests_rate_limited_total{window="24h"} \(OmMetrics.limiterDailyExceededTotal.load(ordering: .relaxed))
# TYPE om_memory_read_allocated_bytes counter
# HELP om_memory_read_allocated_bytes Allocated read arrays
om_memory_read_allocated_bytes \(OmMetrics.memoryReadAllocated.load(ordering: .relaxed))
# EOF
"""

        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/openmetrics-text; version=1.0.0; charset=utf-8")
        return Response(status: .ok, headers: headers, body: .init(string: body))
    }
}


extension SocketAddress {
    /// Returns `true` if the socket address corresponds to localhost / loopback.
    public var isLocalhost: Bool {
        switch self {
        case .v4(let v4Address):
            // 127.0.0.1 in network byte order is 0x7F000001
            let ip4 = v4Address.address.sin_addr.s_addr
            return ip4 == UInt32(0x7F000001).bigEndian
            
        case .v6(let v6Address):
            // IPv6 loopback is ::1 (15 bytes of 0, 1 byte of 1)
            var loopbackAddr6 = in6_addr()
            #if os(Windows)
            loopbackaddr6.u.byte[15] = 1
            #elseif os(Linux)
            loopbackAddr6.__in6_u.__u6_addr8.15 = 1
            #else // macOS / iOS / Darwin
            loopbackAddr6.__u6_addr.__u6_addr8.15 = 1
            #endif
            
            // Compare bytes or memory safely
            var currentAddr6 = v6Address.address.sin6_addr
            return memcmp(&currentAddr6, &loopbackAddr6, MemoryLayout<in6_addr>.size) == 0
            
        case .unixDomainSocket:
            // UNIX domain sockets are local-only by definition
            return true
        }
    }
}
