import XCTest
@testable import NetScope

final class NetworkTransactionStoreTests: XCTestCase {
    func testLifecycleCompletionAndFailure() {
        let store = NetworkTransactionStore(capacity: 10)
        let request = RequestSnapshot(url: URL(string: "https://api.example.com/items")!, method: "GET")
        let transaction = NetworkTransaction(request: request)

        store.recordStart(transaction)
        XCTAssertEqual(store.allTransactions().count, 1)
        XCTAssertEqual(store.transaction(id: transaction.id)?.state, .pending)

        let response = ResponseSnapshot(statusCode: 200, body: Data("ok".utf8))
        let metrics = TimingMetrics(startDate: request.timestamp, endDate: Date(), duration: 0.12)
        store.recordCompletion(id: transaction.id, response: response, metrics: metrics, isMocked: true)

        let updated = store.transaction(id: transaction.id)
        XCTAssertEqual(updated?.state, .completed)
        XCTAssertEqual(updated?.response?.statusCode, 200)
        XCTAssertEqual(updated?.isMocked, true)

        let failing = NetworkTransaction(request: request)
        store.recordStart(failing)
        store.recordFailure(
            id: failing.id,
            error: NetworkErrorSnapshot(domain: NSURLErrorDomain, code: -1009, localizedDescription: "Offline"),
            metrics: metrics,
            state: .failed
        )

        XCTAssertEqual(store.transaction(id: failing.id)?.state, .failed)
        XCTAssertEqual(store.transaction(id: failing.id)?.error?.code, -1009)
    }

    func testCapacityEvictionAndClear() {
        let store = NetworkTransactionStore(capacity: 3)

        for index in 1...5 {
            let url = URL(string: "https://api.example.com/items/\(index)")!
            store.recordStart(NetworkTransaction(request: RequestSnapshot(url: url, method: "GET")))
        }

        let items = store.allTransactions()
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map(\.request.path), ["/items/5", "/items/4", "/items/3"])

        store.clear()
        XCTAssertTrue(store.allTransactions().isEmpty)
    }

    func testFilteringAndConcurrentWrites() {
        let store = NetworkTransactionStore(capacity: 200)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.netscope.tests.store", attributes: .concurrent)

        for index in 0..<100 {
            group.enter()
            queue.async {
                let method = index % 2 == 0 ? "GET" : "POST"
                let url = URL(string: "https://api.example.com/v1/resource/\(index)")!
                let tx = NetworkTransaction(request: RequestSnapshot(url: url, method: method))
                store.recordStart(tx)
                let statusCode = index % 2 == 0 ? 200 : 404
                store.recordCompletion(
                    id: tx.id,
                    response: ResponseSnapshot(statusCode: statusCode),
                    metrics: TimingMetrics(startDate: tx.request.timestamp, duration: 0.05)
                )
                group.leave()
            }
        }

        group.wait()

        XCTAssertEqual(store.allTransactions().count, 100)
        XCTAssertEqual(store.filteredTransactions(method: .get).count, 50)
        XCTAssertEqual(store.filteredTransactions(status: .clientError).count, 50)
        XCTAssertEqual(store.filteredTransactions(status: .errors).count, 50)
        XCTAssertEqual(store.filteredTransactions(searchText: "resource/42").count, 1)
    }
}
