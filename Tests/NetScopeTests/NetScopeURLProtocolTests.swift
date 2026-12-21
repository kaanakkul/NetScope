import XCTest
@testable import NetScope

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    nonisolated(unsafe) static var capturedRequests: [URLRequest] = []

    static func reset() {
        lock.lock()
        handler = nil
        capturedRequests.removeAll()
        lock.unlock()
    }

    static func lastRequest() -> URLRequest? {
        lock.lock()
        let last = capturedRequests.last
        lock.unlock()
        return last
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        Self.capturedRequests.append(request)
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            let error = NSError(domain: "StubURLProtocol", code: -1, userInfo: nil)
            client?.urlProtocol(self, didFailWithError: error)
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

private struct TestBlockInterceptor: NetworkInterceptor {
    func intercept(request: RequestSnapshot) -> InterceptAction {
        .block(code: 451, reason: "Blocked offline")
    }
}

private struct TestMockInterceptor: NetworkInterceptor {
    func intercept(request: RequestSnapshot) -> InterceptAction {
        .mock(
            MockResponse(
                statusCode: 201,
                headers: ["Content-Type": "application/json"],
                body: Data("{\"mocked\":true}".utf8)
            )
        )
    }
}

final class NetScopeURLProtocolTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        NetScope.shared.pipeline.removeAll()
        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.ruleStore.setThrottleProfile(.disabled)
        NetScope.shared.clear()
        ForwardingSessionCoordinator.shared.configureForwardingProtocolClasses([StubURLProtocol.self])
    }

    override func tearDown() {
        NetScope.shared.stop()
        NetScope.shared.pipeline.removeAll()
        NetScope.shared.ruleStore.deleteAll()
        NetScope.shared.ruleStore.setThrottleProfile(.disabled)
        NetScope.shared.clear()
        StubURLProtocol.reset()
        ForwardingSessionCoordinator.shared.configureForwardingProtocolClasses(nil)
        super.tearDown()
    }

    func testAutomaticInterceptionCapturesGetRequestAndRedactsStoredHeaders() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))

        let url = URL(string: "https://api.example.com/v1/profile")!
        let payload = Data("{\"name\":\"Ada\"}".utf8)
        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer real-secret")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json", "Set-Cookie": "sid=abc"]
            )!
            return (response, payload)
        }

        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.setValue("Bearer real-secret", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        XCTAssertEqual(data, payload)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        let transactions = NetScope.shared.store.allTransactions()
        XCTAssertEqual(transactions.count, 1)
        let captured = try XCTUnwrap(transactions.first)
        XCTAssertEqual(captured.state, .completed)
        XCTAssertEqual(captured.request.method, "GET")
        XCTAssertEqual(captured.request.headers["Authorization"], "[REDACTED]")
        XCTAssertEqual(captured.response?.statusCode, 200)
        XCTAssertEqual(captured.response?.body, payload)
        XCTAssertEqual(captured.response?.headers["Set-Cookie"], "[REDACTED]")
        XCTAssertNotNil(captured.metrics.duration)
    }

    func testPostBodyStreamIsCapturedAndPreservedOnWire() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))

        let bodyData = Data("{\"hello\":\"stream\"}".utf8)
        let url = URL(string: "https://api.example.com/v1/messages")!
        var forwardedBody: Data?

        StubURLProtocol.handler = { request in
            if let httpBody = request.httpBody {
                forwardedBody = httpBody
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 {
                        data.append(buffer, count: count)
                    } else {
                        break
                    }
                }
                forwardedBody = data
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 201,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data("{\"ok\":true}".utf8))
        }

        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBodyStream = InputStream(data: bodyData)

        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 201)
        XCTAssertEqual(forwardedBody, bodyData)

        let captured = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertEqual(captured.request.body, bodyData)
        XCTAssertEqual(captured.request.bodySize, bodyData.count)
    }

    func testIgnoredHostsAreSkipped() async throws {
        let config = NetScopeConfiguration(
            ignoredHosts: ["telemetry.example.com"],
            enableAutomaticInterception: true
        )
        NetScope.shared.start(configuration: config)

        let url = URL(string: "https://telemetry.example.com/ping")!
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [NetScopeURLProtocol.self, StubURLProtocol.self]
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (response, Data())
        }

        _ = try await session.data(from: url)
        XCTAssertTrue(NetScope.shared.store.allTransactions().isEmpty)
    }

    func testPipelineBlockAndMockEndToEnd() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))
        NetScope.shared.pipeline.add(TestBlockInterceptor())

        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        let url = URL(string: "https://api.example.com/secure")!
        do {
            _ = try await session.data(from: url)
            XCTFail("Expected blocked error")
        } catch let error as NSError {
            XCTAssertEqual(error.code, 451)
        }

        let blockedTx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertEqual(blockedTx.state, .blocked)

        NetScope.shared.pipeline.removeAll()
        NetScope.shared.clear()
        NetScope.shared.pipeline.add(TestMockInterceptor())

        let (mockData, mockResponse) = try await session.data(from: url)
        XCTAssertEqual((mockResponse as? HTTPURLResponse)?.statusCode, 201)
        XCTAssertEqual(mockData, Data("{\"mocked\":true}".utf8))

        let mockedTx = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertEqual(mockedTx.state, .completed)
        XCTAssertEqual(mockedTx.isMocked, true)
    }

    func testManualInjectionWithoutAutomaticInterception() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: false))

        let config = URLSessionConfiguration.ephemeral
        NetScope.shared.inject(into: config)
        XCTAssertTrue(config.protocolClasses?.contains(where: { $0 == NetScopeURLProtocol.self }) == true)

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (response, Data("manual".utf8))
        }

        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (data, _) = try await session.data(from: URL(string: "https://api.example.com/manual")!)
        XCTAssertEqual(data, Data("manual".utf8))
        XCTAssertEqual(NetScope.shared.store.allTransactions().count, 1)
    }

    func testReplayUsesOriginalUnredactedHeaders() async throws {
        NetScope.shared.start(configuration: NetScopeConfiguration(enableAutomaticInterception: true))

        let url = URL(string: "https://api.example.com/v1/account")!
        let replayExpectation = expectation(description: "replay completed")
        var observedAuthHeaders: [String?] = []

        StubURLProtocol.handler = { request in
            observedAuthHeaders.append(request.value(forHTTPHeaderField: "Authorization"))
            if observedAuthHeaders.count == 2 {
                replayExpectation.fulfill()
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data("{\"ok\":true}".utf8))
        }

        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.setValue("Bearer real-secret", forHTTPHeaderField: "Authorization")
        _ = try await session.data(for: request)

        let captured = try XCTUnwrap(NetScope.shared.store.allTransactions().first)
        XCTAssertEqual(captured.request.headers["Authorization"], "[REDACTED]")

        NetScope.shared.replay(captured)
        await fulfillment(of: [replayExpectation], timeout: 3)

        XCTAssertEqual(observedAuthHeaders, ["Bearer real-secret", "Bearer real-secret"])

        let allTransactions = NetScope.shared.store.allTransactions()
        XCTAssertEqual(allTransactions.count, 2)
        XCTAssertEqual(allTransactions.first?.request.headers["Authorization"], "[REDACTED]")

        NetScope.shared.clear()
        XCTAssertNil(NetScope.shared.store.wireRequest(for: captured.id))
    }
}
