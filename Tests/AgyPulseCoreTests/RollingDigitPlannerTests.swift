@testable import AgyPulseCore
import XCTest

final class RollingDigitPlannerTests: XCTestCase {
    func testContainsDigitsDistinguishesPlaceholdersAndNumbers() {
        XCTAssertFalse(RollingDigitPlanner.containsDigits("-"))
        XCTAssertFalse(RollingDigitPlanner.containsDigits("压缩"))
        XCTAssertFalse(RollingDigitPlanner.containsDigits("预热中"))
        XCTAssertTrue(RollingDigitPlanner.containsDigits("20s"))
        XCTAssertTrue(RollingDigitPlanner.containsDigits("剩91%"))
        XCTAssertTrue(RollingDigitPlanner.containsDigits("105.3k/500.0k"))
    }

    func testTokenizeKeepsPlaceFromRightIdsAcrossCarryAndBorrow() {
        let tokens20 = RollingDigitPlanner.tokenize("20s")
        let tokens21 = RollingDigitPlanner.tokenize("21s")
        XCTAssertEqual(tokens20.map(\.id), ["d0-p1", "d0-p0", "s1"])
        XCTAssertEqual(tokens21.map(\.id), ["d0-p1", "d0-p0", "s1"])
        XCTAssertEqual(tokens20[0], tokens21[0])

        let tokens9 = RollingDigitPlanner.tokenize("9s")
        let tokens10 = RollingDigitPlanner.tokenize("10s")
        XCTAssertEqual(tokens9.map(\.id), ["d0-p0", "s1"])
        XCTAssertEqual(tokens10.map(\.id), ["d0-p1", "d0-p0", "s1"])
        XCTAssertEqual(tokens9.last?.id, tokens10.last?.id)

        let tokens100 = RollingDigitPlanner.tokenize("100")
        let tokens99 = RollingDigitPlanner.tokenize("99")
        XCTAssertEqual(tokens100.map(\.id), ["d0-p2", "d0-p1", "d0-p0"])
        XCTAssertEqual(tokens99.map(\.id), ["d0-p1", "d0-p0"])
    }

    func testTokenizePreservesStaticTextAndCompoundNumbers() {
        let ratioTokens = RollingDigitPlanner.tokenize("105.3k/500.0k")
        XCTAssertEqual(
            ratioTokens,
            [
                RollingTextToken(id: "d0-p2", kind: .digit("1")),
                RollingTextToken(id: "d0-p1", kind: .digit("0")),
                RollingTextToken(id: "d0-p0", kind: .digit("5")),
                RollingTextToken(id: "s1", kind: .staticText(".")),
                RollingTextToken(id: "d2-p0", kind: .digit("3")),
                RollingTextToken(id: "s3", kind: .staticText("k/")),
                RollingTextToken(id: "d4-p2", kind: .digit("5")),
                RollingTextToken(id: "d4-p1", kind: .digit("0")),
                RollingTextToken(id: "d4-p0", kind: .digit("0")),
                RollingTextToken(id: "s5", kind: .staticText(".")),
                RollingTextToken(id: "d6-p0", kind: .digit("0")),
                RollingTextToken(id: "s7", kind: .staticText("k")),
            ]
        )

        let quotaTokens = RollingDigitPlanner.tokenize("剩 91%")
        XCTAssertEqual(
            quotaTokens,
            [
                RollingTextToken(id: "s0", kind: .staticText("剩 ")),
                RollingTextToken(id: "d1-p1", kind: .digit("9")),
                RollingTextToken(id: "d1-p0", kind: .digit("1")),
                RollingTextToken(id: "s2", kind: .staticText("%")),
            ]
        )

        let speedTokens = RollingDigitPlanner.tokenize("190 t/s")
        XCTAssertEqual(speedTokens.last, RollingTextToken(id: "s1", kind: .staticText(" t/s")))

        let sessionTokens = RollingDigitPlanner.tokenize("1.51M")
        XCTAssertEqual(sessionTokens.last, RollingTextToken(id: "s3", kind: .staticText("M")))

        let durationTokens = RollingDigitPlanner.tokenize("4h14m")
        XCTAssertEqual(
            durationTokens,
            [
                RollingTextToken(id: "d0-p0", kind: .digit("4")),
                RollingTextToken(id: "s1", kind: .staticText("h")),
                RollingTextToken(id: "d2-p1", kind: .digit("1")),
                RollingTextToken(id: "d2-p0", kind: .digit("4")),
                RollingTextToken(id: "s3", kind: .staticText("m")),
            ]
        )
    }

    func testDirectionCoversCompositeDurationsScaledUnitsAndFallbacks() {
        // 复合时间串按总秒数比较
        XCTAssertEqual(RollingDigitPlanner.direction(from: "20s", to: "21s"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "4h14m", to: "4h13m"), .down)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "1h00m", to: "59m"), .down)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "6d18h", to: "6d19h"), .up)

        // 带 k/M/B 与中文 万/亿 量纲跨越比较
        XCTAssertEqual(RollingDigitPlanner.direction(from: "999.9k", to: "1.00M"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "1.00M", to: "950.0k"), .down)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "999.9M", to: "1.00B"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "8500", to: "1.2万"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "9999万", to: "1.00亿"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "1.56亿", to: "9194万"), .down)

        // 复合占比与速率
        XCTAssertEqual(RollingDigitPlanner.direction(from: "105.3k/500.0k", to: "106.1k/500.0k"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "190 t/s", to: "140 t/s"), .down)

        // 相等或纯文本兜底
        XCTAssertEqual(RollingDigitPlanner.direction(from: "21s", to: "21s"), .up)
        XCTAssertEqual(RollingDigitPlanner.direction(from: "-", to: "预热中"), .up)
    }
}
