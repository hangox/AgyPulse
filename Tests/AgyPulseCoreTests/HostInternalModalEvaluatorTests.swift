import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 宿主内部模态弹窗（图片灯箱预览、全屏遮罩、居中 Dialog、原生 Sheet）与局部 Popover 分层判定单测
final class HostInternalModalEvaluatorTests: XCTestCase {
    private let hostQuartz = CGRect(x: 0, y: 30, width: 2560, height: 1363)

    func testLightboxBackdropPortalDetectionAndEmptyShellRejection() {
        let lightboxWithImage = HostInternalModalNodeDescriptor(
            role: "AXGroup",
            subrole: "",
            domId: ":r20ab:",
            classList: ["bg-black/40"],
            frameQuartz: hostQuartz,
            hasVisibleContentChild: true
        )
        XCTAssertTrue(HostInternalModalEvaluator.isPortalBackdropOverlay(lightboxWithImage, hostQuartz: hostQuartz))

        let emptyFullscreenWrapper = HostInternalModalNodeDescriptor(
            role: "AXGroup",
            subrole: "",
            domId: ":r21cd:",
            classList: [],
            frameQuartz: hostQuartz,
            hasVisibleContentChild: false
        )
        XCTAssertFalse(HostInternalModalEvaluator.isPortalBackdropOverlay(emptyFullscreenWrapper, hostQuartz: hostQuartz))

        let fixedSemanticBackdrop = HostInternalModalNodeDescriptor(
            role: "AXGroup",
            subrole: "",
            domId: "image-preview-backdrop",
            classList: ["fixed", "inset-0"],
            frameQuartz: hostQuartz,
            hasVisibleContentChild: false
        )
        XCTAssertTrue(HostInternalModalEvaluator.isPortalBackdropOverlay(fixedSemanticBackdrop, hostQuartz: hostQuartz))
    }

    func testNormalBodyPortalsAndLocalMenusNeverTriggerFullOverlayHide() {
        let normalNodes: [HostInternalModalNodeDescriptor] = [
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "AXEmptyGroup", domId: "", classList: [],
                frameQuartz: CGRect(x: 0, y: 30, width: 1, height: 1)
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "AXLandmarkRegion", domId: "", classList: ["toast-viewport", "fixed"],
                frameQuartz: CGRect(x: 2164, y: 1300, width: 384, height: 80),
                hasVisibleContentChild: true
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: "a11y-live-announcer", classList: ["sr-only"],
                frameQuartz: hostQuartz,
                hasVisibleContentChild: true
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: ":r16a9:", classList: ["agy-overlay", "surface-glass"],
                frameQuartz: CGRect(x: 385, y: 1010, width: 274, height: 90),
                hasVisibleContentChild: true
            ),
            HostInternalModalNodeDescriptor(
                role: "AXList", subrole: "", domId: "", classList: [],
                frameQuartz: CGRect(x: 0, y: 1393, width: 1, height: 0)
            ),
            HostInternalModalNodeDescriptor(
                role: "AXMenu", subrole: "", domId: "base-ui-:model:", classList: ["base-ui-menu"],
                frameQuartz: CGRect(x: 460, y: 920, width: 340, height: 420),
                hasVisibleContentChild: true
            ),
        ]

