import Foundation

// MARK: - Match Mode

public enum RuleMatchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case contains
    case exact
    case prefix
    case wildcard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .contains:
            return "Contains"
        case .exact:
            return "Exact"
        case .prefix:
            return "Prefix"
        case .wildcard:
            return "Wildcard"
        }
    }
}

// MARK: - Matcher

public struct RuleMatcher: Codable, Sendable, Equatable {
    public var hostPattern: String
    public var pathPattern: String
    public var matchMode: RuleMatchMode
    public var method: String?

    public init(
        hostPattern: String = "",
        pathPattern: String = "",
        matchMode: RuleMatchMode = .contains,
        method: String? = nil
    ) {
        self.hostPattern = hostPattern
        self.pathPattern = pathPattern
        self.matchMode = matchMode
        self.method = method
    }

    public func matches(_ request: RequestSnapshot) -> Bool {
        if let method = method?.trimmingCharacters(in: .whitespacesAndNewlines), !method.isEmpty {
            if request.method.caseInsensitiveCompare(method) != .orderedSame {
                return false
            }
        }

        let trimmedHost = hostPattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmedHost.isEmpty {
            let requestHost = request.host.lowercased()
            if trimmedHost.contains("*") {
                if !Self.wildcardMatch(pattern: trimmedHost, text: requestHost) {
                    return false
                }
            } else if !requestHost.contains(trimmedHost) {
                return false
            }
        }

        let trimmedPath = pathPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPath.isEmpty {
            let requestPath = request.path
            switch matchMode {
            case .contains:
                return requestPath.range(of: trimmedPath, options: .caseInsensitive) != nil
            case .exact:
                return requestPath.caseInsensitiveCompare(trimmedPath) == .orderedSame
            case .prefix:
                return requestPath.lowercased().hasPrefix(trimmedPath.lowercased())
            case .wildcard:
                return Self.wildcardMatch(pattern: trimmedPath.lowercased(), text: requestPath.lowercased())
            }
        }

        return true
    }

    public var summaryText: String {
        var parts: [String] = []
        if let method, !method.isEmpty {
            parts.append(method.uppercased())
        }
        let host = hostPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = pathPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if !host.isEmpty && !path.isEmpty {
            parts.append("\(host)\(path)")
        } else if !path.isEmpty {
            parts.append(path)
        } else if !host.isEmpty {
            parts.append(host)
        } else {
            parts.append("All requests")
        }
        return parts.joined(separator: " ")
    }

    private static func wildcardMatch(pattern: String, text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
        let regexPattern = "^" + escaped.replacingOccurrences(of: "\\*", with: ".*") + "$"
        guard let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}

// MARK: - Action

public enum RuleAction: Codable, Sendable, Equatable {
    case block(code: Int, reason: String)
    case mock(statusCode: Int, headers: [String: String], bodyText: String, delaySeconds: Double)
    case rewriteRequest(headers: [String: String], bodyText: String?, method: String?, delaySeconds: Double)
    case rewriteResponse(statusCode: Int?, headers: [String: String], bodyText: String?, delaySeconds: Double)
    case delay(seconds: Double)
    case timeout(afterSeconds: Double)

    public var badgeTitle: String {
        switch self {
        case .block:
            return "BLOCK"
        case .mock:
            return "MOCK"
        case .rewriteRequest:
            return "REQ EDIT"
        case .rewriteResponse:
            return "RES EDIT"
        case .delay:
            return "DELAY"
        case .timeout:
            return "TIMEOUT"
        }
    }

