@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class UnifiedOverlayAnimationTests: XCTestCase {
    func testUnifiedDrawerTransitionsKeepBarAndHeaderHorizontalOriginPinned() throws {
        let captureDir = resolvedCaptureDir()
        if let captureDir {
            NSApplication.shared.setActivationPolicy(.accessory)
            try FileManager.default.createDirectory(at: captureDir, withIntermediateDirectories: true)
        }

        let model = makePopulatedViewModel()
        defer { model.stop() }
        let hostID = 42088
        let hostFrame = CGRect(x: 120, y: 120, width: 1100, height: 860)
        let barFrame = CGRect(x: 260, y: 190, width: 820, height: 26)
        let bleed = ComposerStatusBarLayoutCalculator.panelShadowBleed
        let baseLayout = ComposerStatusBarLayout(
            barFrameCocoa: barFrame,
            panelEnvelopeFrame: barFrame.insetBy(dx: -bleed, dy: -bleed),
            barRectInPanel: CGRect(x: bleed, y: bleed, width: barFrame.width, height: barFrame.height),
            availableWidth: barFrame.width
        )

        let controller = ComposerStatusBarController(fixedHostWindowID: hostID) { EmptyView() }
        controller.surface = UnifiedBarSurface(model: model, host: .antigravity, id: hostID)
        controller.surface.controller = controller
        controller.surface.base = baseLayout
        controller.setBackdropAppearance(isDark: false)
        controller.panel.contentView = PassthroughHostingContainerView(
            frameRect: CGRect(origin: .zero, size: baseLayout.panelEnvelopeFrame.size),
            rootView: ComposerStatusBarView(viewModel: model, hostWindowID: hostID, surface: controller.surface)
        )
        defer { controller.tearDown(destroyPanel: true) }

        model.trackedWindow = makeTrackedWindow(hostID: hostID, frame: hostFrame)
        model.composerStatusBarControllers[hostID] = controller
        model.refreshComposerStatusBarDisplayModel(forHostWindowID: hostID)
        controller.lastTrackedState = model.trackedWindow
        controller.stableHostFrameCocoa = hostFrame
        controller.trackedHostWindowID = hostID

        controller.currentLayout = baseLayout
        controller.panel.applyManagedFrame(baseLayout.panelEnvelopeFrame, display: true)
        controller.panel.orderBack(nil)
        XCTAssertTrue(controller.panel.isVisible)
        spinRunLoop(ms: 120)

        verifyStageAssertions(controller: controller, model: model, baseLayout: baseLayout)
        verifyZoneToggleAssertions(controller: controller, model: model)
        verifyFusedPopupDefaultDisplayAssertions(controller: controller, model: model, baseLayout: baseLayout)
        verifySameFrameFusedPopupCancelDoesNotStick(controller: controller, baseLayout: baseLayout)
        if let captureDir {
            captureTransitionMidFrames(controller: controller, model: model, captureDir: captureDir)
            captureBottomBarAndFusedPopupFrames(controller: controller, model: model, captureDir: captureDir)
        }
    }

    private func verifyStageAssertions(
        controller: ComposerStatusBarController,
        model: OverlayViewModel,
        baseLayout: ComposerStatusBarLayout
    ) {
        let surface = controller.surface
        model.openUnified(surface, tab: .overview)
        let openLayout = controller.unifiedLayout(baseLayout)
        controller.currentLayout = openLayout
        controller.panel.applyManagedFrame(openLayout.panelEnvelopeFrame, display: true)
        if !controller.panel.isVisible { controller.panel.orderBack(nil) }
        spinRunLoop(ms: 320)

        let openedBarRect = surface.barRect
        let pinnedMinX = surface.overlayRect?.minX ?? -1
        let pinnedMinY = surface.overlayRect?.minY ?? -1
        let pinnedWidth = surface.overlayRect?.width ?? 0
        XCTAssertGreaterThan(controller.panel.frame.height, 400)
        XCTAssertGreaterThan(pinnedWidth, 600)
        XCTAssertLessThan(surface.overlayRect?.height ?? 999, 440)

        // overview -> steps -> overview 底边坐标与状态条位置全程 0px 漂移
        for (tab, checkHeight): (CompanionModePolicy.Tab, (CGFloat) -> Void) in [
            (.steps, { XCTAssertEqual($0, 560, accuracy: 2) }),
            (.overview, { XCTAssertLessThan($0, 440) }),
        ] {
            switchTab(controller: controller, tab: tab)
            spinRunLoop(ms: 320)
            XCTAssertEqual(surface.barRect, openedBarRect)
            XCTAssertEqual(surface.overlayRect?.minX, pinnedMinX)
            XCTAssertEqual(surface.overlayRect?.minY, pinnedMinY)
            XCTAssertEqual(surface.overlayRect?.width, pinnedWidth)
            checkHeight(surface.overlayRect?.height ?? 999)
        }

        controller.setDrawerExpanded(false)
        controller.updateUnifiedSurface()
        spinRunLoop(ms: 420)
        XCTAssertEqual(surface.barRect, openedBarRect)
        XCTAssertNil(surface.overlayRect)
    }

    private func verifyZoneToggleAssertions(controller: ComposerStatusBarController, model: OverlayViewModel) {
        let surface = controller.surface
        model.tapUnifiedZone(surface, tab: .overview)
        XCTAssertTrue(surface.expanded)
        XCTAssertEqual(surface.tab, .overview)
        model.tapUnifiedZone(surface, tab: .overview)
        XCTAssertFalse(surface.expanded)
        model.tapUnifiedZone(surface, tab: .steps)
        XCTAssertTrue(surface.expanded)
        XCTAssertEqual(surface.tab, .steps)
        model.tapUnifiedZone(surface, tab: .steps)
        XCTAssertFalse(surface.expanded)
    }

    private func verifyFusedPopupDefaultDisplayAssertions(
        controller: ComposerStatusBarController,
        model: OverlayViewModel,
        baseLayout: ComposerStatusBarLayout
    ) {
        let surface = controller.surface
        model.recapPreferences.isEnabled = true
        model.unified.recap.clear()
        model.unified.recap.suppressedToken = nil

        // 1. 弹出回顾即默认完整展示（高度 >= 72pt 且 <= 180pt、0pt 缝隙、包络 <= 250pt）
        model.receiveUnifiedRecap(makeSampleRecapPayload(), conversationId: "anim-test-session")
        spinRunLoop(ms: 360)

        XCTAssertEqual(surface.popup, .recap)
        XCTAssertTrue(surface.isFusedPopupActive)
        XCTAssertEqual(surface.overlayRect?.minY, surface.barRect.maxY)
        XCTAssertEqual(surface.overlayRect?.width, surface.barRect.width)
        XCTAssertLessThanOrEqual(controller.panel.frame.height, 250)
        let popupHeight = surface.overlayRect?.height ?? 0
        XCTAssertGreaterThanOrEqual(popupHeight, 72)
        XCTAssertLessThanOrEqual(popupHeight, 180)
        let popupPanelFrame = controller.panel.frame

        // 2. 关闭回顾 -> 平滑融化收回并归零释放融合态，最终包络缩回 baseLayout
        model.dismissUnifiedPopup()
        spinRunLoop(ms: 480)
        XCTAssertNil(surface.popup)
        XCTAssertFalse(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)
        XCTAssertNil(surface.overlayRect)
        XCTAssertEqual(controller.panel.frame, baseLayout.panelEnvelopeFrame)

        // 3. 通过「查看上次回顾」重放该条回顾 -> 再次默认完整展示且包络尺寸一致
        model.replayLastUnifiedRecap(for: surface)
        spinRunLoop(ms: 360)
        XCTAssertEqual(surface.popup, .recap)
        XCTAssertTrue(surface.isFusedPopupActive)
        XCTAssertEqual(controller.panel.frame, popupPanelFrame)
        XCTAssertGreaterThanOrEqual(surface.overlayRect?.height ?? 0, 72)

        model.dismissUnifiedPopup()
        spinRunLoop(ms: 480)
    }

    private func verifySameFrameFusedPopupCancelDoesNotStick(
        controller: ComposerStatusBarController,
        baseLayout: ComposerStatusBarLayout
    ) {
        let surface = controller.surface
        XCTAssertFalse(surface.compact)
        XCTAssertFalse(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)

        // 路径 A：从基座包络同帧开启单壳融合后、不 spin RunLoop 立即关闭
        controller.setUnifiedPopup(.recap)
        XCTAssertTrue(surface.isFusedPopupActive)
        controller.setUnifiedPopup(nil)
        spinRunLoop(ms: 450)
        XCTAssertNil(surface.popup)
        XCTAssertFalse(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)
        XCTAssertNil(surface.overlayRect)
        XCTAssertEqual(controller.panel.frame, baseLayout.panelEnvelopeFrame)

        // 路径 B：宿主转场/隐藏窗口期间舞台尚未挂载（isFusedStageMounted == false）即同帧关闭，精确命中同步复位分支
        controller.isHostWindowTransitioning = true
        controller.setUnifiedPopup(.recap)
        XCTAssertTrue(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)
        controller.setUnifiedPopup(nil)
        XCTAssertFalse(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)
        controller.isHostWindowTransitioning = false
        controller.updateUnifiedSurface()

        spinRunLoop(ms: 450)
        XCTAssertNil(surface.popup)
        XCTAssertFalse(surface.isFusedPopupActive)
        XCTAssertFalse(surface.isFusedStageMounted)
        XCTAssertNil(surface.overlayRect)
        XCTAssertEqual(controller.panel.frame, baseLayout.panelEnvelopeFrame)
    }
}

