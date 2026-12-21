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

    func testHighlightedJSONPreservesCharactersAndHandlesOversizedInput() {
        let json = "{\n  \"active\" : true,\n  \"count\" : 42,\n  \"name\" : \"NetScope\",\n  \"note\" : null\n}"
        let highlighted = JSONPrettyPrinter.highlightedJSON(json)
        XCTAssertEqual(String(highlighted.characters), json)

        let plain = JSONPrettyPrinter.highlightedJSON("not json")
        XCTAssertEqual(String(plain.characters), "not json")

        let oversized = String(repeating: "x", count: 70_000)
        let fallback = JSONPrettyPrinter.highlightedJSON(oversized)
        XCTAssertEqual(String(fallback.characters).count, 70_000)
    }

    func testHighlightedJSONColorsTokens() {
        let highlighted = JSONPrettyPrinter.highlightedJSON("\"id\" : 7")
        let coloredRuns = highlighted.runs.filter { $0.foregroundColor != nil }
        XCTAssertEqual(coloredRuns.count, 3)
        XCTAssertEqual(String(highlighted.characters), "\"id\" : 7")
    }

    func testHighlightedJSONLinesSplitsOnNewlines() {
        let lines = JSONPrettyPrinter.highlightedJSONLines("{\n  \"a\" : 1\n}")
        XCTAssertEqual(lines.map { String($0.characters) }, ["{", "  \"a\" : 1", "}"])
    }

    func testHighlightedJSONHandlesLargeInputQuickly() throws {
        let items = (0..<4_000).map { "{\"id\":\($0),\"name\":\"item\($0)\",\"active\":true}" }
        let data = Data("[\(items.joined(separator: ","))]".utf8)
        let pretty = try XCTUnwrap(JSONPrettyPrinter.format(data))
        XCTAssertGreaterThan(pretty.utf8.count, 100_000)

        let start = Date()
        let highlighted = JSONPrettyPrinter.highlightedJSON(pretty)
        XCTAssertEqual(String(highlighted.characters), pretty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
