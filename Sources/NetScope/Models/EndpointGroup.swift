import Foundation

// MARK: - Endpoint Group

public struct EndpointGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let host: String
    public let normalizedPath: String
    public let transactions: [NetworkTransaction]

    public init(
        id: String,
        host: String,
        normalizedPath: String,
        transactions: [NetworkTransaction]
    ) {
        self.id = id
        self.host = host
        self.normalizedPath = normalizedPath
        self.transactions = transactions
    }

    public var count: Int {
        transactions.count
    }

    public var failureCount: Int {
        transactions.filter { transaction in
            if transaction.state == .failed || transaction.state == .blocked {
                return true
            }
            if let statusCode = transaction.response?.statusCode, statusCode >= 400 {
                return true
            }
            return false
        }.count
    }

    public var averageDuration: TimeInterval? {
        let durations = transactions.compactMap { $0.metrics.duration }
        guard !durations.isEmpty else {
            return nil
        }
        return durations.reduce(0, +) / Double(durations.count)
    }

    public var latestTimestamp: Date {
        transactions.map(\.request.timestamp).max() ?? .distantPast
    }

    public var methods: [String] {
        Array(Set(transactions.map(\.request.method))).sorted()
    }
}

// MARK: - Normalizer

public enum EndpointNormalizer {
    public static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else {
            return "/"
        }

        let components = trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { normalizeSegment(String($0)) }

        guard !components.isEmpty else {
            return "/"
        }

        return "/" + components.joined(separator: "/")
    }

    public static func group(_ transactions: [NetworkTransaction]) -> [EndpointGroup] {
        var buckets: [String: (host: String, path: String, items: [NetworkTransaction])] = [:]

        for transaction in transactions {
            let host = transaction.request.host
            let normalizedPath = normalizePath(transaction.request.path)
            let key = "\(host)\(normalizedPath)"
            if var existing = buckets[key] {
                existing.items.append(transaction)
                buckets[key] = existing
            } else {
                buckets[key] = (host: host, path: normalizedPath, items: [transaction])
            }
        }

        return buckets.map { key, value in
            let ordered = value.items.sorted { $0.request.timestamp > $1.request.timestamp }
            return EndpointGroup(
                id: key,
                host: value.host,
                normalizedPath: value.path,
                transactions: ordered
            )
        }
        .sorted { lhs, rhs in
            if lhs.latestTimestamp != rhs.latestTimestamp {
                return lhs.latestTimestamp > rhs.latestTimestamp
            }
            return lhs.id < rhs.id
        }
    }

    private static func normalizeSegment(_ segment: String) -> String {
        if UUID(uuidString: segment) != nil {
            return ":uuid"
        }
        if isAllDigits(segment) {
            return ":id"
        }
        if segment.count >= 16 && isHexString(segment) {
            return ":id"
        }
        return segment
    }

    private static func isAllDigits(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isHexString(_ value: String) -> Bool {
        value.allSatisfy { character in
            character.isASCII && (character.isNumber || ("a"..."f").contains(character.lowercased()))
        }
    }
}
