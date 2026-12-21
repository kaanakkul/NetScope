import Foundation
import SwiftUI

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

    public static func highlightedJSON(_ text: String) -> AttributedString {
        guard text.utf8.count <= 65_536 else {
            return AttributedString(text)
        }

        let keyColor = Color("JSONKey", bundle: .module)
        let stringColor = Color("JSONString", bundle: .module)
        let numberColor = Color("JSONNumber", bundle: .module)
        let keywordColor = Color("JSONKeyword", bundle: .module)
        let punctuationColor = Color("JSONPunctuation", bundle: .module)

        var attributed = AttributedString(text)
        let scalars = Array(text.unicodeScalars)
        let count = scalars.count
        var index = 0

        func makeRange(start: Int, end: Int) -> Range<AttributedString.Index>? {
            let startStringIndex = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: start)
            let endStringIndex = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: end)
            guard
                let attrStart = AttributedString.Index(startStringIndex, within: attributed),
                let attrEnd = AttributedString.Index(endStringIndex, within: attributed)
            else {
                return nil
            }
            return attrStart..<attrEnd
        }

        while index < count {
            let scalar = scalars[index]

            if scalar == "\"" {
                let tokenStart = index
                index += 1
                var escaped = false
                while index < count {
                    let current = scalars[index]
                    if escaped {
                        escaped = false
                    } else if current == "\\" {
                        escaped = true
                    } else if current == "\"" {
                        index += 1
                        break
                    }
                    index += 1
                }

                var lookahead = index
                while lookahead < count && CharacterSet.whitespacesAndNewlines.contains(scalars[lookahead]) {
                    lookahead += 1
                }
                let isKey = lookahead < count && scalars[lookahead] == ":"
                if let range = makeRange(start: tokenStart, end: index) {
                    attributed[range].foregroundColor = isKey ? keyColor : stringColor
                }
                continue
            }

            if scalar == "-" || CharacterSet.decimalDigits.contains(scalar) {
                let tokenStart = index
                index += 1
                while index < count {
                    let current = scalars[index]
                    if CharacterSet.decimalDigits.contains(current)
                        || current == "."
                        || current == "e"
                        || current == "E"
                        || current == "+"
                        || current == "-" {
                        index += 1
                    } else {
                        break
                    }
                }
                if let range = makeRange(start: tokenStart, end: index) {
                    attributed[range].foregroundColor = numberColor
                }
                continue
            }

            if CharacterSet.letters.contains(scalar) {
                let tokenStart = index
                while index < count && CharacterSet.letters.contains(scalars[index]) {
                    index += 1
                }
                let word = String(String.UnicodeScalarView(scalars[tokenStart..<index]))
                if word == "true" || word == "false" || word == "null",
                   let range = makeRange(start: tokenStart, end: index) {
                    attributed[range].foregroundColor = keywordColor
                }
                continue
            }

            if scalar == "{" || scalar == "}" || scalar == "[" || scalar == "]" || scalar == ":" || scalar == "," {
                if let range = makeRange(start: index, end: index + 1) {
                    attributed[range].foregroundColor = punctuationColor
                }
            }

            index += 1
        }

        return attributed
    }
}
