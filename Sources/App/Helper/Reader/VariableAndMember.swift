import OmFileIO

enum WeatherVariable: Hashable, Sendable, GenericVariableMixable {
    case surface(ForecastSurfaceVariable, previousDay: Int = 0)
    case pressure(ForecastPressureVariableType, hPa: Int, isSpread: Bool = false)
    case height(ForecastHeightVariableType, aboveGround: Int)
    // Model-only vertical fields must not become API parameters.
    case specificHumidity(hPa: Int)
    case pressureAtHeight(aboveGround: Int)
    case riverDischarge(member: Int)
    case daily(ForecastVariableDaily)
    case monthly(ForecastVariableMonthly)
    case weekly(ForecastVariableWeekly)
    /// ICON-EPS compatibility input, never accepted as a public parameter.
    case legacyShortwaveRadiation
    // Download-only fields are kept out of the public forecast parameters.
    case frozenPrecipitationPercent
    case temporaryGraupel
    case temporaryRain
    case temporarySnow
    // Preserve unknown directory names verbatim for listings and sync.
    case other(String)

    // Hash the discriminant and integer payloads. StringEnumHashable hashes the
    // compact Swift tags of the nested enums, without materializing rawValue.
    func hash(into hasher: inout Hasher) {
        switch self {
        case .surface(let field, let day):
            hasher.combine(UInt8(0))
            hasher.combine(field)
            hasher.combine(day)
        case .pressure(let field, let level, let spread):
            hasher.combine(UInt8(spread ? 1 : 2))
            hasher.combine(field)
            hasher.combine(level)
        case .height(let field, let level):
            hasher.combine(UInt8(3))
            hasher.combine(field)
            hasher.combine(level)
        case .riverDischarge(let member):
            hasher.combine(UInt8(4))
            hasher.combine(member)
        case .daily(let field):
            hasher.combine(UInt8(5))
            hasher.combine(field)
        case .monthly(let field):
            hasher.combine(UInt8(6))
            hasher.combine(field)
        case .weekly(let field):
            hasher.combine(UInt8(7))
            hasher.combine(field)
        case .legacyShortwaveRadiation:
            hasher.combine(UInt8(8))
        case .specificHumidity(let level):
            hasher.combine(UInt8(9))
            hasher.combine(level)
        case .pressureAtHeight(let level):
            hasher.combine(UInt8(10))
            hasher.combine(level)
        case .frozenPrecipitationPercent: hasher.combine(UInt8(11))
        case .temporaryGraupel: hasher.combine(UInt8(12))
        case .temporaryRain: hasher.combine(UInt8(13))
        case .temporarySnow: hasher.combine(UInt8(14))
        case .other(let name):
            hasher.combine(name)
        }
    }

    var rawValue: String {
        switch self {
        case .surface(let field, let day): return VariableAndPreviousDay(field, day).rawValue
        case .pressure(let field, let level, let spread):
            return VariableOrSpread(variable: ForecastPressureVariable(variable: field, level: level), isSpread: spread).rawValue
        case .height(let field, let level): return ForecastHeightVariable(variable: field, level: level).rawValue
        case .riverDischarge(let member): return member == 0 ? "river_discharge" : "river_discharge_member\(member.zeroPadded(len: 2))"
        case .daily(let field): return field.rawValue
        case .monthly(let field): return field.rawValue
        case .weekly(let field): return field.rawValue
        case .legacyShortwaveRadiation: return "legacy_shortwave_radiation"
        case .specificHumidity(let level): return "specific_humidity_\(level)hPa"
        case .pressureAtHeight(let level): return "pressure_\(level)m"
        case .frozenPrecipitationPercent: return "frozen_precipitation_percent"
        case .temporaryGraupel: return "tgrp"
        case .temporaryRain: return "tirf"
        case .temporarySnow: return "tsnowp"
        case .other(let name): return name
        }
    }

