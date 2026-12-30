@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
final class MultiWindowPanelRootViewTests: XCTestCase {
    func testMakePanelControllerInjectsNonEmptyRootViewAndRealController() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-rootview-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let viewModel = makeIsolatedViewModel(antigravityDir: tempDir)
        let controller = viewModel.makePanelController(forHostWindowID: 42099)
        defer { controller.tearDownMonitors() }

        XCTAssertEqual(controller.fixedHostWindowID, 42099)
        XCTAssertFalse(controller.panel.isReleasedWhenClosed)
        XCTAssertTrue(controller.panel.contentView === controller.containerView)
        // P0 回归核心断言：绝不允许退化成 EmptyView() 导致水滴小球隐身
        XCTAssertFalse(controller.containerView.isPlaceholderEmptyView)
        XCTAssertEqual(controller.containerView.subviews.count, 1)
    }

    func testFloatingPanelControllerRootBuilderReceivesSelfReference() {
        var capturedController: FloatingPanelController?
        let controller = FloatingPanelController(
            anchorStore: DockAnchorStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            fixedHostWindowID: 10086
        ) { panelCtrl in
            capturedController = panelCtrl
            return Text("DropletActive")
                .frame(width: 48, height: 48)
        }
        defer { controller.tearDownMonitors() }

        XCTAssertTrue(capturedController === controller)
        XCTAssertFalse(controller.containerView.isPlaceholderEmptyView)
        let hostingSize = controller.containerView.subviews.first?.fittingSize ?? .zero
        XCTAssertGreaterThan(hostingSize.width, 10)
        XCTAssertGreaterThan(hostingSize.height, 10)
    }

    func testDebounceTimerNotStarvedUnderHighFrequencyIdenticalHostFrames() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-debounce-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let viewModel = makeIsolatedViewModel(antigravityDir: tempDir)
        let controller = viewModel.makePanelController(forHostWindowID: 40628)
        controller.removeAllEventMonitors()
        controller.isLeftMouseButtonPressed = { false }
        controller.containerView.isHidden = true
        defer { controller.tearDownMonitors() }

        let initialFrame = CGRect(x: 0, y: 89, width: 660, height: 860)
        let restoredFrame = CGRect(x: 0, y: 0, width: 1512, height: 949)
        controller.applyTrackedWindowState(makeTrackedState(hostID: 40628, frame: initialFrame))
        XCTAssertTrue(controller.panel.isVisible)

        // 触发跨幅尺寸恢复进入过渡防抖期，随后每 25ms 高频注入同坐标（覆盖 > 90ms 防抖周期）
        let restoredState = makeTrackedState(hostID: 40628, frame: restoredFrame)
        controller.applyTrackedWindowState(restoredState)
        XCTAssertTrue(controller.isHostWindowTransitioning)

        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 25_000_000)
            controller.applyTrackedWindowState(restoredState)
        }
        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertFalse(controller.isHostWindowTransitioning)
        XCTAssertTrue(controller.panel.isVisible)
    }

    func testTearDownMonitorsBreaksRetainCycleAndDeallocatesControllerAndPanel() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-leak-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let viewModel = makeIsolatedViewModel(antigravityDir: tempDir)
        weak var weakController: FloatingPanelController?
        weak var weakPanel: FloatingCompanionPanel?

        autoreleasepool {
            let controller = viewModel.makePanelController(forHostWindowID: 42384)
            controller.containerView.isHidden = true
            weakController = controller
            weakPanel = controller.panel
            controller.applyTrackedWindowState(
                makeTrackedState(hostID: 42384, frame: CGRect(x: 40, y: 120, width: 900, height: 700))
            )
            controller.tearDownMonitors()
        }

        for _ in 0..<8 where weakController != nil || weakPanel != nil {
            await Task.yield()
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertNil(weakController)
        XCTAssertNil(weakPanel)
    }

    func testStatusBarViewEnforcesExplicitWidthConstraintDespiteLongSegments() {
        let longSegments = [
            ComposerStatusBarSegment(id: "context", label: "上下文", value: "99%", detail: "999.9k/1000.0k", tone: .critical),
            ComposerStatusBarSegment(id: "quota_5h", label: "Claude 5h", value: "剩89.2%", detail: "2h16m", tone: .healthy),
            ComposerStatusBarSegment(id: "quota_weekly", label: "周", value: "剩97.3%", detail: "6d21h", tone: .healthy),
            ComposerStatusBarSegment(id: "cache", label: "缓存", value: "87%", detail: nil, tone: .healthy),
            ComposerStatusBarSegment(id: "compact", label: "压缩", value: "14(1m54s)", detail: nil, tone: .compacting),
            ComposerStatusBarSegment(id: "session", label: "会话", value: "99.9M", detail: nil, tone: .neutral),
            ComposerStatusBarSegment(id: "speed", label: "", value: "238 t/s", detail: nil, tone: .accent),
        ]
        let displayModel = ComposerStatusBarDisplayModel(
            segments: longSegments,
            tooltipText: "",
            activityState: .idle,
            style: .defaultStyle
        )
        let contentView = ComposerStatusBarContentView(
            displayModel: displayModel,
            isDarkBackdrop: true,
            totalBarWidth: 580
        )
        .padding(ComposerStatusBarLayoutCalculator.panelShadowBleed)

        let hosting = NSHostingView(rootView: contentView)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertEqual(
            hosting.fittingSize.width,
            580 + ComposerStatusBarLayoutCalculator.panelShadowBleed * 2,
            accuracy: 0.5
        )
    }

    func makeIsolatedViewModel(antigravityDir: URL) -> OverlayViewModel {
        OverlayViewModel(
            telemetryService: TelemetryService(
                sqliteReader: ConversationSQLiteReader(antigravityDir: antigravityDir)
            ),
            anchorStore: DockAnchorStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            preferencesStore: DropletPreferencesStore(
                userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard
            )
        )
    }

    private func makeTrackedState(hostID: Int, frame: CGRect) -> TrackedWindowState {
        let host = TrackedHostWindow(
            windowID: hostID,
            frameCocoa: frame,
            frameQuartz: frame,
            title: "Main",
            isFocused: true,
            isOccludedByFrontWindow: false
        )
        return TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: hostID,
            hostFrameCocoa: frame,
            windowTitle: "Main",
            isAccessibilityTrusted: true,
            isOccludedByFrontWindow: false,
            visibleHostWindows: [host]
        )
    }
}

