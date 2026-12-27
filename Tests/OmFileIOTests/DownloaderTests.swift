@testable import OmFileIO
import Foundation
import Testing
import Vapor
import AsyncHTTPClient
import NIOCore
import Logging
import SystemPackage
#if os(Linux)
import Glibc
#else
import Darwin
#endif

@Suite(.serialized) struct DownloaderTests {
    @Test func hexEncoding() {
        #expect(Data([0, 1, 15, 16, 171, 255]).hex == "00010f10abff")
        #expect(Data().sha256Hex == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(Data("abc".utf8).sha256Hex == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func signingDateAtMidnight() throws {
        let signer = AWSSigner(accessKey: "key", secretKey: "secret", region: "us-west-2", service: "s3")
        for (seconds, expected) in [(1_704_067_199.75, "20231231T235959Z"), (1_704_067_200.0, "20240101T000000Z")] {
            var request = HTTPClientRequest(url: "https://example.com/test")
            try signer.sign(request: &request, now: Date(timeIntervalSince1970: seconds))
            #expect(request.headers.first(name: "x-amz-date") == expected)
            let authorization = try #require(request.headers.first(name: "Authorization"))
            #expect(authorization.contains("Credential=key/\(expected.prefix(8))/us-west-2/s3/aws4_request"))
        }
    }

    @Test func rangeFast() throws {
        for prefix in ["", "x", "temperature_2m", "relative_humidity_2m"] {
            for tail in ["", "_previous_day2_extra"] {
                let input = prefix + "_previous_day" + tail
                let match = try #require(input.rangeFast(of: "_previous_day"))
                #expect(input[..<match.lowerBound] == prefix)
                #expect(input[match.upperBound...] == tail)
            }
        }
        let overlapping = "aaaaab" + String(repeating: "a", count: 32)
        #expect(overlapping.rangeFast(of: "aaab")?.lowerBound == overlapping.index(overlapping.startIndex, offsetBy: 2))
        #expect(overlapping.rangeFast(of: "abba") == nil)
        #expect("short".rangeFast(of: "_previous_day") == nil)
        #expect("abc".rangeFast(of: "") == nil)
        let unicode = "🌦️\0temperature_2m"
        let match = try #require(unicode.rangeFast(of: "\0temperature"))
        #expect(unicode[match.upperBound...] == "_2m")
    }

    @Test func rangeFastOnSubstring() throws {
        let input = "☀️://first://second"
        let first = try #require(input.rangeFast(of: "://"))
        let second = try #require(input[first.upperBound...].rangeFast(of: "://"))
        #expect(input[first.upperBound..<second.lowerBound] == "first")
        #expect(input[first.upperBound..<second.lowerBound].rangeFast(of: "://") == nil)
        #expect(input[first.upperBound..<second.upperBound].rangeFast(of: "://") == second)
        #expect(input.utf8[first.upperBound..<second.upperBound].rangeFast(of: "://") == second)
        #expect(input[input.endIndex...].rangeFast(of: "://") == nil)
    }

