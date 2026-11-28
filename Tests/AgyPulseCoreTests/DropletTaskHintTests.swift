import Foundation
import XCTest
@testable import AgyPulseCore

/// 水滴头顶双行时间轴任务卡片评估器（实时运行工具与策略 α）单元测试
final class DropletTaskHintTests: XCTestCase {
    private struct ExpectedKindSpec {
        let kind: ToolActionKind
        let symbol: String
        let badge: String
    }

    func testHiddenInIdleDisabledExpandedDraggingAndVisibleInThinkingStreamingStates() {
        let thinking = LiveActivity(state: .thinking, stepIdx: 1, title: "思考中", elapsedSec: 1.2)
        let streaming = LiveActivity(state: .streaming, stepIdx: 2, title: "回复中", elapsedSec: 0.8)
        let tool = LiveActivity(
            state: .tool,
            stepIdx: 3,
            title: "正在执行 [读取]: MiniDotView.swift",
            actionKind: .read,
            actionTarget: "MiniDotView.swift"
        )

        XCTAssertNil(DropletTaskHintEvaluator.evaluate(activity: .idleWaiting, isEnabled: true, isExpanded: false, isDragging: false))
        XCTAssertNil(DropletTaskHintEvaluator.evaluate(activity: tool, isEnabled: false, isExpanded: false, isDragging: false))
        XCTAssertNil(DropletTaskHintEvaluator.evaluate(activity: tool, isEnabled: true, isExpanded: true, isDragging: false))
        XCTAssertNil(DropletTaskHintEvaluator.evaluate(activity: tool, isEnabled: true, isExpanded: false, isDragging: true))

        // 思考态应实时展示双行工作卡片，且秒表跳动不改 semanticKey
        let thinkHint = DropletTaskHintEvaluator.evaluate(activity: thinking, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(thinkHint?.badge, "思考")
        XCTAssertEqual(thinkHint?.trailingMetric, "思考 1.2s")
        XCTAssertFalse(thinkHint?.metaLine?.isEmpty ?? true)
        var laterThinking = thinking
        laterThinking.elapsedSec = 5.4
        let laterThinkHint = DropletTaskHintEvaluator.evaluate(
            activity: laterThinking, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(laterThinkHint?.semanticKey, thinkHint?.semanticKey)

        // 流式输出态应展示输出徽章、生成计时与流式蓝高亮，且 semanticKey 保持稳定
        let streamHint = DropletTaskHintEvaluator.evaluate(activity: streaming, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(streamHint?.badge, "输出")
        XCTAssertEqual(streamHint?.trailingMetric, "生成 0.8s")
        XCTAssertTrue(streamHint?.isStreamingSpeed == true)
        var laterStreaming = streaming
        laterStreaming.elapsedSec = 3.1
        let laterStreamHint = DropletTaskHintEvaluator.evaluate(
            activity: laterStreaming, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(laterStreamHint?.semanticKey, streamHint?.semanticKey)

        // 压缩态应展示压缩徽章、计时、青碧压缩标识（且不误设为蓝色流式速率）与稳定 semanticKey
        XCTAssertFalse(thinkHint?.isCompacting ?? true)
        XCTAssertFalse(streamHint?.isCompacting ?? true)
    }

    func testCompactingHintBadgeAndFlags() {
        let compacting = LiveActivity(state: .compacting, stepIdx: 339, title: "正在压缩上下文摘要", elapsedSec: 8.5)
        let compactHint = DropletTaskHintEvaluator.evaluate(activity: compacting, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(compactHint?.badge, "压缩")
        XCTAssertEqual(compactHint?.trailingMetric, "压缩 8.5s")
        XCTAssertTrue(compactHint?.isCompacting == true)
        XCTAssertFalse(compactHint?.isStreamingSpeed ?? true)
        XCTAssertFalse(compactHint?.isRunningTool ?? true)
        XCTAssertEqual(compactHint?.semanticKey, "live:compacting:339")

        let compactZero = LiveActivity(state: .compacting, stepIdx: nil, title: "正在压缩上下文摘要 (/compact)", elapsedSec: 0)
        let compactZeroHint = DropletTaskHintEvaluator.evaluate(
            activity: compactZero, isEnabled: true, isExpanded: false, isDragging: false
        )
        XCTAssertEqual(compactZeroHint?.badge, "压缩")
        XCTAssertEqual(compactZeroHint?.trailingMetric, "压缩中")
        XCTAssertTrue(compactZeroHint?.isCompacting == true)
        XCTAssertFalse(compactZeroHint?.isStreamingSpeed ?? true)
        XCTAssertEqual(compactZeroHint?.semanticKey, "live:compacting:-1")
    }

    func testSessionSwitchFlagDefaultAndExplicitTrue() {
        let previewHint = DropletTaskHint(symbolName: "terminal", text: "swift test", semanticKey: "default:flag")
        XCTAssertFalse(previewHint.isSessionSwitch)

        let switchHint = DropletTaskHint(
            symbolName: "arrow.triangle.2.circlepath",
            stepLabel: nil,
            actionKind: .reply,
            badge: "切换",
            text: "新会话",
            isSessionSwitch: true,
            semanticKey: "switch:__blank__:1"
        )
        XCTAssertTrue(switchHint.isSessionSwitch)
        XCTAssertNil(switchHint.metaLine)
    }

    func testReadToolTwoLineFieldsAndStableSemanticKey() {
        let readActivity = LiveActivity(
            state: .tool,
            stepIdx: 4,
            title: "正在执行 [读取]: /Users/dev/Desktop/MiniDotView.swift (L10-50)",
            detail: "/Users/dev/Desktop/MiniDotView.swift (L10-50)",
            elapsedSec: 3.0,
            actionKind: .read,
            actionTarget: "/Users/dev/Desktop/MiniDotView.swift (L10-50)"
        )
        let readHint = DropletTaskHintEvaluator.evaluate(
            activity: readActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(readHint?.symbolName, "doc.text")
        XCTAssertEqual(readHint?.stepLabel, "#4")
        XCTAssertEqual(readHint?.actionKind, .read)
        XCTAssertEqual(readHint?.badge, "读取")
        XCTAssertEqual(readHint?.text, "MiniDotView.swift")
        XCTAssertEqual(readHint?.trailingMetric, "运行 3.0s")
        XCTAssertTrue(readHint?.isRunningTool == true)
        XCTAssertFalse(readHint?.metaLine?.isEmpty ?? true)

        // 仅变更运行秒数，semanticKey 必须保持不变防止触发垂直滚动切换动画
        var laterReadActivity = readActivity
        laterReadActivity.elapsedSec = 4.4
        let laterHint = DropletTaskHintEvaluator.evaluate(
            activity: laterReadActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(laterHint?.trailingMetric, "运行 4.4s")
        XCTAssertEqual(laterHint?.semanticKey, readHint?.semanticKey)
    }

    func testCommandAndMcpToolHints() {
        let cmdActivity = LiveActivity(
            state: .tool,
            stepIdx: 5,
            title: "正在执行 [终端]: swift test",
            actionKind: .cmd,
            actionTarget: "swift test"
        )
        let cmdHint = DropletTaskHintEvaluator.evaluate(
            activity: cmdActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(cmdHint?.symbolName, "terminal")
        XCTAssertEqual(cmdHint?.badge, "终端")
        XCTAssertEqual(cmdHint?.text, "swift test")
        XCTAssertEqual(cmdHint?.trailingMetric, "运行中")
        XCTAssertEqual(cmdHint?.metaLine, "正在执行工具…")

        let mcpActivity = LiveActivity(
            state: .tool,
            stepIdx: 6,
            title: "正在执行 [MCP]: figwright/get_node",
            actionKind: .mcp,
            actionTarget: "figwright/get_node"
        )
        let mcpHint = DropletTaskHintEvaluator.evaluate(
            activity: mcpActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(mcpHint?.symbolName, "powerplug")
        XCTAssertEqual(mcpHint?.badge, "MCP")
        XCTAssertEqual(mcpHint?.text, "figwright/get_node")
    }

    func testVisualTruncationForLongChineseAndEnglishTargets() {
        // 中等长度中文描述（22 字 = 33.0 视觉单位 <= 84.0）应完整显示，不提前截断
        let mediumChineseTarget = "这是一段适中长度的中文文件任务描述应当被完整保留"
        let mediumChineseActivity = LiveActivity(
            state: .tool,
            stepIdx: 6,
            title: "正在执行 [编辑]: \(mediumChineseTarget)",
            actionKind: .edit,
            actionTarget: mediumChineseTarget
        )
        let mediumHint = DropletTaskHintEvaluator.evaluate(
            activity: mediumChineseActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(mediumHint?.text, mediumChineseTarget)

        // 超出两行容量（72 中文字符 = 108.0 视觉单位 > 84.0）应截断并保留省略号
        let overlongChineseTarget = String(repeating: "中文描述文字", count: 12)
        let longChineseActivity = LiveActivity(
            state: .tool,
            stepIdx: 7,
            title: "正在执行 [编辑]: \(overlongChineseTarget)",
            actionKind: .edit,
            actionTarget: overlongChineseTarget
        )
        let longHint = DropletTaskHintEvaluator.evaluate(
            activity: longChineseActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(longHint?.symbolName, "pencil")
        XCTAssertEqual(longHint?.badge, "编辑")
        XCTAssertTrue(longHint?.text.hasSuffix("…") == true)
        XCTAssertLessThanOrEqual(longHint?.text.count ?? 999, 57)
    }

    func testAllToolKindsAndLegacyTitleFallback() {
        let specs: [ExpectedKindSpec] = [
            ExpectedKindSpec(kind: .write, symbol: "square.and.pencil", badge: "写入"),
            ExpectedKindSpec(kind: .web, symbol: "magnifyingglass", badge: "搜索"),
            ExpectedKindSpec(kind: .plugin, symbol: "puzzlepiece", badge: "插件"),
            ExpectedKindSpec(kind: .agent, symbol: "person.2", badge: "子代理"),
            ExpectedKindSpec(kind: .reply, symbol: "bubble.left", badge: "回复"),
            ExpectedKindSpec(kind: .think, symbol: "sparkles", badge: "推理"),
            ExpectedKindSpec(kind: .tool, symbol: "wrench", badge: "工具"),
        ]
        for spec in specs {
            let activity = LiveActivity(state: .tool, title: "工具", actionKind: spec.kind, actionTarget: "target")
            let hint = DropletTaskHintEvaluator.evaluate(activity: activity, isEnabled: true, isExpanded: false, isDragging: false)
            XCTAssertEqual(hint?.symbolName, spec.symbol)
            XCTAssertEqual(hint?.badge, spec.badge)
        }

        let legacyTitleOnly = LiveActivity(
            state: .tool,
            stepIdx: 8,
            title: "正在执行 [编辑]: /tmp/project/build-app.ts",
            detail: "/tmp/project/build-app.ts"
        )
        let legacyHint = DropletTaskHintEvaluator.evaluate(
            activity: legacyTitleOnly,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(legacyHint?.symbolName, "pencil")
        XCTAssertEqual(legacyHint?.badge, "编辑")
        XCTAssertEqual(legacyHint?.text, "build-app.ts")

        let genericActivity = LiveActivity(state: .tool, stepIdx: 9, title: "正在执行工具调用 (Step #9)", detail: "")
        let genericHint = DropletTaskHintEvaluator.evaluate(
            activity: genericActivity,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(genericHint?.symbolName, "wrench")
        XCTAssertEqual(genericHint?.text, "执行工具…")
    }
}

/// 步骤时间轴 1:1 双行卡片转换、图二对齐与计划模式文案美化单元测试
final class DropletTaskStepHintsTests: XCTestCase {
    func testStepRowParserPopulatesActionKindAndTargetForRunningTool() {
        let rawArgs = #"{"Path":"/Users/dev/Desktop/MiniDotView.swift","StartLine":1,"EndLine":40}"#
        let toolBlock = TestProtoEncoder.stringField(2, "read_file")
            + TestProtoEncoder.stringField(3, rawArgs)
        let metadata = TestProtoEncoder.timestampField(1, seconds: 1000)
            + TestProtoEncoder.dataField(4, toolBlock)
        let row = RawRecentStatusRow(idx: 10, stepType: 132, status: 2, metadata: metadata)

        let activity = StepRowParser.detectLiveActivity(recentRows: [row], nowSec: 1003)
        XCTAssertEqual(activity.state, .tool)
        XCTAssertEqual(activity.actionKind, .read)
        XCTAssertEqual(activity.actionTarget, "MiniDotView.swift (L1-40)")

        let evaluated = DropletTaskHintEvaluator.evaluate(activity: activity, isEnabled: true, isExpanded: false, isDragging: false)
        XCTAssertEqual(evaluated?.symbolName, "doc.text")
        XCTAssertEqual(evaluated?.text, "MiniDotView.swift")
        XCTAssertEqual(evaluated?.stepLabel, "#10")

        // 36 字符文件名在 84.0 双行视觉宽度预算内应完整展示
        let mediumRead = LiveActivity(
            state: .tool,
            stepIdx: 11,
            title: "读取",
            actionKind: .read,
            actionTarget: "DropletTaskHintFeedCoordinator.swift"
        )
        let preservedRead = DropletTaskHintEvaluator.evaluate(
            activity: mediumRead,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertEqual(preservedRead?.text, "DropletTaskHintFeedCoordinator.swift")

        // 超过 84.0 视觉宽度的超长文件名应按预算截断并补省略号
        let overlongReadTarget = String(repeating: "VeryLongFileNameSegment", count: 4) + ".swift"
        let longRead = LiveActivity(
            state: .tool,
            stepIdx: 12,
            title: "读取",
            actionKind: .read,
            actionTarget: overlongReadTarget
        )
        let truncatedRead = DropletTaskHintEvaluator.evaluate(
            activity: longRead,
            isEnabled: true,
            isExpanded: false,
            isDragging: false
        )
        XCTAssertTrue(truncatedRead?.text.hasSuffix("…") == true)
        XCTAssertLessThanOrEqual(truncatedRead?.text.count ?? 999, 85)
    }

    func testStepHintsMirrorReplyCard() {
        let replyStep = StepMetrics(
            idx: 733,
            modelId: 4,
            modelLabel: "Gemini 2.5 Flash (XHigh)",
            ttftSec: 2.1,
            streamSec: 23.7,
            totalSec: 25.8,
            inputTokens: 1100,
            cachedTokens: 446_000,
            contextTokens: 447_100,
            thinkingTokens: 300,
            candidateTokens: 898,
            outputTokens: 1198,
            streamTps: 210.2,
            e2eTps: 46.4,
            displayTps: 210.2,
            isOneShot: false,
            actions: [
                ToolAction(kind: .reply, badge: "回复", text: "已按确认范围完成本地提交并推送", detail: "", count: 3),
            ],
            thinkingPreview: ""
        )

        let hints = DropletTaskHintEvaluator.hints(from: replyStep)
        XCTAssertEqual(hints.count, 1)
        let card = hints[0]
        XCTAssertEqual(card.stepLabel, "#733")
        XCTAssertEqual(card.actionKind, .reply)
        XCTAssertEqual(card.badge, "回复")
        XCTAssertEqual(card.text, "已按确认范围完成本地提交并推送")
        XCTAssertEqual(card.countBadge, "×3")
        XCTAssertEqual(card.trailingMetric, "210.2 tok/s")
        XCTAssertTrue(card.isStreamingSpeed)
        XCTAssertFalse(card.isRunningTool)
        XCTAssertEqual(card.metaLine, "2.5 Flash · 输出 1198 · 上下文 447.1k · 耗时 25.8s")
    }

    func testStepHintsFallbackToE2ESpeed() {
        let oneShotStep = StepMetrics(
            idx: 734,
            modelId: 4,
            modelLabel: "Gemini 2.5 Pro (Med)",
            ttftSec: 0.4,
            streamSec: 0.2,
            totalSec: 0.6,
            inputTokens: 50,
            cachedTokens: 1000,
            contextTokens: 1050,
            thinkingTokens: 0,
            candidateTokens: 40,
            outputTokens: 40,
            streamTps: nil,
            e2eTps: 66.7,
            displayTps: 66.7,
            isOneShot: true,
            actions: [
                ToolAction(kind: .read, badge: "读取", text: "DropletTaskHint.swift", detail: ""),
            ],
            thinkingPreview: ""
        )
        let oneShotCard = DropletTaskHintEvaluator.hints(from: oneShotStep).first
        XCTAssertEqual(oneShotCard?.trailingMetric, "66.7 tok/s")
        XCTAssertFalse(oneShotCard?.isStreamingSpeed ?? true)
        XCTAssertEqual(oneShotCard?.metaLine, "2.5 Pro · 输出 40 · 上下文 1.1k · 耗时 0.6s")
    }

    func testPlanningToolsFormatFriendlyActionTitles() {
        let exitPlan = ToolActionFormatter.formatToolAction(
            toolName: "exit_plan_mode",
            rawArgs: #"{"plan":"目标：优化水滴头顶微条播报机制"}"#
        )
        XCTAssertEqual(exitPlan.kind, .think)
        XCTAssertEqual(exitPlan.badge, "执行计划")
        XCTAssertEqual(exitPlan.text, "提交执行计划")
        XCTAssertEqual(exitPlan.detail, "目标：优化水滴头顶微条播报机制")

        let enterPlan = ToolActionFormatter.formatToolAction(
            toolName: "enter_plan_mode",
            rawArgs: #"{"reason":"需要用户明确方案选型"}"#
        )
        XCTAssertEqual(enterPlan.kind, .think)
        XCTAssertEqual(enterPlan.badge, "规划复核")
        XCTAssertEqual(enterPlan.text, "进入规划模式")
        XCTAssertEqual(enterPlan.detail, "需要用户明确方案选型")
    }
}
