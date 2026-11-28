import Foundation
import os

private final class CachedISO8601Formatters: @unchecked Sendable {
    static let shared = CachedISO8601Formatters()

    private let lock = OSAllocatedUnfairLock()
    private let fractional: ISO8601DateFormatter
    private let standard: ISO8601DateFormatter

    private init() {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.fractional = frac

        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        self.standard = std
    }

    func parse(_ raw: String) -> Date? {
        lock.withLock {
            fractional.date(from: raw) ?? standard.date(from: raw)
        }
    }

    func format(_ date: Date) -> String {
        lock.withLock {
            standard.string(from: date)
        }
    }
}

/// TelemetryCopyFormatter 零分配纯 ASCII ISO 8601 时间解析与受锁格式化缓存扩展
extension TelemetryCopyFormatter {
    /// 格式化标准 ISO8601（UTC 秒级）时间字符串（复用受锁单例，避免高频分配）
    public static func formatISO8601String(_ date: Date) -> String {
        CachedISO8601Formatters.shared.format(date)
    }

    /// 零分配纯 ASCII 快速解析 RFC 3339 / ISO 8601 时间字符串，异常格式回退受锁缓存的 ISO8601DateFormatter
    public static func parseISO8601Date(_ raw: String) -> Date? {
        if let fast = parseISO8601DateFast(raw) {
            return fast
        }
        return CachedISO8601Formatters.shared.parse(raw)
    }
}

private extension TelemetryCopyFormatter {
    struct ParsedDateTimePrefix {
        let year: Int
        let month: Int
        let day: Int
        let hour: Int
        let minute: Int
        let second: Int
    }

    static func parseISO8601DateFast(_ raw: String) -> Date? {
        let bytes = Array(raw.utf8)
        var start = 0
        var end = bytes.count
        while start < end && isASCIIWhitespace(bytes[start]) { start += 1 }
        while end > start && isASCIIWhitespace(bytes[end - 1]) { end -= 1 }
        // 最短合法形态 YYYY-MM-DDTHH:MM:SSZ 共 20 字节
        guard end - start >= 20,
              let dt = parseDateTimePrefix(bytes, start: start) else {
            return nil
        }

        let (fractionSec, tzStart) = parseFractionalSeconds(bytes, cursor: start + 19, end: end)
        guard let fractionSec,
              let tzOffsetSec = parseTimeZoneOffset(bytes, cursor: tzStart, end: end) else {
            return nil
        }
        let days = daysFromCivil(year: dt.year, month: dt.month, day: dt.day)
        let wholeSec = days * 86_400 + dt.hour * 3600 + dt.minute * 60 + dt.second - tzOffsetSec
        return Date(timeIntervalSince1970: Double(wholeSec) + fractionSec)
    }

    static func parseDateTimePrefix(_ bytes: [UInt8], start: Int) -> ParsedDateTimePrefix? {
        guard let year = parseFixedDigits(bytes, start: start, count: 4),
              bytes[start + 4] == 45,
              let month = parseFixedDigits(bytes, start: start + 5, count: 2),
              bytes[start + 7] == 45,
              let day = parseFixedDigits(bytes, start: start + 8, count: 2),
              isValidDateSeparator(bytes[start + 10]),
              let hour = parseFixedDigits(bytes, start: start + 11, count: 2),
              bytes[start + 13] == 58,
              let minute = parseFixedDigits(bytes, start: start + 14, count: 2),
              bytes[start + 16] == 58,
              let second = parseFixedDigits(bytes, start: start + 17, count: 2),
              (1 ... 12).contains(month),
              (1 ... maxDayInMonth(month, year: year)).contains(day),
              (0 ... 23).contains(hour),
              (0 ... 59).contains(minute),
              (0 ... 59).contains(second) else {
            return nil
        }
        return ParsedDateTimePrefix(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        )
    }

    static func parseFractionalSeconds(_ bytes: [UInt8], cursor: Int, end: Int) -> (Double?, Int) {
        guard cursor < end && bytes[cursor] == 46 else {
            return (0.0, cursor)
        }
        var idx = cursor + 1
        let fracStart = idx
        var nanoValue = 0
        var digits = 0
        while idx < end, let d = asciiDigit(bytes[idx]) {
            if digits < 9 {
                nanoValue = nanoValue * 10 + d
                digits += 1
            }
            idx += 1
        }
        guard idx > fracStart else { return (nil, idx) }
        var scale = 1.0
        for _ in 0 ..< digits { scale *= 10.0 }
        return (Double(nanoValue) / scale, idx)
    }

    static func parseTimeZoneOffset(_ bytes: [UInt8], cursor: Int, end: Int) -> Int? {
        guard cursor < end else { return nil }
        let marker = bytes[cursor]
        if marker == 90 || marker == 122 {
            return cursor + 1 == end ? 0 : nil
        }
        guard marker == 43 || marker == 45 else { return nil }
        let sign = marker == 45 ? -1 : 1
        let remaining = end - (cursor + 1)
        let tzHour: Int?
        let tzMin: Int?
        if remaining == 5 && bytes[cursor + 3] == 58 {
            tzHour = parseFixedDigits(bytes, start: cursor + 1, count: 2)
            tzMin = parseFixedDigits(bytes, start: cursor + 4, count: 2)
        } else if remaining == 4 {
            tzHour = parseFixedDigits(bytes, start: cursor + 1, count: 2)
            tzMin = parseFixedDigits(bytes, start: cursor + 3, count: 2)
        } else if remaining == 2 {
            tzHour = parseFixedDigits(bytes, start: cursor + 1, count: 2)
            tzMin = 0
        } else {
            return nil
        }
        guard let h = tzHour, let m = tzMin, (0 ... 23).contains(h), (0 ... 59).contains(m) else {
            return nil
        }
        return sign * (h * 3600 + m * 60)
    }

    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let adjustedYear = month <= 2 ? year - 1 : year
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yoe = adjustedYear - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func maxDayInMonth(_ month: Int, year: Int) -> Int {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    static func isValidDateSeparator(_ byte: UInt8) -> Bool {
        byte == 84 || byte == 116 || byte == 32
    }

    static func asciiDigit(_ byte: UInt8) -> Int? {
        guard byte >= 48 && byte <= 57 else { return nil }
        return Int(byte - 48)
    }

    static func parseFixedDigits(_ bytes: [UInt8], start: Int, count: Int) -> Int? {
        guard start + count <= bytes.count else { return nil }
        var acc = 0
        for idx in start ..< (start + count) {
            guard let digit = asciiDigit(bytes[idx]) else { return nil }
            acc = acc * 10 + digit
        }
        return acc
    }
}