    public var summaryText: String {
        switch self {
        case .block(let code, let reason):
            if reason.isEmpty {
                return "Error \(code)"
            }
            return "Error \(code): \(reason)"
        case .mock(let statusCode, _, _, let delay):
            if delay > 0 {
                return "HTTP \(statusCode) · \(TimingMetrics.format(delay))"
            }
            return "HTTP \(statusCode)"
        case .rewriteRequest(let headers, let bodyText, let method, let delay):
            var items: [String] = []
            if let method, !method.isEmpty { items.append(method.uppercased()) }
            if !headers.isEmpty { items.append("\(headers.count) hdr") }
            if bodyText != nil { items.append("body") }
            if delay > 0 { items.append(TimingMetrics.format(delay)) }
            return items.isEmpty ? "Pass through" : items.joined(separator: " · ")
        case .rewriteResponse(let statusCode, let headers, let bodyText, let delay):
            var items: [String] = []
            if let statusCode { items.append("HTTP \(statusCode)") }
            if !headers.isEmpty { items.append("\(headers.count) hdr") }
            if bodyText != nil { items.append("body") }
            if delay > 0 { items.append(TimingMetrics.format(delay)) }
            return items.isEmpty ? "Pass through" : items.joined(separator: " · ")
        case .delay(let seconds):
            return "Wait \(TimingMetrics.format(seconds))"
        case .timeout(let afterSeconds):
            return "Timeout after \(TimingMetrics.format(afterSeconds))"
        }
    }
}

// MARK: - Network Rule

public struct NetworkRule: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var matcher: RuleMatcher
    public var action: RuleAction
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        matcher: RuleMatcher,
        action: RuleAction,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.matcher = matcher
        self.action = action
        self.createdAt = createdAt
    }

    public static func mockFrom(transaction: NetworkTransaction) -> NetworkRule {
        let statusCode = transaction.response?.statusCode ?? 200
        let headers = transaction.response?.headers ?? ["Content-Type": "application/json"]
        let bodyString: String
        if let formatted = JSONPrettyPrinter.displayBody(for: transaction.response?.body) {
            bodyString = formatted.text
        } else {
            bodyString = ""
        }

        return NetworkRule(
            name: "Mock \(transaction.request.path)",
            matcher: RuleMatcher(
                hostPattern: transaction.request.host,
                pathPattern: transaction.request.path,
                matchMode: .exact,
                method: transaction.request.method
            ),
            action: .mock(
                statusCode: statusCode > 0 ? statusCode : 200,
                headers: headers,
                bodyText: bodyString,
                delaySeconds: 0
            )
        )
    }

    public static func blockFrom(transaction: NetworkTransaction) -> NetworkRule {
        NetworkRule(
            name: "Block \(transaction.request.path)",
            matcher: RuleMatcher(
                hostPattern: transaction.request.host,
                pathPattern: transaction.request.path,
                matchMode: .exact,
                method: transaction.request.method
            ),
            action: .block(code: 403, reason: "Blocked by NetScope")
        )
    }

    public static func delayFrom(transaction: NetworkTransaction, seconds: Double = 2) -> NetworkRule {
        NetworkRule(
            name: "Delay \(transaction.request.path)",
            matcher: RuleMatcher(
                hostPattern: transaction.request.host,
                pathPattern: transaction.request.path,
                matchMode: .exact,
                method: transaction.request.method
            ),
            action: .delay(seconds: seconds)
        )
    }

    public static func rewriteResponseFrom(transaction: NetworkTransaction) -> NetworkRule {
        let bodyString: String?
        if let formatted = JSONPrettyPrinter.displayBody(for: transaction.response?.body) {
            bodyString = formatted.text
        } else {
            bodyString = nil
        }

        return NetworkRule(
            name: "Rewrite \(transaction.request.path)",
            matcher: RuleMatcher(
                hostPattern: transaction.request.host,
                pathPattern: transaction.request.path,
                matchMode: .exact,
                method: transaction.request.method
            ),
            action: .rewriteResponse(
                statusCode: transaction.response?.statusCode,
                headers: [:],
                bodyText: bodyString,
                delaySeconds: 0
            )
        )
    }
}

// MARK: - Throttle Profile

public enum NetworkThrottleProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case lte
    case wifiSlow
    case threeG
    case edge
    case offline
    case timeout

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled:
            return "Normal"
        case .lte:
            return "4G / LTE"
        case .wifiSlow:
            return "Slow Wi-Fi"
        case .threeG:
            return "3G"
        case .edge:
            return "Edge / 2G"
        case .offline:
            return "Offline"
        case .timeout:
            return "Always Timeout"
        }
    }

    public var subtitle: String {
        switch self {
        case .disabled:
            return "No throttling"
        case .lte:
            return "120 ms · 32 Mbps"
        case .wifiSlow:
            return "250 ms · 12 Mbps"
        case .threeG:
            return "600 ms · 1.5 Mbps"
        case .edge:
            return "1400 ms · 240 Kbps"
        case .offline:
            return "Drops all requests"
        case .timeout:
            return "Times out after 3s"
        }
    }

    public var latencySeconds: TimeInterval {
        switch self {
        case .disabled, .offline, .timeout:
            return 0
        case .lte:
            return 0.12
        case .wifiSlow:
            return 0.25
        case .threeG:
            return 0.6
        case .edge:
            return 1.4
        }
    }

    public var bytesPerSecond: Int? {
        switch self {
        case .disabled, .offline, .timeout:
            return nil
        case .lte:
            return 4_000_000
        case .wifiSlow:
            return 1_500_000
        case .threeG:
            return 190_000
        case .edge:
            return 30_000
        }
    }

    public var isActive: Bool {
        self != .disabled
    }
}
