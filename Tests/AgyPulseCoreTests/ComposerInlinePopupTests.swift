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
}
