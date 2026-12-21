import Foundation

// MARK: - Mutations & Actions

public struct RequestMutation: Sendable, Equatable {
    public var url: URL?
    public var method: String?
    public var headers: [String: String]?
    public var body: Data?
    public var delay: TimeInterval

    public init(
        url: URL? = nil,
        method: String? = nil,
        headers: [String: String]? = nil,
        body: Data? = nil,
        delay: TimeInterval = 0
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.delay = max(0, delay)
    }
}

public struct MockResponse: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data?
    public let delay: TimeInterval

    public init(
        statusCode: Int = 200,
        headers: [String: String] = ["Content-Type": "application/json"],
        body: Data? = nil,
        delay: TimeInterval = 0
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.delay = max(0, delay)
    }
}

public struct ResponseMutation: Sendable, Equatable {
    public var statusCode: Int?
    public var headers: [String: String]?
    public var body: Data?
    public var delay: TimeInterval

    public init(
        statusCode: Int? = nil,
        headers: [String: String]? = nil,
        body: Data? = nil,
        delay: TimeInterval = 0
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.delay = max(0, delay)
    }
}

public enum InterceptAction: Sendable, Equatable {
    case proceed(RequestMutation?)
    case mock(MockResponse)
    case block(code: Int, reason: String)
    case timeout(after: TimeInterval)
}

// MARK: - Protocol

public protocol NetworkInterceptor: Sendable {
    func intercept(request: RequestSnapshot) -> InterceptAction
    func intercept(response: ResponseSnapshot, for request: RequestSnapshot) -> ResponseMutation?
}

public extension NetworkInterceptor {
    func intercept(request: RequestSnapshot) -> InterceptAction {
        .proceed(nil)
    }

    func intercept(response: ResponseSnapshot, for request: RequestSnapshot) -> ResponseMutation? {
        nil
    }
}

// MARK: - Pipeline

public final class NetworkPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private var interceptors: [any NetworkInterceptor] = []

    public init() {}

    public func add(_ interceptor: any NetworkInterceptor) {
        lock.lock()
        interceptors.append(interceptor)
        lock.unlock()
    }

    public func removeAll() {
        lock.lock()
        interceptors.removeAll()
        lock.unlock()
    }

    public var hasInterceptors: Bool {
        lock.lock()
        let result = !interceptors.isEmpty
        lock.unlock()
        return result
    }

    public func evaluateRequest(_ request: RequestSnapshot) -> InterceptAction {
        lock.lock()
        let currentInterceptors = interceptors
        lock.unlock()

        var workingRequest = request
        var accumulatedMutation: RequestMutation?

        for interceptor in currentInterceptors {
            switch interceptor.intercept(request: workingRequest) {
            case .block(let code, let reason):
                return .block(code: code, reason: reason)
            case .timeout(let after):
                return .timeout(after: after)
            case .mock(let mockResponse):
                return .mock(mockResponse)
            case .proceed(let mutation):
                guard let mutation else {
                    continue
                }
                var merged = accumulatedMutation ?? RequestMutation()
                if let url = mutation.url {
                    merged.url = url
                }
                if let method = mutation.method {
                    merged.method = method
                }
                if let headers = mutation.headers {
                    var updatedHeaders = merged.headers ?? workingRequest.headers
                    for (key, value) in headers {
                        updatedHeaders[key] = value
                    }
                    merged.headers = updatedHeaders
                }
                if let body = mutation.body {
                    merged.body = body
                }
                merged.delay += mutation.delay
                accumulatedMutation = merged

                workingRequest = RequestSnapshot(
                    url: merged.url ?? workingRequest.url,
                    method: merged.method ?? workingRequest.method,
                    headers: merged.headers ?? workingRequest.headers,
                    body: merged.body ?? workingRequest.body,
                    timestamp: workingRequest.timestamp
                )
            }
        }

        return .proceed(accumulatedMutation)
    }

    public func evaluateResponse(
        _ response: ResponseSnapshot,
        for request: RequestSnapshot
    ) -> (response: ResponseSnapshot, delay: TimeInterval) {
        lock.lock()
        let currentInterceptors = interceptors
        lock.unlock()

        var workingResponse = response
        var totalDelay: TimeInterval = 0

        for interceptor in currentInterceptors {
            guard let mutation = interceptor.intercept(response: workingResponse, for: request) else {
                continue
            }

            let updatedStatus = mutation.statusCode ?? workingResponse.statusCode
            var updatedHeaders = workingResponse.headers
            if let headerOverrides = mutation.headers {
                for (key, value) in headerOverrides {
                    updatedHeaders[key] = value
                }
            }
            let updatedBody = mutation.body ?? workingResponse.body
            let updatedMimeType = updatedHeaders.first {
                $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame
            }?.value ?? workingResponse.mimeType

            workingResponse = ResponseSnapshot(
                statusCode: updatedStatus,
                headers: updatedHeaders,
                body: updatedBody,
                bodySize: updatedBody?.count ?? workingResponse.bodySize,
                mimeType: updatedMimeType,
                timestamp: workingResponse.timestamp
            )
            totalDelay += mutation.delay
        }

        return (workingResponse, totalDelay)
    }
}