extension MultiWindowPanelRootViewTests {
    func testBackgroundDropletIgnoresUnrelatedMouseUpButFinishesTracking() async {
        let controller = FloatingPanelController(
            anchorStore: DockAnchorStore(userDefaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            fixedHostWindowID: 10086
        ) { _ in EmptyView() }
        defer { controller.tearDownMonitors() }
        controller.panel.orderFrontRegardless()
        controller.handleGlobalLeftMouseUp()
        XCTAssertNil(controller.mouseUpRecheckTask)
        controller.lastTrackedState.isAntigravityActive = true
        controller.handleGlobalLeftMouseUp()
        XCTAssertNil(controller.mouseUpRecheckTask)
        controller.hasDeferredHostFrame = true
        controller.handleGlobalLeftMouseUp()
        XCTAssertNotNil(controller.mouseUpRecheckTask)
    }
}

extension MultiWindowPanelRootViewTests {
    func testFirstDrawerOpenUsesFetchedSnapshotAndReopenUpdatesDiagnostics() {
        let hostID = 42
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let viewModel = makeIsolatedViewModel(antigravityDir: directory)
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        viewModel.trackedWindow.hostWindowID = hostID
        viewModel.composerStatusBarControllers[hostID] = controller
        viewModel.refreshComposerStatusBarDisplayModel(forHostWindowID: hostID)
        let placeholder = viewModel.statusBarDrawerModel(forHostWindowID: hostID)
        XCTAssertTrue(placeholder.context.isLoading)
        XCTAssertTrue(placeholder.quota5h.isLoading)

        var fetched = viewModel.snapshot
        fetched.loadingState = .idle
        fetched.conversationId = "session-1"
        fetched.conversationTitle = "首个会话"
        fetched.stats.exists = true
        fetched.stats.conversationId = fetched.conversationId
        fetched.stats.totalSteps = 2
        fetched.stats.trendSteps = (1...2).map { index in
            StepMetrics(
                idx: index, modelId: 1, modelLabel: "Gemini 2.5 Pro", ttftSec: 0.9, streamSec: 1.5,
                totalSec: 2.4, inputTokens: 100, cachedTokens: 0, contextTokens: 100 * index,
                thinkingTokens: 100, candidateTokens: 400, outputTokens: 500, streamTps: 45,
                e2eTps: 40, displayTps: 45, isOneShot: false, actions: [], thinkingPreview: ""
            )
        }
        fetched.stats.steps = fetched.stats.trendSteps
        viewModel.applyFetchedTelemetrySnapshot(fetched, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        viewModel.toggleStatusBarDrawer(forHostWindowID: hostID)
        let first = viewModel.statusBarDrawerModel(forHostWindowID: hostID)
        XCTAssertFalse(first.context.isLoading)
        XCTAssertFalse(first.quota5h.isLoading)
        XCTAssertEqual(first.header.conversationTitle, "首个会话")
        XCTAssertTrue(controller.drawerState.hasDiagnostics)

        viewModel.dismissStatusBarDrawer(forHostWindowID: hostID)
        fetched.conversationTitle = "已更新的会话"
        fetched.stats.trendSteps = []
        viewModel.applyFetchedTelemetrySnapshot(fetched, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        viewModel.toggleStatusBarDrawer(forHostWindowID: hostID)
        XCTAssertEqual(viewModel.statusBarDrawerModel(forHostWindowID: hostID).header.conversationTitle, "已更新的会话")
        XCTAssertFalse(controller.drawerState.hasDiagnostics)
    }
}

extension MultiWindowPanelRootViewTests {
    func testUnifiedDrawerAndPinUseOneHostAndReleaseTheWindow() throws {
        let model = makeIsolatedViewModel(antigravityDir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { model.stop() }
        model.setShowDroplet(false)
        model.setShowComposerStatusBar(false)
        let original = model.dropletPreferences
        model.setUnifiedStatusBarEnabled(true)
        let id = 42701
        let frame = CGRect(x: 80, y: 80, width: 1100, height: 780)
        var tracked = makeTrackedState(hostID: id, frame: frame)
        tracked.isAccessibilityTrusted = false
        model.trackedWindow = tracked
        // 合成窗口不在系统窗口栈内，显式模拟无遮挡的前台宿主。
        let target = model.ensureComposerStatusBarController(for: id)
        target.isRectOccludedBeforeHostProvider = { _, _, _ in false }
        target.isPointOccludedProvider = { _ in false }
        model.syncCompanionPools(with: tracked)
        let bar = try XCTUnwrap(model.composerStatusBarControllers[id])
        XCTAssertTrue(model.panelControllers.isEmpty)
        XCTAssertTrue(bar.surface.compact)
        XCTAssertTrue(bar.surface.needsPermission)
        XCTAssertNil(bar.pollTimer)
        XCTAssertEqual(bar.currentLayout?.barFrameCocoa.size, CGSize(width: 166, height: 30))
        model.tapUnifiedZone(bar.surface, tab: .overview)
        XCTAssertTrue(bar.surface.expanded)
        model.tapUnifiedZone(bar.surface, tab: .steps)
        XCTAssertEqual(bar.surface.tab, .steps)
        XCTAssertTrue(bar.surface.expanded)
        model.tapUnifiedZone(bar.surface, tab: .steps)
        XCTAssertFalse(bar.surface.expanded)
        model.openUnified(bar.surface, tab: .steps)
        model.toggleUnifiedPin(bar.surface)
        let pin = try XCTUnwrap(model.panelControllers[id])
        XCTAssertTrue(pin.stateMachine.isPinned)
        XCTAssertFalse(pin.isDropletEnabled)
        XCTAssertFalse(bar.surface.expanded)
        XCTAssertEqual(model.unified.pinnedSurface?.tab, .steps)
        model.tapUnifiedZone(bar.surface, tab: .steps)
        XCTAssertFalse(bar.surface.expanded)
        XCTAssertEqual(model.unified.pinnedSurface?.tab, .steps)
        model.toggleUnifiedPin(bar.surface)
        XCTAssertFalse(pin.panel.isVisible)
        XCTAssertNil(pin.panel.contentView)
        XCTAssertTrue(model.panelControllers.isEmpty)
        model.setUnifiedStatusBarEnabled(false)
        XCTAssertEqual(model.preferencesStore.load(), original)
        XCTAssertFalse(bar.panel.isVisible)
        XCTAssertNil(bar.panel.contentView)
    }

    func testUnifiedAlertPriorityAndRecapHover() async throws {
        let model = makeIsolatedViewModel(antigravityDir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { model.stop() }
        model.setUnifiedStatusBarEnabled(true)
        model.trackedWindow = makeTrackedState(hostID: 1000, frame: CGRect(x: 0, y: 0, width: 1000, height: 900))
        var snap = model.snapshot
        snap.conversationId = "example"; snap.stats.exists = true; snap.stats.conversationId = "example"
        model.applyFetchedTelemetrySnapshot(snap, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        let surface = UnifiedBarSurface(model: model, id: 1000)
        let recap = model.unified.recap
        let payload = DropletRecapPayload(title: "示例", rightMeta: "", narrativeText: "已完成", footerPrefix: "", contextText: "")
        let entry = recap.record(payload, conversation: "example")
        recap.present(entry, hold: 0.1)
        recap.hover(true)
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertEqual(model.unifiedPopup(for: surface), .recap)
        recap.hover(false)
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertNil(recap.visible)
        XCTAssertEqual(recap.latestByConversation.count, 1)
        XCTAssertEqual(recap.latest(for: "example")?.id, entry.id)
        let updatedPayload = DropletRecapPayload(title: "示例更新", rightMeta: "", narrativeText: "最新一条", footerPrefix: "", contextText: "")
        let latest = recap.record(updatedPayload, conversation: "example")
        XCTAssertEqual(recap.latestByConversation.count, 1)
        XCTAssertEqual(recap.latest(for: "example")?.id, latest.id)
        model.replayLastUnifiedRecap(for: surface)
        XCTAssertEqual(recap.visible?.id, latest.id)
        model.presentAuditAlertPreview(level: .critical)
        XCTAssertEqual(model.unifiedPopup(for: surface), .audit)
        model.presentDiskWriteAlertPreview(level: .critical)
        XCTAssertEqual(model.unifiedPopup(for: surface), .disk)
        XCTAssertNil(model.unifiedPopup(for: UnifiedBarSurface(model: model, host: .codex, id: 1000)))
        XCTAssertNil(model.unifiedPopup(for: UnifiedBarSurface(model: model, id: 2000)))
        model.dismissUnifiedPopup()
        XCTAssertNil(model.unifiedPopup(for: surface))
    }

    func testUnifiedRecapLoadingDoesNotCountdownAndBlocksCrossSessionLeak() {
        let model = makeIsolatedViewModel(antigravityDir: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { model.stop() }
        let defaults = UserDefaults.standard
        let previousAutoDismiss = defaults.object(forKey: UnifiedRecapState.autoDismissKey)
        defaults.set(true, forKey: UnifiedRecapState.autoDismissKey)
        defer { defaults.set(previousAutoDismiss, forKey: UnifiedRecapState.autoDismissKey) }

        model.setUnifiedStatusBarEnabled(true)
        model.trackedWindow = makeTrackedState(hostID: 1001, frame: CGRect(x: 0, y: 0, width: 1000, height: 900))
        var snap = model.snapshot
        snap.conversationId = "session-a"; snap.stats.exists = true; snap.stats.conversationId = "session-a"
        model.applyFetchedTelemetrySnapshot(snap, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        let surface = UnifiedBarSurface(model: model, id: 1001)

        let loadingPayload = DropletRecapPayload(
            title: "会话 A", rightMeta: "整理回顾中…", isLoading: true,
            narrativeText: nil, askText: nil, answerText: "执行中",
            footerPrefix: "2.5 Pro · 10步", contextText: "上下文 10k (2%)"
        )
        model.receiveUnifiedRecap(loadingPayload, conversationId: "session-a")
        XCTAssertNotNil(model.unified.recap.visible)
        XCTAssertNil(model.unified.recap.duration)
        XCTAssertNil(model.unified.recap.remaining)
        XCTAssertEqual(model.unifiedPopup(for: surface), .recap)

        let readyPayload = DropletRecapPayload(
            title: "会话 A", rightMeta: "1m前", isLoading: false,
            narrativeText: "已完成修复并等待确认。", footerPrefix: "2.5 Pro · 10步", contextText: "上下文 10k (2%)"
        )
        model.receiveUnifiedRecap(readyPayload, conversationId: "session-a")
        XCTAssertEqual(model.unified.recap.duration, 10)
        XCTAssertNotNil(model.unified.recap.remaining)
        XCTAssertEqual(model.unified.recap.visible?.payload.narrativeText, "已完成修复并等待确认。")

        let leaked = DropletRecapPayload(
            title: "会话 B", rightMeta: "刚刚", isLoading: false,
            narrativeText: "不应串台到 A", footerPrefix: "", contextText: ""
        )
        model.receiveUnifiedRecap(leaked, conversationId: "session-b")
        XCTAssertEqual(model.unified.recap.visible?.conversation, "session-a")
        XCTAssertEqual(model.unified.recap.visible?.payload.title, "会话 A")

        snap.conversationId = "session-b"; snap.stats.conversationId = "session-b"
        model.applyFetchedTelemetrySnapshot(snap, requestedLimit: ConversationSQLiteReader.defaultStepLimit)
        XCTAssertNil(model.unifiedPopup(for: surface))
    }
}
