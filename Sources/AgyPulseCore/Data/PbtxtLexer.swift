import Foundation

/// Protobuf TextFormat (pbtxt) 轻量级字段词法提取器
enum PbtxtLexer {
    /// 提取布尔字段（如 archived: true）
    static func extractBoolField(named fieldName: String, in text: String) -> Bool? {
        let escaped = NSRegularExpression.escapedPattern(for: fieldName)
        let pattern = #"(?:^|\s)"# + escaped + #"\s*:\s*(true|false)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let valRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return text[valRange] == "true"
    }

    /// 提取指定名称的 Timestamp 子消息（兼容单行/多行 `{ seconds: ... nanos: ... }`）
    static func extractTimestampSubmessage(named fieldName: String, in text: String) -> Double {
        let escaped = NSRegularExpression.escapedPattern(for: fieldName)
        let pattern = #"(?:^|\s)"# + escaped + #"\s*:?\s*\{([^}]*)\}"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.dotMatchesLineSeparators]
        ),
        let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let bodyRange = Range(match.range(at: 1), in: text) else {
            return 0
        }

        let body = String(text[bodyRange])
        let seconds = extractInt64Field(named: "seconds", in: body) ?? 0
        let nanos = extractInt64Field(named: "nanos", in: body) ?? 0
        return Double(seconds) + Double(nanos) / 1_000_000_000.0
    }

    /// 提取带双引号的字符串字段（支持相邻多行字符串拼接、`\"`、`\\`、`\n`、`\xHH` 与八进制 `\OOO`）
    static func extractQuotedField(named fieldName: String, in text: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: fieldName)
        let pattern = #"(?:^|\s)"# + escaped + #"\s*:\s*""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let fullRange = Range(match.range, in: text) else {
            return nil
        }

        var cursor = text.index(before: fullRange.upperBound)
        var rawBytes: [UInt8] = []

        while cursor < text.endIndex && text[cursor] == "\"" {
            cursor = text.index(after: cursor)
            parseSingleQuotedSegment(in: text, cursor: &cursor, into: &rawBytes)
            cursor = skipWhitespaceToNextQuote(in: text, from: cursor)
            if cursor >= text.endIndex || text[cursor] != "\"" {
                break
            }
        }

        let decoded = SQLiteDatabaseHelper.lossyUTF8String(from: Data(rawBytes))
        return decoded.isEmpty ? nil : decoded
    }

    private static func extractInt64Field(named fieldName: String, in text: String) -> Int64? {
        let escaped = NSRegularExpression.escapedPattern(for: fieldName)
        let pattern = #"\b"# + escaped + #"\s*:\s*(-?\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int64(text[numRange])
    }

    private static func skipWhitespaceToNextQuote(
        in text: String,
        from start: String.Index
    ) -> String.Index {
        var lookahead = start
        while lookahead < text.endIndex
                && (text[lookahead].isWhitespace || text[lookahead].isNewline) {
            lookahead = text.index(after: lookahead)
        }
        return lookahead < text.endIndex && text[lookahead] == "\"" ? lookahead : text.endIndex
    }

    private static func parseSingleQuotedSegment(
        in text: String,
        cursor: inout String.Index,
        into outBytes: inout [UInt8]
    ) {
        while cursor < text.endIndex {
            let ch = text[cursor]
            cursor = text.index(after: cursor)
            if ch == "\"" {
                return
            }
            if ch != "\\" {
                outBytes.append(contentsOf: String(ch).utf8)
                continue
            }
            guard cursor < text.endIndex else { return }
            decodeEscapeSequence(in: text, cursor: &cursor, into: &outBytes)
        }
    }

    private static let singleCharEscapes: [Character: UInt8] = [
        "n": 0x0A,
        "r": 0x0D,
        "t": 0x09,
        "\"": 0x22,
        "'": 0x27,
        "\\": 0x5C,
    ]

    private static func decodeEscapeSequence(
        in text: String,
        cursor: inout String.Index,
        into outBytes: inout [UInt8]
    ) {
        let esc = text[cursor]
        if let mapped = singleCharEscapes[esc] {
            outBytes.append(mapped)
            cursor = text.index(after: cursor)
            return
        }
        if esc == "x" || esc == "X" {
            decodeHexEscape(in: text, cursor: &cursor, into: &outBytes)
            return
        }
        if ("0" ... "7").contains(esc) {
            decodeOctalEscape(in: text, cursor: &cursor, into: &outBytes)
            return
        }
        outBytes.append(contentsOf: String(esc).utf8)
        cursor = text.index(after: cursor)
    }

    private static func decodeHexEscape(
        in text: String,
        cursor: inout String.Index,
        into outBytes: inout [UInt8]
    ) {
        cursor = text.index(after: cursor)
        var hexStr = ""
        for _ in 0 ..< 2 where cursor < text.endIndex && text[cursor].isHexDigit {
            hexStr.append(text[cursor])
            cursor = text.index(after: cursor)
        }
        if let byteVal = UInt8(hexStr, radix: 16) {
            outBytes.append(byteVal)
        }
    }

    private static func decodeOctalEscape(
        in text: String,
        cursor: inout String.Index,
        into outBytes: inout [UInt8]
    ) {
        var octStr = ""
        for _ in 0 ..< 3 where cursor < text.endIndex && ("0" ... "7").contains(text[cursor]) {
            octStr.append(text[cursor])
            cursor = text.index(after: cursor)
        }
        if let val = UInt16(octStr, radix: 8) {
            outBytes.append(UInt8(truncatingIfNeeded: val))
        }
    }
}
