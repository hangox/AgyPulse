@testable import AgyPulse
import AgyPulseCore
import AppKit
import os
import SwiftUI
import XCTest

@MainActor
final class CompanionAppearanceTests: XCTestCase {
    private func fixture() throws -> (OverlayViewModel, DropletPreferencesStore) {
        let name = "agypulse.appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        let store = DropletPreferencesStore(userDefaults: defaults)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let model = OverlayViewModel(
            telemetryService: TelemetryService(sqliteReader: ConversationSQLiteReader(antigravityDir: directory)),
            anchorStore: DockAnchorStore(userDefaults: defaults), preferencesStore: store
        )
        return (model, store)
    }

    func testAccessibilityGrantNotifiesOnlyOnNewTrust() async {
        let trusted = OSAllocatedUnfairLock(initialState: false)
        let manager = AccessibilityPermissionManager(trustChecker: { trusted.withLock { $0 } })
        var updates = 0
        manager.onTrustGranted = { updates += 1 }
        manager.beginMonitoring()
        defer { manager.endMonitoring() }
        XCTAssertFalse(manager.refreshTrustStatus())
        trusted.withLock { $0 = true }
        XCTAssertTrue(manager.refreshTrustStatus())
        XCTAssertTrue(manager.refreshTrustStatus())
        XCTAssertEqual(updates, 1)
    }

    func testBothDrawersAndHeaderUseSameLiveGlobalPreferences() async throws {
        let (model, store) = try fixture()
        let hud = CompanionAppearanceControls(viewModel: model)
        let agy = CompanionAppearanceControls(viewModel: model, host: .antigravity)
        let codex = CompanionAppearanceControls(viewModel: model, host: .codex)
        XCTAssertEqual(hud.mode, .auto)
        hud.cycle()
        XCTAssertEqual(agy.mode, .lightBackdrop)
        XCTAssertEqual(codex.mode, .lightBackdrop)
        XCTAssertFalse(model.resolvedDarkBackdrop)
        XCTAssertFalse(model.resolvedComposerStatusBarDarkBackdrop)
        agy.cycle()
        XCTAssertEqual(hud.mode, .darkBackdrop)
        XCTAssertTrue(model.resolvedDarkBackdrop)
        XCTAssertTrue(model.resolvedComposerStatusBarDarkBackdrop)
        XCTAssertEqual(store.load().contrastMode, .darkBackdrop)
        codex.cycle()
        XCTAssertEqual(store.load().contrastMode, .auto)
        for value in LiquidGlassIntensity.allCases {
            codex.selectIntensity(value)
            XCTAssertEqual(hud.intensity, value)
            XCTAssertEqual(agy.intensity, value)
            XCTAssertEqual(store.load().glassIntensity, value)
        }
        model.setContrastMode(.lightBackdrop)
        model.setGlassIntensity(.ultraClear)
        XCTAssertEqual(codex.mode, .lightBackdrop)
        XCTAssertEqual(agy.intensity, .ultraClear)
    }

    func testExistingHostOverrideIsPreservedAcrossQuickChanges() async throws {
        let (model, store) = try fixture()
        let hud = CompanionAppearanceControls(viewModel: model)
        let codex = CompanionAppearanceControls(viewModel: model, host: .codex)
        model.enableStatusBarCustomOverride(for: .codex)
        codex.selectMode(.lightBackdrop)
        codex.selectIntensity(.frosted)
        hud.selectMode(.darkBackdrop)
        hud.selectIntensity(.regular)
        let saved = store.load()
        XCTAssertEqual(saved.contrastMode, .darkBackdrop)
        XCTAssertEqual(saved.glassIntensity, .regular)
        XCTAssertEqual(saved.resolvedStatusBarHostPreferences(for: .codex).glassIntensity, .frosted)
        XCTAssertEqual(codex.mode, .lightBackdrop)
        model.clearStatusBarCustomOverride(for: .codex)
        XCTAssertEqual(codex.mode, .darkBackdrop)
        XCTAssertEqual(codex.intensity, .regular)
    }

    func testCodexAutomaticModeUsesItsOwnTheme() async throws {
        let (model, _) = try fixture()
        let coordinator = CodexCompanionCoordinator()
        coordinator.viewModel = model
        let controls = CompanionAppearanceControls(viewModel: model, host: .codex)
        for dark in [false, true] {
            coordinator.latestHostTheme = AntigravityThemeSnapshot(
                themeMode: dark ? .dark : .light, surfaceBackgroundLuminance: nil
            )
            controls.selectMode(.auto)
            coordinator.recomputeResolvedBackdrop()
            XCTAssertEqual(coordinator.resolvedDarkBackdrop, dark)
            controls.selectMode(dark ? .lightBackdrop : .darkBackdrop)
            coordinator.recomputeResolvedBackdrop()
            XCTAssertEqual(coordinator.resolvedDarkBackdrop, !dark)
        }
    }

    func testAppearanceChangeDoesNotDismissExpandedDrawerOrAlterPin() async throws {
        let (model, _) = try fixture()
        let bar = ComposerStatusBarController { EmptyView() }
        defer { bar.tearDown(destroyPanel: true) }
        model.composerStatusBarControllers[42] = bar
        model.expandedDrawerHostWindowID = 42
        bar.setDrawerExpanded(true)
        let pinned = model.stateMachine.isPinned
        let controls = CompanionAppearanceControls(viewModel: model, host: .antigravity)
        for type in [NSEvent.EventType.leftMouseDown, .rightMouseDown] {
            let click = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: bar.panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            bar.handleLocalMouseDownForDrawer(click)
            controls.cycle()
            controls.selectIntensity(.regular)
            XCTAssertTrue(bar.drawerState.isExpanded)
            XCTAssertEqual(model.expandedDrawerHostWindowID, 42)
            XCTAssertEqual(model.stateMachine.isPinned, pinned)
        }
    }

    func testBothButtonSizesFitTheirHeaders() async throws {
        let (model, _) = try fixture()
        let controls = CompanionAppearanceControls(viewModel: model)
        for compact in [true, false] {
            let view = NSHostingView(rootView: CompanionAppearanceButton(controls: controls, isDark: true, compact: compact))
            let side: CGFloat = compact ? 20 : 26
            XCTAssertEqual(view.fittingSize.width, side, accuracy: 0.5)
            XCTAssertEqual(view.fittingSize.height, side, accuracy: 0.5)
        }
    }
}

