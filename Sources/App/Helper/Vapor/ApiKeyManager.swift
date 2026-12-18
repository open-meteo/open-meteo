import Foundation
import Vapor
import AsyncHTTPClient
import NIO

/**
 Keep track of API keys and update a list of API keys from a file
 */
public final actor ApiKeyManager {
    public static let instance = ApiKeyManager()

    /// Optional multiple of the monthly quota at which requests are rejected.
    fileprivate static let quotaMultiplier = Environment.get("API_APIKEYS_QUOTA_MULTIPLIER").flatMap(Double.init)

    struct KeyAndLimit: Equatable {
        let key: String.SubSequence
        let limit: Int
        let id: String.SubSequence?
        /// Weighted API-call units used in the current monthly quota period.
        let usageCurrentQuotaPeriod: Double
        /// Next monthly quota reset (Unix seconds), independent of monthly or annual billing.
        let quotaResetTimestamp: Int?

        /// Use the billing usage snapshot; local metering may already be included in it.
        func applyHeaders(to headers: inout HTTPHeaders) {
            guard limit > 0 else { return }
            headers.replaceOrAdd(name: "X-RateLimit-Limit", value: String(limit))
            if usageCurrentQuotaPeriod.isFinite && usageCurrentQuotaPeriod >= 0 {
                headers.replaceOrAdd(name: "X-RateLimit-Remaining", value: String(max(0, Double(limit) - usageCurrentQuotaPeriod)))
            }
            if let quotaResetTimestamp, quotaResetTimestamp > 0 {
                headers.replaceOrAdd(name: "X-RateLimit-Reset", value: String(quotaResetTimestamp))
            }
        }

        func checkQuota(quotaMultiplier: Double?, cost: Float = 0) throws {
            guard let multiplier = quotaMultiplier, multiplier.isFinite, multiplier > 0,
                  limit > 0, usageCurrentQuotaPeriod.isFinite, usageCurrentQuotaPeriod >= 0 else {
                return
            }
            let remaining = Double(limit) * multiplier - usageCurrentQuotaPeriod
            if remaining <= 0 || Double(cost) > remaining {
                throw ApiKeyManagerError.apiKeyOverQuota
            }
        }

        static func readApiKeys(path: String) -> [KeyAndLimit] {
            return (try? String(contentsOfFile: path, encoding: .utf8)).map(parseApiKeys) ?? []
        }

        /// Entries: key;limit;customer_id;usage_current_quota_period;quota_reset_timestamp (Unix seconds).
        static func parseApiKeys(_ csv: String) -> [KeyAndLimit] {
            return csv.split(separator: ",").compactMap { entry -> KeyAndLimit? in
                let parts = entry.split(separator: ";", omittingEmptySubsequences: false).map {
                    Substring($0.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                guard let key = parts.first, !key.isEmpty else { return nil }
                let limit = parts.count <= 1 ? 0 : Int(parts[1]) ?? 0
                let id = parts.count <= 2 || parts[2].isEmpty ? nil : parts[2]
                let usage = parts.count <= 3 ? 0 : Double(parts[3]) ?? 0
                let reset = parts.count <= 4 ? nil : Int(parts[4])
                return KeyAndLimit(key: key, limit: limit, id: id, usageCurrentQuotaPeriod: usage, quotaResetTimestamp: reset)
            }.sorted { $0.key < $1.key }
        }
    }

    private init() {
        guard let apiKeysPath = Environment.get("API_APIKEYS_PATH") else {
            return
        }
        self.apiKeys = KeyAndLimit.readApiKeys(path: apiKeysPath)
        self.usage = .init()
        self.usage.reserveCapacity(apiKeys.count)
    }

    var apiKeys = [KeyAndLimit]()

    /// usage per customer id
    var usage = [String: (calls: Int32, weight: Float)]()

    func set(_ keys: [KeyAndLimit]) {
        if self.apiKeys == keys {
            return
        }
        self.apiKeys = keys
    }
    
    /// Return current usage and reset counter to 0
    func flushUsage() -> [String: (calls: Int32, weight: Float)] {
        let usage = self.usage
        self.usage = .init()
        self.usage.reserveCapacity(self.apiKeys.count)
        return usage
    }

    func isEmpty() -> Bool {
        return apiKeys.isEmpty
    }

    func getKey(_ string: String.SubSequence) -> KeyAndLimit? {
        apiKeys.first(where: { $0.key == string })
    }

    func increment(apikey: String.SubSequence, weight: Float) {
        guard let id = apiKeys.first(where: { $0.key == apikey })?.id.map(String.init) else {
            return
        }
        guard let used = usage[id] else {
            usage[id] = (1, weight)
            return
        }
        usage[id] = (used.calls + 1, used.weight + weight)
    }

    /// Fetch API keys and update database
    @Sendable public static func update(application: Application) async {
        guard let apiKeysPath = Environment.get("API_APIKEYS_PATH") else {
            return
        }

        let logger = application.logger
        let keys = KeyAndLimit.readApiKeys(path: apiKeysPath)
        guard keys.count > 0 else {
            logger.error("Could not read content from API_APIKEYS_PATH \(apiKeysPath)")
            return
        }
        // Set new keys
        await ApiKeyManager.instance.set(keys)
    }
    
    /// Upload metered API usage events
    @Sendable public static func uploadApiKeyMetrics(application: Application) async {
        guard let apiKey = Environment.get("STRIPE_API_KEY") else {
            return
        }
        let logger = application.logger
        let events = await Self.instance.flushUsage()
        guard events.count > 0 else {
            return
        }
        let sorted = events.sorted { $0.1.weight > $1.1.weight }
        let top10 = sorted[0..<min(10, sorted.count)].map { "\($0.0)=\($0.1.calls) (w\($0.1.weight))" }.joined(separator: ", ")
        logger.error("API key usage: \(top10)")
        
        logger.error("API Key Metrics: Getting session to upload \(events.count) events")
        let meter = StripeMeterEvents(apiKey: apiKey, client: application.http.client.shared, logger: logger)
        do {
            let time = DispatchTime.now()
            let session = try await meter.getAuthenticationToken()
            logger.error("API Key Metrics: Established session in \(time.timeElapsedPretty())")
            let time2 = DispatchTime.now()
            try await session.submit(events: events)
            logger.error("API Key Metrics: Upload of \(events.count) entries completed in \(time2.timeElapsedPretty())")
        } catch {
            logger.error("API Key Metrics: Failed to upload. Error: \(error)")
        }
    }
}


extension SocketAddress {
    var rateLimitSlot: Int {
        switch self {
        case .v4(let socket):
            return Int(socket.address.sin_addr.s_addr)
        case .v6:
            var hasher = Hasher()
            self.hash(into: &hasher)
            return hasher.finalize()
        case .unixDomainSocket:
            return 0
        }
    }
}

extension Request {
    struct ApiRequestInfo {
        let host: String?
        let numberOfLocationsMaximum: Int?
        let budget: Budget

        enum Budget {
            case unlimited
            case free(RateLimiter, Int?)
            case customer(ApiKeyManager.KeyAndLimit)
        }

        /// Admission is a read-only check. The existing response path meters the actual cost once.
        func checkCost(_ cost: Float) async throws {
            guard cost.isFinite, cost >= 0 else { throw ForecastApiError.generic(message: "Invalid request cost") }
            switch budget {
            case .unlimited:
                return
            case .free(let limiter, let client):
                guard limiter.limits.hour <= 0 || cost <= limiter.limits.hour else {
                    throw ForecastApiError.generic(message: "Your API call requests too much data. Please reduce the number of variables, locations and/or weather models.")
                }
                try await limiter.check(client, cost: cost)
            case .customer(let key):
                try key.checkQuota(quotaMultiplier: ApiKeyManager.quotaMultiplier, cost: cost)
            }
        }
    }
    
    func parseApiParams() throws -> ApiQueryParameter {
        self.method == .POST ? try self.content.decode(ApiQueryParameter.self) : try self.query.decode(ApiQueryParameter.self)
    }

    /// http or https. Checks X-Forwarded-Proto
    var scheme: String {
        return (headers.first(name: "X-Forwarded-Proto") == "https" ? "https" : nil) ?? url.scheme ?? "http"
    }
    
    /// Only respond to a query if the rate limits are not exceeded
    /// Limit is IP based, except for CF Workers, where limits are applied per user
    func withFreeApiRateLimiter(limiter: RateLimiter = .instance, fn: (_ slot: Int) async throws -> (Float, Response)) async throws -> Response {
        try await withFreeApiClient(limiter: limiter) { slot, _ in try await fn(slot) }
    }

    private func withFreeApiClient(limiter: RateLimiter, fn: (Int, Int?) async throws -> (Float, Response)) async throws -> Response {
        guard let address = peerAddress ?? remoteAddress else {
            throw ForecastApiError.generic(message: "Could not get remote address")
        }
        /// For CloudFlare worker applications, use the `CF-Worker` header for rate limiting instead of IP address
        let isCFWorker = RateLimiter.cloudFlareWorkerIPs.contains(address)
        let slot: Int
        if isCFWorker, let cfHash = self.headers["CF-Worker"].first?.hashValue {
            slot = cfHash
        } else {
            slot = address.rateLimitSlot
        }
        if isCFWorker {
            OmMetrics.requestsCloudflareWorkersTotal.add(1, ordering: .relaxed)
        }
        let clientKey: Int? = if isCFWorker {
            slot | Int.min
        } else {
            await limiter.clientKey(for: address)
        }
        try await limiter.check(clientKey)
        try await ConcurrencyGroupLimiter.instance.wait(slot: slot, maxConcurrent: RateLimiter.concurrencyLimit, maxConcurrentHard: RateLimiter.concurrencyLimitHard)
        do {
            let (weight, response) = try await fn(slot, clientKey)
            response.headers.replaceOrAdd(name: "X-RateLimit-Cost", value: String(weight))
            await limiter.increment(weight, for: clientKey)?.applyHeaders(to: &response.headers)
            await ConcurrencyGroupLimiter.instance.release(slot: slot)
            return response
        } catch {
            // In an error case, also increment to API rate limiter by 1
            // Some users do infinite retries on errors!
            let response = ErrorMiddleware.response(for: error, on: self, environment: application.environment)
            response.headers.replaceOrAdd(name: "X-RateLimit-Cost", value: "1.0")
            await limiter.increment(1, for: clientKey)?.applyHeaders(to: &response.headers)
            OmMetrics.requestsErrorThrownTotal.add(1, ordering: .relaxed)
            await ConcurrencyGroupLimiter.instance.release(slot: slot)
            return response
        }
    }

    /// fn params: hostname, unlockSlot, numberOfLocationsMaximum, params
    @discardableResult
    func withApiParameter<T: ForecastapiResponder>(_ subdomain: String, alias: [String] = [], fn: (ApiRequestInfo, ApiQueryParameter) async throws -> T) async throws -> Response {
        // let host = "api.open-meteo.com"
        guard let host = headers[.host].first(where: { $0.contains("open-meteo.com") }) else {
            // localhost or not an openmeteo host
            let params = try parseApiParams()
            let responder = try await fn(ApiRequestInfo(host: nil, numberOfLocationsMaximum: nil, budget: .unlimited), params)
            let weight = responder.calculateQueryWeight()
            let response = try await responder.response(format: params.formatWithOptions, concurrencySlot: nil, prefetchLookAhead: OpenMeteo.prefetchLookAhead, logger: logger)
            response.headers.replaceOrAdd(name: "X-RateLimit-Cost", value: String(weight))
            return response
        }
        let isDevNode = host.contains("eu0") || host.contains("us0")
        let isFreeApi = host.starts(with: subdomain) || alias.contains(where: { host.starts(with: $0) }) == true || isDevNode
        let isCustomerApi = host.starts(with: "customer-\(subdomain)") || alias.contains(where: { host.starts(with: "customer-\($0)") }) == true

        if !(isFreeApi || isCustomerApi) {
            throw Abort(.notFound)
        }

        if isFreeApi {
            return try await withFreeApiClient(limiter: .instance) { slot, client in
                let params = try parseApiParams()
                guard params.apikey == nil && headers.contains(name: "X-Api-Key") == false else {
                    guard self.method != .POST else {
                        throw ForecastApiError.generic(message: "Please use the customer- prefixed URL for POST requests")
                    }
                    let url = "\(scheme)://customer-\(host)/\(url.string)"
                    guard url.count < 3500 else {
                        throw ForecastApiError.generic(message: "Your API URL is too long for automatic redirection from the open-access API to the commercial endpoints. Instead, use the 'customer-' prefixed URLs directly. Refer to the API documentation and select 'Usage -> Commercial' to obtain the correct customer URLs.")
                    }
                    return (0, self.redirect(to: url))
                }
                let responder = try await fn(ApiRequestInfo(host: host, numberOfLocationsMaximum: OpenMeteo.numberOfLocationsMaximum, budget: .free(.instance, client)), params)
                let weight = responder.calculateQueryWeight()
                guard weight <= RateLimiter.defaultHourlyLimit else {
                    throw ForecastApiError.generic(message: "Your API call requests too much data. Please reduce the number of variables, locations and/or weather models.")
                }
                let response = try await responder.response(format: params.formatWithOptions, concurrencySlot: slot, prefetchLookAhead: OpenMeteo.prefetchLookAhead, logger: logger)
                return (weight, response)
            }
        }

        let params = try parseApiParams()
        guard let apikey = headers["X-Api-Key"].first ?? params.apikey else {
            throw ApiKeyManagerError.apiKeyRequired
        }
        guard let key = await ApiKeyManager.instance.getKey(String.SubSequence(apikey)) else {
            throw ApiKeyManagerError.apiKeyInvalid
        }
        do {
            try key.checkQuota(quotaMultiplier: ApiKeyManager.quotaMultiplier)
            let limit = key.limit
            let apiProfessionalApis = ["archive-api.", "climate-api.", "ensemble-api.", "historical-forecast-api.", "previous-runs-api.", "single-runs-api.", "satellite-api.", "seasonal-api."]
            let resNode = host.starts(with: "customer-res1-api.")
            if limit > 0 && limit < 5_000_000 && apiProfessionalApis.contains(where: {host.contains($0)}) {
                throw ApiKeyManagerError.apiProfessionalRequired
            }
            if limit > 0 && limit < 50_000_000 && resNode {
                throw ApiKeyManagerError.apiProfessionalRequired
            }
            let numberOfLocationsMaximum = limit >= 20_000_000 ? 200_000 : 10_000
            let maxConcurrent = max(2, limit / 5_000_000)
            let slot = apikey.hash
            try await ConcurrencyGroupLimiter.instance.wait(slot: slot, maxConcurrent: maxConcurrent, maxConcurrentHard: resNode ? 1024 : 256)
            let response: Response
            do {
                let responder = try await fn(ApiRequestInfo(host: host, numberOfLocationsMaximum: numberOfLocationsMaximum, budget: .customer(key)), params)
                let weight = responder.calculateQueryWeight()
                response = try await responder.response(format: params.formatWithOptions, concurrencySlot: slot, prefetchLookAhead: OpenMeteo.prefetchLookAhead, logger: logger)
                response.headers.replaceOrAdd(name: "X-RateLimit-Cost", value: String(weight))
                await ApiKeyManager.instance.increment(apikey: String.SubSequence(apikey), weight: weight)
            }
            catch {
                await ConcurrencyGroupLimiter.instance.release(slot: slot)
                throw error
            }
            await ConcurrencyGroupLimiter.instance.release(slot: slot)
            key.applyHeaders(to: &response.headers)
            return response
        } catch {
            let response = ErrorMiddleware.response(for: error, on: self, environment: application.environment)
            key.applyHeaders(to: &response.headers)
            return response
        }
    }
}

enum ApiKeyManagerError: Error {
    case apiKeyOverQuota
    case apiKeyRequired
    case apiKeyInvalid
    case apiProfessionalRequired
    case apiEnterpriseRequired
    
}

extension ApiKeyManagerError: AbortError {
    var status: HTTPResponseStatus {
        switch self {
        case .apiKeyOverQuota:
            return .forbidden
        case .apiKeyRequired:
            return .unauthorized
        case .apiKeyInvalid:
            return .badRequest
        case .apiProfessionalRequired:
            return .forbidden
        case .apiEnterpriseRequired:
            return .forbidden
        }
    }

    var reason: String {
        switch self {
        case .apiKeyOverQuota:
            return "Your API key is over quota."
        case .apiKeyRequired:
            return "API key required. Please add &apikey= to the URL."
        case .apiKeyInvalid:
            return "The supplied API key is invalid."
        case .apiProfessionalRequired:
            return "This API endpoint requires the API Professional or Enterprise plan"
        case .apiEnterpriseRequired:
            return "This API endpoint requires the API Enterprise plan"
        }
    }
}
