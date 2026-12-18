import Foundation

public enum TimeError: Error, Equatable {
    case InvalidDateFromat
    case InvalidDate
    case invalidRunSelection(String)
    case endDateMustBeLargerEqualsThanStartDate
    case startAndEndDateCountMustBeTheSame
    
    public var reason: String {
        switch self {
        case .InvalidDateFromat:
            return "Invalid date format. Make sure to use 'YYYY-MM-DD'"
        case .InvalidDate:
            return "Invalid date"
        case .invalidRunSelection(let reason):
            return reason
        case .endDateMustBeLargerEqualsThanStartDate:
            return "End-date must be larger or equals than start-date"
        case .startAndEndDateCountMustBeTheSame:
            return "Parameter 'start_date' and 'end_date' must have the same number of elements"
        }
    }
}

public struct Timestamp: Hashable, Sendable {
    public let timeIntervalSince1970: Int

    /// Hour in 0-23
    @inlinable public var hour: Int {
        timeIntervalSince1970.moduloPositive(86400) / 3600
    }
    /// Minute in 0-59
    @inlinable public var minute: Int {
        timeIntervalSince1970.moduloPositive(3600) / 60
    }
    /// Second in 0-59
    @inlinable public var second: Int {
        timeIntervalSince1970.moduloPositive(60)
    }

    public static func now() -> Timestamp {
        return Timestamp(Int(Date().timeIntervalSince1970))
    }

    /// Sentinel value representing a missing timestamp, e.g. a day on which the moon does not rise or set.
    /// Serialised as `null` (JSON) or an empty field (CSV/XLSX). Guard with `isNoData` before applying a UTC offset to avoid integer overflow.
    public static let noData = Timestamp(Int.max)

    /// `true` if this is the `noData` sentinel
    @inlinable public var isNoData: Bool {
        timeIntervalSince1970 == Int.max
    }

    /// month 1-12, day 1-31
    public init(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) {
        assert(month > 0)
        assert(day > 0)
        assert(year >= 1900)
        assert(month <= 12)
        assert(day <= 31)
        var t = tm(tm_sec: Int32(second), tm_min: Int32(minute), tm_hour: Int32(hour), tm_mday: Int32(day), tm_mon: Int32(month - 1), tm_year: Int32(year - 1900), tm_wday: 0, tm_yday: 0, tm_isdst: 0, tm_gmtoff: 0, tm_zone: nil)
        self.timeIntervalSince1970 = timegm(&t)
    }

    public init(_ timeIntervalSince1970: Int) {
        self.timeIntervalSince1970 = timeIntervalSince1970
    }

    /// Parse `yyyyMMdd[HH[mm[ss]]]` in UTC, e.g. `20231231` or `20231231235959`. Omitted time fields default to zero.
    public static func from(yyyymmdd str: String) throws -> Timestamp {
        guard str.count >= 8, str.count <= 14 else {
            throw TimeError.InvalidDateFromat
        }
        guard let year = Int(str[0..<4]), year >= 1900, year <= 2200 else {
            throw TimeError.InvalidDate
        }
        guard let month = Int(str[4..<6]), month >= 1, month <= 12 else {
            throw TimeError.InvalidDate
        }
        guard let day = Int(str[6..<8]), day >= 1, day <= 31 else {
            throw TimeError.InvalidDate
        }
        if str.count < 10 {
            return Timestamp(year, month, day)
        }
        guard let hour = Int(str[8..<10]), hour >= 0, hour <= 23 else {
            throw TimeError.InvalidDate
        }
        if str.count < 12 {
            return Timestamp(year, month, day, hour)
        }
        guard let minute = Int(str[10..<12]), minute >= 0, minute <= 59 else {
            throw TimeError.InvalidDate
        }
        if str.count < 14 {
            return Timestamp(year, month, day, hour, minute)
        }
        guard let second = Int(str[12..<14]), second >= 0, second <= 59 else {
            throw TimeError.InvalidDate
        }
        return Timestamp(year, month, day, hour, minute, second)
    }