extension CompanionAppearanceTests {
    func testRecapAndBothAlertSourcesRequireFullCanvasButSingleLineHintDoesNot() async throws {
        let (model, _) = try fixture()
        let panel = FloatingPanelController { EmptyView() }
        defer { panel.tearDownMonitors() }
        let root = OverlayRootView(viewModel: model, panelController: panel)
        model.displayedTaskHint = DropletTaskHint(symbolName: "bolt", text: "读取", semanticKey: "1")
        XCTAssertEqual(root.floatingCardKind, .none)
        model.displayedTaskHint = DropletTaskHint(
            symbolName: "bolt", stepLabel: nil, actionKind: .read, badge: "读", text: "回顾", semanticKey: "2",
            recapPayload: .init(title: "进展", rightMeta: "", footerPrefix: "", contextText: "")
        )
        XCTAssertEqual(root.floatingCardKind, .detail)
        model.displayedTaskHint = nil
        model.auditPreviewSummary = OverlayViewModel.makePreviewSummary(level: .critical)
        XCTAssertEqual(root.floatingCardKind, .detail)
        model.auditPreviewSummary = nil
        model.diskWriteAlertState.previewSummary = OverlayViewModel.makeDiskWritePreviewSummary(level: .critical)
        XCTAssertEqual(root.floatingCardKind, .detail)
        model.diskWriteAlertState.previewSummary = nil
        XCTAssertEqual(root.floatingCardKind, .none)
    }
}

extension CompanionAppearanceTests {
    func testHostedAlertExpandsBeforeDisplayAndRestoresAnchor() async throws {
        let (model, _) = try fixture()
        let dot = model.makePanelController(forHostWindowID: 42)
        model.panelControllers[42] = dot
        defer { dot.tearDownMonitors() }
        let host = CGRect(x: 100, y: 100, width: 900, height: 800)
        dot.latestHostFrame = host
        dot.recalculateAndPositionPanel(in: host)
        dot.panel.alphaValue = 0
        dot.panel.orderFrontRegardless()
        dot.panel.displayIfNeeded()
        let compact = dot.panel.frame
        model.auditPreviewSummary = OverlayViewModel.makePreviewSummary(level: .critical)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(dot.hasFloatingCard)
        XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
        XCTAssertEqual(dot.containerView.bounds.size, dot.panel.frame.size)
        model.auditPreviewSummary = nil
        try await Task.sleep(for: .milliseconds(850))
        XCTAssertFalse(dot.hasFloatingCard)
        XCTAssertEqual(dot.panel.frame, compact)
        XCTAssertEqual(dot.containerView.bounds.size, compact.size)
    }
}

