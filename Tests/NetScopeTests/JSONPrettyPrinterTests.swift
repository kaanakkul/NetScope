import XCTest
@testable import NetScope

final class JSONPrettyPrinterTests: XCTestCase {
    func testFormatSortsKeysAndPrettyPrints() {
        let raw = Data("{\"z\":1,\"a\":\"hello\"}".utf8)
        let formatted = JSONPrettyPrinter.format(raw)

        XCTAssertNotNil(formatted)
        let expected = "{\n  \"a\" : \"hello\",\n  \"z\" : 1\n}"
        XCTAssertEqual(formatted, expected)
    }

    func testFormatReturnsNilForInvalidOrEmptyJSON() {
        XCTAssertNil(JSONPrettyPrinter.format(Data()))
        XCTAssertNil(JSONPrettyPrinter.format(Data("not json".utf8)))
    }

    func testDisplayBodyFallbacksAndTruncation() {
        XCTAssertNil(JSONPrettyPrinter.displayBody(for: nil))
        XCTAssertNil(JSONPrettyPrinter.displayBody(for: Data()))

        let plain = JSONPrettyPrinter.displayBody(for: Data("plain text".utf8))
        XCTAssertEqual(plain?.text, "plain text")
        XCTAssertEqual(plain?.isPrettyJSON, false)
        XCTAssertEqual(plain?.isTruncated, false)

        let binary = JSONPrettyPrinter.displayBody(for: Data([0xFF, 0xFE, 0x80, 0x81]))
        XCTAssertEqual(binary?.text, "Binary data (4 bytes)")
        XCTAssertEqual(binary?.isPrettyJSON, false)

        let longText = String(repeating: "a", count: 50)
        let truncated = JSONPrettyPrinter.displayBody(for: Data(longText.utf8), maxBytes: 10)
        XCTAssertEqual(truncated?.isTruncated, true)
        XCTAssertEqual(truncated?.text.count, 10)
    }
}