    public func add(_ secounds: Int) -> Timestamp {
        Timestamp(timeIntervalSince1970 + secounds)
    }

    public func add(days: Int) -> Timestamp {
        Timestamp(timeIntervalSince1970 + days * 86400)
    }

    public func add(hours: Int) -> Timestamp {
        Timestamp(timeIntervalSince1970 + hours * 3600)
    }

    public func floor(toNearest: Int) -> Timestamp {
        Timestamp(timeIntervalSince1970 - timeIntervalSince1970.moduloPositive(toNearest))
    }

    /// Floor to the nearest multiple of given hoiurs. E.g. 6 would floor hour 20 to 18.
    public func floor(toNearestHour: Int) -> Timestamp {
        self.floor(toNearest: toNearestHour * 3600)
    }

    public func ceil(toNearest: Int) -> Timestamp {
        Timestamp(timeIntervalSince1970.ceil(to: toNearest))
    }

    public func subtract(days: Int = 0, hours: Int = 0, minutes: Int = 0, seconds: Int = 0) -> Timestamp {
        let dtSeconds = seconds + minutes * 60 + hours * 3600 + days * 86400
        return Timestamp(self.timeIntervalSince1970 - dtSeconds)
    }

    public func olderThan(days: Int = 0, hours: Int = 0, minutes: Int = 0, seconds: Int = 0) -> Bool {
        let dtSeconds = seconds + minutes * 60 + hours * 3600 + days * 86400
        return timeIntervalSince1970 < Timestamp.now().timeIntervalSince1970 - dtSeconds
    }

    public enum Weekday: Int8 {
        case sunday = 0
        case monday = 1
        case tuesday = 2
        case wednesday = 3
        case thursday = 4
        case friday = 5
        case saturday = 6
    }

    /// Day of the week
    public var weekday: Weekday {
        // The Unix epoch was a Thursday (Sunday = 0).
        return Weekday(rawValue: Int8((unixDay + 4).moduloPositive(7)))!
    }

    package static let httpWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    package static let httpMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// HTTP `Last-Modified` value in GMT using English weekday and month abbreviations.
    /// Format `EEE, dd MMM yyyy HH:mm:ss GMT`, for example `Thu, 01 Jan 1970 00:00:00 GMT`.
    public var lastModifiedHttpDateFormat: String {
        let (year, month, day) = utcDateComponents
        let weekdayName = Self.httpWeekdays[Int(weekday.rawValue)]
        let monthName = Self.httpMonths[Int(month) - 1]
        return "\(weekdayName), \(Int(day).zeroPadded(len: 2)) \(monthName) \(year) \(hh):\(mm):\(second.zeroPadded(len: 2)) GMT"
    }

    /// With format `yyyy-MM-dd'T'HH:mm'`
    public var iso8601_YYYY_MM_dd_HH_mm: String {
        let (year, month, day) = utcDateComponents
        return "\(year)-\(Int(month).zeroPadded(len: 2))-\(Int(day).zeroPadded(len: 2))T\(hour.zeroPadded(len: 2)):\(minute.zeroPadded(len: 2))"
    }
    
    /// With format `yyyy-MM-dd'T'HH:mm:ss'`
    public var iso8601_YYYY_MM_dd_HH_mm_ss: String {
        let (year, month, day) = utcDateComponents
        return "\(year)-\(Int(month).zeroPadded(len: 2))-\(Int(day).zeroPadded(len: 2))T\(hour.zeroPadded(len: 2)):\(minute.zeroPadded(len: 2)):\(second.zeroPadded(len: 2))"
    }
    
    public var iso8601_YYYY_MM_dd_HH_mmZ: String {
        return "\(iso8601_YYYY_MM_dd_HH_mm)Z"
    }

    /// With format `yyyy-MM-dd'T'HHmm'`
    public var iso8601_YYYY_MM_dd_HHmm: String {
        let (year, month, day) = utcDateComponents
        return "\(year)-\(Int(month).zeroPadded(len: 2))-\(Int(day).zeroPadded(len: 2))T\(hour.zeroPadded(len: 2))\(minute.zeroPadded(len: 2))"
    }

