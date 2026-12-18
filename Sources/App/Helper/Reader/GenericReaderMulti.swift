import Foundation

/// Combine multiple independent weather models, that may not have given forecast variable
struct GenericReaderMulti<Variable: GenericVariableMixable>: GenericReaderOptionalProtocol {
    typealias VariableOpt = Variable
    let reader: [any GenericReaderProtocol]

    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        for source in reader { source.visitGridPoints(visit) }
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

    public init(reader: [any GenericReaderProtocol]) {
        self.reader = reader
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.first?.getStatic(type: type)
    }

    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
        let name = variable.rawValue
        return PreparedRead.mix(reader, in: context, prefetchAll: false) {
            $0.getPrepared(mixed: name, time: time, in: context)
        }
    }
}

extension GenericReaderProtocol {
    func getPrepared(mixed: String, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
        guard let variable = MixingVar(rawValue: mixed) else { return nil }
        return getPrepared(variable: variable, time: time, in: context)
    }

    func get(mixed: String, time: TimerangeDtAndSettings) async throws -> DataAndUnit? {
        guard let variable = MixingVar(rawValue: mixed) else { return nil }
        return try await get(variable: variable, time: time)
    }
}

extension PreparedRead {
    /// Inputs are captured in descending priority. Only evaluate fallback models for gaps.
    static func mix<R>(_ readers: [R], in context: ReadBatch, prefetchAll: Bool, smooth: Bool = true, build: (R) -> PreparedRead?) -> PreparedRead? {
        var inputs = [PreparedRead]()
        inputs.reserveCapacity(readers.count)
        for reader in readers.reversed() {
            let input = inputs.isEmpty || prefetchAll ? build(reader) : context.fallback { build(reader) }
            if let input { inputs.append(input) }
        }
        guard let first = inputs.first else { return nil }
        if inputs.count == 1 { return first }
        return PreparedRead(time: first.time, members: first.memberCount) { read in
            var result = try await read(first)
            for input in inputs.dropFirst() {
                guard result.data.containsNaN() else { break }
                let lower = try await read(input)
                if smooth {
                    result = result.combined(withLowerPriority: lower)
                } else {
                    var data = result.data
                    data.integrateIfNaN(lower.data)
                    result = DataAndUnit(data, result.unit)
                }
            }
            return result
        }
    }
}

/// Combine multiple independent weather models, that may not have given forecast variable
struct GenericReaderMultiSameType<Variable: GenericVariableMixable>: GenericReaderOptionalProtocol {
    let reader: [any GenericReaderOptionalProtocol<Variable>]
    let prefetchAllReaders: Bool
    let smoothTransitions: Bool

    init(
        reader: [any GenericReaderOptionalProtocol<Variable>],
        prefetchAllReaders: Bool = false,
        smoothTransitions: Bool = true
    ) {
        self.reader = reader
        self.prefetchAllReaders = prefetchAllReaders
        self.smoothTransitions = smoothTransitions
    }

    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        for source in reader { source.visitGridPoints(visit) }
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

    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead? {
        PreparedRead.mix(reader, in: context, prefetchAll: prefetchAllReaders, smooth: smoothTransitions) {
            $0.getPrepared(variable: variable, time: time, in: context)
        }
    }
}
