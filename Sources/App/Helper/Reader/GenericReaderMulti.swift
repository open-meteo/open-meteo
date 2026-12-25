import Foundation

/// Combine multiple independent weather models, that may not have given forecast variable
struct GenericReaderMulti<Variable: GenericVariableMixable>: GenericReaderOptionalProtocol {
    typealias VariableOpt = Variable
    let reader: [any GenericReaderProtocol]

    var modelLat: Float {
        reader.last?.modelLat ?? .nan
    }
    var modelLon: Float {
        reader.last?.modelLon ?? .nan
    }
    var targetElevation: Float {
        reader.last?.targetElevation ?? .nan
    }
    var modelDtSeconds: Int {
        reader.last?.modelDtSeconds ?? 3600
    }
    var modelElevation: ElevationOrSea {
        reader.last?.modelElevation ?? .noData
    }

    public init(reader: [any GenericReaderProtocol]) {
        self.reader = reader
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.first?.getStatic(type: type)
    }

    func releaseCache() {
        for reader in reader {
            reader.releaseCache()
        }
    }

    func prefetchData(variables: [Variable], time: TimerangeDtAndSettings) async throws {
        for variable in variables {
            let _ = try await prefetchData(variable: variable, time: time)
        }
    }

    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws -> Bool {
        for reader in reader.reversed() {
            if try await reader.prefetchData(mixed: variable.rawValue, time: time) {
                return true
            }
        }
        return false
    }

    func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        // Last reader return highest resolution data. therefore reverse iteration
        // Integrate now lower resolution models
        var result: DataAndUnit?
        for r in reader.reversed() {
            guard let d = try await r.get(mixed: variable.rawValue, time: time) else {
                continue
            }
            result = result?.combined(withLowerPriority: d) ?? d
            if result?.data.containsNaN() == false {
                break
            }
        }
        return result
    }
}

/// Conditional conformace just use RawValue (String) to resolve `ForecastVariable` to a specific type
extension GenericReaderProtocol {
    func get(mixed: String, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let v = MixingVar(rawValue: mixed) else {
            return nil
        }
        return try await self.get(variable: v, time: time)
    }

    func prefetchData(mixed: String, time: TimerangeDtAndSettings) async throws -> Bool {
        guard let v = MixingVar(rawValue: mixed) else {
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