    /// With format `yyyyMMdd'T'HHmm'`
    public var iso8601_YYYYMMddTHHmm: String {
        let (year, month, day) = utcDateComponents
        return "\(year)\(Int(month).zeroPadded(len: 2))\(Int(day).zeroPadded(len: 2))T\(hour.zeroPadded(len: 2))\(minute.zeroPadded(len: 2))"
    }

    /// With format `yyyy-MM-dd`
    public var iso8601_YYYY_MM_dd: String {
        let (year, month, day) = utcDateComponents
        return "\(year)-\(Int(month).zeroPadded(len: 2))-\(Int(day).zeroPadded(len: 2))"
    }

    /// With format `yyyyMMdd`
    public var format_YYYYMMdd: String {
        let (year, month, day) = utcDateComponents
        return "\(year)\(Int(month).zeroPadded(len: 2))\(Int(day).zeroPadded(len: 2))"
    }

    /// With format `yyyy/MM/dd`
    public var format_directoriesYYYYMMdd: String {
        let (year, month, day) = utcDateComponents
        return "\(year)/\(Int(month).zeroPadded(len: 2))/\(Int(day).zeroPadded(len: 2))"
    }
    
    /// With format `yyyy/MM/dd/hh:mmZ`
    public var format_directoriesYYYYMMddhhmm: String {
        let (year, month, day) = utcDateComponents
        return "\(year)/\(Int(month).zeroPadded(len: 2))/\(Int(day).zeroPadded(len: 2))/\(hour.zeroPadded(len: 2))\(minute.zeroPadded(len: 2))Z"
    }

    /// With format `yyyyMMddHH`
    public var format_YYYYMMddHH: String {
        let (year, month, day) = utcDateComponents
        return "\(year)\(Int(month).zeroPadded(len: 2))\(Int(day).zeroPadded(len: 2))\(hour.zeroPadded(len: 2))"
    }

    /// With format `yyyyMMddHHmm`
    public var format_YYYYMMddHHmm: String {
        let (year, month, day) = utcDateComponents
        return "\(year)\(Int(month).zeroPadded(len: 2))\(Int(day).zeroPadded(len: 2))\(hour.zeroPadded(len: 2))\(minute.zeroPadded(len: 2))"
    }
    
    /// With format `MMddHH` for ECMWF ECPDS
    public var format_MMddHH: String {
        let (_, month, day) = utcDateComponents
        return "\(Int(month).zeroPadded(len: 2))\(Int(day).zeroPadded(len: 2))\(hour.zeroPadded(len: 2))"
    }

    // Return hour string as 2 character
    public var hh: String {
        hour.zeroPadded(len: 2)
    }

    // Return minute string as 2 character
    public var mm: String {
        minute.zeroPadded(len: 2)
    }

    /// Return a new timestamp with setting the hour
    public func with(hour: Int) -> Timestamp {
        return Timestamp(timeIntervalSince1970 / 86400 * 86400 + hour * 3600)
    }

    public func toDate() -> Date {
        return Date(timeIntervalSince1970: TimeInterval(timeIntervalSince1970))
    }
    
    /// Assuming a month has an average length, return the number of months from 1970 onwards
    @inlinable public var monthIntervalSince1970Average: Int {
        return Int(round(Float(timeIntervalSince1970) / Float.dtSecondsMonthlyAverage))
    }
    
}

public extension Timestamp {
    func olderThan(seconds: Int, now: Timestamp) -> Bool {
        return self.timeIntervalSince1970 < now.timeIntervalSince1970 - seconds
    }
}

public extension Date {
    func toTimestamp() -> Timestamp {
        return Timestamp(Int(self.timeIntervalSince1970))
    }
}

extension Timestamp: Comparable {
    public static func < (lhs: Timestamp, rhs: Timestamp) -> Bool {
        lhs.timeIntervalSince1970 < rhs.timeIntervalSince1970
    }
}

extension Timestamp: Strideable {
    public func distance(to other: Timestamp) -> Int {
        return other.timeIntervalSince1970 - timeIntervalSince1970
    }

