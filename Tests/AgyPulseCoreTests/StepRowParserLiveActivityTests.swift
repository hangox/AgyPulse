import Foundation
import XCTest
@testable import AgyPulseCore

/// StepRowParser 实时活动轮次边界截断与历史后台任务防误判单元测试
final class StepRowParserLiveActivityTests: XCTestCase {
    func testIgnoresStaleRunningToolBeforeCompletedPlannerTurn() {
        let nowSec: Double = 20_000
        let staleStart: Int64 = 500 // 距今 19500s 的旧轮次后台未闭环任务
        let recentRows = [
            makePlannerRow(idx: 241, status: 3, startSec: 19_960),
            makeCompletedToolRow(idx: 240, endSec: 19_958),
            makePlannerRow(idx: 239, status: 3, startSec: 19_950),
            makeCompletedToolRow(idx: 238, endSec: 19_948),
            makePlannerRow(idx: 237, status: 3, startSec: 19_940),
            makeRunningToolRow(idx: 236, startSec: staleStart, summary: "Create Expo TypeScript app"),
        ]

        let activity = StepRowParser.detectLiveActivity(recentRows: recentRows, nowSec: nowSec)
        XCTAssertEqual(activity.state, .idle)
        XCTAssertEqual(activity.stepIdx, 241)
        XCTAssertEqual(activity.elapsedSec, 0, accuracy: 0.001)
    }

    func testIgnoresStaleRunningToolBeforeNewerCompletedToolOrUserInput() {
        let nowSec: Double = 20_000

        // 场景 A：最新步为本轮刚完成的工具 #238（2s 前结束），之前跨 #237(15,3) 有旧轮 #236(132,2)
        let afterToolRows = [
            makeCompletedToolRow(idx: 238, endSec: Int64(nowSec - 2)),
            makePlannerRow(idx: 237, status: 3, startSec: 19_980),
            makeRunningToolRow(idx: 236, startSec: 500, summary: "Stale background command"),
        ]
        let afterTool = StepRowParser.detectLiveActivity(recentRows: afterToolRows, nowSec: nowSec)
        XCTAssertEqual(afterTool.state, .thinking)
        XCTAssertEqual(afterTool.stepIdx, 238)
        XCTAssertEqual(afterTool.elapsedSec, 2.0, accuracy: 0.1)

        // 场景 B：最新步为用户新消息 #242(14,3)（2s 前），之前有 #241(15,3) 和旧轮 #236(132,2)
        let userInputMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
        let afterUserRows = [
            RawRecentStatusRow(idx: 242, stepType: 14, status: 3, metadata: userInputMeta),
            makePlannerRow(idx: 241, status: 3, startSec: 19_960),
            makeRunningToolRow(idx: 236, startSec: 500, summary: "Stale background command"),
        ]
        let afterUser = StepRowParser.detectLiveActivity(recentRows: afterUserRows, nowSec: nowSec)
        XCTAssertEqual(afterUser.state, .thinking)
        XCTAssertEqual(afterUser.stepIdx, 242)
        XCTAssertEqual(afterUser.elapsedSec, 2.0, accuracy: 0.1)
    }

    func testPreservesSameTurnParallelRunningToolAndActivePlanner() {
        let nowSec: Double = 20_000

        // 同轮并行调用多个工具：后发 #243 先完成，先发 #242 仍在执行，二者均位于 #241(15,3) 之后
        let parallelToolRows = [
            makeCompletedToolRow(idx: 243, endSec: Int64(nowSec - 1)),
            makeRunningToolRow(idx: 242, startSec: Int64(nowSec - 5), summary: "并行执行测试"),
            makePlannerRow(idx: 241, status: 3, startSec: 19_980),
        ]
        let parallel = StepRowParser.detectLiveActivity(recentRows: parallelToolRows, nowSec: nowSec)
        XCTAssertEqual(parallel.state, .tool)
        XCTAssertEqual(parallel.stepIdx, 242)
        XCTAssertEqual(parallel.elapsedSec, 5.0, accuracy: 0.1)

        // 当前活跃 PLANNER_RESPONSE（未吐首字 -> thinking，已吐首字 -> streaming）不得被截断
        let thinkingRows = [
            makePlannerRow(idx: 242, status: 2, startSec: Int64(nowSec - 3)),
            makeRunningToolRow(idx: 236, startSec: 500, summary: "Stale background command"),
        ]
        let thinking = StepRowParser.detectLiveActivity(recentRows: thinkingRows, nowSec: nowSec)
        XCTAssertEqual(thinking.state, .thinking)
        XCTAssertEqual(thinking.stepIdx, 242)
        XCTAssertEqual(thinking.elapsedSec, 3.0, accuracy: 0.1)

        let streamingRows = [
            makePlannerRow(idx: 242, status: 2, startSec: Int64(nowSec - 4), firstOutSec: Int64(nowSec - 1)),
        ]
        let streaming = StepRowParser.detectLiveActivity(recentRows: streamingRows, nowSec: nowSec)
        XCTAssertEqual(streaming.state, .streaming)
        XCTAssertEqual(streaming.stepIdx, 242)
    }

