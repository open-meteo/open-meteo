import Testing
@testable import OmFileIO


@Suite struct S3TimeTests {
    @Test func internetDateTimeOffsets() {
        for input in ["2024-02-29T00:00:00Z", "2024-02-29T05:30:00+05:30", "2024-02-28T16:00:00.123456-0800"] {
            #expect(input.parseInternetDateTime()?.timeIntervalSince1970 == 1_709_164_800)
        }
        for input in ["2023-02-29T00:00:00Z", "2024-02-29T00:00:00", "2024-02-29T00:00:00.Z",
                      "2024-02-29T00:00:00.123", "2024-02-29T00:00:00+00:60", "2024-02-29T00:00:00Zx"] {
            #expect(input.parseInternetDateTime() == nil)
        }
    }

    @Test func awsDate() {
        #expect("20240229T000000Z".parseAWSDate()?.timeIntervalSince1970 == 1_709_164_800)
        for input in ["20230229T000000Z", "20240229T240000Z", "20240229T000000", "20240229 000000Z", "20240229T00000+Z"] {
            #expect(input.parseAWSDate() == nil)
        }
    }

    @Test func s3XmlDate() throws {
        let date = try "2026-08-19T09:38:57.123Z".parseXmlS3Date()
        #expect(date.iso8601_YYYY_MM_dd_HH_mm_ss == "2026-08-19T09:38:57")
    }
    
    @Test func lastHttpModifiedDate() throws {
        let a = try "Wed, 19 Aug 2026 19:38:12 GMT".parseLastModifiedDate()
        #expect(a.iso8601_YYYY_MM_dd_HH_mm_ss == "2026-08-19T19:38:12")
        #expect(a.lastModifiedHttpDateFormat == "Wed, 19 Aug 2026 19:38:12 GMT")
        #expect(throws: (any Error).self) { try "Mon, 31 Feb 2025 19:38:12 GMT".parseLastModifiedDate() }
        #expect(throws: (any Error).self) { try "Wed, 19 Aug 2026 19-38-12 GMT".parseLastModifiedDate() }
    }
}
