import Foundation

/**
 Simple year, month, day container which is decoded to iso dates `2022-01-01`
 */
public struct IsoDate: Codable, Sendable, Equatable {
    /// Encoded as integer `20220101`
    public let date: Int32

    public init(year: Int, month: Int, day: Int) {
        date = Int32(year * 10000 + month * 100 + day)
    }

    /// year like 2022
    public var year: Int {
        Int(date) / 10000
    }

    /// month from 1 to 12
    public var month: Int {
        Int(date) / 100 % 100
    }

    /// day from 1 to 31
    public var day: Int {
        Int(date) % 100
    }

    /// convert to unix timestamp
    public func toTimestamp() -> Timestamp {
        Timestamp(year, month, day)
    }

    /// Convert to strideable `YearMonth`
    public func toYearMonth() -> YearMonth {
        return YearMonth(year: year, month: month)
    }

    public init(from decoder: Decoder) throws {
        let str = try decoder.singleValueContainer().decode(String.self)
        try self.init(fromIsoString: str)
    }

    /// To iso string like `2022-12-23`
    public func toIsoString() -> String {
        return "\(year)-\(month.zeroPadded(len: 2))-\(day.zeroPadded(len: 2))"
    }

    /// 2 char month
    public var mm: String {
        return month.zeroPadded(len: 2)
    }

    /// 2 char day
    public var dd: String {
        return day.zeroPadded(len: 2)
    }

    /// Convert Unix seconds to UTC.
    public init(timeIntervalSince1970: Int) {
        let timestamp = Timestamp(timeIntervalSince1970)
        let date = timestamp.utcDate
        self.init(year: Int(date.year), month: Int(date.month), day: Int(date.day))
    }

    /// Parse a calendar date in `yyyy-MM-dd` format, e.g. `2022-12-23`.
    public init(fromIsoString str: String) throws {
        guard str.count == 10, str[4..<5] == "-", str[7..<8] == "-" else {
            throw TimeError.InvalidDateFromat
        }
        guard let year = Int32(str[0..<4]), let month = Int32(str[5..<7]), let day = Int32(str[8..<10]) else {
            throw TimeError.InvalidDateFromat
        }
        guard year >= 1900, year <= 2050, month >= 1, month <= 12, day >= 1, day <= Timestamp.daysInMonth(year: Int(year), month: Int(month)) else {
            throw TimeError.InvalidDate
        }
        self.date = year * 10000 + month * 100 + day
    }
}

public extension IsoDate {
    /// Parse repeated or comma-separated dates, e.g. `2022-12-23,2022-12-24`.
    static func load(commaSeparated: [String]) throws -> [IsoDate] {
        try commaSeparated.flatMap { s in
            try s.split(separator: ",").map { date in
                return try IsoDate(fromIsoString: String(date))
            }
        }
    }

    static func loadRange(start: [IsoDate], end: [IsoDate]) throws -> [ClosedRange<Timestamp>] {
        if start.isEmpty, end.isEmpty {
            return []
        }
        let startDate = start
        let endDate = end
        guard startDate.count == endDate.count else {
            throw TimeError.startAndEndDateCountMustBeTheSame
        }
        return try zip(startDate, endDate).map { startDate, endDate in
            let start = startDate.toTimestamp()
            let includedEnd = endDate.toTimestamp()
            guard includedEnd.timeIntervalSince1970 >= start.timeIntervalSince1970 else {
                throw TimeError.endDateMustBeLargerEqualsThanStartDate
            }
            return start...includedEnd
        }
    }
}
