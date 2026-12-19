import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 状态条设置预览数据、导航与局部弹窗/堆叠卡片纯逻辑单测
final class ComposerStatusBarPreviewAndPopupTests: XCTestCase {
    func testSettingsNavigationIncludesStatusBarSection() throws {
        XCTAssertTrue(SettingsNavigationSection.allCases.contains(.statusBar))
        XCTAssertEqual(SettingsNavigationSection.statusBar.displayTitle, "状态条")
        XCTAssertFalse(SettingsNavigationSection.statusBar.symbolName.isEmpty)

        let suiteName = "com.agypulse.statusbar.nav.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsNavigationStore(userDefaults: defaults)
        store.save(.statusBar)
        XCTAssertEqual(store.load(), .statusBar)
    }

    func testPreviewSampleSnapshotProvidesValidISOQuotasAndFullMetrics() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)

        XCTAssertTrue(sample.stats.exists)
        XCTAssertGreaterThan(sample.stats.totalSteps, 0)
        XCTAssertGreaterThan(sample.stats.summary.compactCount, 0)
        XCTAssertEqual(try XCTUnwrap(sample.stats.summary.lastCompactDurationSec), 58.0, accuracy: 0.1)
        XCTAssertFalse(sample.quotas.isEmpty)

        for bucket in sample.quotas {
            let isoText = try XCTUnwrap(bucket.resetTime)
            let resetDate = try XCTUnwrap(TelemetryCopyFormatter.parseISO8601Date(isoText))
            XCTAssertGreaterThan(resetDate.timeIntervalSince(now), 0)
        }

        let narrowModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: ComposerStatusBarPreviewWidthPreset.narrow.width,
            now: now
        )
        let narrowIds = Set(narrowModel.segments.map(\.id))
        XCTAssertTrue(narrowIds.contains("context"))
        XCTAssertTrue(narrowIds.contains("speed"))
        XCTAssertFalse(narrowIds.contains("compact"))
        XCTAssertFalse(narrowIds.contains("session"))

        let mediumModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: ComposerStatusBarPreviewWidthPreset.medium.width,
            now: now
        )
        let mediumIds = Set(mediumModel.segments.map(\.id))
        XCTAssertFalse(mediumIds.contains("session"))
        XCTAssertLessThanOrEqual(
            ComposerStatusBarEvaluator.estimateSingleRowRequiredWidth(
                segments: mediumModel.segments, style: mediumModel.style
            ),
            ComposerStatusBarPreviewWidthPreset.medium.width
        )

        let wideModel = ComposerStatusBarEvaluator.evaluate(
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: ComposerStatusBarPreviewWidthPreset.wide.width,
            now: now
        )
        let wideIds = Set(wideModel.segments.map(\.id))
        XCTAssertTrue(wideIds.contains("compact"))
        XCTAssertTrue(wideIds.contains("session"))
        let compactSeg = try XCTUnwrap(wideModel.segments.first(where: { $0.id == "compact" }))
        XCTAssertEqual(compactSeg.value, "2(58s)")
    }

    func testPreviewSampleSnapshotSupportsDeclarativeJSONTemplate() throws {
        let now = Date(timeIntervalSince1970: 1_795_400_000)
        let sample = ComposerStatusBarPreviewFixtures.makeSampleSnapshot(now: now)
        let declarativeConfig = try ComposerStatusBarConfig.decode(
            from: Data(ComposerStatusBarTemplates.defaultDeclarativeConfigText.utf8)
        )
        let declarativeModel = ComposerStatusBarDeclarativeRenderer.render(
            config: declarativeConfig,
            snapshot: sample,
            preferences: .defaultPreferences,
            availableWidth: ComposerStatusBarPreviewWidthPreset.wide.width,
            now: now
        )
        XCTAssertFalse(declarativeModel.rows.isEmpty)
        XCTAssertEqual(declarativeModel.segments.first(where: { $0.id == "compact" })?.value, "2(58s)")
    }

    func testPortalPopupFilterIgnoresReadOnlyHoverCardButKeepsInteractiveMenus() {
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatPortalNodeAsPopup(
                role: "AXGroup",
                hasInteractiveDescendant: false
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.shouldTreatPortalNodeAsPopup(
                role: "AXGroup",
                hasInteractiveDescendant: true
            )
        )
        for strongRole in ["AXList", "AXMenu", "AXPopover", "AXDialog", "AXSheet", "AXMenuBarItem"] {
            XCTAssertTrue(
                ComposerPopupOverlapGeometry.shouldTreatPortalNodeAsPopup(
                    role: strongRole,
                    hasInteractiveDescendant: false
                )
            )
        }
    }

    func testStackedComposerAccessoryRectMergesQueuedMessagesAndRejectsUnrelatedPanels() {
        let host = CGRect(x: 0, y: 30, width: 2560, height: 1363)
        let composer = CGRect(x: 415, y: 1287, width: 768, height: 82)
        let queuedCard = CGRect(x: 423, y: 1175, width: 752, height: 104)
        let secondStackedCard = CGRect(x: 423, y: 1125, width: 752, height: 42)
        let fullChatScrollArea = CGRect(x: 383, y: 70, width: 890, height: 1200)
        let sidebarHoverCard = CGRect(x: 385, y: 1184, width: 274, height: 109)
        let farBanner = CGRect(x: 415, y: 1100, width: 768, height: 60)

        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                queuedCard,
                above: composer,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
        let merged = composer.union(queuedCard)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                secondStackedCard,
                above: merged,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                fullChatScrollArea,
                above: composer,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                sidebarHoverCard,
                above: composer,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                farBanner,
                above: composer,
                composerQuartz: composer,
                hostQuartz: host
            )
        )
    }

    func testEnclosingComposerShellRectDetection() {
        let host = CGRect(x: 0, y: 30, width: 2560, height: 1410)
        let innerUnion = CGRect(x: 416, y: 1220, width: 768, height: 118)
        // 空白新会话页带 workspace/branch 的灰底大外框（四边 5~6pt padding，总宽差 12pt）
        let grayShell = CGRect(x: 410, y: 1214, width: 780, height: 130)
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                grayShell, enclosing: innerUnion, hostQuartz: host
            )
        )
        // 拒绝全宽底栏布局容器
        let wideFooter = CGRect(x: 100, y: 1214, width: 2169, height: 140)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                wideFooter, enclosing: innerUnion, hostQuartz: host
            )
        )
        // 拒绝窄窗下 px-4 pb-4 布局容器（左右各 16pt padding、总宽差 32pt）
        let narrowPx4Wrapper = CGRect(x: 400, y: 1220, width: 800, height: 134)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                narrowPx4Wrapper, enclosing: innerUnion, hostQuartz: host
            )
        )
        // 拒绝高度超限或单侧 padding 超限的不对称容器
        let tallPageContainer = CGRect(x: 410, y: 300, width: 780, height: 1050)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                tallPageContainer, enclosing: innerUnion, hostQuartz: host
            )
        )
        let asymmetricContainer = CGRect(x: 400, y: 1214, width: 788, height: 130)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isEnclosingComposerShellRect(
                asymmetricContainer, enclosing: innerUnion, hostQuartz: host
            )
        )
    }

    func testExternalShadowDisabledForBlankNewConversationAndEnabledForActiveHistory() {
        let activeStats = ComposerStatusBarPreviewFixtures.makeSampleSnapshot().stats
        var zeroStepExistingStats = activeStats
        zeroStepExistingStats.totalSteps = 0
        let emptyStats = ConversationStatsSnapshot.empty()

        // 1. 空白新会话页路由：即使保留了历史会话步骤，也必须隐藏外阴影
        XCTAssertFalse(
            ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
                hostRouteSignal: .blankNewConversation,
                stats: activeStats
            )
        )

        // 2. 无对话记录或 0 步骤：无论路由为 conversation 还是 nil 均隐藏外阴影
        XCTAssertFalse(
            ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
                hostRouteSignal: .conversation(id: "conv-empty"),
                stats: emptyStats
            )
        )
        XCTAssertFalse(
            ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
                hostRouteSignal: nil,
                stats: zeroStepExistingStats
            )
        )

        // 3. 已有对话步骤的非空白会话：恢复原版外阴影
        XCTAssertTrue(
            ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
                hostRouteSignal: .conversation(id: "conv-1"),
                stats: activeStats
            )
        )
        XCTAssertTrue(
            ComposerStatusBarLayoutCalculator.shouldShowExternalShadow(
                hostRouteSignal: nil,
                stats: activeStats
            )
        )
    }
}

