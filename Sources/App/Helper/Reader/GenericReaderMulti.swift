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
    let reader: [any GenericReaderOptionalProtocol<Variable>]
    let prefetchAllReaders: Bool
    let smoothTransitions: Bool
    /// Readers whose domain stores time series, highest priority first. Nil if every reader stores data.
    private let readersWithStoredData: [any GenericReaderOptionalProtocol<Variable>]?

    init(
        reader: [any GenericReaderOptionalProtocol<Variable>],
        prefetchAllReaders: Bool = false,
        smoothTransitions: Bool = true
    ) {
        self.reader = reader
        self.prefetchAllReaders = prefetchAllReaders
        self.smoothTransitions = smoothTransitions
        let withData = reader.reversed().filter { $0.hasStoredData }
        self.readersWithStoredData = withData.count < reader.count && !withData.isEmpty ? withData : nil
    }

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

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.last?.getStatic(type: type)
    }

    func releaseCache() {
        for reader in reader {
            reader.releaseCache()
        }
    }

    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws -> Bool {
        var prefetched = false
        for reader in reader.reversed() {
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
        // Domains without time series contribute nil or only missing values, which do not change the combined result.
        // Seamless models often list several of them. If no reader with data returns anything, read all of them:
        // the result then keeps the unit of the highest priority reader as before.
        if let readersWithStoredData, variable.requiresStoredData,
           let result = try await get(variable: variable, time: time, readers: readersWithStoredData) {
            return result
        }
        return try await get(variable: variable, time: time, readers: reader.reversed())
    }

    /// Combine readers in the given order, highest priority first
    private func get<Readers: Sequence<any GenericReaderOptionalProtocol<Variable>>>(variable: Variable, time: TimerangeDtAndSettings, readers: Readers) async throws -> DataAndUnit? {
        // Last reader return highest resolution data. therefore reverse iteration
        // Integrate now lower resolution models
        var result: DataAndUnit?
        for r in readers {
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

/// Reader of a domain whose local directory stores no time series. It forwards every call and only sets `hasStoredData` to false,
/// so `GenericReaderMultiSameType` can skip it for variables that `requiresStoredData`.
struct ReaderWithoutStoredData<VariableOpt: GenericVariableMixable>: GenericReaderOptionalProtocol {
    let reader: any GenericReaderOptionalProtocol<VariableOpt>

    var hasStoredData: Bool { false }

    var modelLat: Float { reader.modelLat }
    var modelLon: Float { reader.modelLon }
    var modelElevation: ElevationOrSea { reader.modelElevation }
    var targetElevation: Float { reader.targetElevation }
    var modelDtSeconds: Int { reader.modelDtSeconds }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.getStatic(type: type)
    }

    func get(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        try await reader.get(variable: variable, time: time)
    }

    func prefetchData(variable: VariableOpt, time: TimerangeDtAndSettings) async throws -> Bool {
        try await reader.prefetchData(variable: variable, time: time)
    }

    func releaseCache() {
        reader.releaseCache()
    }
}
