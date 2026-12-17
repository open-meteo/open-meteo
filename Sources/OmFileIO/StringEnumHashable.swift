/// Only for String-backed enums with a one- or two-byte case tag.
package protocol StringEnumHashable: RawRepresentable, Hashable where RawValue == String {}

extension StringEnumHashable {
    @inlinable package func hash(into hasher: inout Hasher) {
        withUnsafeBytes(of: self) { bytes in
            guard bytes.count == 1 || bytes.count == 2 else {
                fatalError("Unexpected case tag size for \(Self.self): \(bytes.count) bytes")
            }
            hasher.combine(bytes: bytes)
        }
    }
}
