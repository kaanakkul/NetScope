import Foundation

// MARK: - Configuration

public struct NetScopeConfiguration: Sendable, Equatable {
    public var maxStoredTransactions: Int
    public var maxBodyCaptureBytes: Int
    public var ignoredHosts: Set<String>
    public var redactedHeaderNames: Set<String>
    public var enableAutomaticInterception: Bool
    public var captureBodyEnabled: Bool
    public var enableShakeGesture: Bool
    public var enableFloatingButton: Bool

    public init(
        maxStoredTransactions: Int = 500,
        maxBodyCaptureBytes: Int = 1_048_576,
        ignoredHosts: Set<String> = [],
        redactedHeaderNames: Set<String> = ["Authorization", "Cookie", "Set-Cookie", "X-Api-Key"],
        enableAutomaticInterception: Bool = true,
        captureBodyEnabled: Bool = true,
        enableShakeGesture: Bool = false,
        enableFloatingButton: Bool = false
    ) {
        self.maxStoredTransactions = max(1, maxStoredTransactions)
        self.maxBodyCaptureBytes = max(0, maxBodyCaptureBytes)
        self.ignoredHosts = ignoredHosts
        self.redactedHeaderNames = redactedHeaderNames
        self.enableAutomaticInterception = enableAutomaticInterception
        self.captureBodyEnabled = captureBodyEnabled
        self.enableShakeGesture = enableShakeGesture
        self.enableFloatingButton = enableFloatingButton
    }

    public static let `default` = NetScopeConfiguration()

    public func shouldCapture(url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        let lowercasedIgnored = Set(ignoredHosts.map { $0.lowercased() })
        return !lowercasedIgnored.contains(host)
    }

    public func redactedHeaders(_ headers: [String: String]) -> [String: String] {
        guard !redactedHeaderNames.isEmpty else {
            return headers
        }
        let lowercasedRedacted = Set(redactedHeaderNames.map { $0.lowercased() })
        var result: [String: String] = [:]
        result.reserveCapacity(headers.count)
        for (key, value) in headers {
            if lowercasedRedacted.contains(key.lowercased()) {
                result[key] = "[REDACTED]"
            } else {
                result[key] = value
            }
        }
        return result
    }
}
