#if os(Linux)
import Glibc
#else
import Darwin
#endif

extension String {
    /// First exact UTF-8 match, without Unicode normalization or grapheme boundary checks.
    /// Use for literal delimiters in machine-readable strings. An empty delimiter never matches.
    @inlinable package func rangeFast(of delimiter: StaticString, from startIndex: String.Index? = nil) -> Range<String.Index>? {
        let lowerBound = startIndex.map { utf8.distance(from: utf8.startIndex, to: $0) } ?? 0
        var input = self
        let offset = input.withUTF8 { bytes in
            delimiter.withUTF8Buffer { pattern -> Int? in
                let length = pattern.count
                guard length > 0, lowerBound >= 0, lowerBound <= bytes.count - length,
                    let base = bytes.baseAddress, let needle = pattern.baseAddress
                else {
                    return nil
                }
                for i in lowerBound...(bytes.count - length) where base[i] == needle[0] {
                    if memcmp(base + i, needle, length) == 0 {
                        return i
                    }
                }
                return nil
            }
        }
        guard let offset else { return nil }
        let start = utf8.index(utf8.startIndex, offsetBy: offset)
        return start..<utf8.index(start, offsetBy: delimiter.utf8CodeUnitCount)
    }
}
