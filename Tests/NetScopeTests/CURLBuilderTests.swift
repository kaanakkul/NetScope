import XCTest
@testable import NetScope

final class CURLBuilderTests: XCTestCase {
    func testGetRequestWithQueryParameters() {
        let url = URL(string: "https://api.example.com/v1/users?page=2&limit=20")!
        let request = RequestSnapshot(
            url: url,
            method: "get",
            headers: ["Accept": "application/json"]
        )

        let curl = CURLBuilder.build(from: request)

        XCTAssertTrue(curl.contains("curl"))
        XCTAssertTrue(curl.contains("-X 'GET'"))
        XCTAssertTrue(curl.contains("-H 'Accept: application/json'"))
        XCTAssertTrue(curl.contains("'https://api.example.com/v1/users?page=2&limit=20'"))
        XCTAssertFalse(curl.contains("--data-raw"))
    }

    func testPostRequestWithJSONBodyAndHeaderRedaction() {
        let url = URL(string: "https://api.example.com/v1/login")!
        let body = Data("{\"email\":\"user@example.com\"}".utf8)
        let request = RequestSnapshot(
            url: url,
            method: "POST",
            headers: [
                "authorization": "Bearer secret-token",
                "Content-Type": "application/json",
                "X-Api-Key": "top-secret"
            ],
            body: body
        )

        let curl = CURLBuilder.build(
            from: request,
            redactedHeaders: ["Authorization", "x-api-key"]
        )

        XCTAssertTrue(curl.contains("-X 'POST'"))
        XCTAssertTrue(curl.contains("-H 'authorization: [REDACTED]'"))
        XCTAssertTrue(curl.contains("-H 'X-Api-Key: [REDACTED]'"))
        XCTAssertTrue(curl.contains("-H 'Content-Type: application/json'"))
        XCTAssertTrue(curl.contains("--data-raw '{\"email\":\"user@example.com\"}'"))
        XCTAssertFalse(curl.contains("secret-token"))
        XCTAssertFalse(curl.contains("top-secret"))
    }

    func testSingleQuoteEscapingInBodyAndHeaders() {
        let url = URL(string: "https://api.example.com/notes")!
        let body = Data("{\"text\":\"it's working\"}".utf8)
        let request = RequestSnapshot(
            url: url,
            method: "POST",
            headers: ["X-Note": "don't fail"],
            body: body
        )

        let curl = CURLBuilder.build(from: request)

        XCTAssertTrue(curl.contains("-H 'X-Note: don'\\''t fail'"))
        XCTAssertTrue(curl.contains("--data-raw '{\"text\":\"it'\\''s working\"}'"))
    }

    func testBinaryBodyUsesDataBinaryFallback() {
        let url = URL(string: "https://api.example.com/upload")!
        let binaryData = Data([0xFF, 0xFE, 0x00, 0x81])
        let request = RequestSnapshot(
            url: url,
            method: "PUT",
            body: binaryData
        )

        let curl = CURLBuilder.build(from: request)

        XCTAssertTrue(curl.contains("--data-binary '@<binary-body>'"))
    }
}
