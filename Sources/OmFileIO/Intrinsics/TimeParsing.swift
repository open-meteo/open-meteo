import OmTime

private extension UnsafeBufferPointer where Element == UInt8 {
    /// Each caller checks the complete timestamp length before reading fixed positions.
    func twoDigits(at i: Int) -> Int? {
        let a = self[i] &- UInt8(ascii: "0")
        let b = self[i + 1] &- UInt8(ascii: "0")
        guard a < 10, b < 10 else { return nil }
        return Int(a) * 10 + Int(b)
    }

    func timestamp(yearAt y: Int, month: Int, dayAt d: Int, hourAt h: Int, minuteAt m: Int, secondAt s: Int) -> Timestamp? {
        guard let century = twoDigits(at: y), let yearPart = twoDigits(at: y + 2) else { return nil }
        let year = century * 100 + yearPart
        guard year >= 1900, (1...12).contains(month),
              let day = twoDigits(at: d), (1...Timestamp.daysInMonth(year: year, month: month)).contains(day),
              let hour = twoDigits(at: h), hour < 24,
              let minute = twoDigits(at: m), minute < 60,
              let second = twoDigits(at: s), second < 60 else { return nil }
        return Timestamp(year, month, day, hour, minute, second)
    }
}

extension String {
    /// Parse a SigV4 UTC timestamp in `yyyyMMdd'T'HHmmss'Z'` format, e.g. `20260819T093857Z`.
    func parseAWSDate() -> Timestamp? {
        var input = self
        return input.withUTF8 { bytes in
            guard bytes.count == 16, bytes[8] == UInt8(ascii: "T"), bytes[15] == UInt8(ascii: "Z"),
                  let month = bytes.twoDigits(at: 4) else { return nil }
            return bytes.timestamp(yearAt: 0, month: month, dayAt: 6, hourAt: 9, minuteAt: 11, secondAt: 13)
        }
    }
}

public extension StringProtocol {
    /// Parse an HTTP `Last-Modified` header in `EEE, dd MMM yyyy HH:mm:ss GMT` format.
    /// For example, `Wed, 19 Aug 2026 09:38:00 GMT`. The weekday must match the date.
    func parseLastModifiedDate() throws -> Timestamp {
        var input = Substring(self)
        return try input.withUTF8 { bytes in
            guard bytes.count == 29, bytes[3] == UInt8(ascii: ","), bytes[4] == UInt8(ascii: " "),
                  bytes[7] == UInt8(ascii: " "), bytes[11] == UInt8(ascii: " "), bytes[16] == UInt8(ascii: " "),
                  bytes[19] == UInt8(ascii: ":"), bytes[22] == UInt8(ascii: ":"),
                  bytes[25...].elementsEqual(" GMT".utf8) else { throw TimeError.InvalidDateFromat }
            guard let month = Timestamp.httpMonths.firstIndex(where: { bytes[8..<11].elementsEqual($0.utf8) }),
                  let date = bytes.timestamp(yearAt: 12, month: month + 1, dayAt: 5, hourAt: 17, minuteAt: 20, secondAt: 23),
                  bytes[..<3].elementsEqual(Timestamp.httpWeekdays[Int(date.weekday.rawValue)].utf8)
            else { throw TimeError.InvalidDate }
            return date
        }
    }

    /// Parse `yyyy-MM-ddTHH:mm:ss` followed by optional fractional seconds and a required
    /// `Z`, `±HH:mm`, or `±HHmm` offset. For example, `2026-08-19T11:38:00.123+02:00`
    /// becomes `2026-08-19T09:38:00Z` after UTC conversion and truncation to whole seconds.
    package func parseInternetDateTime() -> Timestamp? {
        var input = Substring(self)
        return input.withUTF8 { bytes in
            guard bytes.count >= 20, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-"),
                  bytes[10] == UInt8(ascii: "T"), bytes[13] == UInt8(ascii: ":"), bytes[16] == UInt8(ascii: ":"),
                  let month = bytes.twoDigits(at: 5),
                  let date = bytes.timestamp(yearAt: 0, month: month, dayAt: 8, hourAt: 11, minuteAt: 14, secondAt: 17)
            else { return nil }
            var zone = 19
            if bytes[zone] == UInt8(ascii: ".") {
                zone += 1
                while zone < bytes.count && bytes[zone] &- UInt8(ascii: "0") < 10 {
                    zone += 1
                }
                guard zone > 20, zone < bytes.count else { return nil }
            }
            if bytes[zone] == UInt8(ascii: "Z") {
                return zone + 1 == bytes.count ? date : nil
            }
            let length = bytes.count - zone
            guard bytes[zone] == UInt8(ascii: "+") || bytes[zone] == UInt8(ascii: "-"),
                  length == 5 || (length == 6 && bytes[zone + 3] == UInt8(ascii: ":")),
                  let hours = bytes.twoDigits(at: zone + 1), hours < 24,
                  let minutes = bytes.twoDigits(at: bytes.count - 2), minutes < 60 else { return nil }
            let offset = hours * 3600 + minutes * 60
            return date.add(bytes[zone] == UInt8(ascii: "+") ? -offset : offset)
        }
    }

    /// Parse S3 XML timestamps in `yyyy-MM-ddTHH:mm:ss.SSSZ` format, e.g. `2026-08-19T09:38:00.123Z`.
    /// The trailing `Z` denotes UTC. Milliseconds are discarded.
    func parseXmlS3Date() throws -> Timestamp {
        guard utf8.count == 24 else { throw TimeError.InvalidDateFromat }
        guard let timestamp = parseInternetDateTime() else { throw TimeError.InvalidDate }
        return timestamp
    }
}

extension Timestamp {
    /// Append the UTC timestamp directly to the listing, e.g. 2023-11-14T04:32:17.000Z.
    func appendS3ListXmlDate(to xml: inout String) {
        let (year, month, day) = utcDateComponents
        xml.append(String(year))
        xml.append(month < 10 ? "-0" : "-")
        xml.append(String(month))
        xml.append(day < 10 ? "-0" : "-")
        xml.append(String(day))
        xml.append(hour < 10 ? "T0" : "T")
        xml.append(String(hour))
        xml.append(minute < 10 ? ":0" : ":")
        xml.append(String(minute))
        xml.append(second < 10 ? ":0" : ":")
        xml.append(String(second))
        xml.append(".000Z")
    }
}
