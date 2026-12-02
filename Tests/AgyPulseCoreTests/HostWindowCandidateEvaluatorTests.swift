import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 宿主主窗口筛选与原生系统文件面板（NSOpenPanel / Open and Save Panel Service）识别单测
final class HostWindowCandidateEvaluatorTests: XCTestCase {
    private let hostBounds = CGRect(x: 0, y: 30, width: 2560, height: 1363)
    private let openPanelBounds = CGRect(x: 780, y: 260, width: 960, height: 600)

    func testRejectsNilSubroleAndSystemFilePanelIdentifiers() {
        XCTAssertTrue(HostWindowCandidateEvaluator.isSystemFilePanelIdentifier("open-panel"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isSystemFilePanelIdentifier("NSSavePanelWindow"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isSystemFilePanelIdentifier("AgyPulseMainWindow"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isSystemFilePanelIdentifier(nil))

        let nilSubrolePanel = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: openPanelBounds,
            role: "AXWindow",
            subrole: nil,
            isFocusedWindow: true
        )
        XCTAssertFalse(HostWindowCandidateEvaluator.isEligibleHostAXWindow(nilSubrolePanel))

        let openPanelWithId = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: openPanelBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            identifier: "open-panel",
            isFocusedWindow: true
        )
        XCTAssertFalse(HostWindowCandidateEvaluator.isEligibleHostAXWindow(openPanelWithId))
    }

    func testFocusedNonModalOpenPanelNeverHijacksMainHostWindow() {
        let disguisedOpenPanel = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: openPanelBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            identifier: nil,
            title: "打开",
            isMinimized: false,
            isModal: false,
            isFocusedWindow: true,
            isMainWindow: false,
            hasWebArea: false
        )
        let realMainWindow = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            identifier: nil,
            title: "AgyPulse — Antigravity",
            isMinimized: false,
            isModal: false,
            isFocusedWindow: false,
            isMainWindow: true,
            hasWebArea: true
        )

        let ordered = HostWindowCandidateEvaluator.orderedHostCandidateIndices(
            from: [disguisedOpenPanel, realMainWindow]
        )
        XCTAssertEqual(ordered, [1])
    }

    func testDualMainIDEWindowsPreferFocusedAndNeverCountAsModalSibling() {
        let secondaryIDEWindow = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: CGRect(x: 100, y: 60, width: 1400, height: 900),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "OtherRepo — Antigravity",
            isFocusedWindow: false,
            isMainWindow: false,
            hasWebArea: true
        )
        let focusedIDEWindow = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "AgyPulse — Antigravity",
            isFocusedWindow: true,
            isMainWindow: true,
            hasWebArea: true
        )

        let ordered = HostWindowCandidateEvaluator.orderedHostCandidateIndices(
            from: [secondaryIDEWindow, focusedIDEWindow]
        )
        XCTAssertEqual(ordered, [1, 0])

        // 另一个合法 IDE 主窗口绝不应触发模态弹窗退避
        XCTAssertFalse(
            HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
                secondaryIDEWindow,
                hostFrameQuartz: hostBounds,
                isAheadOfHostInZOrder: true
            )
        )
    }

    func testNativeFilePanelSiblingTriggersOnlyWhenFocusedOrAheadInZOrder() {
        let frontOpenPanel = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: openPanelBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "打开",
            isModal: false,
            isFocusedWindow: true,
            hasWebArea: false
        )
        XCTAssertTrue(
            HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
                frontOpenPanel,
                hostFrameQuartz: hostBounds,
                isAheadOfHostInZOrder: false
            )
        )

        let aheadNonFocusedOpenPanel = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: openPanelBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            identifier: "open-panel",
            isModal: false,
            isFocusedWindow: false,
            hasWebArea: false
        )
        XCTAssertTrue(
            HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
                aheadNonFocusedOpenPanel,
                hostFrameQuartz: hostBounds,
                isAheadOfHostInZOrder: true
            )
        )

        // 排在主窗背后且未聚焦的辅助窗不应误隐藏水滴
        XCTAssertFalse(
            HostWindowCandidateEvaluator.isNativeModalOrFilePanelSibling(
                aheadNonFocusedOpenPanel,
                hostFrameQuartz: hostBounds,
                isAheadOfHostInZOrder: false
            )
        )
    }

    func testDetectsCrossProcessOpenAndSavePanelServiceInFrontOfHost() {
        let hostWin = ScreenWindowEntry(
            windowID: 500, ownerPID: 777, ownerName: "Antigravity", layer: 0, alpha: 1.0, boundsQuartz: hostBounds
        )
        let xpcPanel = ScreenWindowEntry(
            windowID: 501,
            ownerPID: 999,
            ownerName: "Open and Save Panel Service (Antigravity)",
            layer: 0,
            alpha: 1.0,
            boundsQuartz: openPanelBounds
        )
        let offscreenPanel = ScreenWindowEntry(
            windowID: 502,
            ownerPID: 999,
            ownerName: "Open and Save Panel Service",
            layer: 0,
            alpha: 1.0,
            boundsQuartz: CGRect(x: 3000, y: 100, width: 800, height: 500)
        )

        XCTAssertTrue(
            HostWindowCandidateEvaluator.hasFrontSystemFilePanel(
                hostWindowID: 500,
                hostFrameQuartz: hostBounds,
                windowsFrontToBack: [xpcPanel, hostWin]
            )
        )
        XCTAssertFalse(
            HostWindowCandidateEvaluator.hasFrontSystemFilePanel(
                hostWindowID: 500,
                hostFrameQuartz: hostBounds,
                windowsFrontToBack: [hostWin, xpcPanel]
            )
        )
        XCTAssertFalse(
            HostWindowCandidateEvaluator.hasFrontSystemFilePanel(
                hostWindowID: 500,
                hostFrameQuartz: hostBounds,
                windowsFrontToBack: [offscreenPanel, hostWin]
            )
        )
    }
}

