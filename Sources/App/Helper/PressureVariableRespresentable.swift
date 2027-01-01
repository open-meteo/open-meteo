import Foundation
import OmFileFormat
import OmFileIO

/// Represent a variable combined with a pressure level and helps decoding it
protocol PressureVariableRespresentable: RawRepresentable
where RawValue == String, Variable.RawValue == String {
    associatedtype Variable: RawRepresentable

    var variable: Variable { get }
    var level: Int { get }

    init(variable: Variable, level: Int)
}

extension PressureVariableRespresentable {
    init?(rawValue: String) {
        guard let (name, level) = rawValue.splitVariableAndLevel(unit: "hPa"),
            let variable = Variable(rawValue: String(name))
        else {
            return nil
        }
        self.init(variable: variable, level: level)
    }

    var rawValue: String {
        return variable.rawValue.appendingLevel(level, unit: "hPa")
    }

    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let initialised = Self(rawValue: s) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription:
                        "Cannot initialize \(Self.self) from invalid String value \(s)",
                    underlyingError: nil
                )
            )
        }
        self = initialised
    }

    func encode(to encoder: Encoder) throws {
        var e = encoder.singleValueContainer()
        try e.encode(rawValue)
    }
}

/// Represent a variable combined with a pressure level and helps decoding it
protocol HeightVariableRespresentable: RawRepresentable
where RawValue == String, Variable.RawValue == String {
    associatedtype Variable: RawRepresentable

    var variable: Variable { get }
    var level: Int { get }
    
    static func valid(level: Int) -> Bool

    init(variable: Variable, level: Int)
}

extension HeightVariableRespresentable {
    static func valid(level: Int) -> Bool {
        return true
    }
    
    init?(rawValue: String) {
        guard let (name, level) = rawValue.splitVariableAndLevel(unit: "m"),
            Self.valid(level: level),
            let variable = Variable(rawValue: String(name))
        else {
            return nil
        }
        self.init(variable: variable, level: level)
    }

    var rawValue: String {
        return variable.rawValue.appendingLevel(level, unit: "m")
    }

    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let initialised = Self(rawValue: s) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription:
                        "Cannot initialize \(Self.self) from invalid String value \(s)",
                    underlyingError: nil
                )
            )
        }
        self = initialised
    }

    func encode(to encoder: Encoder) throws {
        var e = encoder.singleValueContainer()
        try e.encode(rawValue)
    }
}

/// `Hashable` types that are also `RawRepresentable` otherwise use the standard library defaults, which compare and hash
/// `rawValue` and therefore build a new string on every dictionary lookup. `rawValue` is a function of `variable` and `level`
/// only, so comparing those gives the same result.
extension PressureVariableRespresentable where Self: Hashable, Variable: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.level == rhs.level && lhs.variable == rhs.variable
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(variable)
        hasher.combine(level)
    }
}

extension HeightVariableRespresentable where Self: Hashable, Variable: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.level == rhs.level && lhs.variable == rhs.variable
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(variable)
        hasher.combine(level)
    }
}

extension String {
    /// Split a name like `temperature_850hPa` into `temperature` and `850`, working on UTF-8 bytes instead of Foundation string search.
    ///
    /// Accepts the same names as the previous `lastIndex(of: "_")` and `range(of: unit)` parser: the level is the text between the
    /// last `_` and the first occurrence of `unit` after it, parsed with `Int` (so an optional `+` or `-` sign is accepted), and any
    /// text after `unit` is ignored.
    func splitVariableAndLevel(unit: StaticString) -> (name: Substring, level: Int)? {
        let utf8 = self.utf8
        guard let separator = utf8.lastIndex(of: UInt8(ascii: "_")) else {
            return nil
        }
        let levelStart = utf8.index(after: separator)
        guard let unitRange = utf8[levelStart...].rangeFast(of: unit),
            let level = Int(self[levelStart..<unitRange.lowerBound])
        else {
            return nil
        }
        return (self[..<separator], level)
    }

    /// Returns `self` followed by `_`, the level and the unit, e.g. `temperature_850hPa`.
    fileprivate func appendingLevel(_ level: Int, unit: String) -> String {
        let levelString = String(level)
        var result = self
        result.reserveCapacity(utf8.count + 1 + levelString.utf8.count + unit.utf8.count)
        result.append("_")
        result.append(levelString)
        result.append(unit)
        return result
    }
}

protocol RawRepresentableString {
    init?(rawValue: String)
    var rawValue: String { get }
}

/// Enum with surface and pressure variable
enum SurfaceAndPressureVariable<Surface: Sendable, Pressure: Sendable>: Sendable
{
    case surface(Surface)
    case pressure(Pressure)
}

extension SurfaceAndPressureVariable: RawRepresentableString
where Pressure: RawRepresentableString, Surface: RawRepresentableString {
    init?(rawValue: String) {
        if let variable = Pressure(rawValue: rawValue) {
            self = .pressure(variable)
            return
        }
        if let variable = Surface(rawValue: rawValue) {
            self = .surface(variable)
            return
        }
        return nil
    }

    var rawValue: String {
        switch self {
        case .surface(let variable): return variable.rawValue
        case .pressure(let variable): return variable.rawValue
        }
    }
}

extension SurfaceAndPressureVariable: Hashable, Equatable
where Pressure: Hashable, Surface: Hashable {
}

extension SurfaceAndPressureVariable: GenericVariable, WeatherFieldProviding
where Surface: GenericVariable, Pressure: GenericVariable {
    static func fromWeather(_ key: WeatherVariable) -> Self? {
        switch key {
        case .pressure, .specificHumidity: return Pressure.fromWeather(key).map(Self.pressure)
        default: break
        }
        return Surface.fromWeather(key.surfaceKey).map(Self.surface)
    }

    var weatherField: WeatherField {
        switch self {
        case .surface(let surface):
            return surface.weatherField
        case .pressure(let pressure):
            return pressure.weatherField
        }
    }
}

