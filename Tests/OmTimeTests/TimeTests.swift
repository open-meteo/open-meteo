import Foundation
@testable import OmTime
import Testing

@Suite struct TimeTests {
    @Test func utcCalendarBoundaries() {
        #expect(Timestamp(-1).iso8601_YYYY_MM_dd_HH_mm_ss == "1969-12-31T23:59:59")
        #expect(Timestamp(-86_401).toIsoDateTime().date == 19691230235959)
        #expect(Timestamp(-86_400).toComponents().date == 19691231)
        #expect(Timestamp(-1).weekday == .wednesday)
        #expect(Timestamp(0).weekday == .thursday)
        #expect(Timestamp(-2_203_891_201).toComponents().date == 19000228)
        #expect(Timestamp(-2_203_891_200).toComponents().date == 19000301)
        #expect(Timestamp(951_782_400).toComponents().date == 20000229)
        #expect(Timestamp(4_107_542_399).toComponents().date == 21000228)
        #expect(Timestamp(4_107_542_400).toComponents().date == 21000301)
        #expect(Timestamp(13_574_563_200).toComponents().date == 24000229)
    }

    @Test func utcDateAtInt32YearLimits() {
        let first = Timestamp(-67_768_100_567_971_200).utcDate
        let last = Timestamp(67_767_976_233_532_799).utcDate
        #expect(first.year == Int32.min && first.month == 1 && first.day == 1)
        #expect(last.year == Int32.max && last.month == 12 && last.day == 31)
    }

    @Test func utcDateAtUnixLimits() {
        // Shift by whole 400-year cycles to verify dates outside the packed ISO types' range.
        let first = Timestamp(Int.min).utcDateComponents
        let last = Timestamp(Int.max - 1).utcDateComponents
        #expect(first.year == -292_277_022_657 && first.month == 1 && first.day == 27)
        #expect(last.year == 292_277_026_596 && last.month == 12 && last.day == 4)
    }

    @Test func timeFormats() throws {
        #expect(Timestamp(0).lastModifiedHttpDateFormat == "Thu, 01 Jan 1970 00:00:00 GMT")
        #expect(try Timestamp.from(yyyymmdd: "20211123").format_YYYYMMddHH == "2021112300")
        #expect(try Timestamp.from(yyyymmdd: "2021112323").format_YYYYMMddHH == "2021112323")
        #expect(try Timestamp.from(yyyymmdd: "20211123235958").iso8601_YYYY_MM_dd_HH_mm == "2021-11-23T23:59")
    }

    @Test func monthlyTime() {
        let range = TimerangeDt(range: Timestamp(2022, 1, 1)..<Timestamp(2024, 1, 1), dtSeconds: .dtSecondsMonthly)
        #expect(range.count == 24)
        #expect(range.toIndexTime() == 624..<648)
        #expect(range.index(of: Timestamp(2022, 1, 1)) == 0)
        #expect(range.index(of: Timestamp(2023, 1, 1)) == 12)
        #expect(range.index(of: Timestamp(2024, 1, 1)) == nil)

        let range2 = TimerangeDt(range: Timestamp(1971, 1, 1)..<Timestamp(2024, 1, 1), dtSeconds: .dtSecondsMonthly)
        #expect(range2.count == 636)
        #expect(range2.toIndexTime() == 12..<648)
        #expect(range2.index(of: Timestamp(2022, 1, 1)) == 612)
        #expect(range2.index(of: Timestamp(2023, 1, 1)) == 624)
        #expect(range2.index(of: Timestamp(2024, 1, 1)) == nil)
    }

