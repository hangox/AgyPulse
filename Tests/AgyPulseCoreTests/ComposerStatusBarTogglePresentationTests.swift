import XCTest
@testable import AgyPulseCore

/// 输入框顶部状态条在未授辅助功能权限与已授权下的展示与交互决策单元测试
final class ComposerStatusBarTogglePresentationTests: XCTestCase {
    func testUnauthorizedStatesNeverHighlightAndPromptAccessibility() {
        let withPrefOn = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: true,
            isAccessibilityTrusted: false
        )
        XCTAssertFalse(withPrefOn.isVisuallyActive)
        XCTAssertEqual(withPrefOn.tapAction, .requestAccessibilityPermission)
        XCTAssertEqual(withPrefOn.contextMenuTitle, "输入框顶部状态条（需辅助功能权限）")
        XCTAssertEqual(withPrefOn.contextMenuSymbolName, "exclamationmark.triangle")
        XCTAssertEqual(withPrefOn.controlCenterStateText, "需授权")

        let withPrefOff = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: false,
            isAccessibilityTrusted: false
        )
        XCTAssertEqual(withPrefOff, withPrefOn)
    }

    func testAuthorizedStatesReflectPreferenceAndToggleDirectly() {
        let enabled = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: true,
            isAccessibilityTrusted: true
        )
        XCTAssertTrue(enabled.isVisuallyActive)
        XCTAssertEqual(enabled.tapAction, .togglePreference)
        XCTAssertEqual(enabled.contextMenuTitle, "输入框顶部状态条")
        XCTAssertEqual(enabled.contextMenuSymbolName, "rectangle.bottomthird.inset.filled")
        XCTAssertEqual(enabled.controlCenterStateText, "已开启")

        let disabled = ComposerStatusBarTogglePresentation.evaluate(
            preferenceEnabled: false,
            isAccessibilityTrusted: true
        )
        XCTAssertFalse(disabled.isVisuallyActive)
        XCTAssertEqual(disabled.tapAction, .togglePreference)
        XCTAssertEqual(disabled.contextMenuTitle, "输入框顶部状态条")
        XCTAssertEqual(disabled.contextMenuSymbolName, "rectangle.bottomthird.inset.filled")
        XCTAssertEqual(disabled.controlCenterStateText, "关闭")
    }
}
