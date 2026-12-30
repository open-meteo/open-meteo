import Foundation
import OmFileFormat
import OmFileIO
@preconcurrency import SwiftEccodes

/// Scan headers once, retaining only byte ranges and submessage numbers. Grids
/// are decoded on demand; consumed file-backed pages are released from memory.
final class EcmwfLocalGribFile: Sendable {
    struct Field: Sendable {
        let range: Range<Int>
        let submessage: Int
        let header: GribMeta
        let hour: Int

        var member: Int { Int(header.perturbationNumber ?? 0) }
    }

    enum Failure: Error {
        case invalidMessage(source: String, offset: Int)
        case invalidMetadata
    }

    let mapping: MmapFile
    let fields: [Field]

    /// The streaming writer already indexed the selected fields before writing.
    init(handle: FileHandle, fields: [Field]) throws {
        mapping = try MmapFile(fn: handle)
        guard fields.last?.range.upperBound == mapping.count else { throw Failure.invalidMetadata }
        self.fields = fields
    }

    /// Rebuild the in-memory field offsets and metadata from a cached file.
    init(handle: FileHandle, source: String) throws {
        let mapping = try MmapFile(fn: handle)
        var fields = [Field]()
        var offset = 0
        while offset < mapping.count {
            try Task.checkCancellation()
            let remaining = try mapping.getData(offset: offset, count: mapping.count - offset)
            guard remaining.count >= 20, remaining.loadUnaligned(as: UInt32.self).bigEndian == 0x47524942,
                  remaining[7] == 2,
                  let length = Int(exactly: remaining.loadUnaligned(fromByteOffset: 8, as: UInt64.self).bigEndian),
                  length >= 20, length <= remaining.count,
                  remaining.loadUnaligned(fromByteOffset: length - 4, as: UInt32.self) == 0x37373737 else {
                throw Failure.invalidMessage(source: source, offset: offset)
            }
            let range = offset..<offset + length
            // Jump over bitmaps and packed grids without faulting their pages in.
            var position = 16
            var submessage = 0
            var product: GribMeta?
            while position < length - 4 {
                guard length - 4 - position >= 5 else { throw Failure.invalidMessage(source: source, offset: offset + position) }
                let size = Int(remaining.loadUnaligned(fromByteOffset: position, as: UInt32.self).bigEndian)
                guard size >= 5, size <= length - 4 - position else { throw Failure.invalidMessage(source: source, offset: offset + position) }
                switch remaining[position + 4] {
                case 4:
                    guard product == nil else { throw Failure.invalidMetadata }
                    product = try GribMeta(discipline: remaining[6], section: UnsafeRawBufferPointer(rebasing: remaining[position..<position + size]))
                case 7:
                    guard let header = product, let hour = header.endHour else { throw Failure.invalidMetadata }
                    fields.append(Field(range: range, submessage: submessage, header: header, hour: hour))
                    submessage += 1
                    product = nil
                default: break
                }
                position += size
            }
            guard product == nil, submessage > 0 else { throw Failure.invalidMessage(source: source, offset: offset) }
            offset = range.upperBound
        }
        self.mapping = mapping
        self.fields = fields
    }

    func withMessage<T>(field: Field, body: (GribMessage) throws -> T) throws -> T {
        return try withExtendedLifetime(mapping) {
            let bytes = try mapping.getData(offset: field.range.lowerBound, count: field.range.count)
            let messages = try GribAsyncStreamHelper.decodeMessages(memory: bytes)
            defer {
                let pageSize = Int(getpagesize())
                // Round inward so adjacent GRIB messages keep their shared pages.
                let start = (field.range.lowerBound + pageSize - 1) / pageSize * pageSize
                let end = field.range.upperBound / pageSize * pageSize
                if start < end {
                    mapping.adviseData(offset: start, count: end - start, advice: .dontneed)
                }
            }
            guard messages.indices.contains(field.submessage) else { throw Failure.invalidMetadata }
            return try body(messages[field.submessage])
        }
    }
}
