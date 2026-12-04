import OmFileFormat
import AsyncHTTPClient
import Foundation
import Logging
import NIOCore
import Synchronization
import OmTime

enum OmHttpReaderBackendError: Error {
    case contentLengthMissing
    case eTagMissing
    case lastModifiedMissing
}

/**
 Reader backend to read from an HTTP server on demand. Checks last modified header and ETag.
 */
public final class OmHttpReaderBackend: OmFileReaderBackendWithLogging, Sendable {
        /// Size of remote http file
    public let count: Int
    
    public let eTag: String
    
    public let server: S3ServerHealth
    
    /// Containing directory prefix, including its trailing slash (empty at the bucket root).
    public let directory: String
    public let objectName: String

    public var logger: Logger { server.logger }

    /// Full object path for diagnostics. Routing and cache hashing use the separate components.
    public var object: String { directory + objectName }
        
    public let lastModified: Timestamp
    
    /// Timestamp in seconds when the last data was successfully fetched from the backend.
    /// `0` marks a modified file; `1` marks a deleted file. Both reject further backend reads.
    private let lastValidatedAtomic: Atomic<Int>
    
    public typealias DataType = ByteBuffer
    
    /// Hash object name, content size and last modified timestamp. Does not use etag, because servers present different etags.
    public var cacheKey: UInt64 {
        return directory.fnv1aHash64.addFnv1aHash(objectName).addFnv1aHash(UInt64(count)).addFnv1aHash(UInt64(lastModified.timeIntervalSince1970))
    }

    /// Note: Only used if S3 based eTag throws an error after the file got updated on the remote end. Per default S3 List attributes are used to initialise this client.
    public init(context: S3ServerHealth, directory: String, objectName: String) async throws {
        self.server = context
        let serverUrl = try await context.getServerFor(hash: directory.fnv1aHash64)
        var headRequest = HTTPClientRequest(url: serverUrl.uploadURL(directory: directory, objectName: objectName))
        headRequest.method = .HEAD
        context.logger.debug("Sending HEAD requests to \(headRequest.url.stripHttpPassword())")
        let backoff = ExponentialBackOff(factor: .milliseconds(500), maximum: .seconds(2))
        let headResponse = try await context.client.executeRetry(headRequest, logger: context.logger, deadline: .seconds(10), timeoutPerRequest: .seconds(2), backOffSettings: backoff)
        guard let contentLength = headResponse.headers["Content-Length"].first.flatMap(Int.init) else {
            throw OmHttpReaderBackendError.contentLengthMissing
        }
        guard
            let lastModifiedString = headResponse.headers["Last-Modified"].first,
            let lastModified = DateFormatter.httpLastModifiedFormater.date(from: lastModifiedString)?.toTimestamp()
        else {
            throw OmHttpReaderBackendError.lastModifiedMissing
        }
        
        guard let eTag = headResponse.headers["ETag"].first else {
            throw OmHttpReaderBackendError.eTagMissing
        }
        assert(eTag.hasPrefix("\""))
        assert(eTag.hasSuffix("\""))
        self.lastModified = lastModified
        self.eTag = eTag
        self.count = contentLength
        self.directory = directory
        self.objectName = objectName
        self.lastValidatedAtomic = .init(Timestamp.now().timeIntervalSince1970)
    }
    
    /// Last modified, eTag and count is used from S3 list operations
    public init(context: S3ServerHealth, directory: String, objectName: String, count: Int, eTag: String, lastModified: Timestamp) {
        assert(eTag.hasPrefix("\""))
        assert(eTag.hasSuffix("\""))
        self.server = context
        self.directory = directory
        self.objectName = objectName
        self.count = count
        self.eTag = eTag
        self.lastValidatedAtomic = .init(Timestamp.now().timeIntervalSince1970)
        self.lastModified = lastModified
    }
    
    public func prefetchData(offset: Int, count: Int) async throws {
        // nothing do do here
    }

    /// Reject uncached reads immediately when an inventory update identifies a replacement.
    public func markModified() {
        lastValidatedAtomic.store(0, ordering: .relaxed)
    }
    
