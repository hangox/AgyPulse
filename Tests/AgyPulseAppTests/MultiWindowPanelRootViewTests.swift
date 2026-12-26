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

    private func makeIsolatedViewModel(antigravityDir: URL) -> OverlayViewModel {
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