    public func advanced(by n: Int) -> Timestamp {
        return add(n)
    }
}

public extension Timestamp {
    /// Parse an inclusive `yyyyMMdd-yyyyMMdd` range, e.g. `20231231-20240102`. Both endpoints are midnight UTC.
    static func parseRange(yyyymmdd str: String) throws -> ClosedRange<Timestamp> {
        guard str.count == 17, str.contains("-") else {
            throw TimeError.InvalidDateFromat
        }
        let start = Timestamp(Int(str[0..<4])!, Int(str[4..<6])!, Int(str[6..<8])!)
        let end = Timestamp(Int(str[9..<13])!, Int(str[13..<15])!, Int(str[15..<17])!)
        return start...end
    }
}

public extension Range where Bound == Timestamp {
    @inlinable var durationSeconds: Int {
        upperBound.timeIntervalSince1970 - lowerBound.timeIntervalSince1970
    }

    @inlinable func add(_ offset: Int) -> Range<Timestamp> {
        return lowerBound.add(offset) ..< upperBound.add(offset)
    }

    @inlinable func divide(_ by: Int) -> Range<Int> {
        return lowerBound.timeIntervalSince1970 / by ..< upperBound.timeIntervalSince1970 / by
    }

    @inlinable func stride(dtSeconds: Int) -> StrideTo<Timestamp> {
        return Swift.stride(from: lowerBound, to: upperBound, by: dtSeconds)
    }

    /// Form a timerange with dt seconds
    @inlinable func range(dtSeconds: Int) -> TimerangeDt {
        TimerangeDt(start: lowerBound, to: upperBound, dtSeconds: dtSeconds)
    }

}

/// Time with utc offset seconds
public struct TimerangeLocal: Sendable {
    /// utc timestamp
    public let range: Range<Timestamp>

    /// seconds offset to get to local time
    public let utcOffsetSeconds: Int

    public init(range: Range<Timestamp>, utcOffsetSeconds: Int) {
        self.range = range
        self.utcOffsetSeconds = utcOffsetSeconds
    }
}

public struct TimerangeDt: Hashable, Sendable {
    public let range: Range<Timestamp>
    public let dtSeconds: Int

    @inlinable public var count: Int {
        if dtSeconds == .dtSecondsMonthly {
            return range.upperBound.monthIntervalSince1970Average - range.lowerBound.monthIntervalSince1970Average
        }
        return (range.upperBound.timeIntervalSince1970 - range.lowerBound.timeIntervalSince1970) / dtSeconds
    }

    public init(start: Timestamp, to: Timestamp, dtSeconds: Int) {
        self.range = start ..< to
        self.dtSeconds = dtSeconds
    }

    public init(range: Range<Timestamp>, dtSeconds: Int) {
        self.range = range
        self.dtSeconds = dtSeconds
    }

    public init(range: ClosedRange<Timestamp>, dtSeconds: Int) {
        self.range = range.lowerBound ..< range.upperBound.add(dtSeconds)
        self.dtSeconds = dtSeconds
    }

    public init(start: Timestamp, nTime: Int, dtSeconds: Int) {
        self.range = start ..< start.add(nTime * dtSeconds)
        self.dtSeconds = dtSeconds
    }

    /// divide time by dtSeconds
    @inlinable public func toIndexTime() -> Range<Int> {
        if dtSeconds == .dtSecondsMonthly {
            // Round to get the closest month index
            return range.lowerBound.monthIntervalSince1970Average ..< range.upperBound.monthIntervalSince1970Average
        }
        return range.lowerBound.timeIntervalSince1970 / dtSeconds ..< range.upperBound.timeIntervalSince1970 / dtSeconds
    }

    @inlinable public func index(of: Timestamp) -> Int? {
        let index: Int
        if dtSeconds == .dtSecondsMonthly {
            index = of.monthIntervalSince1970Average - range.lowerBound.monthIntervalSince1970Average
        } else {
            index = (of.timeIntervalSince1970 - range.lowerBound.timeIntervalSince1970) / dtSeconds
        }
        return index < 0 || index >= count ? nil : index
    }