    func testDetectsCompactingAndTransitionsSmoothlyOnCompletion() {
        let nowSec: Double = 20_000
        let compactMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 12))
        let runningCompact = RawRecentStatusRow(idx: 339, stepType: 23, status: 2, metadata: compactMeta)
        let compacting = StepRowParser.detectLiveActivity(recentRows: [runningCompact], nowSec: nowSec)
        XCTAssertEqual(compacting.state, .compacting)
        XCTAssertEqual(compacting.stepIdx, 339)
        XCTAssertEqual(compacting.elapsedSec, 12.0, accuracy: 0.1)

        let completedMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 30))
            + TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 3))
        let completedCompact = RawRecentStatusRow(idx: 339, stepType: 23, status: 3, metadata: completedMeta)
        let postCompact = StepRowParser.detectLiveActivity(recentRows: [completedCompact], nowSec: nowSec)
        XCTAssertEqual(postCompact.state, .thinking)
        XCTAssertEqual(postCompact.title, "上下文压缩完成，模型正在继续处理...")
        XCTAssertEqual(postCompact.elapsedSec, 3.0, accuracy: 0.1)

        // 自动压缩刚落盘超过 25s 应回落至空闲态
        let expiredMeta = TestProtoEncoder.timestampField(8, seconds: Int64(nowSec - 26))
        let expiredCompact = RawRecentStatusRow(idx: 339, stepType: 23, status: 3, metadata: expiredMeta)
        let expiredPost = StepRowParser.detectLiveActivity(recentRows: [expiredCompact], nowSec: nowSec)
        XCTAssertEqual(expiredPost.state, .idle)
    }

    func testManualCompactCommandZeroDelayAndAdjacentCompletionIdle() {
        let nowSec: Double = 20_000

        // 验证 f19.f2 解析对大小写、空白与参数兼容，且不误报普通正文
        XCTAssertTrue(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("  /COMPACT  ")))
        XCTAssertTrue(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("/compact 保留架构约束")))
        XCTAssertTrue(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("/compact\tfoo")))
        XCTAssertTrue(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("/compact\nbar")))
        XCTAssertFalse(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("/compaction")))
        XCTAssertFalse(StepRowParser.isManualCompactUserInput(payload: makeUserInputPayload("请运行 /compact")))
        XCTAssertFalse(StepRowParser.isManualCompactUserInput(payload: nil))

        // 手动 /compact 在 0s 时立即进入压缩态
        let manualMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec))
        let manualRow = RawRecentStatusRow(
            idx: 340,
            stepType: 14,
            status: 3,
            metadata: manualMeta,
            isManualCompactCommand: true
        )
        let immediate = StepRowParser.detectLiveActivity(recentRows: [manualRow], nowSec: nowSec)
        XCTAssertEqual(immediate.state, .compacting)
        XCTAssertEqual(immediate.stepIdx, 340)
        XCTAssertEqual(immediate.title, "正在压缩上下文摘要 (/compact)")
        XCTAssertEqual(immediate.elapsedSec, 0, accuracy: 0.1)

        // 手动 /compact 超过 150s 超时回空闲
        let timedOut = StepRowParser.detectLiveActivity(recentRows: [manualRow], nowSec: nowSec + 150.0)
        XCTAssertEqual(timedOut.state, .idle)

        // 相邻手动 /compact 后落盘 step_type=23 status=3 应直接回到空闲态，不假装思考
        let compactDoneMeta = TestProtoEncoder.timestampField(8, seconds: Int64(nowSec + 4))
        let compactDone = RawRecentStatusRow(idx: 341, stepType: 23, status: 3, metadata: compactDoneMeta)
        let afterManualCompact = StepRowParser.detectLiveActivity(
            recentRows: [compactDone, manualRow],
            nowSec: nowSec + 5
        )
        XCTAssertEqual(afterManualCompact.state, .idle)
        XCTAssertEqual(afterManualCompact.title, "空闲 · 上下文压缩已完成")
    }

    func testHighContextAutoCompactInference() {
        let nowSec: Double = 20_000
        let tool132Interrupted = RawRecentStatusRow(
            idx: 410,
            stepType: 132,
            status: 7,
            metadata: TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 10))
        )

        // 低上下文 (< 500_000) 时 age=10s 不误报压缩，仅保持 thinking
        let lowCtx = StepRowParser.detectLiveActivity(
            recentRows: [tool132Interrupted],
            nowSec: nowSec,
            latestContextTokens: 499_999
        )
        XCTAssertEqual(lowCtx.state, .thinking)

        // 高上下文 (>= 500_000) 在 < 3s 时先走正常 thinking，3s <= age < 150s 自动进 compacting，>= 150s 回 idle
        let earlyHighCtx = StepRowParser.detectLiveActivity(
            recentRows: [tool132Interrupted],
            nowSec: nowSec - 8.0,
            latestContextTokens: 500_000
        )
        XCTAssertEqual(earlyHighCtx.state, .thinking)

        let autoCompact = StepRowParser.detectLiveActivity(
            recentRows: [tool132Interrupted],
            nowSec: nowSec,
            latestContextTokens: 500_000
        )
        XCTAssertEqual(autoCompact.state, .compacting)
        XCTAssertEqual(autoCompact.title, "上下文已达上限，正在自动压缩摘要...")
        XCTAssertEqual(autoCompact.elapsedSec, 10.0, accuracy: 0.1)

        let expiredHighCtx = StepRowParser.detectLiveActivity(
            recentRows: [tool132Interrupted],
            nowSec: nowSec + 140.0,
            latestContextTokens: 600_000
        )
        XCTAssertEqual(expiredHighCtx.state, .idle)
    }

    func testStep101TransitionAndAutoCompact() {
        let nowSec: Double = 20_000
        let step101 = RawRecentStatusRow(
            idx: 411,
            stepType: 101,
            status: 3,
            metadata: TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 5))
        )
        let step101Thinking = StepRowParser.detectLiveActivity(
            recentRows: [step101],
            nowSec: nowSec,
            latestContextTokens: 120_000
        )
        XCTAssertEqual(step101Thinking.state, .thinking)

        let step101Compact = StepRowParser.detectLiveActivity(
            recentRows: [step101],
            nowSec: nowSec,
            latestContextTokens: 520_000
        )
        XCTAssertEqual(step101Compact.state, .compacting)

        let step101Expired = StepRowParser.detectLiveActivity(
            recentRows: [step101],
            nowSec: nowSec + 30.0,
            latestContextTokens: 120_000
        )
        XCTAssertEqual(step101Expired.state, .idle)
    }
}

