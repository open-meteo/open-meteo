import OmFileIO

/// Created once per response, prepared on the request task, then transferred to one
/// writer. Vapor requires a Sendable stream closure. No two tasks access these slots
/// concurrently. Workers only receive immutable native read jobs.
final class ForecastStream<Model: ForecastModel>: @unchecked Sendable {
    typealias Request = ForecastapiResult<Model>
    private let limiter = LimitedConcurrencyExecutor(maxConcurrency: 8)
    private let request: Request
    private let width: Int
    let sections: [ForecastSection]
    private let separatePasses: Bool
    private var next = 0
    private var plans: [[Model.Output]?]

    var results: [Request.PerLocation] { request.results }
    var timeformat: Timeformat { request.timeformat }
    var variables: Request.RequestVariables { request.variables }

    init(request: Request, lookAhead: Int, sectionMajor: Bool) async throws {
        guard lookAhead >= 0 else { throw ForecastApiError.generic(message: "Negative location look-ahead") }
        self.request = request
        self.width = min(max(1, lookAhead), request.results.count)
        sections = sectionMajor ? request.variables.sections : []
        // Preserve section order while bounding live graphs for large CSV and XLSX exports.
        separatePasses = request.results.count > width && sections.count > 1
        self.plans = .init(repeating: nil, count: width)
        // Open the first window before starting the HTTP stream so errors can still be reported.
        if lookAhead > 0 { try await prepareWindow(section: sections.first) }
    }

    private func prepareWindow(section: ForecastSection?) async throws {
        let end = next + min(width, results.count - next)
        guard next < end else { return }
        let batch = ReadBatch(limiter: limiter, multipleLocations: end - next > 1)
        let fields: Request.RequestVariables
        if separatePasses {
            guard let section else { throw ForecastApiError.generic(message: "Missing output section") }
            fields = variables.selecting(section)
        } else {
            fields = variables
        }
        for index in next..<end {
            try Task.checkCancellation()
            plans[index % width] = try await results[index].results.asyncMap { model in
                try await model.prepare(variables: fields, in: batch)
            }
        }
        try await batch.prepare()
        next = end
    }

    /// Small section-oriented exports can revisit the same prepared window.
    func location(at index: Int, section: ForecastSection? = nil) async throws -> Request.PreparedLocation {
        guard results.indices.contains(index) else { throw ForecastApiError.noDataAvailableForThisLocation }
        if index == next { try await prepareWindow(section: section) }
        guard index < next, index >= next - width, let models = plans[index % width] else {
            throw ForecastApiError.generic(message: "Location is outside the prepared window")
        }
        let location = results[index]
        return .init(timezone: location.timezone, locationId: location.locationId, results: models)
    }

    func release(_ index: Int, section: ForecastSection? = nil) {
        let lastSection = section == sections.last
        guard results.indices.contains(index), lastSection || separatePasses else { return }
        let slot = index % width
        plans[slot]?.forEach { $0.releaseCache() }
        plans[slot] = nil
        if separatePasses && index + 1 == results.count && !lastSection {
            next = 0
        }
    }
}