extension SurfaceAndPressureVariable: GenericVariableMixable
where Surface: GenericVariableMixable, Pressure: GenericVariableMixable {
}

/// Enum with surface and pressure variable
enum SurfacePressureAndHeightVariable<
    Surface: Sendable,
    Pressure: Sendable,
    Height: Sendable
>: Sendable {
    case surface(Surface)
    case pressure(Pressure)
    case height(Height)
}

extension SurfacePressureAndHeightVariable: RawRepresentableString
where
    Pressure: RawRepresentableString, Surface: RawRepresentableString,
    Height: RawRepresentableString
{
    init?(rawValue: String) {
        if let variable = Pressure(rawValue: rawValue) {
            self = .pressure(variable)
            return
        }
        if let variable = Surface(rawValue: rawValue) {
            self = .surface(variable)
            return
        }
        if let variable = Height(rawValue: rawValue) {
            self = .height(variable)
            return
        }
        return nil
    }

    var rawValue: String {
        switch self {
        case .surface(let variable): return variable.rawValue
        case .pressure(let variable): return variable.rawValue
        case .height(let variable): return variable.rawValue
        }
    }
}

extension SurfacePressureAndHeightVariable: FlatBuffersVariable
where
    Pressure: FlatBuffersVariable, Surface: FlatBuffersVariable,
    Height: FlatBuffersVariable
{
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        switch self {
        case .surface(let surface):
            return surface.getFlatBuffersMeta()
        case .pressure(let pressure):
            return pressure.getFlatBuffersMeta()
        case .height(let height):
            return height.getFlatBuffersMeta()
        }
    }
}

extension SurfacePressureAndHeightVariable: Hashable, Equatable
where Pressure: Hashable, Surface: Hashable, Height: Hashable {
}

extension SurfacePressureAndHeightVariable: GenericVariable, WeatherFieldProviding
where
    Surface: GenericVariable, Pressure: GenericVariable, Height: GenericVariable
{
    static func fromWeather(_ key: WeatherVariable) -> Self? {
        switch key {
        case .pressure, .specificHumidity: return Pressure.fromWeather(key).map(Self.pressure)
        default: break
        }
        if let surface = Surface.fromWeather(key.surfaceKey) { return .surface(surface) }
        return Height.fromWeather(key.heightKey).map(Self.height)
    }

    var weatherField: WeatherField {
        switch self {
        case .surface(let surface):
            return surface.weatherField
        case .pressure(let pressure):
            return pressure.weatherField
        case .height(let height):
            return height.weatherField
        }
    }
}

extension SurfacePressureAndHeightVariable: GenericVariableMixable
where
    Surface: GenericVariableMixable, Pressure: GenericVariableMixable,
    Height: GenericVariableMixable
{
}

enum VariableOrDerived<
    Raw: RawRepresentableString & Sendable,
    Derived: RawRepresentableString & Sendable
>: RawRepresentableString, Sendable {
    case raw(Raw)
    case derived(Derived)

    init?(rawValue: String) {
        if let val = Derived(rawValue: rawValue) {
            self = .derived(val)
            return
        }
        if let val = Raw(rawValue: rawValue) {
            self = .raw(val)
            return
        }
        return nil
    }

    var rawValue: String {
        switch self {
        case .raw(let raw):
            return raw.rawValue
        case .derived(let derived):
            return derived.rawValue
        }
    }

    var name: String {
        switch self {
        case .raw(let variable): return variable.rawValue
        case .derived(let variable): return variable.rawValue
        }
    }
}

struct VariableOrSpread<Variable: RawRepresentableString & Sendable>:
    RawRepresentableString, Sendable
{
    let variable: Variable
    let isSpread: Bool

    init(variable: Variable, isSpread: Bool) {
        self.variable = variable
        self.isSpread = isSpread
    }

    init?(rawValue: String) {
        if rawValue.hasSuffix("_spread") {
            guard
                let variable = Variable(rawValue: String(rawValue.dropLast(7)))
            else {
                return nil
            }
            self.variable = variable
            self.isSpread = true
            return
        }
        guard let variable = Variable(rawValue: rawValue) else {
            return nil
        }
        self.variable = variable
        self.isSpread = false
    }

    var rawValue: String {
        return isSpread ? "\(variable.rawValue)_spread" : variable.rawValue
    }

    var name: String {
        return rawValue
    }

}

extension VariableOrSpread: GenericVariable, WeatherFieldProviding where Variable: GenericVariable {
    static func fromWeather(_ key: WeatherVariable) -> Self? {
        let base = key.spreadBase
        guard let variable = Variable.fromWeather(base ?? key) else { return nil }
        return Self(variable: variable, isSpread: base != nil)
    }

    var weatherField: WeatherField {
        variable.weatherField.ensemble(isSpread: isSpread)
    }
}

extension VariableOrSpread: FlatBuffersVariable
where Variable: FlatBuffersVariable {
    func getFlatBuffersMeta() -> FlatBufferVariableMeta {
        let f = variable.getFlatBuffersMeta()
        return FlatBufferVariableMeta(
            variable: f.variable,
            aggregation: isSpread ? .spread : f.aggregation,
            probability: f.probability,
            altitude: f.altitude,
            pressureLevel: f.pressureLevel,
            depth: f.depth,
            depthTo: f.depthTo,
            previousDay: f.previousDay
        )
    }

}

extension VariableOrSpread: GenericVariableMixable
where Variable: GenericVariableMixable {

}

extension VariableOrSpread: Hashable, Equatable where Variable: Hashable {
}