final class CodexAttachedRailTests: XCTestCase {
    func testCodexAttachedRailMovesBarToVisibleTopOnly() {
        let host = CGRect(x: 0, y: 30, width: 2560, height: 1410)
        let composer = CGRect(x: 1115, y: 1326, width: 736, height: 98)
        let rail = CGRect(x: 1128, y: 1286, width: 710, height: 60)
        let classes = ["relative", "rail-example", "attached-example"]
        func accepts(_ rect: CGRect, _ profile: ComposerHostProfile, _ tokens: [String]) -> Bool {
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                rect, above: composer, composerQuartz: composer, hostQuartz: host,
                hostProfile: profile, classes: tokens
            )
        }

        XCTAssertTrue(accepts(rail, .codex, classes))
        let effective = composer.union(rail)
        XCTAssertEqual(effective, CGRect(x: 1115, y: 1286, width: 736, height: 138))
        let zone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(composerQuartz: effective, barHeight: 26)
        XCTAssertLessThan(zone.maxY, rail.minY)
        XCTAssertFalse(accepts(rail, .antigravity, classes))
        XCTAssertFalse(accepts(rail, .codex, []))
        XCTAssertFalse(accepts(rail, .codex, ["rail-example"]))
        XCTAssertFalse(accepts(rail.offsetBy(dx: 40, dy: 0), .codex, classes))
        XCTAssertFalse(accepts(rail.offsetBy(dx: 0, dy: 35), .codex, classes))
        XCTAssertTrue(accepts(rail.offsetBy(dx: 0, dy: -28), .codex, []))
    }

    func testCodexAttachedRailGuardAndSingleConditionBoundaries() {
        let host = CGRect(x: 0, y: 30, width: 2560, height: 1410)
        let composer = CGRect(x: 1115, y: 1326, width: 736, height: 98)
        let rail = CGRect(x: 1128, y: 1286, width: 710, height: 60)
        let classes = ["relative", "rail-example", "attached-example"]
        func accepts(
            _ rect: CGRect,
            above: CGRect = composer,
            classes tokens: [String] = classes,
            hasMergedAccessory: Bool = false
        ) -> Bool {
            ComposerPopupOverlapGeometry.isStackedComposerAccessoryRect(
                rect, above: above, composerQuartz: composer, hostQuartz: host,
                hostProfile: .codex, classes: tokens, hasMergedAccessory: hasMergedAccessory
            )
        }

        // Wrapper 顶边存在 1pt 偏差时仍应命中第一层，但已合并附件或顶边明显上移时拒绝。
        XCTAssertTrue(accepts(rail, above: CGRect(x: 1115, y: 1325, width: 736, height: 99)))
        XCTAssertFalse(accepts(rail, hasMergedAccessory: true))
        XCTAssertFalse(accepts(rail, above: CGRect(x: 1115, y: 1310, width: 736, height: 114)))

        // 多层连续合并：先合并附着式项目栏，再继续合并上方普通附件。
        let effectiveAfterRail = composer.union(rail)
        let upperAccessory = CGRect(x: 1123, y: 1236, width: 720, height: 42)
        XCTAssertTrue(accepts(upperAccessory, above: effectiveAfterRail, classes: [], hasMergedAccessory: true))
        XCTAssertEqual(effectiveAfterRail.union(upperAccessory), CGRect(x: 1115, y: 1236, width: 736, height: 188))

        // 单条件边界：类名、verticalGap、宽度占比、中心偏差、顶部露出高度与下缘中线限制。
        XCTAssertFalse(accepts(rail, classes: ["attached-example"]))
        XCTAssertTrue(accepts(CGRect(x: 1128, y: 1270, width: 710, height: 60), classes: []))
        XCTAssertFalse(accepts(CGRect(x: 1128, y: 1270.01, width: 710, height: 60), classes: []))
        XCTAssertTrue(accepts(CGRect(x: 1128, y: 1270.01, width: 710, height: 60)))
        XCTAssertFalse(accepts(CGRect(x: 1189, y: 1286, width: 588, height: 60)))
        XCTAssertFalse(accepts(CGRect(x: 1115, y: 1286, width: 690, height: 60)))
        XCTAssertFalse(accepts(CGRect(x: 1128, y: 1307, width: 710, height: 60)))
        XCTAssertFalse(accepts(CGRect(x: 1128, y: 1286, width: 710, height: 90)))
    }
}
