extension Timestamp {
    /// Number of days in a month of the Gregorian calendar
    @inlinable package static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    /// UTC days start at midnight. Integer division alone truncates toward zero before 1970.
    @inlinable var unixDay: Int {
        let (days, seconds) = timeIntervalSince1970.quotientAndRemainder(dividingBy: 86_400)
        return seconds < 0 ? days - 1 : days
    }

    /// Compact components for calendar types with bounded years.
    @inlinable var utcDate: (year: Int32, month: UInt8, day: UInt8) {
        let date = utcDateComponents
        guard let year = Int32(exactly: date.year) else {
            fatalError("UTC year is outside the Int32 range")
        }
        return (year, date.month, date.day)
    }

    /// Proleptic Gregorian date using Ben Joffe's reverse-year algorithm.
    /// https://www.benjoffe.com/fast-date-64
    @inlinable package var utcDateComponents: (year: Int, month: UInt8, day: UInt8) {
        // Count backwards from the end of a March-based 400-year era. This bias keeps
        // the day count positive for every Int64 Unix second, including negative dates.
        let eras = 4_726_498_270
        let reversedDays = UInt64(146_097 * eras - 719_469 - unixDay)

        // High-half multiplication by floor(2^64 * 4 / 146097) counts centuries.
        // Restore the three skipped leap days per 400 years to obtain Julian years.
        let centuries = reversedDays.multipliedFullWidth(by: 505_054_698_555_331).high
        let julianDays = reversedDays + centuries - centuries / 4

        // ceil(2^64 * 4 / 1461) splits the count into years and a fractional year.
        let years = julianDays.multipliedFullWidth(by: 50_504_432_782_230_121)
        let year = 400 * eras - 1 - Int(years.high)

        // Map the fractional year to 2048 units per month, with 16 units of
        // correction per year in the leap cycle. ARM64 can use small immediates.
        #if arch(arm64)
        let scale: UInt64 = 1
        #else
        let scale: UInt64 = 32
        #endif
        let fraction = years.low.multipliedFullWidth(by: 24_451 * scale).high
        let leapOffset = UInt64(year & 3) * 16 * scale
        #if arch(arm64)
        // January and February are months 13 and 14 of the March-based year.
        let position = leapOffset + 30_556 * scale - fraction
        let rawMonth = position / (2048 * scale)
        let nextYear = rawMonth > 12
        let month = nextYear ? rawMonth - 12 : rawMonth
        #else
        // At x86 scale the month fraction fits exactly in the low 16 bits.
        let nextYear = fraction < 3952 * scale
        let position = leapOffset + (nextYear ? 5980 : 30_556) * scale - fraction
        let month = position / (2048 * scale)
        #endif
        let remainder = position % (2048 * scale)
        // floor(2^64 / 2140) in the 32x scale converts the remainder to a day.
        let day = remainder.multipliedFullWidth(by: 8_619_973_866_219_416 * 32 / scale).high
        return (nextYear ? year + 1 : year, UInt8(month), UInt8(day + 1))
    }
}

public extension Timestamp {
    func toComponents() -> IsoDate {
        IsoDate(timeIntervalSince1970: timeIntervalSince1970)
    }

    func toIsoDateTime() -> IsoDateTime {
        IsoDateTime(timeIntervalSince1970: timeIntervalSince1970)
    }

    func with(year: Int? = nil, month: Int? = nil, day: Int? = nil) -> Timestamp {
        let date = toComponents()
        return Timestamp(year ?? date.year, month ?? date.month, day ?? date.day)
    }

}
