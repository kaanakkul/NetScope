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

    private enum Palette {
        static let key = Color("JSONKey", bundle: .module)
        static let string = Color("JSONString", bundle: .module)
        static let number = Color("JSONNumber", bundle: .module)
        static let keyword = Color("JSONKeyword", bundle: .module)
        static let punctuation = Color("JSONPunctuation", bundle: .module)
    }

    public static let highlightLimit = 262_144

    public static func highlightedJSONLines(_ text: String) -> [AttributedString] {
        guard text.utf8.count <= highlightLimit else {
            return text.split(separator: "\n", omittingEmptySubsequences: false).map { AttributedString(String($0)) }
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { highlightedJSON(String($0)) }
    }

    public static func highlightedJSON(_ text: String) -> AttributedString {
        guard text.utf8.count <= highlightLimit else {
            return AttributedString(text)
        }

        let scalars = text.unicodeScalars
        var result = AttributedString()
        var plainStart = scalars.startIndex
        var index = scalars.startIndex

        func flushPlain(upTo end: String.UnicodeScalarView.Index) {
            if plainStart < end {
                result.append(AttributedString(String(scalars[plainStart..<end])))
            }
        }

        func emit(_ range: Range<String.UnicodeScalarView.Index>, color: Color) {
            flushPlain(upTo: range.lowerBound)
            var segment = AttributedString(String(scalars[range]))
            segment.foregroundColor = color
            result.append(segment)
            plainStart = range.upperBound
        }

        while index < scalars.endIndex {
            let scalar = scalars[index]

            if scalar == "\"" {
                let tokenStart = index
                index = scalars.index(after: index)
                var escaped = false
                while index < scalars.endIndex {
                    let current = scalars[index]
                    index = scalars.index(after: index)
                    if escaped {
                        escaped = false
                    } else if current == "\\" {
                        escaped = true
                    } else if current == "\"" {
                        break
                    }
                }

                var lookahead = index
                while lookahead < scalars.endIndex && CharacterSet.whitespacesAndNewlines.contains(scalars[lookahead]) {
                    lookahead = scalars.index(after: lookahead)
                }
                let isKey = lookahead < scalars.endIndex && scalars[lookahead] == ":"
                emit(tokenStart..<index, color: isKey ? Palette.key : Palette.string)
                continue
            }

            if scalar == "-" || CharacterSet.decimalDigits.contains(scalar) {
                let tokenStart = index
                index = scalars.index(after: index)
                while index < scalars.endIndex {
                    let current = scalars[index]
                    if CharacterSet.decimalDigits.contains(current)
                        || current == "."
                        || current == "e"
                        || current == "E"
                        || current == "+"
                        || current == "-" {
                        index = scalars.index(after: index)
                    } else {
                        break
                    }
                }
                emit(tokenStart..<index, color: Palette.number)
                continue
            }

            if CharacterSet.letters.contains(scalar) {
                let tokenStart = index
                while index < scalars.endIndex && CharacterSet.letters.contains(scalars[index]) {
                    index = scalars.index(after: index)
                }
                let word = String(scalars[tokenStart..<index])
                if word == "true" || word == "false" || word == "null" {
                    emit(tokenStart..<index, color: Palette.keyword)
                }
                continue
            }

            if scalar == "{" || scalar == "}" || scalar == "[" || scalar == "]" || scalar == ":" || scalar == "," {
                let next = scalars.index(after: index)
                emit(index..<next, color: Palette.punctuation)
                index = next
                continue
            }

            index = scalars.index(after: index)
        }

        flushPlain(upTo: scalars.endIndex)
        return result
    }
}
