import Foundation

/// CMIP6 exposes daily fields through two stages of bias correction.
struct Cmip6DailyReader: GenericReaderOptionalProtocol {
    let reader: any GenericReaderProtocol

    var modelLat: Float { reader.modelLat }
    var modelLon: Float { reader.modelLon }
    var targetElevation: Float { reader.targetElevation }
    var modelDtSeconds: Int { reader.modelDtSeconds }
    var modelElevation: ElevationOrSea { reader.modelElevation }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.getStatic(type: type)
    }

    func releaseCache() {
        reader.releaseCache()
    }

    func prefetchData(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws -> Bool {
        try await reader.prefetchData(mixed: .daily(variable), time: time)
    }

    func get(variable: ForecastVariableDaily, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        try await reader.get(mixed: .daily(variable), time: time)
    }
}

/// Resolve dependencies independently for each source.
extension GenericReaderProtocol {
    func get(mixed: String, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let variable = MixingVar(rawValue: mixed) else { return nil }
        return try await get(variable: variable, time: time)
    }

    func get(mixed: WeatherVariable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let v = resolve(mixed) else {
            return nil
        }
        return try await self.get(variable: v, time: time)
    }

    func prefetchData(mixed: WeatherVariable, time: TimerangeDtAndSettings) async throws -> Bool {
        guard let v = resolve(mixed) else {
            return false
        }
        try await self.prefetchData(variable: v, time: time)
        return true
    }
}

/// Combine multiple independent weather models, that may not have given forecast variable
struct GenericReaderMultiSameType<Variable: GenericVariableMixable>: GenericReaderOptionalProtocol {
    /// Highest priority first, followed by fallback readers.
    let readersHighestFirst: [any GenericReaderOptionalProtocol<Variable>]
    let prefetchAllReaders: Bool
    let smoothTransitions: Bool

    init(
        readersHighestFirst: [any GenericReaderOptionalProtocol<Variable>],
        prefetchAllReaders: Bool = false,
        smoothTransitions: Bool = true
    ) {
        self.readersHighestFirst = readersHighestFirst
        self.prefetchAllReaders = prefetchAllReaders
        self.smoothTransitions = smoothTransitions
    }

    var modelLat: Float {
        readersHighestFirst.first?.modelLat ?? .nan
    }
    var modelLon: Float {
        readersHighestFirst.first?.modelLon ?? .nan
    }
    var targetElevation: Float {
        readersHighestFirst.first?.targetElevation ?? .nan
    }
    var modelDtSeconds: Int {
        readersHighestFirst.first?.modelDtSeconds ?? 3600
    }
    var modelElevation: ElevationOrSea {
        readersHighestFirst.first?.modelElevation ?? .noData
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await readersHighestFirst.first?.getStatic(type: type)
    }

    func releaseCache() {
        for reader in readersHighestFirst.reversed() {
            reader.releaseCache()
        }
    }

    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws -> Bool {
        var prefetched = false
        for reader in readersHighestFirst {
            let accepted = try await reader.prefetchData(variable: variable, time: time)
            prefetched = prefetched || accepted
            if accepted && !prefetchAllReaders {
                break
            }
        }
        return prefetched
    }

    func prefetchData(variables: [Variable], time: TimerangeDtAndSettings) async throws {
        for variable in variables {
            let _ = try await prefetchData(variable: variable, time: time)
        }
    }

    func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        var result: DataAndUnit?
        for r in readersHighestFirst {
            guard let d = try await r.get(variable: variable, time: time) else {
                continue
            }
            if !smoothTransitions, let preferred = result {
                var data = preferred.data
                data.integrateIfNaN(d.data)
                result = DataAndUnit(data, preferred.unit)
            } else {
                result = result?.combined(withLowerPriority: d) ?? d
            }
            if result?.data.containsNaN() == false {
                break
            }
        }
        return result
    }
}