extension StepRowParserLiveActivityTests {
    func testSummaryConfirmedIdleStopsPostStepAndRunningAnimations() {
        let nowSec: Double = 20_000
        let userMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
        let rows: [RawRecentStatusRow] = [
            RawRecentStatusRow(idx: 209, stepType: 14, status: 3, metadata: userMeta),
            makeCompletedToolRow(idx: 210, endSec: Int64(nowSec - 2)),
            RawRecentStatusRow(
                idx: 211,
                stepType: 101,
                status: 3,
                metadata: TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
            ),
            RawRecentStatusRow(idx: 212, stepType: 14, status: 3, metadata: userMeta, isManualCompactCommand: true),
            makePlannerRow(idx: 213, status: 2, startSec: Int64(nowSec - 4)),
            makeRunningToolRow(idx: 214, startSec: Int64(nowSec - 4), summary: "仍在跑"),
        ]

        let idleByStepCount = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            killed: false,
            stepCount: 215,
            lastModifiedSec: nowSec - 10
        )
        for row in rows {
            let activity = StepRowParser.detectLiveActivity(
                recentRows: [row],
                nowSec: nowSec,
                summaryRunStatus: idleByStepCount
            )
            XCTAssertEqual(activity.state, .idle)
            XCTAssertEqual(activity.stepIdx, row.idx)
        }
    }

    func testSummaryIdleByTimestampOrKilledStopsAnimation() {
        let nowSec: Double = 20_000
        let userMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
        let afterUserRow = RawRecentStatusRow(idx: 209, stepType: 14, status: 3, metadata: userMeta)
        let runningTool = makeRunningToolRow(idx: 214, startSec: Int64(nowSec - 4), summary: "仍在跑")

        let idleByTimestamp = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            killed: false,
            stepCount: 0,
            lastModifiedSec: nowSec - 1.5
        )
        XCTAssertEqual(
            StepRowParser.detectLiveActivity(recentRows: [afterUserRow], nowSec: nowSec, summaryRunStatus: idleByTimestamp).state,
            .idle
        )

        let killedSummary = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_RUNNING",
            notFullyIdle: true,
            killed: true,
            stepCount: 1,
            lastModifiedSec: 0
        )
        XCTAssertEqual(
            StepRowParser.detectLiveActivity(recentRows: [runningTool], nowSec: nowSec, summaryRunStatus: killedSummary).state,
            .idle
        )
    }

    func testSummaryStaleIdleOrRunningDoesNotSuppressLiveActivity() {
        let nowSec: Double = 20_000
        let userMeta = TestProtoEncoder.timestampField(1, seconds: Int64(nowSec - 2))
        let newUserRow = RawRecentStatusRow(idx: 209, stepType: 14, status: 3, metadata: userMeta)

        // 上一轮遗留的旧 IDLE（stepCount=209 < 210 且 lastModifiedSec < stepRefSec）不得误杀新轮思考态
        let staleIdle = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: false,
            killed: false,
            stepCount: 209,
            lastModifiedSec: nowSec - 3.0
        )
        XCTAssertEqual(
            StepRowParser.detectLiveActivity(recentRows: [newUserRow], nowSec: nowSec, summaryRunStatus: staleIdle).state,
            .thinking
        )

        let runningSummary = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_RUNNING",
            notFullyIdle: true,
            killed: false,
            stepCount: 210,
            lastModifiedSec: nowSec
        )
        XCTAssertEqual(
            StepRowParser.detectLiveActivity(recentRows: [newUserRow], nowSec: nowSec, summaryRunStatus: runningSummary).state,
            .thinking
        )

        let notFullyIdleSummary = ConversationSummaryRunStatus(
            status: "CASCADE_RUN_STATUS_IDLE",
            notFullyIdle: true,
            killed: false,
            stepCount: 210,
            lastModifiedSec: nowSec
        )
        XCTAssertEqual(
            StepRowParser.detectLiveActivity(recentRows: [newUserRow], nowSec: nowSec, summaryRunStatus: notFullyIdleSummary).state,
            .thinking
        )
    }
}

