#if os(Linux)
import Glibc
#else
import Darwin
#endif

extension StringProtocol {
    /// First exact UTF-8 match, without Unicode normalization or grapheme boundary checks.
    /// Use for literal delimiters in machine-readable strings. An empty delimiter never matches.
    @inlinable package func rangeFast(of delimiter: StaticString) -> Range<String.Index>? {
        utf8.rangeFast(of: delimiter)
    }
}

extension Collection where Element == UInt8, Index == String.Index {
    /// Search a UTF-8 view directly when the caller already has byte indices.
    @inlinable package func rangeFast(of delimiter: StaticString) -> Range<Index>? {
        guard !isEmpty, delimiter.utf8CodeUnitCount > 0 else { return nil }
        if let result = withContiguousStorageIfAvailable({ Self.matchOffset(in: $0, of: delimiter) }) {
            guard let offset = result else { return nil }
            let start = index(startIndex, offsetBy: offset)
            return start..<index(start, offsetBy: delimiter.utf8CodeUnitCount)
        }
        // Bridged strings may lack contiguous UTF-8 storage.
        return delimiter.withUTF8Buffer { pattern in
            for i in indices where self[i...].starts(with: pattern) {
                return i..<index(i, offsetBy: pattern.count)
            }
            return nil
        }
    }

    @inlinable internal static func matchOffset(in bytes: UnsafeBufferPointer<UInt8>, of delimiter: StaticString) -> Int? {
        delimiter.withUTF8Buffer { pattern in
            let length = pattern.count
            guard length > 0, length <= bytes.count,
                let base = bytes.baseAddress, let needle = pattern.baseAddress
            else {
                return nil
            }
            for i in 0...(bytes.count - length) where base[i] == needle[0] {
                if memcmp(base + i, needle, length) == 0 {
                    return i
                }
            }
            return nil
        }
    }
}
