import Foundation
import OmFileFormat

extension MmapFile {
    /// Set mapping advice while retaining explicit range prefetching.
    public convenience init(fn: FileHandle, mode: Mode = .readOnly, advice: MAdvice, prefetchBlock: Int = 0) throws {
        try self.init(fn: fn, mode: mode, prefetchBlock: prefetchBlock)
        prefetchData(offset: 0, count: count, advice: advice)
    }
}
