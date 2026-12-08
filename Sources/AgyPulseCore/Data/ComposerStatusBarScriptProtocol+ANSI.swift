import Foundation

extension ComposerStatusBarScriptOutput {
    static func stripOsc8Hyperlinks(_ text: String) -> String {
        let prefix = "\u{1B}]8;;"
        let (stEnd, belEnd) = ("\u{1B}\\", "\u{07}")
        var result = ""
        var cursor = text.startIndex
        while let start = text.range(of: prefix, range: cursor ..< text.endIndex) {
            result.append(contentsOf: text[cursor ..< start.lowerBound])
            let stRange = text.range(of: stEnd, range: start.upperBound ..< text.endIndex)
            let belRange = text.range(of: belEnd, range: start.upperBound ..< text.endIndex)
            guard let endPos = [stRange?.upperBound, belRange?.upperBound].compactMap({ $0 }).min() else {
                result.append(contentsOf: text[start.lowerBound ..< text.endIndex])
                return result
            }
            cursor = endPos
        }
        result.append(contentsOf: text[cursor ..< text.endIndex])
        return result
    }

    static func parseAnsiPlainTextLines(_ text: String) -> [ComposerStatusBarRow] {
        let lines = stripOsc8Hyperlinks(text)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)

        var rows: [ComposerStatusBarRow] = []
        for (rowIdx, line) in lines.enumerated() {
            var segments: [ComposerStatusBarSegment] = []
            for (segIdx, part) in line.components(separatedBy: CharacterSet(charactersIn: "|｜")).enumerated() {
                let (cleanText, hex) = extractCleanTextAndPrimaryAnsiHex(part)
                guard !cleanText.isEmpty else { continue }
                segments.append(
                    ComposerStatusBarSegment(
                        id: "ansi-\(rowIdx)-\(segIdx)",
                        label: "",
                        value: cleanText,
                        tone: .neutral,
                        valueColorHex: hex.map { ComposerStatusBarAdaptiveHex(single: $0) }
                    )
                )
            }
            if !segments.isEmpty { rows.append(ComposerStatusBarRow(id: "ansi-row-\(rowIdx)", leading: segments)) }
        }
        return rows
    }

    static func extractCleanTextAndPrimaryAnsiHex(_ rawSegment: String) -> (String, String?) {
        var currentHex: String?
        var chosenHex: String?
        var result = ""
        var index = rawSegment.startIndex

        while index < rawSegment.endIndex {
            if rawSegment[index] == "\u{1B}" {
                let nextIdx = rawSegment.index(after: index)
                if nextIdx < rawSegment.endIndex, rawSegment[nextIdx] == "[",
                   let mIdx = rawSegment[nextIdx...].firstIndex(of: "m") {
                    let codeContent = String(rawSegment[rawSegment.index(after: nextIdx) ..< mIdx])
                    currentHex = parseSgrForegroundHex(codeContent, currentHex: currentHex)
                    index = rawSegment.index(after: mIdx)
                    continue
                }
            }
            let ch = rawSegment[index]
            if !ch.isWhitespace && chosenHex == nil, let hex = currentHex {
                chosenHex = hex
            }
            result.append(ch)
            index = rawSegment.index(after: index)
        }
        return (result.trimmingCharacters(in: .whitespacesAndNewlines), chosenHex)
    }

    static func parseSgrForegroundHex(_ codes: String, currentHex: String?) -> String? {
        let parts = codes.split(separator: ";").compactMap { Int($0) }
        if parts.isEmpty || parts.contains(0) || parts.contains(39) {
            return nil
        }
        if parts.count >= 5 && parts[0] == 38 && parts[1] == 2 {
            let r = min(255, max(0, parts[2]))
            let g = min(255, max(0, parts[3]))
            let b = min(255, max(0, parts[4]))
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        let table: [Int: String] = [
            30: "#5C6370", 31: "#E06C75", 32: "#98C379", 33: "#E5C07B",
            34: "#61AFEF", 35: "#C678DD", 36: "#56B6C2", 37: "#ABB2BF",
            90: "#7F848E", 91: "#F48771", 92: "#9BE28F", 93: "#E6C775",
            94: "#7CC7FF", 95: "#C2A8E5", 96: "#8ECAE6", 97: "#E1E7EC",
        ]
        for code in parts {
            if let mapped = table[code] { return mapped }
        }
        return currentHex
    }
}
