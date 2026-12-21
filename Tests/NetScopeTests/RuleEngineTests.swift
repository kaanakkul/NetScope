import XCTest
@testable import NetScope

private final class RuleStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func reset() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "RuleStub", code: -1, userInfo: nil))
            return
        }

        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class RuleEngineTests: XCTestCase {
    private var isolatedSuiteName = ""

    override func setUp() {
        super.setUp()
        isolatedSuiteName = "com.netscope.tests.\(UUID().uuidString)"
        RuleStubURLProtocol.reset()
        NetScope.shared.pipeline.removeAll()
        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.ruleStore.setThrottleProfile(.disabled)
        NetScope.shared.clear()
        ForwardingSessionCoordinator.shared.configureForwardingProtocolClasses([RuleStubURLProtocol.self])
    }

    override func tearDown() {
        NetScope.shared.stop()
        NetScope.shared.pipeline.removeAll()
        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.ruleStore.setThrottleProfile(.disabled)
        NetScope.shared.clear()
        RuleStubURLProtocol.reset()
        ForwardingSessionCoordinator.shared.configureForwardingProtocolClasses(nil)
        UserDefaults.standard.removePersistentDomain(forName: isolatedSuiteName)
        super.tearDown()
    }

    func testRuleMatcherSupportsAllModesAndMethodFiltering() {
        let request = RequestSnapshot(
            url: URL(string: "https://api.example.com/v1/users/42/profile")!,
            method: "GET"
        )

        XCTAssertTrue(RuleMatcher(hostPattern: "example.com", pathPattern: "users", matchMode: .contains, method: "GET").matches(request))
        XCTAssertFalse(RuleMatcher(hostPattern: "example.com", pathPattern: "users", matchMode: .contains, method: "POST").matches(request))
        XCTAssertTrue(RuleMatcher(hostPattern: "*.example.com", pathPattern: "/v1/users/42/profile", matchMode: .exact).matches(request))
        XCTAssertFalse(RuleMatcher(pathPattern: "/v1/users", matchMode: .exact).matches(request))
        XCTAssertTrue(RuleMatcher(pathPattern: "/v1/users", matchMode: .prefix).matches(request))
        XCTAssertTrue(RuleMatcher(pathPattern: "/v1/users/*/profile", matchMode: .wildcard).matches(request))
    }

    func testRuleStorePersistenceAndMockFactory() {
        let defaults = UserDefaults(suiteName: isolatedSuiteName)!
        let store = RuleStore(userDefaults: defaults, storageKeyPrefix: "test")

        let tx = NetworkTransaction(
            request: RequestSnapshot(
                url: URL(string: "https://api.example.com/v1/orders")!,
                method: "POST"
            ),
            response: ResponseSnapshot(
                statusCode: 201,
                headers: ["Content-Type": "application/json"],
                body: Data("{\"id\":7}".utf8)
            ),
            state: .completed
        )

        let mockRule = NetworkRule.mockFrom(transaction: tx)
        store.add(mockRule)
        store.setThrottleProfile(.threeG)

        let reloaded = RuleStore(userDefaults: defaults, storageKeyPrefix: "test")
        XCTAssertEqual(reloaded.allRules().count, 1)
        XCTAssertEqual(reloaded.allRules().first?.name, "Mock /v1/orders")
        XCTAssertEqual(reloaded.currentThrottleProfile(), .threeG)

        reloaded.toggle(id: mockRule.id)
        XCTAssertEqual(reloaded.activeRulesCount, 0)

        reloaded.delete(id: mockRule.id)
        XCTAssertTrue(reloaded.allRules().isEmpty)
    }

    func testBlockMockAndTimeoutRulesEndToEnd() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))
        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        let url = URL(string: "https://api.example.com/v1/secret")!

        NetScope.shared.ruleStore.add(
            NetworkRule(
                name: "Block Secret",
                matcher: RuleMatcher(pathPattern: "/v1/secret", matchMode: .exact),
                action: .block(code: 403, reason: "Rule Blocked")
            )
        )

        do {
            _ = try await session.data(from: url)
            XCTFail("Expected block error")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 403)
        }
        let blockedTx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertEqual(blockedTx.state, .blocked)
        XCTAssertEqual(blockedTx.appliedRuleName, "Block Secret")

        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.clear()
        NetScope.shared.ruleStore.add(
            NetworkRule(
                name: "Mock Secret",
                matcher: RuleMatcher(pathPattern: "/v1/secret", matchMode: .exact),
                action: .mock(statusCode: 200, headers: ["Content-Type": "application/json"], bodyText: "{\"ok\":true}", delaySeconds: 0)
            )
        )

        let (mockData, mockResponse) = try await session.data(from: url)
        XCTAssertEqual((mockResponse as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(mockData, Data("{\"ok\":true}".utf8))
        let mockedTx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertTrue(mockedTx.isMocked)
        XCTAssertEqual(mockedTx.appliedRuleName, "Mock Secret")

        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.clear()
        NetScope.shared.ruleStore.add(
            NetworkRule(
                name: "Fast Timeout",
                matcher: RuleMatcher(pathPattern: "/v1/secret", matchMode: .exact),
                action: .timeout(afterSeconds: 0.05)
            )
        )

        do {
            _ = try await session.data(from: url)
            XCTFail("Expected timeout error")
        } catch let error as NSError {
            XCTAssertEqual(error.code, NSURLErrorTimedOut)
        }
        let timedOutTx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertTrue(timedOutTx.didTimeout)
        XCTAssertEqual(timedOutTx.appliedRuleName, "Fast Timeout")
    }

    func testRewriteRequestAndResponseAndOfflineThrottle() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))
        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        let url = URL(string: "https://api.example.com/v1/items")!
        var seenHeader: String?
        var seenBody: Data?

        RuleStubURLProtocol.handler = { request in
            seenHeader = request.value(forHTTPHeaderField: "X-Injected")
            if let httpBody = request.httpBody {
                seenBody = httpBody
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 { data.append(buffer, count: count) } else { break }
                }
                seenBody = data
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            return (response, Data("{\"server\":true}".utf8))
        }

        NetScope.shared.ruleStore.add(
            NetworkRule(
                name: "Rewrite Req",
                matcher: RuleMatcher(pathPattern: "/v1/items", matchMode: .exact),
                action: .rewriteRequest(headers: ["X-Injected": "yes"], bodyText: "{\"rewritten\":1}", method: nil, delaySeconds: 0)
            )
        )
        NetScope.shared.ruleStore.add(
            NetworkRule(
                name: "Rewrite Res",
                matcher: RuleMatcher(pathPattern: "/v1/items", matchMode: .exact),
                action: .rewriteResponse(statusCode: 202, headers: ["X-Res": "mod"], bodyText: "{\"client\":true}", delaySeconds: 0)
            )
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data("{\"orig\":1}".utf8)

        let (data, response) = try await session.data(for: request)
        XCTAssertEqual(seenHeader, "yes")
        XCTAssertEqual(seenBody, Data("{\"rewritten\":1}".utf8))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 202)
        XCTAssertEqual(data, Data("{\"client\":true}".utf8))

        let tx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertTrue(tx.isModified)

        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.ruleStore.setThrottleProfile(.offline)

        do {
            _ = try await session.data(from: url)
            XCTFail("Expected offline error")
        } catch let error as NSError {
            XCTAssertEqual(error.code, NSURLErrorNotConnectedToInternet)
        }
    }
}