        for node in normalNodes {
            XCTAssertFalse(
                HostInternalModalEvaluator.isPortalBackdropOverlay(node, hostQuartz: hostQuartz),
                "正常节点不应触发全量隐藏: \(node.domId) \(node.classList)"
            )
            XCTAssertFalse(
                HostInternalModalEvaluator.isExplicitModalDialog(node, hostQuartz: hostQuartz),
                "正常节点不应被判为显式模态框: \(node.domId) \(node.classList)"
            )
        }
    }

    func testNarrowPopoverVsWideCenteredModalAndNativeDialog() {
        let narrowSearchProjectsPopover = HostInternalModalNodeDescriptor(
            role: "AXGroup",
            subrole: "AXApplicationDialog",
            domId: "",
            classList: ["popover"],
            frameQuartz: CGRect(x: 446, y: 960, width: 260, height: 320)
        )
        XCTAssertFalse(HostInternalModalEvaluator.isExplicitModalDialog(narrowSearchProjectsPopover, hostQuartz: hostQuartz))

        let centeredWideDialog = HostInternalModalNodeDescriptor(
            role: "AXGroup",
            subrole: "AXApplicationDialog",
            domId: "",
            classList: ["surface-card"],
            frameQuartz: CGRect(x: 1020, y: 480, width: 520, height: 400)
        )
        XCTAssertTrue(HostInternalModalEvaluator.isExplicitModalDialog(centeredWideDialog, hostQuartz: hostQuartz))

        let explicitModalCases: [HostInternalModalNodeDescriptor] = [
            HostInternalModalNodeDescriptor(
                role: "AXDialog", subrole: "", domId: "", classList: [],
                frameQuartz: CGRect(x: 900, y: 400, width: 220, height: 150)
            ),
            HostInternalModalNodeDescriptor(
                role: "AXSheet", subrole: "", domId: "", classList: [],
                frameQuartz: CGRect(x: 900, y: 120, width: 420, height: 260)
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "AXApplicationAlertDialog", domId: "", classList: [],
                frameQuartz: CGRect(x: 960, y: 500, width: 320, height: 180)
            ),
            HostInternalModalNodeDescriptor(
                role: "AXWindow", subrole: "", domId: "", classList: [],
                frameQuartz: CGRect(x: 800, y: 300, width: 480, height: 320),
                isModalAttribute: true
            ),
        ]
        for modalNode in explicitModalCases {
            XCTAssertTrue(HostInternalModalEvaluator.isExplicitModalDialog(modalNode, hostQuartz: hostQuartz))
        }
    }

    func testRootStackSecondaryFullscreenAndFocusedAncestorAllowlist() {
        XCTAssertFalse(HostInternalModalEvaluator.isRootStackSecondaryFullscreenOverlay(fullscreenSiblingCount: 1))
        XCTAssertTrue(HostInternalModalEvaluator.isRootStackSecondaryFullscreenOverlay(fullscreenSiblingCount: 2))

        let normalShellAncestors: [HostInternalModalNodeDescriptor] = [
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: "root", classList: [], frameQuartz: hostQuartz
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: "", classList: ["theme-standalone", "theme-light"],
                frameQuartz: hostQuartz
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: "", classList: ["agy-inset-shell", "relative"],
                frameQuartz: hostQuartz
            ),
            HostInternalModalNodeDescriptor(
                role: "AXGroup", subrole: "", domId: "", classList: ["relative", "w-screen", "h-[100dvh]"],
                frameQuartz: hostQuartz
            ),
        ]
        for shell in normalShellAncestors {
            XCTAssertFalse(HostInternalModalEvaluator.isFocusedFullscreenModalAncestor(shell, hostQuartz: hostQuartz))
        }

        let focusedLightbox = HostInternalModalNodeDescriptor(
            role: "AXGroup", subrole: "", domId: "", classList: ["fixed", "inset-0"], frameQuartz: hostQuartz
        )
        let focusedSemanticModal = HostInternalModalNodeDescriptor(
            role: "AXGroup", subrole: "", domId: "lightbox-viewer", classList: [], frameQuartz: hostQuartz
        )
        XCTAssertTrue(HostInternalModalEvaluator.isFocusedFullscreenModalAncestor(focusedLightbox, hostQuartz: hostQuartz))
        XCTAssertTrue(HostInternalModalEvaluator.isFocusedFullscreenModalAncestor(focusedSemanticModal, hostQuartz: hostQuartz))
    }

    func testTrackedWindowStateHidesOverlayWhenInternalModalActiveExceptSettingsPreview() {
        let normalModalState = TrackedWindowState(
            isAntigravityActive: true,
            hostWindowID: 100,
            hostFrameCocoa: CGRect(x: 0, y: 0, width: 1440, height: 900),
            windowTitle: "Antigravity",
            isAccessibilityTrusted: true,
            isOverrideAlwaysShow: false,
            isSettingsPreviewActive: false,
            isSystemDesktopOverviewActive: false,
            isHostInternalModalActive: true
        )
        XCTAssertFalse(normalModalState.shouldShowOverlay)

        var alwaysShowModalState = normalModalState
        alwaysShowModalState.isOverrideAlwaysShow = true
        XCTAssertFalse(alwaysShowModalState.shouldShowOverlay)

        var settingsPreviewState = normalModalState
        settingsPreviewState.isSettingsPreviewActive = true
        XCTAssertTrue(settingsPreviewState.shouldShowOverlay)

        var clearedModalState = normalModalState
        clearedModalState.isHostInternalModalActive = false
        XCTAssertTrue(clearedModalState.shouldShowOverlay)
    }
}