private extension UnifiedOverlayAnimationTests {
    func captureTransitionMidFrames(
        controller: ComposerStatusBarController,
        model: OverlayViewModel,
        captureDir: URL
    ) {
        let surface = controller.surface
        let winID = controller.panel.windowNumber

        for offsetMs in [50, 120, 320] {
            settleTab(model: model, surface: surface, tab: .overview)
            switchTab(controller: controller, tab: .steps)
            captureSingleFrame(winID: winID, delayMs: offsetMs, name: "expand_\(pad(offsetMs))ms.png", dir: captureDir)
        }

        for offsetMs in [40, 90, 150, 320] {
            settleTab(model: model, surface: surface, tab: .steps)
            switchTab(controller: controller, tab: .overview)
            captureSingleFrame(winID: winID, delayMs: offsetMs, name: "shrink_\(pad(offsetMs))ms.png", dir: captureDir)
        }

        for offsetMs in [40, 100, 260] {
            settleTab(model: model, surface: surface, tab: .overview)
            controller.setDrawerExpanded(false)
            controller.updateUnifiedSurface()
            captureSingleFrame(winID: winID, delayMs: offsetMs, name: "collapse_\(pad(offsetMs))ms.png", dir: captureDir)
        }
    }

    func captureBottomBarAndFusedPopupFrames(
        controller: ComposerStatusBarController,
        model: OverlayViewModel,
        captureDir: URL
    ) {
        let surface = controller.surface
        let winID = controller.panel.windowNumber

        settleTab(model: model, surface: surface, tab: .overview)
        captureSingleFrame(winID: winID, delayMs: 80, name: "drawer_bottom_bar_overview.png", dir: captureDir)

        settleTab(model: model, surface: surface, tab: .steps)
        captureSingleFrame(winID: winID, delayMs: 80, name: "drawer_bottom_bar_steps.png", dir: captureDir)

        controller.setDrawerExpanded(false)
        controller.updateUnifiedSurface()
        spinRunLoop(ms: 420)

        model.unified.recap.suppressedToken = nil
        model.receiveUnifiedRecap(makeSampleRecapPayload(), conversationId: "anim-test-session")
        captureSingleFrame(winID: winID, delayMs: 360, name: "fused_recap_default.png", dir: captureDir)

        model.dismissUnifiedPopup()
        captureSingleFrame(winID: winID, delayMs: 90, name: "fused_recap_melting.png", dir: captureDir)
        spinRunLoop(ms: 360)
    }