    @inlinable public func add(_ seconds: Int) -> TimerangeDt {
        return range.add(seconds).range(dtSeconds: dtSeconds)
    }

    public func with(dtSeconds: Int) -> TimerangeDt {
        return TimerangeDt(range: range, dtSeconds: dtSeconds)
    }

    public func with(start: Timestamp) -> TimerangeDt {
        return TimerangeDt(start: start, to: range.upperBound, dtSeconds: dtSeconds)
    }

    /// Format to a nice string like `2022-06-30 to 2022-07-13`
    public func prettyString() -> String {
        /// Closed range end
        let end = range.upperBound.add(-1 * dtSeconds)
        if dtSeconds == 86400 {
            return "\(range.lowerBound.iso8601_YYYY_MM_dd) to \(end.iso8601_YYYY_MM_dd)"
        }
        if dtSeconds == 3600 {
            return "\(range.lowerBound.iso8601_YYYY_MM_dd_HH_mm) to \(end.iso8601_YYYY_MM_dd_HH_mm) (1-hourly)"
        }
        if dtSeconds == 3 * 3600 {
            return "\(range.lowerBound.iso8601_YYYY_MM_dd_HH_mm) to \(end.iso8601_YYYY_MM_dd_HH_mm) (3-hourly)"
        }
        return "\(range.lowerBound.iso8601_YYYY_MM_dd_HH_mm) to \(end.iso8601_YYYY_MM_dd_HH_mm) (dt=\(dtSeconds))"
    }

}

public extension Int {
    /// dtSeconds in a month with 31 days
    static var dtSecondsMonthly: Int {
        return 31 * 24 * 60 * 60
    }
}

public extension Float {
    /// Average dt seconds in a month. Used to analytically get the month index
    static var dtSecondsMonthlyAverage: Float {
        return 365.25 * 24 * 3600 / 12
    }
}

extension TimerangeDt: Sequence {
    /// Concrete iterator instead of `AnyIterator`, so that loops over a time range do not call a type-erased closure for every step
    public struct Iterator: IteratorProtocol {
        @usableFromInline var timestamp: Timestamp
        @usableFromInline let end: Timestamp
        @usableFromInline let dtSeconds: Int
        /// Remaining months if `dtSeconds` is monthly
        @usableFromInline var months: Range<YearMonth>?

        @inlinable init(range: Range<Timestamp>, dtSeconds: Int) {
            self.timestamp = range.lowerBound
            self.end = range.upperBound
            self.dtSeconds = dtSeconds
            self.months = dtSeconds == .dtSecondsMonthly ? range.toYearMonth() : nil
        }

        @inlinable public mutating func next() -> Timestamp? {
            if let months {
                guard months.lowerBound < months.upperBound else {
                    return nil
                }
                self.months = months.lowerBound.advanced(by: 1) ..< months.upperBound
                return months.lowerBound.timestamp
            }
            guard timestamp < end else {
                return nil
            }
            defer {
                timestamp = timestamp.add(dtSeconds)
            }
            return timestamp
        }
    }

    @inlinable public func makeIterator() -> Iterator {
        return Iterator(range: range, dtSeconds: dtSeconds)
    }

    /// Reserve capacity for whole steps only. A range can span more than Int.max seconds even with few steps.
    @inlinable public var underestimatedCount: Int {
        if dtSeconds == .dtSecondsMonthly || dtSeconds <= 0 {
            return 0
        }
        let (seconds, overflow) = range.upperBound.timeIntervalSince1970.subtractingReportingOverflow(range.lowerBound.timeIntervalSince1970)
        return overflow ? 0 : seconds / dtSeconds
    }
}

public extension Sequence where Element == Timestamp {
    /// With format `yyyy-MM-dd'T'HH:mm'`
    var iso8601_YYYYMMddHHmm: [String] {
        map { $0.iso8601_YYYY_MM_dd_HH_mm }
    }

    /// With format `yyyy-MM-dd`
    var iso8601_YYYYMMdd: [String] {
        map { $0.iso8601_YYYY_MM_dd }
    }
}
