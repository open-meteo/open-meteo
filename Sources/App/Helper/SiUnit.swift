import Foundation
import enum OpenMeteoSdk.openmeteo_sdk_Unit

typealias SiUnit = openmeteo_sdk_Unit

enum TemperatureUnit: String, StringEnumHashable, Codable {
    case celsius
    case fahrenheit
}

enum WindspeedUnit: String, StringEnumHashable, Codable {
    case kmh
    case mph
    case kn
    case ms
}

enum PrecipitationUnit: String, StringEnumHashable, Codable {
    case mm
    case inch
}

enum LengthUnit: String, StringEnumHashable, Codable {
    case metric
    case imperial
}

/// Resolve aliases and defaults once. Only these choices travel with a prepared model.
struct ApiUnits {
    let temperature: TemperatureUnit
    let wind: WindspeedUnit
    let precipitation: PrecipitationUnit

    init(_ params: ApiQueryParameter) {
        temperature = params.temperature_unit ?? .celsius
        wind = params.windspeed_unit ?? params.wind_speed_unit ?? .kmh
        precipitation = params.precipitation_unit ?? (params.length_unit == .imperial ? .inch : .mm)
    }

    func conversion(from unit: SiUnit) -> UnitConversion {
        switch unit {
        case .celsius where temperature == .fahrenheit: return .fahrenheit
        case .metrePerSecond:
            switch wind {
            case .kmh: return .kilometresPerHour
            case .mph: return .milesPerHour
            case .kn: return .knots
            case .ms: return .unchanged(unit)
            }
        case .millimetre where precipitation == .inch: return .millimetresToInches
        case .centimetre where precipitation == .inch: return .centimetresToInches
        case .metre where precipitation == .inch: return .feet
        default: return .unchanged(unit)
        }
    }
}

/// Choose the operation once per column. Convert slices directly into the final
/// member arrays and keep scalar current conditions allocation-free.
enum UnitConversion {
    case unchanged(SiUnit)
    case fahrenheit, kilometresPerHour, milesPerHour, knots, millimetresToInches, centimetresToInches, feet

    var unit: SiUnit {
        switch self {
        case .unchanged(let unit): return unit
        case .fahrenheit: return .fahrenheit
        case .kilometresPerHour: return .kilometresPerHour
        case .milesPerHour: return .milesPerHour
        case .knots: return .knots
        case .millimetresToInches, .centimetresToInches: return .inch
        case .feet: return .feet
        }
    }

    // Dispatch outside the sample loop for both scalar and vector callers.
    private func withTransform<Result>(_ body: ((Float) -> Float) -> Result) -> Result {
        switch self {
        case .unchanged: return body { $0 }
        case .fahrenheit: return body { $0 * 9 / 5 + 32 }
        case .kilometresPerHour: return body { $0 * 3.6 }
        case .milesPerHour: return body { $0 * 2.237 }
        case .knots: return body { $0 * 1.94384 }
        case .millimetresToInches: return body { $0 / 25.4 }
        case .centimetresToInches: return body { $0 / 2.54 }
        case .feet: return body { $0 * 3.280839895 }
        }
    }

    func apply(_ value: Float) -> Float {
        withTransform { $0(value) }
    }

    func series(_ result: ProcessedData, location: Int, member: Int) throws -> [Float] {
        if case .unchanged = self {
            if result.nLocations == 1 && result.nMembers == 1 { return result.data }
            return try Array(result.series(location: location, member: member))
        }
        let values = try result.series(location: location, member: member)
        return withTransform { transform in
            // Fill the final array in one pass. The span starts at zero even
            // for later members, and every output slot is initialized exactly once.
            [Float](unsafeUninitializedCapacity: values.count) { output, count in
                let source = values.span
                for i in 0..<source.count {
                    output.initializeElement(at: i, to: transform(source[i]))
                }
                count = source.count
            }
        }
    }
}

extension SiUnit: @retroactive @unchecked Sendable {
    
}

struct DataAndUnit: Sendable {
    let data: [Float]
    let unit: SiUnit

    public init(_ data: [Float], _ unit: SiUnit) {
        self.data = data
        self.unit = unit
    }
}
