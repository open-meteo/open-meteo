import Foundation

protocol GenericVariableMixable: RawRepresentableString {
}

/// Mix differnet domains together, that offer the same or similar variable set
protocol WindowSensitiveReader {}

protocol GenericReaderMixerRaw: GenericReaderProtocol, WindowSensitiveReader {
    associatedtype Reader: GenericReaderProtocol

    var reader: [Reader] { get }
    init(reader: [Reader])
}

struct GenericReaderMixerSameVariableType<Reader: GenericReaderProtocol>: GenericReaderMixerRaw, GenericReaderProtocol {
    typealias MixingVar = Reader.MixingVar

    let reader: [Reader]
}

/// Mixes raw readers with different explicit variable schemas by their common raw names.
struct GenericReaderMixerByVariableName<Variable: GenericVariable>: GenericReaderProtocol, WindowSensitiveReader {
    typealias MixingVar = Variable

    /// Lowest to highest priority.
    let reader: [any GenericReaderProtocol]

    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        for source in reader { source.visitGridPoints(visit) }
    }

    var modelLat: Float { reader.last?.modelLat ?? .nan }
    var modelLon: Float { reader.last?.modelLon ?? .nan }
    var modelElevation: ElevationOrSea { reader.last?.modelElevation ?? .noData }
    var targetElevation: Float { reader.last?.targetElevation ?? .nan }
    var modelDtSeconds: Int { reader.last?.modelDtSeconds ?? 3600 }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.last?.getStatic(type: type)
    }

    func getPrepared(variable: Variable, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        let name = variable.rawValue
        return PreparedRead.mix(reader, in: context, prefetchAll: true) {
            $0.getPrepared(mixed: name, time: time, in: context)
        } ?? PreparedRead(time: time.time, members: time.ensemble.count) { _ in DataAndUnit(Array(repeating: .nan, count: time.time.count), variable.unit) }
    }
}

extension GenericReaderMixerRaw {
    func visitGridPoints(_ visit: (OmFileSplitter, Int) -> Void) {
        for source in reader { source.visitGridPoints(visit) }
    }

    var modelLat: Float {
        reader.last?.modelLat ?? .nan
    }
    var modelLon: Float {
        reader.last?.modelLon ?? .nan
    }
    var modelElevation: ElevationOrSea {
        reader.last?.modelElevation ?? .noData
    }
    var targetElevation: Float {
        reader.last?.targetElevation ?? .nan
    }
    var modelDtSeconds: Int {
        reader.last?.modelDtSeconds ?? 3600
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.last?.getStatic(type: type)
    }

    func getPrepared(variable: Reader.MixingVar, time: TimerangeDtAndSettings, in context: ReadBatch) -> PreparedRead {
        PreparedRead.mix(reader, in: context, prefetchAll: true) {
            $0.getPrepared(variable: variable, time: time, in: context)
        } ?? PreparedRead(time: time.time) { throw ForecastApiError.generic(message: "Empty raw model mixer") }
    }
}

extension VariableOrDerived: GenericVariableMixable where Raw: GenericVariableMixable, Derived: GenericVariableMixable {
}

extension DataAndUnit {
    /// Combines this higher-priority result with lower-priority data where needed.
    func combined(withLowerPriority other: DataAndUnit) -> DataAndUnit {
        var data = self.data
        if [.wmoCode, .dimensionless].contains(unit) {
            data.integrateIfNaN(other.data)
        } else {
            data.integrateIfNaNSmooth(other.data)
        }
        return DataAndUnit(data, unit)
    }
}

extension Array where Element == Float {
    // Integrate another array if the current array has NaN values and smooth over 3 timesteps
    mutating func integrateIfNaNSmooth(_ other: [Float]) {
        assert(self.count == other.count)
        let width = 3
        var stepsSinceNaN: Int = width
        for x in other.indices.reversed() {
            stepsSinceNaN += 1
            if other[x].isNaN {
                continue
            }
            if self[x].isNaN {
                stepsSinceNaN = 0
                self[x] = other[x]
                continue
            }
            if stepsSinceNaN > width {
                continue
            }
            self[x] = (other[x] * (Float(width + 1 - stepsSinceNaN)) + self[x] * Float(stepsSinceNaN)) / Float(width+1)
        }
    }
    mutating func integrateIfNaN(_ other: [Float]) {
        assert(self.count == other.count)
        for x in other.indices {
            if other[x].isNaN || !self[x].isNaN {
                continue
            }
            self[x] = other[x]
        }
    }
    mutating func integrateIfNaNDeltaCoded(_ other: [Float]) {
        assert(self.count == other.count)
        for x in other.indices {
            if other[x].isNaN || !self[x].isNaN {
                continue
            }
            if x > 0 {
                self[x] = other[x - 1] - other[x]
            } else {
                self[x] = other[x]
            }
        }
    }
}
