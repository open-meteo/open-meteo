import Foundation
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

/// Combines two explicit variable schemas without claiming that either source stores the other's fields.
enum VariableSchemaUnion<Primary: Sendable, Supplemental: Sendable>: Sendable {
    case primary(Primary)
    case supplemental(Supplemental)
}

extension VariableSchemaUnion: RawRepresentableString
where Primary: RawRepresentableString, Supplemental: RawRepresentableString {
    init?(rawValue: String) {
        if let primary = Primary(rawValue: rawValue) {
            self = .primary(primary)
            return
        }
        if let supplemental = Supplemental(rawValue: rawValue) {
            self = .supplemental(supplemental)
            return
        }
        return nil
    }

    var rawValue: String {
        switch self {
        case .primary(let variable): return variable.rawValue
        case .supplemental(let variable): return variable.rawValue
        }
    }
}

extension VariableSchemaUnion: Hashable, Equatable
where Primary: Hashable, Supplemental: Hashable {}

extension VariableSchemaUnion: GenericVariable
where Primary: GenericVariable, Supplemental: GenericVariable {
    private var variable: any GenericVariable {
        switch self {
        case .primary(let variable): return variable
        case .supplemental(let variable): return variable
        }
    }

    var storePreviousForecast: Bool { variable.storePreviousForecast }
    var omFileName: (file: String, level: Int) { variable.omFileName }
    var scalefactor: Float { variable.scalefactor }
    var interpolation: ReaderInterpolation { variable.interpolation }
    var unit: SiUnit { variable.unit }
    var isElevationCorrectable: Bool { variable.isElevationCorrectable }
}

extension VariableSchemaUnion: GenericVariableMixable
where Primary: GenericVariableMixable, Supplemental: GenericVariableMixable {}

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

extension SurfaceAndPressureVariable: GenericVariable
where Surface: GenericVariable, Pressure: GenericVariable {
    var asGenericVariable: any GenericVariable {
        switch self {
        case .surface(let surface):
            return surface
        case .pressure(let pressure):
            return pressure
        }
    }

    var storePreviousForecast: Bool {
        asGenericVariable.storePreviousForecast
    }

    var omFileName: (file: String, level: Int) {
        asGenericVariable.omFileName
    }

    var scalefactor: Float {
        asGenericVariable.scalefactor
    }

    var interpolation: ReaderInterpolation {
        asGenericVariable.interpolation
    }

    var unit: SiUnit {
        asGenericVariable.unit
    }

    var isElevationCorrectable: Bool {
        asGenericVariable.isElevationCorrectable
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

extension SurfacePressureAndHeightVariable: GenericVariable
where
    Surface: GenericVariable, Pressure: GenericVariable, Height: GenericVariable
{
    var asGenericVariable: any GenericVariable {
        switch self {
        case .surface(let surface):
            return surface
        case .pressure(let pressure):
            return pressure
        case .height(let height):
            return height
        }
    }

    var storePreviousForecast: Bool {
        asGenericVariable.storePreviousForecast
    }

    var omFileName: (file: String, level: Int) {
        asGenericVariable.omFileName
    }

    var scalefactor: Float {
        asGenericVariable.scalefactor
    }

    var interpolation: ReaderInterpolation {
        asGenericVariable.interpolation
    }

    var unit: SiUnit {
        asGenericVariable.unit
    }

    var isElevationCorrectable: Bool {
        asGenericVariable.isElevationCorrectable
    }
}

extension SurfacePressureAndHeightVariable: GenericVariableMixable
where
    Surface: GenericVariableMixable, Pressure: GenericVariableMixable,
    Height: GenericVariableMixable
{
    var requiresStoredData: Bool {
        switch self {
        case .surface(let variable): return variable.requiresStoredData
        case .pressure(let variable): return variable.requiresStoredData
        case .height(let variable): return variable.requiresStoredData
        }
    }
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

extension VariableOrSpread: GenericVariable where Variable: GenericVariable {
    var omFileName: (file: String, level: Int) {
        return (
            isSpread
                ? "\(variable.omFileName.file)_spread"
                : variable.omFileName.file, variable.omFileName.level
        )
    }

    var scalefactor: Float {
        return variable.scalefactor
    }

    var interpolation: ReaderInterpolation {
        return variable.interpolation
    }

    var unit: SiUnit {
        return isSpread && variable.unit == .celsius ? .kelvin : variable.unit
    }

    var isElevationCorrectable: Bool {
        return false
    }

    var storePreviousForecast: Bool {
        // Also store previous forecast for spread variables
        return variable.storePreviousForecast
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
    var requiresStoredData: Bool {
        variable.requiresStoredData
    }
}

extension GenericVariable {
    var asSpreadVariable: VariableOrSpread<Self> {
        return VariableOrSpread(variable: self, isSpread: true)
    }

    var asSpreadVariableGeneric: some GenericVariable {
        return VariableOrSpread(variable: self, isSpread: true)
    }
}

extension VariableOrSpread: Hashable, Equatable where Variable: Hashable {
}
