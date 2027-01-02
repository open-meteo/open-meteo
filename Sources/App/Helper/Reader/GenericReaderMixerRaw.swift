import Foundation

protocol GenericVariableMixable: RawRepresentableString {
}

/// Mix differnet domains together, that offer the same or similar variable set
protocol GenericReaderMixerRaw: GenericReaderProtocol {
    associatedtype Reader: GenericReaderProtocol

    var reader: [Reader] { get }
    init(reader: [Reader])
}

struct GenericReaderMixerSameVariableType<Reader: GenericReaderProtocol>: GenericReaderMixerRaw, GenericReaderProtocol {
    typealias MixingVar = Reader.MixingVar

    let reader: [Reader]
}

/// Mixes raw readers with different explicit variable schemas by their common raw names.
struct GenericReaderMixerByVariableName<Variable: GenericVariable>: GenericReaderProtocol {
    typealias MixingVar = Variable

    /// Lowest to highest priority.
    let reader: [any GenericReaderProtocol]

    var modelLat: Float { reader.last?.modelLat ?? .nan }
    var modelLon: Float { reader.last?.modelLon ?? .nan }
    var modelElevation: ElevationOrSea { reader.last?.modelElevation ?? .noData }
    var targetElevation: Float { reader.last?.targetElevation ?? .nan }
    var modelDtSeconds: Int { reader.last?.modelDtSeconds ?? 3600 }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        try await reader.last?.getStatic(type: type)
    }

    func releaseCache() {
        for reader in reader {
            reader.releaseCache()
        }
    }

    func prefetchData(variable: Variable, time: TimerangeDtAndSettings) async throws {
        for reader in reader {
            _ = try await reader.prefetchData(mixed: variable.rawValue, time: time)
        }
    }

    func get(variable: Variable, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        var result: DataAndUnit?
        for reader in reader.reversed() {
            guard let value = try await reader.get(mixed: variable.rawValue, time: time) else {
                continue
            }
            result = result?.combined(withLowerPriority: value) ?? value
            if result?.data.containsNaN() == false {
                break
            }
        }
        return result ?? DataAndUnit(Array(repeating: .nan, count: time.time.count), variable.unit)
    }
}

extension GenericReaderMixerRaw {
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

    func releaseCache() {
        for reader in reader {
            reader.releaseCache()
        }
    }

    func prefetchData(variable: Reader.MixingVar, time: TimerangeDtAndSettings) async throws {
        for reader in reader {
            try await reader.prefetchData(variable: variable, time: time)
        }
    }

    func prefetchData(variables: [Reader.MixingVar], time: TimerangeDtAndSettings) async throws {
        for variable in variables {
            try await prefetchData(variable: variable, time: time)
        }
    }

    func getStatic(type: ReaderStaticVariable) async throws -> Float? {
        return try await reader.last?.getStatic(type: type)
    }

    func get(variable: Reader.MixingVar, time: TimerangeDtAndSettings) async throws -> DataAndUnit {
        // Last reader return highest resolution data. therefore reverse iteration
        // Integrate now lower resolution models
        var result: DataAndUnit?
        // default case, just place new data in 1:1
        for r in reader.reversed() {
            let d = try await r.get(variable: variable, time: time)
            result = result?.combined(withLowerPriority: d) ?? d
            if result?.data.containsNaN() == false {
                break
            }
        }
        guard let result else {
            fatalError("Expected data in mixer for variable \(variable)")
        }
        return result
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
            data.integrateIfNaNSmooth(other.data, isDirection: unit == .degreeDirection)
        }
        return DataAndUnit(data, unit)
    }
}

extension Array where Element == Float {
    /// Integrate another array if the current array has NaN values and smooth over 3 timesteps.
    /// Directions in degrees are smoothed along the shorter arc, so 350° and 10° blend through 0° instead of 180°.
    mutating func integrateIfNaNSmooth(_ other: [Float], isDirection: Bool = false) {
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
            var a = other[x]
            var b = self[x]
            if isDirection && abs(a - b) > 180 {
                if a < b {
                    a += 360
                } else {
                    b += 360
                }
            }
            let blended = (a * (Float(width + 1 - stepsSinceNaN)) + b * Float(stepsSinceNaN)) / Float(width+1)
            self[x] = isDirection ? blended.truncatingRemainder(dividingBy: 360) : blended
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
