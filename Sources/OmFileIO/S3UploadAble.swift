import Foundation
import NIOCore
import NIOPosix
import NIOConcurrencyHelpers
import NIOFileSystem

/// Protocol of how a file can be chunked into 8 MB parts and upload as individual ByteBuffers. Unfortunately, `AsyncHTTPClient` only accepts ByteBuffers so a memory copy can not be avoided.
/// Sources must remain unchanged for the duration of the upload, including retries.
public protocol S3UploadAble {
    associatedtype ByteBufferSequence: AsyncSequence where ByteBufferSequence.Element == ByteBuffer, ByteBufferSequence: Sendable
    /// Each call must return a fresh sequence starting at the beginning of the same data,
    /// even if a previous sequence was only partially consumed. One-shot streams are not supported.
    func readChunks(chunkLength: ByteCount, fileSize: Int64) -> ByteBufferSequence
    
    func getFileSize() async throws -> Int64
}

extension ReadFileHandle: S3UploadAble {
    public func getFileSize() async throws -> Int64 {
        return try await self.info().size
    }

    public func readChunks(chunkLength: ByteCount, fileSize: Int64) -> FileChunks {
        // A bounded range uses positional reads; the default reader advances the shared file offset.
        readChunks(in: 0..<fileSize, chunkLength: chunkLength)
    }
}

/// Retains the open file while uploads read it, including files that were never linked to a path.
/// Each upload gets an independent chunk iterator; no shared file offset is modified.
extension Foundation.FileHandle: S3UploadAble {
    public func getFileSize() async throws -> Int64 {
        Int64(fileSize())
    }

    public func readChunks(chunkLength: ByteCount, fileSize: Int64) -> FileHandleUploadChunks {
        readChunks(in: 0..<fileSize, chunkLength: chunkLength)
    }

    public func readChunks(in range: Range<Int64>, chunkLength: ByteCount) -> FileHandleUploadChunks {
        FileHandleUploadChunks(file: self, range: range, chunkSize: Int(chunkLength.bytes))
    }
}

public struct FileHandleUploadChunks: AsyncSequence, Sendable {
    public typealias Element = ByteBuffer
    let file: Foundation.FileHandle
    let range: Range<Int64>
    let chunkSize: Int

    public func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(file: file, range: range, chunkSize: chunkSize)
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        let file: Foundation.FileHandle
        let endOffset: Int64
        let chunkSize: Int
        private var offset: Int64
        private let buffer = NIOLockedValueBox(ByteBuffer())

        fileprivate init(file: Foundation.FileHandle, range: Range<Int64>, chunkSize: Int) {
            precondition(chunkSize > 0)
            self.file = file
            self.offset = range.lowerBound
            self.endOffset = range.upperBound
            self.chunkSize = chunkSize
        }

        public mutating func next() async throws -> ByteBuffer? {
            try Task.checkCancellation()
            guard offset < endOffset else { return nil }
            let length = Int(Swift.min(Int64(chunkSize), endOffset - offset))
            let fileOffset = offset
            let chunk = try await NIOThreadPool.singleton.runIfActive { [file, buffer] in
                try buffer.withLockedValue { buffer in
                    // Reuse storage when the previous chunk has been released. Copy-on-write
                    // protects chunks still retained by in-flight uploads.
                    buffer.clear()
                    try buffer.writeWithUnsafeMutableBytes(minimumWritableBytes: length) { bytes in
                        var count = 0
                        while count < length {
                            let n = pread(file.fileDescriptor, bytes.baseAddress!.advanced(by: count), length - count, off_t(fileOffset + Int64(count)))
                            if n < 0 {
                                if errno == EINTR { continue }
                                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                            }
                            guard n > 0 else { throw S3UploaderError.unexpectedEndOfFile }
                            count += n
                        }
                        return count
                    }
                    return buffer
                }
            }
            try Task.checkCancellation()
            offset += Int64(length)
            return chunk
        }
    }
}

extension ByteBuffer: S3UploadAble {
    public func getFileSize() async throws -> Int64 {
        return Int64(self.readableBytes)
    }
    
    public func readChunks(chunkLength: ByteCount, fileSize: Int64) -> AsyncStream<ByteBuffer> {
        let chunkSize = Int(chunkLength.bytes)
        var copy = self
        return AsyncStream { continuation in
            while copy.readableBytes > 0 {
                let slice = copy.readSlice(length: min(chunkSize, copy.readableBytes))!
                continuation.yield(slice)
            }
            continuation.finish()
        }
    }
}