    @Test func chunkedDownloadUsesListingMetadataWithoutHead() async throws {
        let client = HTTPClient(eventLoopGroupProvider: .singleton)
        defer { let _ = client.shutdown() }
        let file = S3List.ListV2File(name: "test.om", modificationTime: .init(1_700_000_000), fileSize: 10 * 1024 * 1024, eTag: "\"listed-etag\"")
        // Preparing the lazy body must succeed without contacting this unreachable server.
        let response = try await client.executeRetryChunked(
            .init(url: "http://127.0.0.1:1/test.om"), logger: Logger(label: "test"), file: file, deadline: .distantPast
        )
        #expect(try response.contentLength() == file.fileSize)
        #expect(response.headers.first(name: "ETag") == file.eTag)
        #expect(response.headers.lastModified?.value == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func testAwsSign() async throws {
        let url = "https://examplebucket.s3.amazonaws.com/test.txt"
        var request = HTTPClientRequest(url: url)
        request.method = .GET
        request.headers.add(name: "Range", value: "bytes=0-9")
        //request.headers.add(name: "Content-Type", value: "text/plain")
        //request.body = .bytes(ByteBuffer(string: "Hello AWS!"))

        let signer = AWSSigner(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1", service: "s3")

        let signingKey = signer.getSignatureKey(date: "20151229")
        #expect(signingKey.hex == "cbcef1ebeaefc82cce6530b9f0a9ae598846065f5c5bae0674bd5ebc4ba52d28")

        try signer.sign(request: &request, now: .init("2013-05-24T00:00:00Z", strategy: .iso8601))

        #expect(request.headers.first(name: "Authorization") == "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")

        //let response = try await app!.http.client.shared.execute(request, timeout: .seconds(10))
        //print(response.status)
        //print(try await response.body.collect(upTo: 10000).readStringImmutable()!)
    }
    
    @Test func testAwsSignClientVerify() async throws {
        let url = "https://@examplebucket.s3.amazonaws.com/test.txt"
        var request = HTTPClientRequest(url: url)
        //try request.applyS3Credentials()
        let signer = AWSSigner(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-west-2", service: "s3")
        try signer.sign(request: &request, now: Date(timeIntervalSince1970: 12345))
        #expect(request.headers["Authorization"].first == "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/19700101/us-west-2/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=d88b4ffeba0ad306663853a7280ffeda745d25ead6c775ab59af84a272dc853a")
        
        try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 12345))
        
        // SigV4 accepts exactly 15 minutes of clock skew, including subsecond checks.
        try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 13245))
        #expect(throws: AWSSigner.SigningError.requestDateOutOfRange) {
            try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 13245.5))
        }

        request.headers.replaceOrAdd(name: "Authorization", value: "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/19700101/us-west-2/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=d88b4ffeba0ad306663853a7280ffeda745d25ead6c775ab59af84a272dc853b")
        #expect(throws: AWSSigner.SigningError.invalidSignature) {
            try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 12345))
        }
    }
    
    @Test func testAwsSignClientVerifyWithMoreParams() async throws {
        let url = "https://@examplebucket.s3.amazonaws.com/?uploads&list-type=2&delimiter=%2F&prefix=data%2Ftest%2F"
        var request = HTTPClientRequest(url: url)
        request.headers = .init([("ADDITIONAL-headers", "Value%2F%2F"), ("zzzz_header", "")])
        //try request.applyS3Credentials()
        let signer = AWSSigner(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-west-2", service: "s3")
        try signer.sign(request: &request, now: Date(timeIntervalSince1970: 12345))
        #expect(request.headers["Authorization"].first == "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/19700101/us-west-2/s3/aws4_request, SignedHeaders=additional-headers;host;x-amz-content-sha256;x-amz-date;zzzz_header, Signature=20719d0a85515709f170eb36677d2115a6608bffb133c9bf3c1be76c8bdfe1da")
        
        try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 12345))
        
        // skip zzzz_header
        request.headers.replaceOrAdd(name: "Authorization", value: "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/19700101/us-west-2/s3/aws4_request, SignedHeaders=additional-headers;host;x-amz-content-sha256;x-amz-date, Signature=20719d0a85515709f170eb36677d2115a6608bffb133c9bf3c1be76c8bdfe1da")
        #expect(throws: AWSSigner.SigningError.invalidSignature) {
            try signer.verify(url: url, method: .GET, headers: request.headers, payloadHashSha256: Data().sha256Hex, now: Date(timeIntervalSince1970: 12345))
        }
    }
    
    @Test func testAwsSignClient() async throws {
        // slash in password needs to be URL encoded
        let url = "https://AKIAIOSFODNN7EXAMPLE:wJalrXUtnFEMI%2FK7MDENG%2FbPxRfiCYEXAMPLEKEY@examplebucket.s3.amazonaws.com/test.txt"
        var request = HTTPClientRequest(url: url)
        try request.applyS3Credentials()
        #expect(request.headers.contains(name: "Authorization"))
        #expect(request.url == "https://examplebucket.s3.amazonaws.com/test.txt")
    }
    
    @Test func testAwsSignClient2() throws {
        let url = "https://AKIAYawfawfawed5jdrh:FgseawfawfrVU8Dk1zTsesefsegsgW1I%2FWJ6@openmeteo.s3.amazonaws.com:8080/text.txt"
        var request = HTTPClientRequest(url: url)
        try request.applyS3Credentials()
        #expect(request.headers.contains(name: "Authorization"))
        #expect(request.url == "https://openmeteo.s3.amazonaws.com:8080/text.txt")
    }
    
    @Test func urlExtraction() throws {
        var a = "s3://AKIAYawfawfawed5jdrh:FgseawfawfrVU8Dk1zTsesefsegsgW1I%2FWJ6@openmeteo.s3.amazonaws.com:8080/text.txt".extractSchemaUserNamePasswordCleanUrl()
        #expect(a?.schema == "s3")
        #expect(a?.user == "AKIAYawfawfawed5jdrh")
        #expect(a?.password == "FgseawfawfrVU8Dk1zTsesefsegsgW1I/WJ6")
        #expect(a?.url == "https://openmeteo.s3.amazonaws.com:8080/text.txt")
        
        a = "s3://AKIAYawfawfawed5jdrh@openmeteo.s3.amazonaws.com:8080/text.txt".extractSchemaUserNamePasswordCleanUrl()
        #expect(a?.schema == "s3")
        #expect(a?.user == "AKIAYawfawfawed5jdrh")
        #expect(a?.password == nil)
        #expect(a?.url == "https://openmeteo.s3.amazonaws.com:8080/text.txt")
        
        a = "s3://127.0.0.1/text.txt".extractSchemaUserNamePasswordCleanUrl()
        #expect(a?.schema == "s3")
        #expect(a?.user == nil)
        #expect(a?.password == nil)
        #expect(a?.url == "http://127.0.0.1/text.txt")
        
        a = "file:///user/home/text.txt".extractSchemaUserNamePasswordCleanUrl()
        #expect(a?.schema == "file")
        #expect(a?.user == nil)
        #expect(a?.password == nil)
        #expect(a?.url == "/user/home/text.txt")
        
        #expect("s3://AKIAYawfawfawed5jdrh:FgseawfawfrVU8Dk1zTsesefsegsgW1I%2FWJ6@openmeteo.s3.amazonaws.com:8080/text.txt".stripHttpPassword() == "s3://openmeteo.s3.amazonaws.com:8080/text.txt")
    }

    @Test func s3BucketEndpointParsesProfilesAndCredentialOverrides() throws {
        let endpoints = S3BucketEndpoint.parseList(
            "s3://openmeteo/,s3://user:pw@example.com/bucket/@aws"
        )

        #expect(endpoints == [
            S3BucketEndpoint(rawEndpoint: "s3://openmeteo/", profile: nil),
            S3BucketEndpoint(rawEndpoint: "s3://user:pw@example.com/bucket/", profile: "aws")
        ])

        setenv("S3_CREDENTIALS_OPENMETEO_AWS", "s3://credential-bucket/", 1)
        defer { unsetenv("S3_CREDENTIALS_OPENMETEO_AWS") }

        #expect(S3BucketEndpoint.parseList("openmeteo@aws") == [
            S3BucketEndpoint(rawEndpoint: "s3://credential-bucket/", profile: "aws")
        ])
    }

    @Test func s3BucketEndpointListRedactsMultipleCredentialedEndpoints() throws {
        let endpoints = S3BucketEndpointList(
            "s3://user1:pw1@bucket-a/@aws,s3://user2:pw2@example.com/bucket/@ceph"
        )

        #expect(String(describing: endpoints) == "s3://bucket-a/,s3://example.com/bucket/")
        #expect(!String(describing: endpoints).contains("user1"))
        #expect(!String(describing: endpoints).contains("pw1"))
        #expect(!String(describing: endpoints).contains("user2"))
        #expect(!String(describing: endpoints).contains("pw2"))
    }

    @Test func s3BucketEndpointListRedactsCredentialOverrides() throws {
        setenv("S3_CREDENTIALS_OPENMETEO_AWS", "s3://override-user:override-pw@credential-bucket/", 1)
        defer { unsetenv("S3_CREDENTIALS_OPENMETEO_AWS") }

        let endpoints = S3BucketEndpointList("openmeteo@aws")

        #expect(String(describing: endpoints) == "s3://credential-bucket/")
        #expect(!String(describing: endpoints).contains("override-user"))
        #expect(!String(describing: endpoints).contains("override-pw"))
    }

    /// Single-part PUT upload.
    /// Set S3_TEST_SERVER to a URL of the form
    /// `https://ACCESS_KEY:SECRET_KEY@s3-host.tld/bucket/` to enable.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["S3_TEST_SERVER"] != nil))
    func testS3Upload() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["S3_TEST_SERVER"])
        let client = HTTPClient(eventLoopGroupProvider: .singleton)
        defer { let _ = client.shutdown() }

        let data = randomData(byteCount: 1 * 1024 * 1024)
        try await S3Uploader.upload(client: client, data: data, url: "\(server)test/s3uploader-single.bin", lastModified: .now())
    }

    /// Multipart upload — 10 MB splits into two 8 MB / 2 MB parts.
    /// Set S3_TEST_SERVER to a URL of the form
    /// `https://ACCESS_KEY:SECRET_KEY@s3-host.tld/bucket/` to enable.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["S3_TEST_SERVER"] != nil))
    func testS3UploadMultipart() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["S3_TEST_SERVER"])
        let client = HTTPClient(eventLoopGroupProvider: .singleton)
        defer { let _ = client.shutdown() }

        let data = ByteBuffer(data: randomData(byteCount: 10 * 1024 * 1024))
        let executor = LimitedConcurrencyExecutor(maxConcurrency: 8)
        try await S3Uploader.uploadMultipart(client: client, data: data, url: "\(server)test/s3uploader-multipart.bin", lastModified: .now(), executor: executor).commit(client: client)
    }
    
    /// Multipart upload — 10 MB splits into two 8 MB / 2 MB parts.
    /// Set S3_TEST_SERVER to a URL of the form
    /// `https://ACCESS_KEY:SECRET_KEY@s3-host.tld/bucket/` to enable.
    /*@Test(.enabled(if: ProcessInfo.processInfo.environment["S3_TEST_SERVER"] != nil))
    func testS3SyncUpload() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["S3_TEST_SERVER"])
        let client = HTTPClient(eventLoopGroupProvider: .singleton)
        defer { let _ = client.shutdown() }

        try await S3Uploader.uploadSync(client: client, localDirectory: "/Users/patrick/Documents/open-meteo-data/data/ecmwf_ifs025_ensemble_mean/", server: server, basePath: "test/ecmwf_ifs025_ensemble_mean/")
    }*/
    
    /// Upload three files using single-part PUT uploads.
    /// Set S3_TEST_SERVER to a URL of the form
    /// `https://ACCESS_KEY:SECRET_KEY@s3-host.tld/bucket/` to enable.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["S3_TEST_SERVER"] != nil))
    func testS3UploadThreeFiles() async throws {
        let server = try #require(ProcessInfo.processInfo.environment["S3_TEST_SERVER"])
        let client = HTTPClient(eventLoopGroupProvider: .singleton)
        defer { let _ = client.shutdown() }
        let manager = S3UploadQueue(endpoint: S3BucketEndpoint(rawEndpoint: server, profile: nil), client: client)
        let uploads: [(suffix: String, data: Data)] = [
            ("a", randomData(byteCount: 128 * 1024)),
            ("b", randomData(byteCount: 256 * 1024)),
            ("c", randomData(byteCount: 512 * 1024))
        ]

        for upload in uploads {
            await manager.upload(data: upload.data, objectName: "test/s3uploader-three-\(upload.suffix).bin", contentType: "application/octet-stream", lastModified: .now())
        }

        // Ensure all queued uploads complete before ending the test.
        await manager.finish()
    }
}

/// Fill a `Data` buffer with cryptographically random bytes.
private func randomData(byteCount: Int) -> Data {
    var data = Data(count: byteCount)
    data.withUnsafeMutableBytes { ptr in
        var rng = SystemRandomNumberGenerator()
        var i = ptr.startIndex
        while i < ptr.endIndex {
            let word = UInt64.random(in: .min ... .max, using: &rng)
            let end = min(i + 8, ptr.endIndex)
            withUnsafeBytes(of: word) { ptr[i..<end].copyBytes(from: $0.prefix(end - i)) }
            i += 8
        }
    }
    return data
}
