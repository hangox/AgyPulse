import Foundation
import XCTest
@testable import AgyPulseCore

/// 水滴头顶双行微条的步骤时间轴播报队列协调器单元测试（含策略 α 隐藏与 2s/6s 停留时长）
final class DropletTaskHintFeedCoordinatorTests: XCTestCase {
    func testSeedsWatermarkWithoutReplayingHistoryAndShowsLiveThinking() {
        var coordinator = DropletTaskHintFeedCoordinator()
        let historySnap = makeSnapshot(
            conversationId: "conv-1",
            steps: [makeStep(idx: 1, actions: [ToolAction(kind: .read, badge: "读取", text: "OldFile.swift", detail: "")])]
        )
        coordinator.ingest(stats: historySnap)

        // 空闲态不回放旧历史
        let idleInitial = coordinator.resolve(activity: .idleWaiting, nowSec: 9, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertNil(idleInitial.hint)

        // 思考态不回放旧历史 "OldFile.swift"，而是展示实时思考工作卡
        let thinking = LiveActivity(state: .thinking, stepIdx: 2, title: "思考", elapsedSec: 1.5)
        let initial = coordinator.resolve(
            activity: thinking,
            nowSec: 10,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(initial.hint?.badge, "思考")
        XCTAssertEqual(initial.hint?.trailingMetric, "思考 1.5s")

        // 切换会话同样对齐新会话末尾水位线，不回放新会话旧步骤
        let switchedSnap = makeSnapshot(
            conversationId: "conv-2",
            steps: [makeStep(idx: 20, actions: [ToolAction(kind: .edit, badge: "编辑", text: "OtherOld.swift", detail: "")])]
        )
        coordinator.ingest(stats: switchedSnap)
        let afterSwitch = coordinator.resolve(
            activity: .idleWaiting,
            nowSec: 12,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertNil(afterSwitch.hint)
    }

    func testPlaysIncrementalStepsWithTwoAndSixSecHoldTimings() {
        var coordinator = DropletTaskHintFeedCoordinator()
        let step1 = makeStep(idx: 1, actions: [ToolAction(kind: .read, badge: "读取", text: "Seed.swift", detail: "")])
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-a", steps: [step1]))

        // step2 带两条动作 + step3 带一条动作，测试依次逐条播报
        let step2 = makeStep(
            idx: 2,
            actions: [
                ToolAction(kind: .read, badge: "读取", text: "MiniDotView.swift (L1-50)", detail: ""),
                ToolAction(kind: .edit, badge: "编辑", text: "SettingsView.swift", detail: ""),
            ]
        )
        let step3 = makeStep(
            idx: 3,
            actions: [ToolAction(kind: .cmd, badge: "终端", text: "swift test", detail: "")]
        )
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-a", steps: [step1, step2, step3]))

        func next(_ activity: LiveActivity, at nowSec: Double) -> DropletTaskHintResolution {
            coordinator.resolve(activity: activity, nowSec: nowSec, isEnabled: true, isExpanded: false, isDragging: false)
        }

        let thinking = LiveActivity(state: .thinking, stepIdx: 4, title: "思考")
        let first = next(thinking, at: 100.0)
        XCTAssertEqual(first.hint?.stepLabel, "#2")
        XCTAssertEqual(first.hint?.badge, "读取")
        XCTAssertEqual(first.hint?.text, "MiniDotView.swift")
        XCTAssertEqual(first.hint?.trailingMetric, "37.5 tok/s")
        XCTAssertEqual(first.hint?.metaLine, "TestModel · 输出 30 · 上下文 300 · 耗时 1.0s")
        XCTAssertEqual(first.nextWakeDelaySec ?? 0, 2.0, accuracy: 0.01)

        // 1.2s 时不应被 thinking 或 idle 覆盖
        XCTAssertEqual(next(.idleWaiting, at: 101.2).hint?.text, "MiniDotView.swift")

        // 满 2.0s 推进第 2 条
        let second = next(thinking, at: 102.1)
        XCTAssertEqual(second.hint?.badge, "编辑")
        XCTAssertEqual(second.hint?.text, "SettingsView.swift")
        XCTAssertEqual(second.nextWakeDelaySec ?? 0, 2.0, accuracy: 0.01)

        // 满 2.0s 推进第 3 条（队空最后一条应停留 6.0s）
        let third = next(thinking, at: 104.2)
        XCTAssertEqual(third.hint?.stepLabel, "#3")
        XCTAssertEqual(third.hint?.text, "swift test")
        XCTAssertEqual(third.nextWakeDelaySec ?? 0, 6.0, accuracy: 0.01)

        // 4.0s 内仍应保留最后一条不提前消失
        XCTAssertEqual(next(thinking, at: 108.5).hint?.text, "swift test")

        // 满 6.0s 后若仍处于 thinking 则无缝衔接实时思考卡；进入 idle 后自然淡出，有工具时立即衔接工具卡
        XCTAssertEqual(next(thinking, at: 110.3).hint?.badge, "思考")
        XCTAssertNil(next(.idleWaiting, at: 110.4).hint)

        let runningTool = LiveActivity(
            state: .tool, stepIdx: 4, title: "正在执行 [终端]: swiftlint --strict",
            elapsedSec: 1.8, actionKind: .cmd, actionTarget: "swiftlint --strict"
        )
        let activeTool = next(runningTool, at: 110.5)
        XCTAssertEqual(activeTool.hint?.stepLabel, "#4")
        XCTAssertEqual(activeTool.hint?.text, "swiftlint --strict")
        XCTAssertEqual(activeTool.hint?.trailingMetric, "运行 1.8s")
    }

    func testCompactingActivityPreemptsQueuedStepHints() {
        var coordinator = DropletTaskHintFeedCoordinator()
        let seed = makeStep(idx: 1, actions: [ToolAction(kind: .read, badge: "读取", text: "Seed.swift", detail: "")])
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-c", steps: [seed]))

        let step2 = makeStep(idx: 2, actions: [ToolAction(kind: .read, badge: "读取", text: "Queued.swift", detail: "")])
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-c", steps: [seed, step2]))
        let queued = coordinator.resolve(activity: .idleWaiting, nowSec: 10, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(queued.hint?.text, "Queued.swift")

        let compacting = LiveActivity(state: .compacting, stepIdx: 339, title: "正在压缩上下文", elapsedSec: 4.2)
        let preempted = coordinator.resolve(activity: compacting, nowSec: 10.5, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(preempted.hint?.badge, "压缩")
        XCTAssertEqual(preempted.hint?.trailingMetric, "压缩 4.2s")
    }

    func testCapsQueueAtFiveAndClearsOnExpand() {
        var coordinator = DropletTaskHintFeedCoordinator()
        let seed = makeStep(idx: 1, actions: [ToolAction(kind: .read, badge: "读取", text: "Seed.swift", detail: "")])
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-b", steps: [seed]))

        let actions = (1 ... 7).map { ToolAction(kind: .read, badge: "读取", text: "File\($0).swift", detail: "") }
        let burst = makeStep(idx: 2, actions: actions)
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-b", steps: [seed, burst]))

        // 超出 5 条仅保留最新 5 条，第一条弹出应为 File3.swift
        let res1 = coordinator.resolve(activity: .idleWaiting, nowSec: 10, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(res1.hint?.text, "File3.swift")

        // 展开大面板立即隐藏并清空滞留队列
        let expanded = coordinator.resolve(activity: .idleWaiting, nowSec: 11, isEnabled: true, isExpanded: true, isDragging: false)
        XCTAssertNil(expanded.hint)
        XCTAssertFalse(coordinator.hasPendingOrActiveFeed)
    }

    func testSessionSwitchHintLifecycleYieldingAndExpiry() {
        var coordinator = DropletTaskHintFeedCoordinator()
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-1", steps: []))
        coordinator.triggerSessionSwitchHint(sessionKey: "conv-1", title: "会话一", token: 1, nowSec: 10.0)

        let shown = coordinator.resolve(activity: .idleWaiting, nowSec: 10.2, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(shown.hint?.badge, "切换")
        XCTAssertEqual(shown.hint?.text, "会话一")
        XCTAssertTrue(shown.hint?.isSessionSwitch == true)
        XCTAssertNil(shown.hint?.metaLine)
        XCTAssertEqual(shown.hint?.semanticKey, "switch:conv-1:1")
        XCTAssertEqual(shown.nextWakeDelaySec ?? 0, 1.6, accuracy: 0.01)

        // 连切会话重置 1.8s 倒计时
        coordinator.triggerSessionSwitchHint(sessionKey: "__blank__", title: "", token: 2, nowSec: 11.0)
        let replaced = coordinator.resolve(activity: .idleWaiting, nowSec: 11.5, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(replaced.hint?.text, "新会话")
        XCTAssertEqual(replaced.hint?.semanticKey, "switch:__blank__:2")

        // 1.8s 到期自然淡出
        let expired = coordinator.resolve(activity: .idleWaiting, nowSec: 12.81, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertNil(expired.hint)

        // 一旦期间进入工作态则立刻让位，回归空闲不再复现
        coordinator.triggerSessionSwitchHint(sessionKey: "conv-2", title: "会话二", token: 3, nowSec: 20.0)
        let working = LiveActivity(state: .thinking, stepIdx: 5, title: "思考中", elapsedSec: 0.5)
        let yielded = coordinator.resolve(activity: working, nowSec: 20.3, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(yielded.hint?.badge, "思考")
        XCTAssertNil(coordinator.resolve(activity: .idleWaiting, nowSec: 20.5, isEnabled: true, isExpanded: false, isDragging: false).hint)
    }

    func testPersistentRecapStaysUntilFirstMessageOrStepAdvance() {
        var coordinator = DropletTaskHintFeedCoordinator()
        func resolveAt(_ activity: LiveActivity, _ sec: Double) -> DropletTaskHintResolution {
            coordinator.resolve(activity: activity, nowSec: sec, isEnabled: true, isExpanded: false, isDragging: false)
        }

        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-r", steps: [makeStep(idx: 38, actions: [])]))
        let initial = DropletRecapPayload(
            title: "长期任务", rightMeta: "整理回顾中…", isLoading: true,
            askText: "继续", answerBadge: "回复", answerText: "完成",
            footerPrefix: "2.5 Pro · 38步", contextText: "上下文 100k", contextSeverity: .normal
        )
        coordinator.triggerSessionSwitchHint(
            sessionKey: "conv-r", title: "长期任务", token: 1, nowSec: 100.0,
            recapPayload: initial, holdSec: nil, baselineStepIdx: 38
        )
        XCTAssertFalse(coordinator.hasPendingOrActiveFeed)
        let idle3600 = resolveAt(.idleWaiting, 3700.0)
        XCTAssertEqual(idle3600.hint?.badge, "切换")
        XCTAssertNil(idle3600.nextWakeDelaySec)

        let upgraded = DropletRecapPayload(
            title: "长期任务", rightMeta: "AgyPulse · 1m前", isLoading: false,
            narrativeText: "已整理完当前进展。", footerPrefix: "2.5 Pro · 38步",
            contextText: "上下文 100k", contextSeverity: .normal
        )
        coordinator.updateSessionSwitchHintIfMatching(
            sessionKey: "conv-r", recapPayload: upgraded, holdSec: nil, nowSec: 3701.0
        )
        XCTAssertFalse(coordinator.hasPendingOrActiveFeed)
        let afterUpgrade = resolveAt(.idleWaiting, 7200.0)
        XCTAssertEqual(afterUpgrade.hint?.badge, "回顾")
        XCTAssertNil(afterUpgrade.nextWakeDelaySec)

        // 第一条新消息触发活跃态 -> 立即取消，回闲不再复现
        let activeMsg = LiveActivity(state: .thinking, stepIdx: 39, title: "思考", elapsedSec: 0.2)
        XCTAssertNil(resolveAt(activeMsg, 7201.0).hint?.recapPayload)
        XCTAssertNil(resolveAt(.idleWaiting, 7202.0).hint)

        // 双保险：即使直接从 SQLite 检测到步骤号推进（activity 仍传 idle），也立即取消
        coordinator.triggerSessionSwitchHint(
            sessionKey: "conv-r", title: "长期任务", token: 2, nowSec: 8000.0,
            recapPayload: upgraded, holdSec: nil, baselineStepIdx: 39
        )
        let advanced = [makeStep(idx: 39, actions: []), makeStep(idx: 40, actions: [])]
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-r", steps: advanced))
        XCTAssertNil(resolveAt(.idleWaiting, 8001.0).hint)
    }
}

private extension DropletTaskHintFeedCoordinatorTests {
    func makeSnapshot(conversationId: String, steps: [StepMetrics]) -> ConversationStatsSnapshot {
        ConversationStatsSnapshot(
            conversationId: conversationId,
            exists: true,
            activeModel: "TestModel",
            modelsUsed: ["TestModel"],
            liveActivity: .idleWaiting,
            steps: steps,
            trendSteps: steps,
            totalSteps: steps.count,
            hasMoreSteps: false,
            cappedByMaxLimit: false,
            appliedLimit: 40,
            maxStepLimit: 2000,
            stepsFingerprint: "\(conversationId):\(steps.count)",
            summary: .empty
        )
    }

    func makeStep(idx: Int, actions: [ToolAction]) -> StepMetrics {
        StepMetrics(
            idx: idx,
            modelId: 1,
            modelLabel: "TestModel",
            ttftSec: 0.2,
            streamSec: 0.8,
            totalSec: 1.0,
            inputTokens: 100,
            cachedTokens: 200,
            contextTokens: 300,
            thinkingTokens: 10,
            candidateTokens: 20,
            outputTokens: 30,
            streamTps: 37.5,
            e2eTps: 30.0,
            displayTps: 37.5,
            isOneShot: false,
            actions: actions,
            thinkingPreview: ""
        )
    }
}
