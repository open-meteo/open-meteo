import Foundation
import Synchronization
@testable import App
import Testing
import Vapor
import VaporTesting

@Suite struct ApiKeyManagerTests {
    @Test func quotaThreshold() throws {
        for usage in [1499.0, 1499.99] {
            let key = ApiKeyManager.KeyAndLimit(key: "key", limit: 100, id: nil, usageCurrentQuotaPeriod: usage, quotaResetTimestamp: nil)
            try key.checkQuota(quotaMultiplier: 15)
        }
        for usage in [1500.0, 1501, 2000] {
            let key = ApiKeyManager.KeyAndLimit(key: "key", limit: 100, id: nil, usageCurrentQuotaPeriod: usage, quotaResetTimestamp: nil)
            #expect(throws: ApiKeyManagerError.apiKeyOverQuota) {
                try key.checkQuota(quotaMultiplier: 15)
            }
        }
        #expect(ApiKeyManagerError.apiKeyOverQuota.status == .forbidden)
        #expect(ApiKeyManagerError.apiKeyOverQuota.reason == "Your API key is over quota.")
    }

    @Test func quotaBlockingIsOptional() throws {
        let key = ApiKeyManager.KeyAndLimit(key: "key", limit: 100, id: nil, usageCurrentQuotaPeriod: 2000, quotaResetTimestamp: nil)
        for multiplier: Double? in [nil, 0, -1, .nan, .infinity] {
            try key.checkQuota(quotaMultiplier: multiplier)
        }
        for usage: Double in [0, -1, .nan, .infinity] {
            let key = ApiKeyManager.KeyAndLimit(key: "key", limit: 100, id: nil, usageCurrentQuotaPeriod: usage, quotaResetTimestamp: nil)
            try key.checkQuota(quotaMultiplier: 15)
        }
        let unlimited = ApiKeyManager.KeyAndLimit(key: "key", limit: 0, id: nil, usageCurrentQuotaPeriod: 2000, quotaResetTimestamp: nil)
        try unlimited.checkQuota(quotaMultiplier: 15)
    }

    private struct TestResponder: ForecastapiResponder {
        func calculateQueryWeight() -> Float { 2.5 }

        func response(format: ForecastResultFormatWithOptions?, concurrencySlot: Int?, prefetchLookAhead: Int, logger: Logger) async throws -> Response {
            Response(status: .ok)
        }
    }

    @Test func customerResponseHeaders() async throws {
        let manager = ApiKeyManager.instance
        let previousKeys = await manager.apiKeys
        await manager.set(ApiKeyManager.KeyAndLimit.parseApiKeys("header-test;1000000;;25.5;1800000000"))
        do {
            try await withApp { app in
                for fail in [false, true] {
                    let request = Request(application: app, method: .GET, url: "/v1/forecast",
                                          headers: ["Host": "customer-api.open-meteo.com", "x-api-key": "header-test"],
                                          on: app.eventLoopGroup.next())
                    let response = try await request.withApiParameter("api.") { _, _ -> TestResponder in
                        if fail { throw Abort(.badRequest, reason: "Invalid request") }
                        return TestResponder()
                    }
                    #expect(response.status == (fail ? .badRequest : .ok))
                    #expect(response.headers.first(name: "X-RateLimit-Limit") == "1000000")
                    #expect(response.headers.first(name: "X-RateLimit-Remaining") == "999974.5")
                    #expect(response.headers.first(name: "X-RateLimit-Reset") == "1800000000")
                    #expect(response.headers.first(name: "X-RateLimit-Cost") == (fail ? nil : "2.5"))
                    #expect(response.headers.first(name: "X-RateLimit-Window") == nil)
                    if fail { #expect(response.body.string?.contains("Invalid request") == true) }
                }
            }
        } catch {
            await manager.set(previousKeys)
            throw error
        }
        await manager.set(previousKeys)
    }

    @Test func monthlyHeaders() throws {
        for (usage, remaining) in [(25.5, "74.5"), (120, "0.0")] {
            let key = try #require(ApiKeyManager.KeyAndLimit.parseApiKeys("key;100;customer;\(usage);1800000000").first)
            #expect(key.quotaResetTimestamp == 1800000000)
            var headers = HTTPHeaders()
            key.applyHeaders(to: &headers)
            #expect(headers.first(name: "X-RateLimit-Limit") == "100")
            #expect(headers.first(name: "X-RateLimit-Remaining") == remaining)
            #expect(headers.first(name: "X-RateLimit-Reset") == "1800000000")
            #expect(headers.first(name: "X-RateLimit-Window") == nil)
        }
        for reset in ["", ";", ";invalid", ";0", ";-1"] {
            let key = try #require(ApiKeyManager.KeyAndLimit.parseApiKeys("key;100;customer;25.5\(reset)").first)
            var headers = HTTPHeaders()
            key.applyHeaders(to: &headers)
            #expect(headers.first(name: "X-RateLimit-Remaining") == "74.5")
            #expect(headers.first(name: "X-RateLimit-Reset") == nil)
        }
        for entry in ["key", "key;0;customer;10;1800000000"] {
            let key = try #require(ApiKeyManager.KeyAndLimit.parseApiKeys(entry).first)
            var headers = HTTPHeaders()
            key.applyHeaders(to: &headers)
            #expect(headers.isEmpty)
        }
    }

    @Test func forgivingCsvParsing() {
        let keys = ApiKeyManager.KeyAndLimit.parseApiKeys(" legacy , old;100;customer, new;100;customer;115.5, empty;100;;120, missing;100;customer;, invalid;100;customer;unknown, ;;;, , whitespace; 100 ; customer ; 120 \n")
        #expect(keys.count == 7)
        #expect(keys.first(where: { $0.key == "legacy" })?.limit == 0)
        #expect(keys.first(where: { $0.key == "old" })?.usageCurrentQuotaPeriod == 0)
        #expect(keys.first(where: { $0.key == "new" })?.usageCurrentQuotaPeriod == 115.5)
        #expect(keys.first(where: { $0.key == "empty" })?.id == nil)
        #expect(keys.first(where: { $0.key == "empty" })?.usageCurrentQuotaPeriod == 120)
        #expect(keys.first(where: { $0.key == "missing" })?.usageCurrentQuotaPeriod == 0)
        #expect(keys.first(where: { $0.key == "invalid" })?.usageCurrentQuotaPeriod == 0)
        #expect(keys.first(where: { $0.key == "whitespace" })?.limit == 100)
        #expect(keys.first(where: { $0.key == "whitespace" })?.id == "customer")
        #expect(keys.first(where: { $0.key == "whitespace" })?.usageCurrentQuotaPeriod == 120)
        #expect(ApiKeyManager.KeyAndLimit.parseApiKeys(";;;,, \n").isEmpty)
    }

    @Test func prefetchLookAheadResolution() {
        // Explicit override always wins regardless of backend or weight
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 1, hasRemoteData: true, override: 0) == 0)
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 500, hasRemoteData: false, override: 5) == 5)

        // Remote backends always default to 3
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 1, hasRemoteData: true, override: nil) == 3)
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 500, hasRemoteData: true, override: nil) == 3)

        // Local-only deployments prefetch low-weight queries and skip heavy multi-location ones
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 1, hasRemoteData: false, override: nil) == 3)
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 9.9, hasRemoteData: false, override: nil) == 3)
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 10, hasRemoteData: false, override: nil) == 0)
        #expect(OpenMeteo.prefetchLookAhead(forWeight: 500, hasRemoteData: false, override: nil) == 0)
    }

    @Test func withApiParameterPassesResolvedPrefetchLookAhead() async throws {
        struct RecordingResponder: ForecastapiResponder {
            let weight: Float
            let record: @Sendable (Int) -> Void

            func calculateQueryWeight() -> Float { weight }

            func response(format: ForecastResultFormatWithOptions?, concurrencySlot: Int?, prefetchLookAhead: Int, logger: Logger) async throws -> Response {
                record(prefetchLookAhead)
                return Response(status: .ok)
            }
        }

        try await withApp { app in
            for weight: Float in [2.5, 100.0] {
                let captured = Atomic<Int>(-1)
                let request = Request(application: app, method: .GET, url: "/v1/forecast",
                                      on: app.eventLoopGroup.next())
                _ = try await request.withApiParameter("api.") { _, _ in
                    RecordingResponder(weight: weight) { captured.store($0, ordering: .relaxed) }
                }
                #expect(captured.load(ordering: .relaxed) == OpenMeteo.prefetchLookAhead(forWeight: weight))
            }
        }
    }
}