private extension StepRowParserLiveActivityTests {
    func makeUserInputPayload(_ text: String) -> Data {
        let inner = TestProtoEncoder.stringField(2, text)
        return TestProtoEncoder.dataField(19, inner)
    }
    func makePlannerRow(
        idx: Int,
        status: Int,
        startSec: Int64,
        firstOutSec: Int64? = nil
    ) -> RawRecentStatusRow {
        var meta = TestProtoEncoder.timestampField(1, seconds: startSec)
        if let firstOutSec {
            meta += TestProtoEncoder.timestampField(6, seconds: firstOutSec)
        }
        return RawRecentStatusRow(idx: idx, stepType: 15, status: status, metadata: meta)
    }

    func makeCompletedToolRow(idx: Int, endSec: Int64) -> RawRecentStatusRow {
        let meta = TestProtoEncoder.timestampField(8, seconds: endSec)
        return RawRecentStatusRow(idx: idx, stepType: 132, status: 3, metadata: meta)
    }

    func makeRunningToolRow(idx: Int, startSec: Int64, summary: String) -> RawRecentStatusRow {
        let args = #"{"toolSummary":"\#(summary)","CommandLine":"echo running"}"#
        let toolCall = TestProtoEncoder.stringField(2, "run_command")
            + TestProtoEncoder.stringField(3, args)
        let meta = TestProtoEncoder.timestampField(1, seconds: startSec)
            + TestProtoEncoder.dataField(4, toolCall)
        return RawRecentStatusRow(idx: idx, stepType: 132, status: 2, metadata: meta)
    }
}
