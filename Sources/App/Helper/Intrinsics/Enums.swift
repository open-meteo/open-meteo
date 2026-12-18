import Foundation
import OmFileIO

typealias StringEnumHashable = OmFileIO.StringEnumHashable

/// A single-case enum has no stored tag. Use StringEnumHashable when adding a second case.
protocol SingleCaseStringEnumHashable: RawRepresentable, Hashable where RawValue == String {}

extension SingleCaseStringEnumHashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(UInt8(0))
    }
}

enum RawRepresentableError: Error {
    case invalidValue(value: String, availableValues: [String])
}

extension Collection where Element == String {
    /// Count field starts so empty fields never contribute to the reservation.
    var commaSeparatedFieldCount: Int {
        var count = 0
        for var string in self {
            string.withUTF8 { bytes in
                var atFieldStart = true
                for byte in bytes {
                    let isComma = byte == UInt8(ascii: ",")
                    if atFieldStart && !isComma {
                        count += 1
                    }
                    atFieldStart = isComma
                }
            }
        }
        return count
    }

    /// Flatten repeated query parameters and skip empty fields, like split(separator: ",").
    func mapCommaSeparated<Value>(_ transform: (Substring) throws -> Value) rethrows -> [Value] {
        var result = [Value]()
        result.reserveCapacity(commaSeparatedFieldCount)
        for string in self {
            let bytes = string.utf8
            var start = bytes.startIndex
            while let comma = bytes[start...].firstIndex(of: UInt8(ascii: ",")) {
                if start != comma {
                    result.append(try transform(string[start..<comma]))
                }
                start = bytes.index(after: comma)
            }
            if start != bytes.endIndex {
                result.append(try transform(string[start...]))
            }
        }
        return result
    }

    fileprivate func decodeCommaSeparated<Value>(_ parse: (Substring) -> Value?) throws -> [Value] {
        try mapCommaSeparated { field in
            guard let value = parse(field) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Cannot initialize \(Value.self) from invalid String value \(field.base)"))
            }
            return value
        }
    }
}

extension RawRepresentable where Self: CaseIterable, RawValue == String {
    /// Try to initialise this enum or throw an error message with a list of possible cases
    static func load(rawValue: String) throws -> Self {
        guard let value = Self(rawValue: rawValue) else {
            throw RawRepresentableError.invalidValue(value: rawValue, availableValues: allCases.map({ $0.rawValue }))
        }
        return value
    }

    /// Try to initialise this enum or throw an error message with a list of possible cases
    static func load(rawValueOptional: String?) throws -> Self? {
        guard let rawValueOptional else {
            return nil
        }
        return try load(rawValue: rawValueOptional)
    }

    /// Parse a comma-separated list of enum values.
    static func load(commaSeparated: String) throws -> [Self] {
        return try CollectionOfOne(commaSeparated).mapCommaSeparated { rawValue in
            try Self.load(rawValue: String(rawValue))
        }
    }

    /// Parse a comma-separated list of enum values.
    static func load(commaSeparatedOptional: String?) throws -> [Self]? {
        guard let commaSeparatedOptional else {
            return nil
        }
        return try load(commaSeparated: commaSeparatedOptional)
    }
}

extension RawRepresentableString {
    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparatedOptional: [String]?) throws -> [Self]? {
        guard let commaSeparatedOptional else {
            return nil
        }
        return try load(commaSeparated: commaSeparatedOptional)
    }

    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparated: [String]) throws -> [Self] {
        try commaSeparated.decodeCommaSeparated { Self(rawValue: String($0)) }
    }
}

extension Float {
    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparated: [String]) throws -> [Float] {
        try commaSeparated.decodeCommaSeparated { Float($0) }
    }

    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparatedOptional: [String]?) throws -> [Self]? {
        guard let commaSeparatedOptional else {
            return nil
        }
        return try load(commaSeparated: commaSeparatedOptional)
    }
}

extension Int {
    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparated: [String]) throws -> [Int] {
        try commaSeparated.decodeCommaSeparated { Int($0) }
    }

    /// Parse repeated or comma-separated query parameters.
    static func load(commaSeparatedOptional: [String]?) throws -> [Self]? {
        guard let commaSeparatedOptional else {
            return nil
        }
        return try load(commaSeparated: commaSeparatedOptional)
    }
}