    func makeSampleRecapPayload() -> DropletRecapPayload {
        DropletRecapPayload(
            title: "统一状态条单壳融合改造",
            rightMeta: "刚刚",
            isLoading: false,
            narrativeText: "已完成抽屉底部控制栏固定、回顾记录按内容自适应，以及单壳融合生长与融化回收动画。下一步将复核跨 Tab 切换底边稳定性、薄态悬停防抖展开手感及融化归零后的无闪烁背板交接。",
            footerPrefix: "Gemini 2.5 Pro · 24步",
            contextText: "上下文 432k (43%)",
            contextSeverity: .normal
        )
    }

    func settleTab(model: OverlayViewModel, surface: UnifiedBarSurface, tab: CompanionModePolicy.Tab) {
        if !surface.expanded {
            model.openUnified(surface, tab: tab)
        } else {
            surface.detail = nil
            surface.tab = tab
        }
        surface.controller?.updateUnifiedSurface()
        spinRunLoop(ms: 360)
    }

    func switchTab(controller: ComposerStatusBarController, tab: CompanionModePolicy.Tab) {
        controller.surface.detail = nil
        controller.surface.tab = tab
        controller.updateUnifiedSurface()
    }

    func captureSingleFrame(winID: Int, delayMs: Int, name: String, dir: URL) {
        spinRunLoop(ms: delayMs)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", "\(winID)", dir.appendingPathComponent(name).path]
        try? process.run()
        process.waitUntilExit()
    }