    /// Parse once when inventory entries arrive. Only canonical spellings may share a key.
    init?(rawValue name: String) {
        if let field = ForecastSurfaceVariable(rawValue: name) {
            self = .surface(field)
        } else if name == "frozen_precipitation_percent" {
            self = .frozenPrecipitationPercent
        } else if name == "tgrp" {
            self = .temporaryGraupel
        } else if name == "tirf" {
            self = .temporaryRain
        } else if name == "tsnowp" {
            self = .temporarySnow
        } else if name == "river_discharge" {
            self = .riverDischarge(member: 0)
        } else if name.hasPrefix("river_discharge_member"), let member = Int(name.dropFirst("river_discharge_member".count)), member > 0 {
            self = .riverDischarge(member: member)
        } else if let field = ForecastVariableDaily(rawValue: name) {
            self = .daily(field)
        } else if let field = ForecastVariableWeekly(rawValue: name) {
            self = .weekly(field)
        } else if let field = ForecastVariableMonthly(rawValue: name) {
            self = .monthly(field)
        } else if name.hasPrefix("specific_humidity_"), let (_, level) = name.splitVariableAndLevel(unit: "hPa") {
            self = .specificHumidity(hPa: level)
        } else if name.hasPrefix("pressure_"), let (_, level) = name.splitVariableAndLevel(unit: "m") {
            self = .pressureAtHeight(aboveGround: level)
        } else if let field = VariableAndPreviousDay(rawValue: name), field.previousDay > 0 {
            self = .surface(field.variable, previousDay: field.previousDay)
        } else if let field = VariableOrSpread<ForecastPressureVariable>(rawValue: name) {
            self = .pressure(field.variable.variable, hPa: field.variable.level, isSpread: field.isSpread)
        } else if let field = ForecastHeightVariable(rawValue: name) {
            self = .height(field.variable, aboveGround: field.level)
        } else {
            return nil
        }
        guard rawValue == name else { return nil }
    }

    init(directoryName: String) {
        self = Self(rawValue: directoryName) ?? .other(directoryName)
    }

    init(name: String, ensembleMember: Int, previousDay: Int) {
        self.init(directoryName: Self.directoryName(name: name, ensembleMember: ensembleMember, previousDay: previousDay))
    }

    static func directoryName(name: String, ensembleMember: Int, previousDay: Int) -> String {
        var directory = name
        if previousDay > 0 { directory += "_previous_day\(previousDay)" }
        if ensembleMember > 0 { directory += "_member\(ensembleMember.zeroPadded(len: 2))" }
        return directory
    }

    var directoryName: String { rawValue }

    func directory(ensembleMember: Int, previousDay: Int) -> Self {
        if ensembleMember <= 0 && previousDay <= 0 { return self }
        switch self {
        case .surface(let field, 0) where ensembleMember <= 0:
            return .surface(field, previousDay: previousDay)
        case .riverDischarge(0) where previousDay <= 0:
            return .riverDischarge(member: ensembleMember)
        default:
            return Self(name: rawValue, ensembleMember: ensembleMember, previousDay: previousDay)
        }
    }
}

struct VariableAndPreviousDay: RawRepresentableString {
    let variable: ForecastSurfaceVariable
    let previousDay: Int

    init(_ variable: ForecastSurfaceVariable, _ previousDay: Int) {
        self.variable = variable
        self.previousDay = previousDay
    }

    init?(rawValue: String) {
        if let marker = rawValue.rangeFast(of: "_previous_day") {
            guard let previousDay = Int(rawValue[marker.upperBound...]),
                let variable = ForecastSurfaceVariable(rawValue: String(rawValue[..<marker.lowerBound]))
            else {
                return nil
            }
            self.init(variable, previousDay)
            return
        }
        guard let variable = ForecastSurfaceVariable(rawValue: rawValue) else {
            return nil
        }
        self.init(variable, 0)
    }

    var rawValue: String {
        if previousDay == 0 {
            return variable.rawValue
        }
        return "\(variable.rawValue)_previous_day\(previousDay)"
    }

    init(from decoder: Decoder) throws {
        fatalError()
    }

    func encode(to encoder: Encoder) throws {
        var e = encoder.singleValueContainer()
        try e.encode(rawValue)
    }
}

extension VariableAndPreviousDay: Hashable, Equatable {}

extension VariableAndPreviousDay: GenericVariableMixable {
}
