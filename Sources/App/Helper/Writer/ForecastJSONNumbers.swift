import OmTime

/// Encode the common fixed-point units in a reusable block. The slow path
/// shares the API's formatter, including its behavior at integer overflow.
enum ForecastJSONNumbers {
    // At 128 values even the longest block needs at most 5,760 bytes.
    static let blockSize = 128
    // A finite Float has up to 39 integral digits. Allow a comma, sign,
    // decimal point and three fractional digits for the formatter fallback.
    private static let maxBytesPerValue = 39 + 1 + 1 + 1 + 3
    private static let pairs: [UInt8] = {
        var digits = [UInt8]()
        digits.reserveCapacity(200)
        for i in UInt8(0)..<100 {
            digits.append(48 + i / 10)
            digits.append(48 + i % 10)
        }
        return digits
    }()

    static func encode(_ values: ArraySlice<Float>, decimals: Int, leadingComma: Bool, into bytes: inout [UInt8]) {
        bytes.removeAll(keepingCapacity: true)
        let factor: Int
        switch decimals {
        case 0: factor = 1
        case 1: factor = 10
        case 2: factor = 100
        case 3: factor = 1000
        default: factor = 0
        }

        guard factor > 0, values.count <= blockSize else {
            var comma = leadingComma
            for value in values {
                if comma { bytes.append(44) }
                comma = true
                bytes.append(contentsOf: (value.isFinite ? value.formatted(decimals: decimals) : "null").utf8)
            }
            return
        }
        // A single OutputSpan avoids a capacity check on each decimal digit.
        bytes.append(addingCapacity: maxBytesPerValue * values.count) { buffer in
            var comma = leadingComma
            for value in values {
                if comma { buffer.append(44) }
                comma = true
                if value == 0 {
                    buffer.append(48)
                    if decimals > 0 {
                        buffer.append(46)
                        buffer.append(48)
                    }
                    if decimals > 1 { buffer.append(48) }
                    if decimals > 2 { buffer.append(48) }
                    continue
                }
                guard value.isFinite else {
                    // null
                    buffer.append(110)
                    buffer.append(117)
                    buffer.append(108)
                    buffer.append(108)
                    continue
                }
                // Round in Float before narrowing, just like formatted(decimals:).
                let scaled = (abs(value) * Float(factor)).rounded()
                // Two digit pairs cover the integral part up to 9,999. A carry may cross that boundary.
                guard scaled < Float(10_000 * factor) else {
                    for byte in value.formatted(decimals: decimals).utf8 { buffer.append(byte) }
                    continue
                }
                let n = Int(scaled)
                if value < 0 && (decimals > 0 || n > 0) { buffer.append(45) }
                let whole: Int
                switch decimals {
                case 1: whole = n / 10
                case 2: whole = n / 100
                case 3: whole = n / 1000
                default: whole = n
                }
                if whole >= 100 {
                    let high = whole / 100
                    if high >= 10 { buffer.append(pairs[high * 2]) }
                    buffer.append(pairs[high * 2 + 1])
                }
                let low = whole % 100
                if whole >= 10 { buffer.append(pairs[low * 2]) }
                buffer.append(pairs[low * 2 + 1])
                if decimals == 1 {
                    buffer.append(46)
                    buffer.append(UInt8(n % 10 + 48))
                } else if decimals >= 2 {
                    buffer.append(46)
                    if decimals == 3 { buffer.append(UInt8(n / 100 % 10 + 48)) }
                    buffer.append(pairs[n % 100 * 2])
                    buffer.append(pairs[n % 100 * 2 + 1])
                }
            }
        }
    }
}
