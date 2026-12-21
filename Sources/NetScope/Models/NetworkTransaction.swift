import Foundation

// MARK: - State

public enum TransactionState: String, Sendable, Equatable {
    case pending
    case completed
    case failed
    case blocked
}

public enum StatusCategory: Sendable, Equatable {
    case informational
    case success
    case redirection
    case clientError
    case serverError
    case unknown
}

// MARK: - Request

public struct RequestSnapshot: Sendable, Equatable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let bodySize: Int
    public let timestamp: Date

    public init(
        url: URL,
        method: String,
        headers: [String: String] = [:],
        body: Data? = nil,
        bodySize: Int? = nil,
        timestamp: Date = Date()
    ) {
        self.url = url
        self.method = method.uppercased()
        self.headers = headers
        self.body = body
        self.bodySize = bodySize ?? body?.count ?? 0
        self.timestamp = timestamp
    }

    public var host: String {
        url.host ?? ""
    }

    public var path: String {
        let value = url.path
        return value.isEmpty ? "/" : value
    }

    public var queryItems: [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    public var contentType: String? {
        headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
    }

    public var bodyText: String? {
        guard let body, !body.isEmpty else {
            return nil
        }
        return String(data: body, encoding: .utf8)
    }
}

// MARK: - Response

public struct ResponseSnapshot: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data?
    public let bodySize: Int
    public let mimeType: String?
    public let timestamp: Date

    public init(
        statusCode: Int,
        headers: [String: String] = [:],
        body: Data? = nil,
        bodySize: Int? = nil,
        mimeType: String? = nil,
        timestamp: Date = Date()
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.bodySize = bodySize ?? body?.count ?? 0
        self.mimeType = mimeType
        self.timestamp = timestamp
    }

    public var statusCategory: StatusCategory {
        switch statusCode {
        case 100...199:
            return .informational
        case 200...299:
            return .success
        case 300...399:
            return .redirection
        case 400...499:
            return .clientError
        case 500...599:
            return .serverError
        default:
            return .unknown
        }
    }

    public var bodyText: String? {
        guard let body, !body.isEmpty else {
            return nil
        }
        return String(data: body, encoding: .utf8)
    }
}

// MARK: - Metrics

public struct TimingPhase: Sendable, Equatable, Identifiable {
    public let name: String
    public let offset: TimeInterval
    public let duration: TimeInterval

    public var id: String { name }

    public init(name: String, offset: TimeInterval, duration: TimeInterval) {
        self.name = name
        self.offset = max(0, offset)
        self.duration = max(0, duration)
    }
}

public struct TimingMetrics: Sendable, Equatable {
    public let startDate: Date
    public let endDate: Date?
    public let duration: TimeInterval?
    public let dnsDuration: TimeInterval?
    public let tlsDuration: TimeInterval?
    public let ttfbDuration: TimeInterval?
    public let phases: [TimingPhase]

    public init(
        startDate: Date,
        endDate: Date? = nil,
        duration: TimeInterval? = nil,
        dnsDuration: TimeInterval? = nil,
        tlsDuration: TimeInterval? = nil,
        ttfbDuration: TimeInterval? = nil,
        phases: [TimingPhase] = []
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.duration = duration
        self.dnsDuration = dnsDuration
        self.tlsDuration = tlsDuration
        self.ttfbDuration = ttfbDuration
        self.phases = phases
    }

    public var formattedDuration: String? {
        guard let duration else {
            return nil
        }
        return Self.format(duration)
    }

    public static func format(_ interval: TimeInterval) -> String {
        let clamped = max(0, interval)
        if clamped < 1 {
            return "\(Int((clamped * 1000).rounded())) ms"
        }
        return String(format: "%.2f s", clamped)
    }
}

// MARK: - Error

public struct NetworkErrorSnapshot: Sendable, Equatable {
    public let domain: String
    public let code: Int
    public let localizedDescription: String

    public init(domain: String, code: Int, localizedDescription: String) {
        self.domain = domain
        self.code = code
        self.localizedDescription = localizedDescription
    }

    public init(error: NSError) {
        self.domain = error.domain
        self.code = error.code
        self.localizedDescription = error.localizedDescription
    }
}

// MARK: - Transaction

public struct NetworkTransaction: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let request: RequestSnapshot
    public var response: ResponseSnapshot?
    public var error: NetworkErrorSnapshot?
    public var metrics: TimingMetrics
    public var state: TransactionState
    public var isMocked: Bool
    public var isModified: Bool
    public var appliedRuleName: String?

    public init(
        id: UUID = UUID(),
        request: RequestSnapshot,
        response: ResponseSnapshot? = nil,
        error: NetworkErrorSnapshot? = nil,
        metrics: TimingMetrics? = nil,
        state: TransactionState = .pending,
        isMocked: Bool = false,
        isModified: Bool = false,
        appliedRuleName: String? = nil
    ) {
        self.id = id
        self.request = request
        self.response = response
        self.error = error
        self.metrics = metrics ?? TimingMetrics(startDate: request.timestamp)
        self.state = state
        self.isMocked = isMocked
        self.isModified = isModified
        self.appliedRuleName = appliedRuleName
    }

    public var didTimeout: Bool {
        error?.code == NSURLErrorTimedOut
    }

    public var displayPath: String {
        if let query = request.url.query, !query.isEmpty {
            return "\(request.path)?\(query)"
        }
        return request.path
    }

    public var normalizedEndpointKey: String {
        let normalizedPath = EndpointNormalizer.normalizePath(request.path)
        return "\(request.host)\(normalizedPath)"
    }
}
