import AsyncHTTPClient
import Foundation
import Logging
import NIOCore
import OmTime

public enum S3List {
    /// https://docs.aws.amazon.com/AmazonS3/latest/API/API_ListObjectsV2.html
    public struct ListV2Query: Codable {
        public let list_type: Int
        public let delimiter: String
        public let prefix: String
        public let apikey: String?
        public let continuation_token: String?

        enum CodingKeys: String, StringEnumHashable, CodingKey {
            case list_type = "list-type"
            case delimiter
            case prefix
            case apikey
            case continuation_token = "continuation-token"
        }
    }

    public struct ListV2File: Sendable {
        public let name: String
        public let modificationTime: Timestamp
        public let fileSize: Int
        public let eTag: String
    }

    /// Builds a ListObjectsV2 response in one buffer. The request prefix has
    /// already been validated by the controller, but storage names can contain XML entities.
    package struct Listing: ~Copyable {
        private let remote: (any OmDirectory)?
        private var directories = Set<String>()
        private var files = Set<String>()
        private let logger: Logger
        private let prefix: String
        private var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
        <Name>openmeteo</Name><Prefix>
        """
        private var keyCount = 0

        package init(prefix: String, fileCount: Int, merging remote: (any OmDirectory)?, logger: Logger) {
            self.logger = logger
            self.remote = remote
            self.prefix = prefix
            // Allow for the envelope and a typical chunk name, metadata and tags per file.
            xml.reserveCapacity(320 + prefix.utf8.count + fileCount * (208 + prefix.utf8.count))
            xml.append(prefix)
            xml.append("</Prefix><MaxKeys>1000</MaxKeys><Delimiter>/</Delimiter><IsTruncated>false</IsTruncated>")
        }

        package mutating func appendDirectory(_ state: borrowing OmDirectoryState) {
            guard state.present else { return }
            if remote != nil && !directories.insert(state.name).inserted { return }
            xml.append("\n<CommonPrefixes><Prefix>")
            appendKey(state.name)
            xml.append("/</Prefix></CommonPrefixes>")
            keyCount += 1
        }

        /// A failed local stat leaves the name available for the S3 listing.
        package nonisolated(nonsending) mutating func appendFile<Payload>(_ entry: OmFileEntry<Payload>, in directory: any OmDirectory) async {
            if let disk = entry.local {
                do {
                    if let metadata = disk.metadata {
                        appendFile(disk.name, lastModified: metadata.modificationTimestamp, size: metadata.size)
                        return
                    }
                    if let metadata = try await directory.withRetry(disk, { try await $0.getMetadata() }) {
                        appendFile(disk.name, lastModified: metadata.modificationTimestamp, size: metadata.size)
                        return
                    }
                } catch {
                    logger.warning("Could not stat \(prefix)\(disk.name): \(error)")
                }
            }
            if let cloud = entry.remote {
                let version = cloud.file.currentVersion
                appendFile(cloud.file.objectName, lastModified: version.lastModified, size: Int64(version.contentLength))
            }
        }

        private mutating func appendFile(_ name: String, lastModified: Timestamp, size: Int64) {
            if remote != nil && !files.insert(name).inserted { return }
            xml.append("\n<Contents><Key>")
            appendKey(name)
            xml.append("</Key><LastModified>")
            lastModified.appendS3ListXmlDate(to: &xml)
            xml.append("</LastModified><Size>")
            let bytes = String(size)
            xml.append(bytes)
            xml.append("</Size><ETag>&quot;")
            xml.append(String(lastModified.timeIntervalSince1970))
            xml.append("-")
            xml.append(bytes)
            xml.append("&quot;</ETag><StorageClass>STANDARD</StorageClass></Contents>")
            keyCount += 1
        }

        private mutating func appendKey(_ name: String) {
            xml.append(prefix)
            guard name.utf8.contains(where: { $0 == UInt8(ascii: "&") || $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: ">") }) else {
                xml.append(name)
                return
            }
            for scalar in name.unicodeScalars {
                switch scalar {
                case "&": xml.append("&amp;")
                case "<": xml.append("&lt;")
                case ">": xml.append("&gt;")
                default: xml.unicodeScalars.append(scalar)
                }
            }
        }

        package consuming func finish() -> String {
            if let remote {
                remote.eachChild { appendDirectory($0.state) }
                remote.eachFile { _, entry in
                    guard let cloud = entry.remote else { return }
                    let version = cloud.file.currentVersion
                    appendFile(cloud.file.objectName, lastModified: version.lastModified, size: Int64(version.contentLength))
                }
            }
            xml.append("\n<KeyCount>")
            xml.append(String(keyCount))
            xml.append("</KeyCount></ListBucketResult>")
            return xml
        }
    }

    /// List files and directories with AWS ListObjectsV2, following all continuation pages.
    /// Pass an empty delimiter to list all objects recursively under the prefix.
    /// The retry deadline is shared across all pages; an in-flight attempt may finish after it.
    public static func s3list(server: String, client: HTTPClient, logger: Logger, prefix: String, apikey: String?, deadLineHours: Double, delimiter: String = "/", timeoutPerRequest: TimeAmount = .seconds(90)) async throws -> (files: [S3List.ListV2File], directories: [String]) {
        let deadline = Date.hours(deadLineHours)
        var allFiles: [S3List.ListV2File] = []
        var allDirectories: [String] = []
        var continuation: String? = nil
        while true {
            try Task.checkCancellation()
            guard Date() < deadline else {
                throw CurlError.timeoutReached
            }
            var url = "\(server)?list-type=2&delimiter=\(delimiter.awsPercentEncoded)&prefix=\(prefix.awsPercentEncoded)"
            if let continuation {
                url += "&continuation-token=\(continuation.awsPercentEncoded)"
            }
            url = url.appendingApiKey(apikey)
            let request = HTTPClientRequest(url: url)

            var response = try await client.executeRetryAndCollect(request, logger: logger, upTo: 50 * 1024 * 1024, deadline: deadline, timeoutPerRequest: timeoutPerRequest)
            guard let body = response.readString(length: response.readableBytes) else {
                return (allFiles, allDirectories)
            }

            let files = try body.xmlSection("Contents").map {
                guard let name = $0.xmlFirst("Key") else {
                    fatalError("Failed to get <Key>")
                }
                guard let modificationTime = try $0.xmlFirst("LastModified")?.parseXmlS3Date() else {
                    fatalError("Failed to get LastModified date")
                }
                guard let fileSizeString = $0.xmlFirst("Size"), let fileSize = Int(fileSizeString) else {
                    fatalError("Failed to get Size")
                }
                /// eTags are quoted like `<ETag>&quot;705802db9a8f7523eef48c8752b6ae39&quot;</ETag>`
                guard let eTag = $0.xmlFirst("ETag")?.dropFirst(6).dropLast(6) else {
                    fatalError("Failed to get ETag")
                }
                return S3List.ListV2File(name: String(name), modificationTime: modificationTime, fileSize: fileSize, eTag: "\"\(eTag)\"")
            }
            let directories = body.xmlSection("CommonPrefixes").map {
                guard let prefix = $0.xmlFirst("Prefix") else {
                    fatalError()
                }
                return String(prefix)
            }
            allFiles.append(contentsOf: files)
            allDirectories.append(contentsOf: directories)

            // Check if more files are available
            if body.rangeFast(of: "<IsTruncated>true</IsTruncated>") != nil,
                let token = body.xmlFirst("NextContinuationToken") {
                continuation = String(token)
            } else {
                break
            }
        }
        return (allFiles, allDirectories)
    }
}


public extension StringProtocol {
    /// Interpret the given string as XML and iterate over a list of keys
    func xmlSection(_ section: StaticString) -> AnySequence<SubSequence> {
        return AnySequence<SubSequence> { () -> AnyIterator<SubSequence> in
            var pos = startIndex
            return AnyIterator<SubSequence> {
                guard let start = range(of: "<\(section)>", range: pos..<endIndex) else {
                    return nil
                }
                guard let end = range(of: "</\(section)>", range: start.upperBound..<endIndex) else {
                    return nil
                }
                let substr = self[start.upperBound..<end.lowerBound]
                pos = end.upperBound
                return substr
            }
        }
    }

    /// Interpret the given string as XML and get the first key
    func xmlFirst(_ section: StaticString) -> SubSequence? {
        guard let start = range(of: "<\(section)>", range: startIndex..<endIndex) else {
            return nil
        }
        guard let end = range(of: "</\(section)>", range: start.upperBound..<endIndex) else {
            return nil
        }
        return self[start.upperBound..<end.lowerBound]
    }
}