extension CompanionAppearanceTests {
    func testTimelineRowsRemainVisibleInCompactCanvasAcrossChanges() async throws {
        let (model, _) = try fixture()
        let dot = model.makePanelController(forHostWindowID: 42)
        model.panelControllers[42] = dot
        defer { dot.tearDownMonitors() }
        let host = CGRect(x: 100, y: 100, width: 900, height: 800)
        dot.latestHostFrame = host
        dot.recalculateAndPositionPanel(in: host)
        dot.panel.alphaValue = 0
        dot.panel.orderFrontRegardless()
        let original = dot.panel.frame
        let anchor = dot.containerView.anchorHitRect.offsetBy(dx: original.minX, dy: original.minY)
        for index in 0..<3 {
            if index == 2 {
                model.settledTaskHintLayoutSpec = DropletTaskHintLayoutPlanner.plan(
                    hostFrame: host, composerFrame: host, anchorFrame: anchor,
                    expandDirection: dot.anchorPosition.preferredExpandDirection, envelopeWidth: 236
                )
                XCTAssertEqual(model.taskHintLayoutSpec.cardWidth, 180)
            }
            model.displayedTaskHint = DropletTaskHint(
                symbolName: "bolt", stepLabel: "#1234", actionKind: .read, badge: "读",
                text: String(repeating: "任务进度", count: index == 0 ? 1 : 16),
                trailingMetric: "\(index)s", metaLine: "正在处理", semanticKey: "step:\(min(index, 1))"
            )
            try await Task.sleep(for: .milliseconds(240))
            XCTAssertEqual(dot.floatingCard, .timeline)
            XCTAssertEqual(dot.panel.frame.size, DockAnchorCalculator.timelinePanelEnvelopeSize)
            let rect = try XCTUnwrap(dot.taskHintProximity.frameInPanel)
            XCTAssertGreaterThan(rect.height, 45)
            XCTAssertEqual(rect.width, model.taskHintLayoutSpec.cardWidth, accuracy: 1)
            XCTAssertTrue(dot.containerView.bounds.contains(rect))
            XCTAssertEqual(dot.containerView.anchorHitRect.offsetBy(dx: dot.panel.frame.minX, dy: dot.panel.frame.minY), anchor)
        }
        model.displayedTaskHint = nil
        try await Task.sleep(for: .milliseconds(720))
        XCTAssertEqual(dot.panel.frame, original)
        XCTAssertNil(dot.taskHintProximity.frameInPanel)
    }
}

extension CompanionAppearanceTests {
    func testInactiveRingDoesNotAnimateSeverityAndVisibleRingKeepsColor() {
        let red = RGBAColorSpec(red: 255, green: 0, blue: 0)
        let blue = RGBAColorSpec(red: 0, green: 0, blue: 255)
        let hidden = DropletArc(trim: nil, color: red)
        XCTAssertEqual(hidden, DropletArc(trim: nil, color: blue))
        let normal = DropletArc(trim: 0.6, color: blue)
        let alert = DropletArc(trim: 0.6, color: red)
        XCTAssertEqual(hidden.interpolated(to: alert, fraction: 0.5).color, red)
        XCTAssertEqual(alert.interpolated(to: hidden, fraction: 0.5).alpha, 0.5)
        XCTAssertEqual(normal.interpolated(to: alert, fraction: 0.5).trim, 0.6)
        XCTAssertEqual(normal.interpolated(to: alert, fraction: 1), alert)
        XCTAssertEqual(normal.interpolated(to: alert, fraction: 0.5).color, RGBAColorSpec(red: 128, green: 0, blue: 128))
    }

    func testRecapUpgradeKeepsDismissHitZoneAndEnvelope() async throws {
        let (model, _) = try fixture()
        let dot = model.makePanelController(forHostWindowID: 42)
        model.panelControllers[42] = dot
        defer { dot.tearDownMonitors() }
        let host = CGRect(x: 100, y: 100, width: 1000, height: 850)
        dot.latestHostFrame = host
        dot.recalculateAndPositionPanel(in: host)
        dot.panel.alphaValue = 0
        dot.panel.orderFrontRegardless()
        for loading in [true, false] {
            let payload = DropletRecapPayload(
                title: "复盘", rightMeta: "刚刚", isLoading: loading,
                narrativeText: loading ? nil : "已读取并整理进展。", askText: "查看进展", answerText: "已完成",
                footerPrefix: "进度", contextText: "30%"
            )
            model.displayedTaskHint = DropletTaskHint(
                symbolName: "clock", stepLabel: nil, actionKind: .reply, badge: "回顾",
                text: payload.title, semanticKey: loading ? "loading" : "done", recapPayload: payload
            )
            try await Task.sleep(for: .milliseconds(320))
            XCTAssertEqual(dot.panel.frame.size, dot.currentEnvelopeSize)
            XCTAssertTrue(dot.containerView.interactiveRects.contains { $0.width == 22 && $0.height == 22 })
        }
    }
}
