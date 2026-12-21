import XCTest
@testable import NetScope

private struct HeaderInjectInterceptor: NetworkInterceptor {
    let headers: [String: String]

    func intercept(request: RequestSnapshot) -> InterceptAction {
        .proceed(RequestMutation(headers: headers))
    }
}

private struct BlockInterceptor: NetworkInterceptor {
    let blockedHost: String

    func intercept(request: RequestSnapshot) -> InterceptAction {
        if request.host == blockedHost {
            return .block(code: 403, reason: "Blocked by test")
        }
        return .proceed(nil)
    }
}

private struct MockInterceptor: NetworkInterceptor {
    let targetPath: String
    let mock: MockResponse

    func intercept(request: RequestSnapshot) -> InterceptAction {
        if request.path == targetPath {
            return .mock(mock)
        }
        return .proceed(nil)
    }
}

private struct ResponseOverrideInterceptor: NetworkInterceptor {
    let statusCode: Int
    let body: Data

    func intercept(response: ResponseSnapshot, for request: RequestSnapshot) -> ResponseMutation? {
        ResponseMutation(statusCode: statusCode, headers: ["X-Mutated": "true"], body: body)
    }
}

final class PipelineTests: XCTestCase {
    func testRequestMutationAndBlockStopEvaluation() {
        let pipeline = NetworkPipeline()
        pipeline.add(HeaderInjectInterceptor(headers: ["X-Trace": "abc"]))
        pipeline.add(BlockInterceptor(blockedHost: "blocked.example.com"))

        let allowed = RequestSnapshot(
            url: URL(string: "https://api.example.com/data")!,
            method: "GET"
        )
        let allowedAction = pipeline.evaluateRequest(allowed)
        guard case .proceed(let mutation) = allowedAction else {
            return XCTFail("Expected proceed action")
        }
        XCTAssertEqual(mutation?.headers?["X-Trace"], "abc")

        let blocked = RequestSnapshot(
            url: URL(string: "https://blocked.example.com/data")!,
            method: "GET"
        )
        let blockedAction = pipeline.evaluateRequest(blocked)
        XCTAssertEqual(blockedAction, .block(code: 403, reason: "Blocked by test"))
    }

    func testMockResponseAndRemoveAll() {
        let pipeline = NetworkPipeline()
        let mock = MockResponse(statusCode: 201, body: Data("{\"mock\":true}".utf8))
        pipeline.add(MockInterceptor(targetPath: "/mock", mock: mock))

        XCTAssertTrue(pipeline.hasInterceptors)
        let request = RequestSnapshot(url: URL(string: "https://api.example.com/mock")!, method: "GET")
        XCTAssertEqual(pipeline.evaluateRequest(request), .mock(mock))

        pipeline.removeAll()
        XCTAssertFalse(pipeline.hasInterceptors)
        XCTAssertEqual(pipeline.evaluateRequest(request), .proceed(nil))
    }

    func testResponseMutation() {
        let pipeline = NetworkPipeline()
        let replacementBody = Data("{\"updated\":true}".utf8)
        pipeline.add(ResponseOverrideInterceptor(statusCode: 202, body: replacementBody))

        let request = RequestSnapshot(url: URL(string: "https://api.example.com/item")!, method: "GET")
        let response = ResponseSnapshot(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data("{}".utf8))

        let evaluated = pipeline.evaluateResponse(response, for: request)
        XCTAssertEqual(evaluated.response.statusCode, 202)
        XCTAssertEqual(evaluated.response.headers["X-Mutated"], "true")
        XCTAssertEqual(evaluated.response.body, replacementBody)
        XCTAssertEqual(evaluated.response.bodySize, replacementBody.count)
    }
}