    @Test func timeIteration() {
        let range = TimerangeDt(start: Timestamp(2022, 7, 1), nTime: 5, dtSeconds: 7200)
        let expected = ["2022-07-01T00:00", "2022-07-01T02:00", "2022-07-01T04:00", "2022-07-01T06:00", "2022-07-01T08:00"]
        #expect(range.range.count == 36000)
        #expect(range.count == 5)
        #expect(range.prettyString() == "2022-07-01T00:00 to 2022-07-01T08:00 (dt=7200)")
        #expect(range.iso8601_YYYYMMddHHmm == expected)
        #expect(range.map(\.iso8601_YYYY_MM_dd_HH_mm) == expected)

        let daily = TimerangeDt(start: Timestamp(2022, 7, 1), nTime: 5, dtSeconds: 86400)
        let expectedDaily = ["2022-07-01", "2022-07-02", "2022-07-03", "2022-07-04", "2022-07-05"]
        #expect(daily.prettyString() == "2022-07-01 to 2022-07-05")
        #expect(daily.iso8601_YYYYMMdd == expectedDaily)
        #expect(daily.map(\.iso8601_YYYY_MM_dd) == expectedDaily)
    }
    
    @Test func isoTime() throws {
        let date = try IsoDate(fromIsoString: "2021-11-23")
        #expect(date.date == 20211123)
        #expect(date.year == 2021)
        #expect(date.month == 11)
        #expect(date.day == 23)
        #expect(date.toIsoString() == "2021-11-23")
    }
    
    @Test func yearMonth() throws {
        let date = try IsoDate(fromIsoString: "2021-11-23").toYearMonth()
        let date2 = try IsoDate(fromIsoString: "2022-02-23").toYearMonth()
        #expect(date.year == 2021)
        #expect(date.month == 11)
        let range = date..<date2
        #expect(range.count == 3)
        #expect(range.map { $0.month } == [11, 12, 1])
    }

    @Test func isoDateTime() throws {
        var date = try IsoDateTime(fromIsoString: "2021-11-23T10:15:34")
        #expect(date.year == 2021)
        #expect(date.month == 11)
        #expect(date.day == 23)
        #expect(date.hour == 10)
        #expect(date.minute == 15)
        #expect(date.second == 34)

        date = try IsoDateTime(fromIsoString: "2021-11-23T10:15")
        #expect(date.year == 2021)
        #expect(date.month == 11)
        #expect(date.day == 23)
        #expect(date.hour == 10)
        #expect(date.minute == 15)
        #expect(date.second == 0)

        date = try IsoDateTime(fromIsoString: "2021-11-23T10")
        #expect(date.year == 2021)
        #expect(date.month == 11)
        #expect(date.day == 23)
        #expect(date.hour == 10)
        #expect(date.minute == 0)
        #expect(date.second == 0)

        date = try IsoDateTime(fromIsoString: "2021-11-23")
        #expect(date.year == 2021)
        #expect(date.month == 11)
        #expect(date.day == 23)
        #expect(date.hour == 0)
        #expect(date.minute == 0)
        #expect(date.second == 0)
    }

