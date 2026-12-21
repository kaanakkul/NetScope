import Foundation

// MARK: - JSON Pretty Printer

public enum JSONPrettyPrinter {
    public struct FormattedBody: Sendable, Equatable {
        public let text: String
        public let isPrettyJSON: Bool
        public let isTruncated: Bool

        public init(text: String, isPrettyJSON: Bool, isTruncated: Bool) {
            self.text = text
            self.isPrettyJSON = isPrettyJSON
            self.isTruncated = isTruncated
        }
    }

    public static func format(_ data: Data) -> String? {
        guard !data.isEmpty else {
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }

        var options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if !(object is [Any]) && !(object is [String: Any]) {
            options.insert(.fragmentsAllowed)
        }

        guard let prettyData = try? JSONSerialization.data(withJSONObject: object, options: options) else {
            return nil
        }

        return String(data: prettyData, encoding: .utf8)
    }

    public static func displayBody(for data: Data?, maxBytes: Int = 262_144) -> FormattedBody? {
        guard let data, !data.isEmpty else {
            return nil
        }

        let isTruncated = data.count > maxBytes
        let slice = isTruncated ? data.prefix(maxBytes) : data[...]
        let workingData = Data(slice)

        if !isTruncated, let pretty = format(workingData) {
            return FormattedBody(text: pretty, isPrettyJSON: true, isTruncated: false)
        }

        if let text = String(data: workingData, encoding: .utf8) {
            return FormattedBody(text: text, isPrettyJSON: false, isTruncated: isTruncated)
        }

        return FormattedBody(
            text: "Binary data (\(data.count) bytes)",
            isPrettyJSON: false,
            isTruncated: isTruncated
        )
    }
}