    func makePopulatedViewModel() -> OverlayViewModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agypulse-anim-\(UUID().uuidString)")
        let model = OverlayViewModel(
            telemetryService: TelemetryService(sqliteReader: ConversationSQLiteReader(antigravityDir: dir)),
            anchorStore: DockAnchorStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            preferencesStore: DropletPreferencesStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        )
        model.setUnifiedStatusBarEnabled(true)
        var fetched = model.snapshot
        fetched.loadingState = .idle
        fetched.conversationId = "anim-test-session"
        fetched.conversationTitle = "悬浮球与状态栏合并动画自测"
        fetched.stats.exists = true
        fetched.stats.conversationId = fetched.conversationId
        fetched.stats.totalSteps = 24
        let steps = (1...24).map { idx in
            StepMetrics(
                idx: idx, modelId: 1, modelLabel: "Gemini 2.5 Pro", ttftSec: 0.7, streamSec: 1.2,
                totalSec: 1.9, inputTokens: 1200, cachedTokens: 900, contextTokens: 18000 * idx,
                thinkingTokens: 200, candidateTokens: 600, outputTokens: 800,
                streamTps: 120 + Double(idx % 7) * 18, e2eTps: 90, displayTps: 120,
                isOneShot: false, actions: [], thinkingPreview: ""
            )
        }
        fetched.stats.trendSteps = steps
        fetched.stats.steps = steps
        fetched.stats.summary.latestContextTokens = 432_000
        fetched.stats.summary.latestStreamTps = 186
        model.applyFetchedTelemetrySnapshot(fetched, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        return model
    }

    func makeTrackedWindow(hostID: Int, frame: CGRect) -> TrackedWindowState {
        let host = TrackedHostWindow(
            windowID: hostID, frameCocoa: frame, frameQuartz: frame,
            title: "Antigravity", isFocused: true, isOccludedByFrontWindow: false
        )
        return TrackedWindowState(
            isAntigravityActive: true, hostWindowID: hostID, hostFrameCocoa: frame,
            windowTitle: "Antigravity", isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false, visibleHostWindows: [host]
        )
    }

    func resolvedCaptureDir() -> URL? {
        let raw = ProcessInfo.processInfo.environment["AGYPULSE_ANIM_CAPTURE_DIR"]
        return raw.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    func pad(_ value: Int) -> String {
        String(format: "%03d", value)
    }

    func spinRunLoop(ms: Int) {
        RunLoop.main.run(until: Date().addingTimeInterval(Double(ms) / 1000.0))
    }
}
