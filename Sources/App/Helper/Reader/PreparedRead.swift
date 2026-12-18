import OmFileIO

/// A location owns its graph. The outermost evaluation produces every member in order.
/// Intermediate nodes operate on one time series at a time, keeping temporary arrays local
/// and allowing fallback models to be skipped independently for each member.
struct PreparedRead {
    private let evaluate: (Evaluation) async throws -> DataAndUnit
    let memberCount: Int
    let time: TimerangeDt

    struct Evaluation {
        fileprivate let member: Int

        func callAsFunction(_ input: PreparedRead) async throws -> DataAndUnit {
            try await input.evaluate(self)
        }

        func callAsFunction(_ result: ProcessedData, time: TimerangeDt) throws -> DataAndUnit {
            if result.nMembers == 1 && time == result.time {
                return DataAndUnit(result.data, result.unit)
            }
            return try DataAndUnit(Array(result.series(location: 0, member: member, time: time)), result.unit)
        }

        func callAsFunction(_ input: PreparedRead?) async throws -> DataAndUnit? {
            try await input?.evaluate(self)
        }
    }

    init(time: TimerangeDt, _ evaluate: @escaping () async throws -> DataAndUnit) {
        self.time = time
        memberCount = 1
        self.evaluate = { _ in try await evaluate() }
    }

    init(time: TimerangeDt, members: Int, _ evaluate: @escaping (Evaluation) async throws -> DataAndUnit) {
        self.time = time
        memberCount = members
        self.evaluate = evaluate
    }

    static func source(time: TimerangeDt, members: Int, _ read: @escaping (Int) async throws -> DataAndUnit) -> Self {
        Self(time: time, members: members) { try await read($0.member) }
    }

    func get(grid: ProcessedData.Grid? = nil) async throws -> ProcessedData {
        if memberCount == 1 {
            let value = try await getSingle()
            return try ProcessedData(data: value.data, nLocations: 1, nMembers: 1, time: time, unit: value.unit, grid: grid)
        }
        return try await Self.collect(CollectionOfOne(self), grid: grid)
    }

    fileprivate static func collect(_ inputs: some Collection<PreparedRead>, grid: ProcessedData.Grid?) async throws -> ProcessedData {
        guard let first = inputs.first, first.memberCount > 0, first.time.count >= 0,
              first.memberCount <= Int.max / inputs.count,
              first.time.count <= Int.max / MemoryLayout<Float>.stride / inputs.count / first.memberCount else {
            throw ForecastApiError.generic(message: "Invalid processed dimensions")
        }
        var data = [Float]()
        data.reserveCapacity(inputs.count * first.memberCount * first.time.count)
        var unit: SiUnit?
        for input in inputs {
            try Task.checkCancellation()
            guard input.memberCount == first.memberCount, input.time == first.time else {
                throw ForecastApiError.generic(message: "Incompatible location dimensions")
            }
            for member in 0..<input.memberCount {
                let series = try await input.evaluate(.init(member: member))
                guard series.data.count == first.time.count, unit == nil || unit == series.unit else {
                    throw ForecastApiError.generic(message: "Incompatible series length or unit")
                }
                unit = series.unit
                data.append(contentsOf: series.data)
            }
        }
        return try ProcessedData(data: data, nLocations: inputs.count, nMembers: first.memberCount, time: first.time, unit: unit ?? .undefined, grid: grid)
    }

    /// Single-series callers outside the API, including deterministic climate calculations.
    func getSingle() async throws -> DataAndUnit {
        guard memberCount == 1 else { throw ForecastApiError.generic(message: "Expected a single series") }
        return try await evaluate(.init(member: 0))
    }

    func map(time: TimerangeDt, _ transform: @escaping (DataAndUnit) -> DataAndUnit) -> PreparedRead {
        PreparedRead(time: time, members: memberCount) { read in try await transform(read(self)) }
    }
}

/// One output column across the locations in a response window. Only the response task
/// owns this group. Native work runs on the shared bounded scheduler.
final class PreparedLocations {
    private var inputs = [PreparedRead]()
    private var result: ProcessedData?
    private var points = [ProcessedData.GridPoint]()

    @discardableResult
    func append(_ input: PreparedRead, point: ProcessedData.GridPoint? = nil) -> Int {
        if let point { points.append(point) }
        inputs.append(input)
        return inputs.count - 1
    }

    func get() async throws -> ProcessedData {
        if let result { return result }
        let grid = points.count == inputs.count ? ProcessedData.Grid(points: points) : nil
        let data = inputs.count == 1 ? try await inputs[0].get(grid: grid) : try await PreparedRead.collect(inputs, grid: grid)
        points.removeAll()
        result = data
        inputs.removeAll()
        return data
    }
}
