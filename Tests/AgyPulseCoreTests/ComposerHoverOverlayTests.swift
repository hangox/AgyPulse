import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 输入框悬停气泡（Tooltip / HoverCard）避让几何、幽灵指纹护栏与热区单测
final class ComposerHoverOverlayTests: XCTestCase {
    private let hostQuartz = CGRect(x: 0, y: 30, width: 1600, height: 1000)
    private let composerQuartz = CGRect(x: 320, y: 880, width: 760, height: 84)

    private var expectedZone: CGRect {
        ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: composerQuartz,
            barHeight: 28
        )
    }

    private func makeContext(
        pointerQuartz: CGPoint?,
        isPointerOnStatusBar: Bool = false
    ) -> ComposerHoverOverlayContext {
        ComposerHoverOverlayContext(
            pointerQuartz: pointerQuartz,
            isPointerOnStatusBar: isPointerOnStatusBar,
            expectedBarZone: expectedZone,
            composerQuartz: composerQuartz,
            hostQuartz: hostQuartz
        )
    }

    func testAttachmentHoverTooltipOverlappingLeftEdgeTriggersAvoidance() {
        // 附件缩略图位于输入框左侧区域，悬停气泡向左侧伸出并与状态条左段重叠，高度 28pt，无交互子节点
        let tooltipFrame = CGRect(x: 245, y: 846, width: 196, height: 28)
        let pointerOnAttachment = CGPoint(x: 348, y: 896)
        let descriptor = ComposerReadOnlyOverlayDescriptor(
            role: "AXGroup",
            subrole: "",
            roleDescription: "",
            domId: ":r3a1:",
            classList: ["agy-overlay", "surface-glass", "rounded-xl", "shadow-md", "z-50"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: false,
            frameQuartz: tooltipFrame
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                descriptor,
                context: makeContext(pointerQuartz: pointerOnAttachment)
            )
        )
    }

    func testFarPointerRejectsKeepMountedGhostHoverCardAtSamePosition() {
        let hoverCardFrame = CGRect(x: 272, y: 820, width: 274, height: 90)
        let farPointer = CGPoint(x: 980, y: 500)
        let descriptor = ComposerReadOnlyOverlayDescriptor(
            role: "AXGroup",
            subrole: "",
            roleDescription: "",
            domId: ":r2c48:",
            classList: ["agy-overlay", "surface-glass", "rounded-2xl"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: false,
            frameQuartz: hoverCardFrame
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                descriptor,
                context: makeContext(pointerQuartz: farPointer)
            )
        )
    }

    private func makeGlassOverlayDescriptor(
        domId: String,
        frame: CGRect,
        isGhostSignature: Bool
    ) -> ComposerReadOnlyOverlayDescriptor {
        ComposerReadOnlyOverlayDescriptor(
            role: "AXGroup",
            subrole: "",
            roleDescription: "",
            domId: domId,
            classList: ["agy-overlay", "surface-glass", "rounded-2xl"],
            hasReadableText: true,
            isGhostSignature: isGhostSignature,
            allowUnmarkedOverlay: false,
            frameQuartz: frame
        )
    }

    func testStaleGhostSignatureNeverRevivesAndFreshIdentityStillAvoids() {
        let frame = CGRect(x: 340, y: 820, width: 220, height: 64)
        let context = makeContext(pointerQuartz: CGPoint(x: 380, y: 890))

        // 1. 已记为幽灵签名、非显式 tooltip -> 绝不因 Chromium AX hit-test 放行复活
        let ghostCard = makeGlassOverlayDescriptor(domId: ":r2c48:", frame: frame, isGhostSignature: true)
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(ghostCard, context: context))

        // 2. 换用新 domId / 新坐标（非幽灵）-> 正常避让
        XCTAssertNotEqual(
            ComposerHoverGhostSignature(domId: ":r999:", frameQuartz: frame),
            ComposerHoverGhostSignature(domId: ":r2c48:", frameQuartz: frame)
        )
        let freshOverlay = makeGlassOverlayDescriptor(domId: ":r999:", frame: frame, isGhostSignature: false)
        XCTAssertTrue(ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(freshOverlay, context: context))
    }

    func testSidebarHoverCardIgnoresPointerInsideComposerAndAvoidsOnlyWhenPointerInSidebar() {
        let realHost = CGRect(x: 315, y: 32, width: 1920, height: 1410)
        let realComposer = CGRect(x: 628, y: 1326, width: 756, height: 90)
        let realExpectedZone = ComposerPopupOverlapGeometry.expectedBarZoneQuartz(
            composerQuartz: realComposer,
            barHeight: 28
        )
        let sidebarCard = CGRect(x: 613, y: 1238, width: 300, height: 122)

        func contextForPointer(_ pointer: CGPoint) -> ComposerHoverOverlayContext {
            ComposerHoverOverlayContext(
                pointerQuartz: pointer,
                isPointerOnStatusBar: false,
                expectedBarZone: realExpectedZone,
                composerQuartz: realComposer,
                hostQuartz: realHost
            )
        }

        let freshCard = makeGlassOverlayDescriptor(domId: ":rkd7:", frame: sidebarCard, isGhostSignature: false)

        // 1. 鼠标在输入框左半边或聊天区中左部时，即使尚未记为幽灵签名也绝不隐藏状态条
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                freshCard,
                context: contextForPointer(CGPoint(x: 680, y: 1340))
            )
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                freshCard,
                context: contextForPointer(CGPoint(x: 950, y: 1300))
            )
        )

        // 2. 鼠标在左侧边栏触发区且非幽灵时，正常避让以不遮挡真实侧栏悬停预览
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                freshCard,
                context: contextForPointer(CGPoint(x: 480, y: 1290))
            )
        )

        // 3. 鼠标在左侧边栏触发区但已判定为幽灵签名时，不再复活
        let ghostCard = makeGlassOverlayDescriptor(domId: ":rkd7:", frame: sidebarCard, isGhostSignature: true)
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                ghostCard,
                context: contextForPointer(CGPoint(x: 480, y: 1290))
            )
        )
    }

    func testPointerDirectlyOnStatusBarNeverTriggersHoverAvoidance() {
        let tooltipFrame = CGRect(x: 340, y: 848, width: 160, height: 26)
        let pointerOnBar = CGPoint(x: 420, y: 858)
        let descriptor = ComposerReadOnlyOverlayDescriptor(
            role: "AXHelpTag",
            subrole: "AXUserInterfaceTooltip",
            roleDescription: "tooltip",
            domId: "tooltip-1",
            classList: ["tooltip", "z-50"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: false,
            frameQuartz: tooltipFrame
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(
                descriptor,
                context: makeContext(pointerQuartz: pointerOnBar, isPointerOnStatusBar: true)
            )
        )
    }

    func testScrollBallAndToastAreRejected() {
        let context = makeContext(pointerQuartz: CGPoint(x: 700, y: 888))

        let scrollBall = ComposerReadOnlyOverlayDescriptor(
            role: "AXButton",
            subrole: "",
            roleDescription: "",
            domId: "",
            classList: ["agy-scroll-bottom", "rounded-full", "shadow-md", "z-30"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: true,
            frameQuartz: CGRect(x: 684, y: 842, width: 32, height: 32)
        )
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(scrollBall, context: context))

        let toastViewport = ComposerReadOnlyOverlayDescriptor(
            role: "AXGroup",
            subrole: "AXLandmarkRegion",
            roleDescription: "",
            domId: ":r0:",
            classList: ["z-[7000]", "toast-viewport", "fixed", "rounded-xl"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: false,
            frameQuartz: CGRect(x: 620, y: 842, width: 360, height: 32)
        )
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(toastViewport, context: context))
    }

    func testMessageScrollContainerAndMarkdownListAreRejected() {
        let nearPointer = CGPoint(x: 700, y: 888)
        let context = makeContext(pointerQuartz: nearPointer)

        let scrollContainer = ComposerReadOnlyOverlayDescriptor(
            role: "AXGroup",
            subrole: "",
            roleDescription: "",
            domId: "",
            classList: ["overflow-y-auto", "scrollbar-hide", "rounded-md", "z-10"],
            hasReadableText: true,
            isGhostSignature: false,
            allowUnmarkedOverlay: true,
            frameQuartz: CGRect(x: 320, y: 650, width: 760, height: 220)
        )
        XCTAssertFalse(ComposerPopupOverlapGeometry.shouldTreatReadOnlyOverlayAsHoverPopup(scrollContainer, context: context))

        let markdownListGeometry = ComposerInlinePopupGeometry(
            subrole: "AXContentList",
            frameQuartz: CGRect(x: 330, y: 760, width: 700, height: 110),
            expectedBarZone: expectedZone,
            composerQuartz: composerQuartz,
            hostQuartz: hostQuartz,
            pointerQuartz: nearPointer,
            isPointerOnStatusBar: false,
            hasReadableText: true
        )
        XCTAssertFalse(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXList",
                classList: ["tooltip", "z-30"],
                hasExplicitSemantic: false,
                geometry: markdownListGeometry
            )
        )
    }

    func testHoverAvoidanceHotZoneCoversLeftAttachmentOverflowAndExcludesUpperWindow() {
        let composerCocoa = CGRect(x: 320, y: 80, width: 760, height: 84)
        let barCocoa = CGRect(x: 336, y: 170, width: 728, height: 28)
        let hotZone = ComposerPopupOverlapGeometry.hoverAvoidanceHotZoneCocoa(
            composerFrameCocoa: composerCocoa,
            barScreenFrameCocoa: barCocoa
        )

        // 左侧附件外延区（左偏 50pt）与状态条上方区域应当命中
        XCTAssertTrue(hotZone.contains(CGPoint(x: 270, y: 120)))
        XCTAssertTrue(hotZone.contains(CGPoint(x: 500, y: 210)))
        // 窗口上部无关区域不命中
        XCTAssertFalse(hotZone.contains(CGPoint(x: 500, y: 640)))
        XCTAssertFalse(hotZone.contains(CGPoint(x: 120, y: 120)))
    }

    func testCompactInlineBottomFullTooltipIsRecognized() {
        let compactTooltipFrame = CGRect(x: 290, y: 850, width: 170, height: 26)
        let pointerOnAttachment = CGPoint(x: 344, y: 896)
        let geometry = ComposerInlinePopupGeometry(
            frameQuartz: compactTooltipFrame,
            expectedBarZone: expectedZone,
            composerQuartz: composerQuartz,
            hostQuartz: hostQuartz,
            pointerQuartz: pointerOnAttachment,
            isPointerOnStatusBar: false,
            hasReadableText: true
        )
        XCTAssertTrue(
            ComposerPopupOverlapGeometry.isComposerInlinePopupCandidate(
                role: "AXGroup",
                classList: ["absolute", "bottom-full", "mb-1", "px-2", "py-1", "rounded-md"],
                hasExplicitSemantic: false,
                geometry: geometry
            )
        )
    }
}