    public func getData(offset: Int, count: Int) async throws -> ByteBuffer {
        let retryDeadline = ContinuousClock.now.advanced(by: .seconds(30))
        while true {
            do {
                return try await getDataNoRetry(offset: offset, count: count)
            } catch let error as NonRetryError {
                throw error
            } catch CurlError.fileNotFound {
                throw CurlError.fileNotFound
            } catch {
                let readyAt = ContinuousClock.now.advanced(by: .seconds(1))
                guard readyAt < retryDeadline else {
                    server.logger.error("Deadline reached. File \(directory)\(objectName). Error '\(error)'")
                    throw error
                }
                server.logger.debug("Retrying range read in 1s: \(error)")
                try await Task.sleep(until: readyAt, clock: .continuous)
                guard ContinuousClock.now < retryDeadline else {
                    server.logger.error("Deadline reached. File \(directory)\(objectName). Error '\(error)'")
                    throw error
                }
            }
        }
    }

    /// Make one attempt; the block cache coordinator schedules its own retries.
    public func getDataNoRetry(offset: Int, count: Int) async throws -> ByteBuffer {
        /// If `lastValidated` is set to `0`, the file received a file modified error,
        /// if `1` received a file not found error
        let lastValidated = lastValidatedAtomic.load(ordering: .relaxed)
        switch lastValidated {
        case 0: throw CurlErrorNonRetry.fileModifiedOrPrevalidationFailed
        case 1: throw CurlError.fileNotFound
        default: break
        }
        let serverUrl = try await server.getServerFor(hash: directory.fnv1aHash64)
        var request = HTTPClientRequest(url: serverUrl.uploadURL(directory: directory, objectName: objectName))
        request.headers.add(name: "If-Match", value: eTag)
        request.headers.add(name: "Range", value: "bytes=\(offset)-\(offset + count - 1)")
        request.headers.replaceOrAdd(name: "Accept-Encoding", value: "identity")
        guard let (schema, user, password, url) = request.url.extractSchemaUserNamePasswordCleanUrl() else {
            throw HTTPClientError.invalidURL
        }
        request.url = url
        if let user, let password {
            if schema == "s3" {
                let signer = AWSSigner(accessKey: String(user), secretKey: String(password), region: "us-west-2", service: "s3")
                try signer.sign(request: &request)
            } else {
                request.setBasicAuth(username: String(user), password: String(password))
            }
        }
        let logger = server.logger
        let description = "\(url.prefix { $0 != "?" }) [Range: bytes=\(offset)-\(offset + count - 1)]"
        logger.debug("Getting data from \(description)")
        do {
            try Task.checkCancellation()
            let response = try await server.client.execute(request, timeout: .seconds(10), logger: logger)
            try await response.throwOnError()
            let buffer = try await response.body.collect(upTo: count)
            guard buffer.readableBytes == count else { throw CurlErrorNonRetry.chunkSizeMismatch }
            // A response already in flight must not undo an inventory or HTTP invalidation.
            _ = lastValidatedAtomic.compareExchange(expected: lastValidated, desired: Timestamp.now().timeIntervalSince1970, ordering: .relaxed)
            return buffer
        } catch {
            if case CurlErrorNonRetry.fileModifiedOrPrevalidationFailed = error {
                markModified()
            }
            if case CurlError.fileNotFound = error {
                lastValidatedAtomic.store(1, ordering: .relaxed)
            }
            throw error
        }
    }
    
    public func withData<T>(offset: Int, count: Int, fn: @Sendable (UnsafeRawBufferPointer) throws -> T) async throws -> T {
        let buffer = try await getData(offset: offset, count: count)
        return try buffer.withUnsafeReadableBytes(fn)
    }
    
}

extension ByteBuffer: @retroactive ContiguousBytes {
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try self.withUnsafeReadableBytes(body)
    }
}

extension DateFormatter {
    /// rfc1123
    static var httpLastModifiedFormater: DateFormatter {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return fmt
    }
}
