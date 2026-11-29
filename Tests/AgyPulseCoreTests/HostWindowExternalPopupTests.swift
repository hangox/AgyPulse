import CoreGraphics
import XCTest
@testable import AgyPulseCore

/// 同进程第三方浏览器弹窗（OAuth 登录窗等）与本地环回宿主页区分单测
final class HostWindowExternalPopupTests: XCTestCase {
    private let hostBounds = CGRect(x: 0, y: 30, width: 2560, height: 1363)

    func testLoopbackURLAndExternalBrowserPopupTitleDetection() {
        XCTAssertTrue(HostWindowCandidateEvaluator.isLoopbackHostURL("http://127.0.0.1:42069/c/abc"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isLoopbackHostURL("https://localhost:3000"))
        XCTAssertTrue(HostWindowCandidateEvaluator.isLoopbackHostURL("http://[::1]:8080/"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isLoopbackHostURL("https://accounts.google.com/v3/signin"))
        XCTAssertFalse(HostWindowCandidateEvaluator.isLoopbackHostURL(""))

        XCTAssertTrue(
            HostWindowCandidateEvaluator.isExternalBrowserPopupTitle(
                "[https://accounts.google.com] 登录 - Google 账号"
            )
        )
        XCTAssertTrue(
            HostWindowCandidateEvaluator.isExternalBrowserPopupTitle(
                "[http://example.com] OAuth"
            )
        )
        XCTAssertFalse(
            HostWindowCandidateEvaluator.isExternalBrowserPopupTitle(
                "[http://127.0.0.1:8080] Local Debug"
            )
        )
        XCTAssertFalse(
            HostWindowCandidateEvaluator.isExternalBrowserPopupTitle("AgyPulse — Antigravity")
        )
        XCTAssertFalse(
            HostWindowCandidateEvaluator.isExternalBrowserPopupTitle("ai / agy会话异常排查")
        )
    }

    func testFocusedExternalBrowserOAuthPopupNeverHijacksMainHostWindow() {
        let oauthPopupWithoutPrefix = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: CGRect(x: 440, y: 80, width: 520, height: 760),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "登录 - Google 账号",
            isFocusedWindow: true,
            isMainWindow: true,
            hasWebArea: true,
            webAreaMatch: .externalWebOnly
        )
        let oauthPopupWithTitlePrefix = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: CGRect(x: 440, y: 80, width: 520, height: 760),
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "[https://accounts.google.com] 登录 - Google 账号",
            isFocusedWindow: true,
            isMainWindow: true,
            hasWebArea: true,
            webAreaMatch: nil
        )
        let backgroundMainHost = HostAXWindowDescriptor(
            index: 2,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "ai / agy会话异常排查",
            isFocusedWindow: false,
            isMainWindow: false,
            hasWebArea: true,
            webAreaMatch: .primaryHost
        )

        XCTAssertFalse(HostWindowCandidateEvaluator.isEligibleHostAXWindow(oauthPopupWithoutPrefix))
        XCTAssertFalse(HostWindowCandidateEvaluator.isEligibleHostAXWindow(oauthPopupWithTitlePrefix))
        XCTAssertTrue(HostWindowCandidateEvaluator.isEligibleHostAXWindow(backgroundMainHost))

        let ordered = HostWindowCandidateEvaluator.orderedHostCandidateIndices(
            from: [oauthPopupWithoutPrefix, oauthPopupWithTitlePrefix, backgroundMainHost]
        )
        XCTAssertEqual(ordered, [2])
    }

    func testPrimaryHostBeatsFallbackWebAreaWhileFallbackRemainsEligibleSolo() {
        let fallbackWindow = HostAXWindowDescriptor(
            index: 0,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "Workspace — Antigravity",
            isFocusedWindow: true,
            isMainWindow: true,
            hasWebArea: true,
            webAreaMatch: .fallbackOnly
        )
        let primaryHostWindow = HostAXWindowDescriptor(
            index: 1,
            frameQuartz: hostBounds,
            role: "AXWindow",
            subrole: "AXStandardWindow",
            title: "ai / agy会话异常排查",
            isFocusedWindow: false,
            isMainWindow: false,
            hasWebArea: true,
            webAreaMatch: .primaryHost
        )

        XCTAssertEqual(
            HostWindowCandidateEvaluator.orderedHostCandidateIndices(from: [fallbackWindow, primaryHostWindow]),
            [1, 0]
        )
        XCTAssertEqual(
            HostWindowCandidateEvaluator.orderedHostCandidateIndices(from: [fallbackWindow]),
            [0]
        )
    }
}
