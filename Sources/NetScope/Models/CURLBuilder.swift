import Foundation

// MARK: - cURL Builder

public enum CURLBuilder {
    public static func build(
        from transaction: NetworkTransaction,
        redactedHeaders: Set<String> = []
    ) -> String {
        build(from: transaction.request, redactedHeaders: redactedHeaders)
    }

    public static func build(
        from request: RequestSnapshot,
        redactedHeaders: Set<String> = []
    ) -> String {
        let lowercasedRedacted = Set(redactedHeaders.map { $0.lowercased() })
        var components: [String] = ["curl"]

        components.append("-X \(escapeSingleQuoted(request.method))")

        let sortedHeaders = request.headers.sorted { lhs, rhs in
            let comparison = lhs.key.caseInsensitiveCompare(rhs.key)
            if comparison == .orderedSame {
                return lhs.key < rhs.key
            }
            return comparison == .orderedAscending
        }

        for (key, value) in sortedHeaders {
            let finalValue = lowercasedRedacted.contains(key.lowercased()) ? "[REDACTED]" : value
            components.append("-H \(escapeSingleQuoted("\(key): \(finalValue)"))")
        }

        if let body = request.body, !body.isEmpty {
            if let text = String(data: body, encoding: .utf8) {
                components.append("--data-raw \(escapeSingleQuoted(text))")
            } else {
                components.append("--data-binary '@<binary-body>'")
            }
        }

        components.append(escapeSingleQuoted(request.url.absoluteString))
        return components.joined(separator: " \\\n  ")
    }

    private static func escapeSingleQuoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
