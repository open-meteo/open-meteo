import Foundation

public extension Timestamp {
    /// Parse comma-separated days, runs, or inclusive ranges into unique, chronological runs.
    /// Days (`YYYYMMDD`) include every model cycle. Explicit runs use `YYYYMMDDHH`,
    /// optionally followed by minutes and seconds, aligned to `modelUpdateDt` from midnight UTC.
    /// For example, `20260101,2026010206-2026010218` selects a full day and an inclusive run range.
    /// `modelUpdateDt` is in seconds and must be positive and divide a day exactly.
    static func parseRangeOrRuns(_ input: String, modelUpdateDt: Int = 6 * 3600) throws -> [Timestamp] {
        guard modelUpdateDt > 0, modelUpdateDt <= 86400, 86400 % modelUpdateDt == 0 else {
            throw TimeError.invalidRunSelection("modelUpdateDt must be positive and divide 86400 seconds exactly.")
        }
        func parseEndpoint(_ input: Substring, endOfRange: Bool) throws -> Timestamp {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard [8, 10, 12, 14].contains(value.count), value.utf8.allSatisfy({ (48...57).contains($0) }) else {
                throw TimeError.invalidRunSelection("Invalid run selection '\(value)'. Use YYYYMMDD or YYYYMMDDHH[mm[ss]], optionally joined by a range and separated by commas.")
            }
            let timestamp = try Timestamp.from(yyyymmdd: value)
            guard timestamp.format_YYYYMMdd == String(value.prefix(8)) else {
                throw TimeError.InvalidDate
            }
            let secondsSinceMidnight = timestamp.hour * 3600 + timestamp.minute * 60 + timestamp.second
            guard secondsSinceMidnight % modelUpdateDt == 0 else {
                throw TimeError.invalidRunSelection("Run '\(value)' must align to a \(modelUpdateDt)-second model cycle from midnight UTC.")
            }
            return value.count == 8 && endOfRange ? timestamp.add(86400 - modelUpdateDt) : timestamp
        }

        var runs = Set<Timestamp>()
        for entry in input.split(separator: ",", omittingEmptySubsequences: false) {
            let endpoints = entry.split(separator: "-", omittingEmptySubsequences: false)
            guard (1...2).contains(endpoints.count) else {
                throw TimeError.invalidRunSelection("Invalid run range '\(entry)'. Expected START-END.")
            }
            let start = try parseEndpoint(endpoints[0], endOfRange: false)
            let end = try parseEndpoint(endpoints.last!, endOfRange: true)
            guard start <= end else {
                throw TimeError.endDateMustBeLargerEqualsThanStartDate
            }
            runs.formUnion(stride(from: start, through: end, by: modelUpdateDt))
        }
        return runs.sorted()
    }
}
