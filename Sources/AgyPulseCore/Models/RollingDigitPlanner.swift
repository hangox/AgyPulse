import Foundation

/// 按位滚轮数字的垂直滚动方向
public enum RollingDigitDirection: Equatable, Sendable {
    /// 数值增大：旧数字向上滚出，新数字从下方滚入
    case up
    /// 数值减小：旧数字向下滚出，新数字从上方滚入
    case down
}

/// 拆分后的文本片段类型
public enum RollingTextTokenKind: Equatable, Sendable {
    /// 单个 ASCII 数字字符（按位权稳定性独立动画）
    case digit(Character)
    /// 连续非数字文案（中文、单位、标点等整体保持稳定）
    case staticText(String)
}

/// 带稳定标识的按位滚轮渲染槽位
public struct RollingTextToken: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: RollingTextTokenKind

    public init(id: String, kind: RollingTextTokenKind) {
        self.id = id
        self.kind = kind
    }
}

/// 按位滚轮文本拆分与滚动方向判定纯函数规划器
public enum RollingDigitPlanner {
    /// 判断字符串中是否包含 ASCII 数字（0-9）
    public static func containsDigits(_ text: String) -> Bool {
        text.unicodeScalars.contains { isASCIIDigit($0) }
    }

    /// 将文本切分为数字单字符（从右向左按位权赋予稳定 ID）与非数字静态片段
    public static func tokenize(_ text: String) -> [RollingTextToken] {
        guard !text.isEmpty else { return [] }

        var tokens: [RollingTextToken] = []
        var runIndex = 0
        var index = text.startIndex

        while index < text.endIndex {
            let currentIsDigit = isASCIIDigit(text[index])
            var end = text.index(after: index)
            while end < text.endIndex && isASCIIDigit(text[end]) == currentIsDigit {
                end = text.index(after: end)
            }

            let segment = String(text[index..<end])
            if currentIsDigit {
                let digitCount = segment.count
                for (offset, ch) in segment.enumerated() {
                    let placeFromRight = digitCount - 1 - offset
                    tokens.append(
                        RollingTextToken(
                            id: "d\(runIndex)-p\(placeFromRight)",
                            kind: .digit(ch)
                        )
                    )
                }
            } else {
                tokens.append(
                    RollingTextToken(
                        id: "s\(runIndex)",
                        kind: .staticText(segment)
                    )
                )
            }

            runIndex += 1
            index = end
        }

        return tokens
    }

    /// 比较前后文本中的主导数值变化方向；复合时间串优先按总秒数比较
    public static func direction(from previous: String, to current: String) -> RollingDigitDirection {
        if let prevSeconds = parseCompositeDurationSeconds(previous),
           let curSeconds = parseCompositeDurationSeconds(current) {
            if curSeconds > prevSeconds { return .up }
            if curSeconds < prevSeconds { return .down }
            return .up
        }

        let prevValues = extractScaledNumbers(previous)
        let curValues = extractScaledNumbers(current)

        for (prev, cur) in zip(prevValues, curValues) {
            let diff = cur - prev
            if diff > 1e-9 { return .up }
            if diff < -1e-9 { return .down }
        }

        return .up
    }
}

private extension RollingDigitPlanner {
    static let durationUnitSeconds: [Character: Double] = [
        "d": 86_400,
        "h": 3_600,
        "m": 60,
        "s": 1,
    ]

    static let scaleUnitMultipliers: [Character: Double] = [
        "k": 1_000,
        "K": 1_000,
        "万": 10_000,
        "M": 1_000_000,
        "亿": 100_000_000,
        "B": 1_000_000_000,
        "G": 1_000_000_000,
    ]

    static func isASCIIDigit(_ scalar: UnicodeScalar) -> Bool {
        scalar.value >= 48 && scalar.value <= 57
    }

    static func isASCIIDigit(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
            return false
        }
        return isASCIIDigit(scalar)
    }

    /// 解析纯复合时间串（如 `6d18h`、`4h14m`、`59m`、`20s`）为总秒数
    static func parseCompositeDurationSeconds(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var totalSeconds = 0.0
        var hasPart = false
        var index = trimmed.startIndex

        while index < trimmed.endIndex {
            var digitEnd = index
            while digitEnd < trimmed.endIndex && isASCIIDigit(trimmed[digitEnd]) {
                digitEnd = trimmed.index(after: digitEnd)
            }
            guard digitEnd > index,
                  digitEnd < trimmed.endIndex,
                  let number = Double(trimmed[index..<digitEnd]),
                  let multiplier = durationUnitSeconds[trimmed[digitEnd]] else {
                return nil
            }

            totalSeconds += number * multiplier
            hasPart = true
            index = trimmed.index(after: digitEnd)
        }

        return hasPart ? totalSeconds : nil
    }

    /// 按序提取字符串中的所有带量纲数值（支持小数与 k/K/M/B/G 后缀；小写 m 仅作时间不作百万）
    static func extractScaledNumbers(_ text: String) -> [Double] {
        var values: [Double] = []
        var index = text.startIndex

        while index < text.endIndex {
            guard isASCIIDigit(text[index]) else {
                index = text.index(after: index)
                continue
            }

            let (number, nextIndex) = readScaledNumber(in: text, from: index)
            values.append(number)
            index = nextIndex
        }

        return values
    }

    static func readScaledNumber(in text: String, from start: String.Index) -> (Double, String.Index) {
        var end = start
        var hasDot = false
        while end < text.endIndex {
            if isASCIIDigit(text[end]) {
                end = text.index(after: end)
            } else if text[end] == ".",
                      !hasDot,
                      case let next = text.index(after: end),
                      next < text.endIndex,
                      isASCIIDigit(text[next]) {
                hasDot = true
                end = next
            } else {
                break
            }
        }

        var number = Double(text[start..<end]) ?? 0
        if end < text.endIndex, let multiplier = scaleUnitMultipliers[text[end]] {
            number *= multiplier
            end = text.index(after: end)
        }
        return (number, end)
    }
}
