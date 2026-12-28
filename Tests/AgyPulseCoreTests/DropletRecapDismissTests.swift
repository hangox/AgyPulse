import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 水滴头顶会话回顾卡 `×` 关闭状态机、异步防复活与局部热区防“幽灵躲鼠标”单测
final class DropletRecapDismissTests: XCTestCase {
    func testDismissSessionSwitchHintClearsRecapBlocksAsyncResurrectionAndPreservesOtherSessionsAndTools() {
        var coordinator = DropletTaskHintFeedCoordinator()
        func resolveAt(_ activity: LiveActivity, _ sec: Double) -> DropletTaskHintResolution {
            coordinator.resolve(activity: activity, nowSec: sec, isEnabled: true, isExpanded: false, isDragging: false)
        }

        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-a", steps: [makeStep(idx: 12, actions: [])]))
        let loadingRecap = DropletRecapPayload(
            title: "会话 A", rightMeta: "整理回顾中…", isLoading: true,
            askText: "先看下配置", answerBadge: "完成", answerText: "已检查",
            footerPrefix: "TestModel · 12步", contextText: "上下文 20k", contextSeverity: .normal
        )
        coordinator.triggerSessionSwitchHint(
            sessionKey: "conv-a", title: "会话 A", token: 1, nowSec: 100.0,
            recapPayload: loadingRecap, holdSec: nil, baselineStepIdx: 12
        )
        XCTAssertNotNil(resolveAt(.idleWaiting, 100.5).hint?.recapPayload)
        XCTAssertTrue(coordinator.needsRecapGeneration(sessionKey: "conv-a", token: 1, nowSec: 100.5))
        XCTAssertFalse(coordinator.needsRecapGeneration(sessionKey: "conv-a", token: 0, nowSec: 100.5))
        XCTAssertFalse(coordinator.needsRecapGeneration(sessionKey: "conv-b", token: 1, nowSec: 100.5))

        // 1. 加载态点击 × 立即关闭
        coordinator.dismissSessionSwitchHint()
        XCTAssertFalse(coordinator.needsRecapGeneration(sessionKey: "conv-a", token: 1, nowSec: 100.6))
        XCTAssertNil(resolveAt(.idleWaiting, 100.6).hint)
        XCTAssertFalse(coordinator.hasPendingOrActiveFeed)

        // 2. 异步总结完成尝试原地升级：因 activeSessionSwitchHint 已被清除，绝不复活弹窗
        let narrativeRecap = DropletRecapPayload(
            title: "会话 A", rightMeta: "AgyPulse · 1m前", isLoading: false,
            narrativeText: "已完成配置检查。", footerPrefix: "TestModel · 12步",
            contextText: "上下文 20k", contextSeverity: .normal
        )
        coordinator.updateSessionSwitchHintIfMatching(
            sessionKey: "conv-a", recapPayload: narrativeRecap, holdSec: nil, nowSec: 102.0
        )
        XCTAssertNil(resolveAt(.idleWaiting, 102.5).hint)

        // 3. 普通时间轴工具微条在后续运行中照常播报，不受 dismissSessionSwitchHint 影响
        let toolStep = makeStep(idx: 13, actions: [ToolAction(kind: .edit, badge: "编辑", text: "A.swift", detail: "修改")])
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-a", steps: [makeStep(idx: 12, actions: []), toolStep]))
        XCTAssertEqual(resolveAt(.idleWaiting, 103.0).hint?.text, "A.swift")

        // 4. 切换到另一会话时，回顾卡恢复正常触发
        coordinator.ingest(stats: makeSnapshot(conversationId: "conv-b", steps: [makeStep(idx: 5, actions: [])]))
        coordinator.triggerSessionSwitchHint(
            sessionKey: "conv-b", title: "会话 B", token: 2, nowSec: 110.0,
            recapPayload: narrativeRecap, holdSec: nil, baselineStepIdx: 5
        )
        XCTAssertEqual(resolveAt(.idleWaiting, 110.5).hint?.recapPayload?.narrativeText, "已完成配置检查。")
    }

    func testRecapExpiresBeforeDelayedLaunchAndRejectsOldTokenOnReentry() {
        var feed = DropletTaskHintFeedCoordinator()
        let loading = DropletRecapPayload(
            title: "会话", rightMeta: "整理中", isLoading: true,
            footerPrefix: "测试", contextText: "上下文", contextSeverity: .normal
        )
        for token in 1...2 {
            feed.triggerSessionSwitchHint(
                sessionKey: "a", title: "会话", token: token, nowSec: 10, recapPayload: loading, holdSec: 2
            )
        }
        XCTAssertFalse(feed.needsRecapGeneration(sessionKey: "a", token: 1, nowSec: 11))
        XCTAssertTrue(feed.needsRecapGeneration(sessionKey: "a", token: 2, nowSec: 11))
        XCTAssertFalse(feed.needsRecapGeneration(sessionKey: "a", token: 2, nowSec: 13))
    }

    func testDismissButtonInteractiveZonePausesGhostingWhileRestOfCardStaysGhostedAndPassthrough() {
        let anchorRect = CGRect(x: 340, y: 40, width: 44, height: 44)
        let cardRect = CGRect(x: 80, y: 92, width: 320, height: 96)
        let dismissRect = CGRect(x: 368, y: 158, width: 22, height: 22)
        let interactiveRects = [anchorRect, dismissRect]

        // 指针停在或紧邻右上角 × 按钮热区 -> 暂停虚化（不躲鼠标）
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldGhostTaskHint(
                pointInPanel: CGPoint(x: 379, y: 169),
                taskHintRect: cardRect,
                interactiveRects: interactiveRects,
                anchorHitRect: anchorRect
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldGhostTaskHint(
                pointInPanel: CGPoint(x: 364, y: 169),
                taskHintRect: cardRect,
                interactiveRects: interactiveRects,
                anchorHitRect: anchorRect
            )
        )

        // 指针落在卡片其余 ~97% 正文区域 -> 照常触发虚化避让，且不落入交互穿透区
        let cardBodyPoint = CGPoint(x: 180, y: 130)
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldGhostTaskHint(
                pointInPanel: cardBodyPoint,
                taskHintRect: cardRect,
                interactiveRects: interactiveRects,
                anchorHitRect: anchorRect
            )
        )
        XCTAssertFalse(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: cardBodyPoint,
                interactiveRects: interactiveRects,
                isDraggingOrPressed: false
            )
        )
        XCTAssertTrue(
            FloatingPointerPassthroughPolicy.shouldCapturePointer(
                pointInPanel: CGPoint(x: 379, y: 169),
                interactiveRects: interactiveRects,
                isDraggingOrPressed: false
            )
        )
    }
}

private extension DropletRecapDismissTests {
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