/// 分屏场景主会话输入框与 Subagent 输入框跨面板择优单元测试
final class ComposerCandidateEvaluatorTests: XCTestCase {
    private let hostBounds = CGRect(x: 0, y: 30, width: 1920, height: 1050)

    func testSubagentPlaceholderIsAlwaysRejectedEvenWhenFocusedAndSolo() {
        let subagent = ComposerCandidateDescriptor(
            id: 0,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 960, y: 974, width: 760, height: 82),
            isFocused: true,
            signals: ComposerSemanticSignals(hasSubagentPlaceholder: true)
        )

        XCTAssertNil(ComposerCandidateEvaluator.score(candidate: subagent, hostFrameQuartz: hostBounds))
        XCTAssertNil(ComposerCandidateEvaluator.selectBestCandidateIndex(from: [subagent], hostFrameQuartz: hostBounds))
    }

    func testFocusedSubagentWithTypedTextNeverOverridesUnfocusedMainComposer() {
        let mainLeft = ComposerCandidateDescriptor(
            id: 0,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 90, y: 974, width: 760, height: 82),
            isFocused: false,
            signals: ComposerSemanticSignals(
                hasModelSelector: true,
                hasPermissionSelector: true,
                hasMainPlaceholder: false
            )
        )
        let subagentRight = ComposerCandidateDescriptor(
            id: 1,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 980, y: 974, width: 760, height: 82),
            isFocused: true,
            signals: ComposerSemanticSignals(hasSubagentPlaceholder: false)
        )

        let selected = ComposerCandidateEvaluator.selectBestCandidateIndex(
            from: [subagentRight, mainLeft],
            hostFrameQuartz: hostBounds
        )
        XCTAssertEqual(selected, 0)
    }

    func testDisabledModelSelectorDescriptionStillProtectsMainComposerOverFocusedSubagent() {
        let disabledMain = ComposerCandidateDescriptor(
            id: 0,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 90, y: 974, width: 760, height: 82),
            isFocused: false,
            signals: ComposerSemanticSignals(
                hasModelSelector: ComposerSemanticSignals.isModelSelectorDescription("Model: Gemini 2.5 Pro High"),
                hasPermissionSelector: false,
                hasMainPlaceholder: false
            )
        )
        let focusedSubagent = ComposerCandidateDescriptor(
            id: 1,
            tier: .primaryDOMId,
            frameQuartz: CGRect(x: 980, y: 974, width: 760, height: 82),
            isFocused: true,
            signals: ComposerSemanticSignals(hasSubagentPlaceholder: false)
        )

        let selected = ComposerCandidateEvaluator.selectBestCandidateIndex(
            from: [focusedSubagent, disabledMain],
            hostFrameQuartz: hostBounds
        )
        XCTAssertEqual(selected, 0)
    }

    func testEqualScoreSplitPanePrefersLeftMainComposer() {
        let rightFallback = ComposerCandidateDescriptor(
            id: 10,
            tier: .surfaceClass,
            frameQuartz: CGRect(x: 980, y: 974, width: 760, height: 82),
            isFocused: false,
            signals: ComposerSemanticSignals()
        )
        let leftFallback = ComposerCandidateDescriptor(
            id: 20,
            tier: .surfaceClass,
            frameQuartz: CGRect(x: 90, y: 974, width: 760, height: 82),
            isFocused: false,
            signals: ComposerSemanticSignals()
        )

        let selected = ComposerCandidateEvaluator.selectBestCandidateIndex(
            from: [rightFallback, leftFallback],
            hostFrameQuartz: hostBounds
        )
        XCTAssertEqual(selected, 20)
    }

    func testSemanticTextMatchersCoverModelPermissionMainAndSubagentCopies() {
        XCTAssertTrue(
            ComposerSemanticSignals.isModelSelectorDescription(
                "Select model, current: Orchestrator Gemini 2.5 Pro High"
            )
        )
        XCTAssertTrue(
            ComposerSemanticSignals.isModelSelectorDescription(
                "Model: Claude Sonnet 4.5"
            )
        )
        XCTAssertTrue(
            ComposerSemanticSignals.isModelSelectorDescription(
                "  model: Gemini 2.5 Pro  "
            )
        )
        XCTAssertFalse(
            ComposerSemanticSignals.isModelSelectorDescription(
                "Custom model label"
            )
        )
        XCTAssertTrue(
            ComposerSemanticSignals.isPermissionSelectorDescription(
                "Agent permissions preset selector, current: Turbo"
            )
        )
        XCTAssertTrue(
            ComposerSemanticSignals.isMainComposerPlaceholder(
                "Ask anything, @ to mention, / for actions"
            )
        )
        XCTAssertTrue(
            ComposerSemanticSignals.isSubagentComposerPlaceholder(
                "Message subagent, @ to mention, / for actions"
            )
        )
        XCTAssertFalse(
            ComposerSemanticSignals.isSubagentComposerPlaceholder(
                "Ask anything, @ to mention, / for actions"
            )
        )
    }

    func testIgnoredNonHostWebAreaURLFiltersMcpAppAndBlankCurtain() {
        XCTAssertTrue(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("agy-mcp-app://server/view"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("  AGY-MCP-APP://a-123/bridge  "))
        XCTAssertTrue(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("data:text/html,<html></html>"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("DATA:text/plain,empty"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("about:blank"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL("https://127.0.0.1:64133/c/abc"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isIgnoredNonHostWebAreaURL(""))
    }
}
