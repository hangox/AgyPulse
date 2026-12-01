import Foundation
import XCTest
@testable import AgyPulseCore

/// 手动 /compact 夹层 step_type = 101 实时状态识别与防误判单元测试
final class StepRowParserCompactInterleaveTests: XCTestCase {
    func testManualCompactWithInterleavedStep101RemainsCompacting() {
        let nowSec: Double = 20_000
        let manualMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 30))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 15))
        let manualRow = RawRecentStatusRow(
            idx: 411,
            stepType: 14,
            status: 3,
            metadata: manualMeta,
            isManualCompactCommand: true
        )
        let reviewMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 15))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 15))
        let step101Review = RawRecentStatusRow(idx: 412, stepType: 101, status: 3, metadata: reviewMeta)

        // 单条 step_type = 101 夹层且低上下文时仍应识别为 compacting
        let singleInterleaved = StepRowParser.detectLiveActivity(
            recentRows: [step101Review, manualRow],
            nowSec: nowSec,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(singleInterleaved.state, .compacting)
        XCTAssertEqual(singleInterleaved.stepIdx, 411)
        XCTAssertEqual(singleInterleaved.title, "正在压缩上下文摘要 (/compact)")
        XCTAssertEqual(singleInterleaved.elapsedSec, 15.0, accuracy: 0.1)

        // 超过 150s 窗口后应回到 idle 且 stepIdx 指向最新步 412
        let singleTimedOut = StepRowParser.detectLiveActivity(
            recentRows: [step101Review, manualRow],
            nowSec: nowSec + 135.0,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(singleTimedOut.state, .idle)
        XCTAssertEqual(singleTimedOut.stepIdx, 412)

        // 多条连续 step_type = 101 夹层同样保持 compacting
        let secondReview = RawRecentStatusRow(idx: 413, stepType: 101, status: 3, metadata: reviewMeta)
        let multiInterleaved = StepRowParser.detectLiveActivity(
            recentRows: [secondReview, step101Review, manualRow],
            nowSec: nowSec,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(multiInterleaved.state, .compacting)
        XCTAssertEqual(multiInterleaved.stepIdx, 411)
    }

    func testManualCompactTimingPrefersLatestCompletionTimestamp() {
        let nowSec: Double = 20_000
        let queuedMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 30))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 5))
        let queuedManualRow = RawRecentStatusRow(
            idx: 411,
            stepType: 14,
            status: 3,
            metadata: queuedMeta,
            isManualCompactCommand: true
        )
        let queuedDirect = StepRowParser.detectLiveActivity(
            recentRows: [queuedManualRow],
            nowSec: nowSec,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(queuedDirect.state, .compacting)
        XCTAssertEqual(queuedDirect.elapsedSec, 5.0, accuracy: 0.1)

        let queued101Meta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 5))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 5))
        let queued101 = RawRecentStatusRow(idx: 412, stepType: 101, status: 3, metadata: queued101Meta)
        let queuedWith101 = StepRowParser.detectLiveActivity(
            recentRows: [queued101, queuedManualRow],
            nowSec: nowSec,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(queuedWith101.state, .compacting)
        XCTAssertEqual(queuedWith101.elapsedSec, 5.0, accuracy: 0.1)
    }

    func testInterleavedStep101FalsePositiveGuard() {
        let nowSec: Double = 20_000
        let queuedMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 30))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 5))
        let queued101Meta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 5))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 5))
        let queued101 = RawRecentStatusRow(idx: 412, stepType: 101, status: 3, metadata: queued101Meta)

        // 普通用户输入 + 101 在低上下文下应为 thinking
        let normalUserRow = RawRecentStatusRow(
            idx: 411,
            stepType: 14,
            status: 3,
            metadata: queuedMeta,
            isManualCompactCommand: false
        )
        let normalAfter101 = StepRowParser.detectLiveActivity(
            recentRows: [queued101, normalUserRow],
            nowSec: nowSec,
            latestContextTokens: 412_500
        )
        XCTAssertEqual(normalAfter101.state, .thinking)

        // 压缩完成落盘 + 回复后应回到 idle
        let queuedManualRow = RawRecentStatusRow(
            idx: 411,
            stepType: 14,
            status: 3,
            metadata: queuedMeta,
            isManualCompactCommand: true
        )
        let compactDone = RawRecentStatusRow(
            idx: 413,
            stepType: 23,
            status: 3,
            metadata: TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 2))
        )
        let replyAfterCompact = RawRecentStatusRow(
            idx: 414,
            stepType: 15,
            status: 3,
            metadata: TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
        )
        let finishedAll = StepRowParser.detectLiveActivity(
            recentRows: [replyAfterCompact, compactDone, queued101, queuedManualRow],
            nowSec: nowSec,
            latestContextTokens: 37_000
        )
        XCTAssertEqual(finishedAll.state, .idle)
    }
}
