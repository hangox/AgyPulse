import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框内联 `/` 斜杠菜单与 `@` 补全浮层纯几何及 CSS 特征单测
final class ComposerInlinePopupTests: XCTestCase {
    private let narrowHost = CGRect(x: 100, y: 30, width: 800, height: 900)
    private let composer = CGRect(x: 116, y: 790, width: 768, height: 82)

    func testWideSlashMenuInsideNarrowHostIsRecognized() {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composer,
            barHeight: 26
        )
        let slashMenu = CGRect(x: 116, y: 580, width: 768, height: 202)
        let geometry = ComposerInlinePopupGeometry(
            frameQuartz: slashMenu,
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )

        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isPopupOverlayRect(
                slashMenu,
                overlapping: expectedZone,
                composerQuartz: composer,
                hostQuartz: narrowHost
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXList",
                classList: ["absolute", "left-0", "w-full", "bottom-full", "mb-2", "bg-card", "z-30"],
                hasExplicitSemantic: false,
                geometry: geometry
            )
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isFloatingOverlayCSSClassList(
                ["absolute", "left-0", "w-full", "bottom-full", "mb-2"]
            )
        )
    }

    func testMessageScrollContainerAndFloatingBallAreRejected() {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composer,
            barHeight: 26
        )

        let messageScrollGeometry = ComposerInlinePopupGeometry(
            frameQuartz: CGRect(x: 116, y: 70, width: 768, height: 700),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["h-full", "overflow-y-auto", "scrollbar-hide", "md-table-bleed"],
                hasExplicitSemantic: false,
                geometry: messageScrollGeometry
            )
        )

        let scrollBallGeometry = ComposerInlinePopupGeometry(
            frameQuartz: CGRect(x: 484, y: 752, width: 32, height: 32),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["absolute", "bottom-full", "rounded-full", "z-30"],
                hasExplicitSemantic: false,
                geometry: scrollBallGeometry
            )
        )
    }

    func testEnclosingWrapperAndInsideComposerCardAreRejected() {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composer,
            barHeight: 26
        )

        let enclosingGeometry = ComposerInlinePopupGeometry(
            frameQuartz: CGRect(x: 110, y: 760, width: 780, height: 120),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["absolute", "bottom-full", "z-30"],
                hasExplicitSemantic: false,
                geometry: enclosingGeometry
            )
        )

        let insideCardGeometry = ComposerInlinePopupGeometry(
            frameQuartz: CGRect(x: 117, y: 791, width: 766, height: 80),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["surface-composer-card"],
                hasExplicitSemantic: false,
                geometry: insideCardGeometry
            )
        )
    }

    func testMarkdownContentListAndScrollBottomBallAreNeverTreatedAsPopups() {
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composer,
            barHeight: 26
        )

        // 对话正文 Markdown 列表（AXList + AXContentList）绝不能触发状态条隐藏
        let contentListGeometry = ComposerInlinePopupGeometry(
            subrole: "AXContentList",
            frameQuartz: CGRect(x: 124, y: 690, width: 752, height: 110),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXList",
                classList: [],
                hasExplicitSemantic: false,
                geometry: contentListGeometry
            )
        )

        // 回底小圆球（agy-scroll-bottom + absolute + z-20/z-30 + rounded-full）绝不能触发隐藏
        let scrollBottomGeometry = ComposerInlinePopupGeometry(
            frameQuartz: CGRect(x: 484, y: 742, width: 32, height: 32),
            expectedBarZone: expectedZone,
            composerQuartz: composer,
            hostQuartz: narrowHost
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXButton",
                classList: ["agy-scroll-bottom", "absolute", "bottom-4", "left-1/2", "rounded-full", "z-30"],
                hasExplicitSemantic: false,
                geometry: scrollBottomGeometry
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isFloatingOverlayCSSClassList(
                ["agy-scroll-bottom", "absolute", "bottom-full", "rounded-full", "z-30"]
            )
        )
    }

    func testNarrowSplitPaneComposerIgnoresStaleReadOnlyAgyOverlayGhostCard() {
        let fullscreenHost = CGRect(x: 0, y: 33, width: 1512, height: 949)
        let narrowComposer = CGRect(x: 286, y: 876, width: 269, height: 82)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: narrowComposer,
            barHeight: 38
        )
        let sidebarOverlayCard = CGRect(x: 272, y: 760, width: 274, height: 112)
        let overlayClasses = ["agy-overlay", "surface-glass", "bg-card", "rounded-2xl", "overflow-hidden"]

        // 1. 鼠标已远离到 (200, 200)，仅因定点 AX 命中到侧栏残留只读 agy-overlay 卡，绝不隐藏状态条
        let pointerFar = ComposerInlinePopupGeometry(
            domId: ":r954:",
            frameQuartz: sidebarOverlayCard,
            expectedBarZone: expectedZone,
            composerQuartz: narrowComposer,
            hostQuartz: fullscreenHost,
            pointerQuartz: CGPoint(x: 200, y: 200),
            isPointerOnStatusBar: false,
            hasReadableText: false,
            hasInteractiveDescendant: false
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: overlayClasses,
                hasExplicitSemantic: true,
                geometry: pointerFar
            )
        )

        // 2. 鼠标在输入框附近且该卡片已记入幽灵指纹，同样不误藏状态条
        let staleGhostNearPointer = ComposerInlinePopupGeometry(
            domId: ":r954:",
            frameQuartz: sidebarOverlayCard,
            expectedBarZone: expectedZone,
            composerQuartz: narrowComposer,
            hostQuartz: fullscreenHost,
            pointerQuartz: CGPoint(x: 400, y: 910),
            isPointerOnStatusBar: false,
            hasReadableText: true,
            hasInteractiveDescendant: false,
            isGhostSignature: true
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: overlayClasses,
                hasExplicitSemantic: true,
                geometry: staleGhostNearPointer
            )
        )
    }

    func testUnrecordedSidebarHoverCardWithPointerInComposerIsIgnored() {
        let narrowComposer = CGRect(x: 286, y: 876, width: 269, height: 82)
        let sidebarCard = ComposerInlinePopupGeometry(
            domId: ":r954:",
            frameQuartz: CGRect(x: 272, y: 760, width: 274, height: 112),
            expectedBarZone: ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
                composerQuartz: narrowComposer, barHeight: 38
            ),
            composerQuartz: narrowComposer,
            hostQuartz: CGRect(x: 0, y: 33, width: 1512, height: 949),
            pointerQuartz: CGPoint(x: 400, y: 910),
            isPointerOnStatusBar: false,
            hasReadableText: true,
            hasInteractiveDescendant: false,
            isGhostSignature: false
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["agy-overlay", "surface-glass", "bg-card", "rounded-2xl", "overflow-hidden"],
                hasExplicitSemantic: true,
                geometry: sidebarCard
            )
        )
    }

    func testNarrowSplitPaneComposerStillAvoidsInteractivePopup() {
        let fullscreenHost = CGRect(x: 0, y: 33, width: 1512, height: 949)
        let narrowComposer = CGRect(x: 286, y: 876, width: 269, height: 82)
        let expectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: narrowComposer,
            barHeight: 38
        )
        let overlayClasses = ["agy-overlay", "surface-glass", "bg-card", "rounded-2xl", "overflow-hidden"]

        // 真正包含可交互控件的浮层菜单（如命令/模型弹窗）即使在窄分栏中仍必须避让
        let interactivePopup = ComposerInlinePopupGeometry(
            domId: ":r-menu:",
            frameQuartz: CGRect(x: 286, y: 690, width: 269, height: 178),
            expectedBarZone: expectedZone,
            composerQuartz: narrowComposer,
            hostQuartz: fullscreenHost,
            pointerQuartz: CGPoint(x: 200, y: 200),
            isPointerOnStatusBar: false,
            hasReadableText: true,
            hasInteractiveDescendant: true
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: overlayClasses,
                hasExplicitSemantic: true,
                geometry: interactivePopup
            )
        )
    }
}
