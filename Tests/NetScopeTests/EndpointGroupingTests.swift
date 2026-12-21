import XCTest
@testable import NetScope

final class EndpointGroupingTests: XCTestCase {
    func testNormalizeNumericUUIDAndHexSegments() {
        XCTAssertEqual(EndpointNormalizer.normalizePath("/users/12345/orders/99"), "/users/:id/orders/:id")
        XCTAssertEqual(
            EndpointNormalizer.normalizePath("/items/550e8400-e29b-41d4-a716-446655440000"),
            "/items/:uuid"
        )
        XCTAssertEqual(
            EndpointNormalizer.normalizePath("/sessions/507f1f77bcf86cd799439011/details"),
            "/sessions/:id/details"
        )
        XCTAssertEqual(EndpointNormalizer.normalizePath(""), "/")
        XCTAssertEqual(EndpointNormalizer.normalizePath("/health/check"), "/health/check")
    }

    func testGroupingOrdersByLatestTimestampAndCalculatesMetrics() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let first = NetworkTransaction(
            request: RequestSnapshot(
                url: URL(string: "https://api.example.com/users/10")!,
                method: "GET",
                timestamp: baseDate
            ),
            response: ResponseSnapshot(statusCode: 200),
            metrics: TimingMetrics(startDate: baseDate, endDate: baseDate.addingTimeInterval(0.2), duration: 0.2),
            state: .completed
        )

        let second = NetworkTransaction(
            request: RequestSnapshot(
                url: URL(string: "https://api.example.com/users/20")!,
                method: "GET",
                timestamp: baseDate.addingTimeInterval(5)
            ),
            response: ResponseSnapshot(statusCode: 500),
            metrics: TimingMetrics(startDate: baseDate.addingTimeInterval(5), endDate: baseDate.addingTimeInterval(5.4), duration: 0.4),
            state: .completed
        )

        let third = NetworkTransaction(
            request: RequestSnapshot(
                url: URL(string: "https://api.example.com/orders")!,
                method: "POST",
                timestamp: baseDate.addingTimeInterval(10)
            ),
            metrics: TimingMetrics(startDate: baseDate.addingTimeInterval(10)),
            state: .failed
        )

        let groups = EndpointNormalizer.group([first, second, third])

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].normalizedPath, "/orders")
        XCTAssertEqual(groups[0].count, 1)
        XCTAssertEqual(groups[0].failureCount, 1)
        XCTAssertNil(groups[0].averageDuration)

        XCTAssertEqual(groups[1].normalizedPath, "/users/:id")
        XCTAssertEqual(groups[1].count, 2)
        XCTAssertEqual(groups[1].failureCount, 1)
        XCTAssertEqual(groups[1].transactions.first?.id, second.id)
        XCTAssertEqual(groups[1].averageDuration ?? 0, 0.3, accuracy: 0.0001)
    }
}