    @Test func isoDateRejectsDaysOutsideMonth() throws {
        #expect(try IsoDate(fromIsoString: "2024-02-29").toIsoString() == "2024-02-29")
        #expect(try IsoDate(fromIsoString: "2025-04-30").toIsoString() == "2025-04-30")
        #expect(try IsoDate(fromIsoString: "2025-12-31").toIsoString() == "2025-12-31")
        for str in ["2025-02-29", "2025-02-30", "2025-04-31", "2025-09-31", "1900-02-29"] {
            #expect(throws: TimeError.InvalidDate) {
                try IsoDate(fromIsoString: str)
            }
        }
        #expect(try IsoDateTime(fromIsoString: "2024-02-29T23:00").day == 29)
        for str in ["2025-02-29", "2025-02-30T00:00", "2026-09-31T00:00", "2025-11-31T12:00:00"] {
            #expect(throws: TimeError.InvalidDate) {
                try IsoDateTime(fromIsoString: str)
            }
        }
    }

    /// The previous `AnyIterator` based implementation, used as reference for the concrete iterator
    private func referenceTimestamps(_ time: TimerangeDt) -> [Timestamp] {
        var result = [Timestamp]()
        if time.dtSeconds == .dtSecondsMonthly {
            let range = time.range.toYearMonth()
            var month = range.lowerBound
            while month < range.upperBound {
                result.append(month.timestamp)
                month = month.advanced(by: 1)
            }
            return result
        }
        var timestamp = time.range.lowerBound
        while timestamp < time.range.upperBound {
            result.append(timestamp)
            timestamp = timestamp.add(time.dtSeconds)
        }
        return result
    }

    @Test func timerangeIterator() {
        let start = Timestamp(2024, 2, 28, 6)
        let ranges = [
            TimerangeDt(start: start, nTime: 0, dtSeconds: 3600),
            TimerangeDt(start: start, nTime: 1, dtSeconds: 3600),
            TimerangeDt(start: start, nTime: 49, dtSeconds: 3600),
            TimerangeDt(start: start, nTime: 25, dtSeconds: 3 * 3600),
            TimerangeDt(start: start, nTime: 96, dtSeconds: 900),
            TimerangeDt(start: start, nTime: 10, dtSeconds: 86400),
            // Not a multiple of dtSeconds: the last step starts before the end
            TimerangeDt(start: start, to: start.add(10 * 3600 + 1), dtSeconds: 3600),
            TimerangeDt(start: start, to: start.add(10 * 3600 - 1), dtSeconds: 3600),
            TimerangeDt(start: start, to: start.add(1), dtSeconds: 3600),
            TimerangeDt(start: Timestamp(1965, 3, 1), nTime: 30, dtSeconds: 6 * 3600),
            TimerangeDt(range: Timestamp(2022, 1, 1)..<Timestamp(2024, 1, 1), dtSeconds: .dtSecondsMonthly),
            TimerangeDt(range: Timestamp(2022, 1, 1)..<Timestamp(2022, 1, 1), dtSeconds: .dtSecondsMonthly),
            TimerangeDt(range: Timestamp(2022, 1, 1)..<Timestamp(2022, 1, 15), dtSeconds: .dtSecondsMonthly),
            TimerangeDt(range: Timestamp(2021, 11, 15)..<Timestamp(2022, 3, 2), dtSeconds: .dtSecondsMonthly)
        ]
        for time in ranges {
            let expected = referenceTimestamps(time)
            #expect(Array(time) == expected)
            #expect(time.map { $0 } == expected)
            #expect(time.underestimatedCount <= expected.count)
            #expect(time.underestimatedCount == (time.dtSeconds == .dtSecondsMonthly ? 0 : time.count))
            var iterator = time.makeIterator()
            for timestamp in expected {
                #expect(iterator.next() == timestamp)
            }
            #expect(iterator.next() == nil)
            #expect(iterator.next() == nil)
        }

        #expect(Array(TimerangeDt(start: start, nTime: 0, dtSeconds: 3600)).isEmpty)
        #expect(Array(TimerangeDt(start: start, nTime: 3, dtSeconds: 3600)) == [start, start.add(3600), start.add(7200)])
        #expect(Array(TimerangeDt(start: start, to: start.add(7201), dtSeconds: 3600)) == [start, start.add(3600), start.add(7200)])
        #expect(Array(TimerangeDt(range: Timestamp(2021, 11, 15)..<Timestamp(2022, 2, 2), dtSeconds: .dtSecondsMonthly)) == [Timestamp(2021, 11, 1), Timestamp(2021, 12, 1), Timestamp(2022, 1, 1)])
    }

    @Test func timerangeDurationOverflow() {
        let time = TimerangeDt(start: Timestamp(Int.min), to: Timestamp(0), dtSeconds: Int.max)
        #expect(time.underestimatedCount == 0)
        #expect(Array(time) == [Timestamp(Int.min), Timestamp(-1)])
    }
}
