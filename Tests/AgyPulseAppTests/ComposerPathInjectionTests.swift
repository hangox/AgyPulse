@testable import AgyPulse
import AgyPulseCore
import AppKit
import SwiftUI
import XCTest

@MainActor
private final class TestPathClipboard: PathClipboard {
    var value = "原始内容"
    var changeCount = 0
    var failWrite = false
    var transientWrites: [Bool] = []

    func snapshot() -> String? { value }
    func clear() {
        value = ""
        changeCount += 1
    }

    func write(_ payload: String, transient: Bool) -> Bool {
        transientWrites.append(transient)
        changeCount += 1
        guard !failWrite else { return false }
        value = payload
        return true
    }

    func restore(_ snapshot: String) {
        changeCount += 1
        value = snapshot
    }
}

@MainActor
final class ComposerPathInjectionTests: XCTestCase {
    func testSerializesReentrantRequestsAndRestoresFirstSnapshot() async {
        let board = TestPathClipboard()
        let transaction = ComposerClipboardTransaction(board: board)
        var second: Task<ComposerInjectionResult, Never>?
        var started = false
        let first = await transaction.run(count: 1) {
            PathPasteRequest(payload: "/a") { _ in
                second = Task {
                    started = true
                    return await transaction.run(count: 1) {
                        PathPasteRequest(payload: "/b") { _ in true }
                    }
                }
                while !started { await Task.yield() }
                XCTAssertEqual(board.value, "/a")
                return true
            }
        }
        let next = await second?.value
        XCTAssertEqual(first, .inserted(count: 1))
        XCTAssertEqual(next, .inserted(count: 1))
        XCTAssertEqual(board.value, "/b")
        transaction.restoreIfOwned()
        XCTAssertEqual(board.value, "原始内容")
    }

    func testFailedWriteAfterClearRestoresClipboard() async {
        let board = TestPathClipboard()
        let transaction = ComposerClipboardTransaction(board: board)
        board.failWrite = true
        let result = await transaction.run(count: 1) {
            PathPasteRequest(payload: "/file") { _ in XCTFail("写入失败后不应调用粘贴"); return true }
        }
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(board.value, "")
        transaction.restoreIfOwned()
        XCTAssertEqual(board.value, "原始内容")
    }

    func testFocusFailureAndUnconfirmedPasteLeavePermanentPlainText() async {
        let board = TestPathClipboard()
        let transaction = ComposerClipboardTransaction(board: board)
        let noFocus = await transaction.run(count: 1) { PathPasteRequest(payload: "/photo.png") }
        XCTAssertEqual(noFocus, .copiedFallback(count: 1))
        let unverified = await transaction.run(count: 2) {
            PathPasteRequest(payload: "/a\n/b") { _ in false }
        }
        XCTAssertEqual(unverified, .copiedFallback(count: 2))
        transaction.restoreIfOwned()
        XCTAssertEqual(board.transientWrites, [false, true, false])
        XCTAssertEqual(board.value, "/a\n/b")
    }

    func testNewUserCopyWinsDuringVerificationAndDelayedRestore() async {
        let board = TestPathClipboard()
        let transaction = ComposerClipboardTransaction(board: board)
        for success in [true, false] {
            let result = await transaction.run(count: 1) {
                PathPasteRequest(payload: "/a") { _ in
                    board.restore("用户刚刚复制的内容")
                    return success
                }
            }
            XCTAssertEqual(result, success ? .inserted(count: 1) : .failed)
            transaction.restoreIfOwned()
            XCTAssertEqual(board.value, "用户刚刚复制的内容")
        }
    }

    func testStaleMenuAndUserCopyDuringFocusAreRejected() async {
        let board = TestPathClipboard()
        let transaction = ComposerClipboardTransaction(board: board)
        let stale = await transaction.run(count: 1, expectedVersion: 9) {
            XCTFail("剪贴板已变化，不能激活宿主")
            return PathPasteRequest(payload: "/old")
        }
        XCTAssertEqual(stale, .failed)
        let changed = await transaction.run(count: 1) {
            board.restore("新内容")
            return PathPasteRequest(payload: "/new")
        }
        XCTAssertEqual(changed, .failed)
        XCTAssertEqual(board.value, "新内容")
        XCTAssertTrue(board.transientWrites.isEmpty)
    }

    func testExactPayloadAndSelectionAreRequired() {
        func matches(_ after: String?) -> Bool {
            ComposerPathDropFormatter.confirmsInsertion(
                before: "已有/a，选区。", after: after, payload: "/a\n/b\n", prefix: "已有/a，", suffix: "。"
            )
        }
        XCTAssertFalse(ComposerPathDropFormatter.confirmsInsertion(
            before: "/a", after: "/a ", payload: "/a ", prefix: "", suffix: ""
        ))
        XCTAssertFalse(matches(nil))
        XCTAssertFalse(matches("已有/a，选区。"))
        XCTAssertFalse(matches("已有/a，修改。"))
        XCTAssertFalse(matches("已有/a，/a。"))
        XCTAssertFalse(matches("已有/a，/a\n/b2。"))
        XCTAssertTrue(matches("已有/a，/a\n/b\n。"))
        XCTAssertTrue(matches("已有/a，/a\n/b。"))
    }

    func testLocalOnlyAndDeduplication() throws {
        let urls = try ["https://example.org/a", "file://server/path", "file:///tmp/a.png", "file:///tmp/a.png"]
            .map { try XCTUnwrap(URL(string: $0)) }
        XCTAssertTrue(ComposerPasteboardPathExtractor.resolve(Array(urls.prefix(2))).isEmpty)
        let items = ComposerPasteboardPathExtractor.resolve(urls)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items.first?.path.hasSuffix("/a.png") == true)
    }

    func testReceiverFollowsBarAndHidesDuringAvoidance() throws {
        let controller = ComposerStatusBarController { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        let panel = try XCTUnwrap(controller.dropReceiver?.panel)
        let bar = CGRect(x: 80, y: 140, width: 420, height: 32)
        func layout(_ gap: ComposerStatusBarSplitGap? = nil) -> ComposerStatusBarLayout {
            ComposerStatusBarLayout(
                barFrameCocoa: bar, panelEnvelopeFrame: bar, barRectInPanel: CGRect(origin: .zero, size: bar.size),
                availableWidth: bar.width, splitGap: gap
            )
        }
        controller.currentLayout = layout()
        controller.panel.applyManagedFrame(bar)
        controller.panel.orderFrontRegardless()
        controller.syncDropReceiver()
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame, bar)
        XCTAssertEqual(panel.level, controller.panel.level)
        XCTAssertFalse(panel.canBecomeKey || panel.canBecomeMain || panel.ignoresMouseEvents)
        if NSScreen.screens.isEmpty {
            XCTAssertTrue(controller.companionWindowNumbers.allSatisfy { $0 > 0 })
        } else {
            XCTAssertGreaterThan(panel.windowNumber, 0)
            XCTAssertTrue(controller.companionWindowNumbers.contains(panel.windowNumber))
        }
        controller.syncMousePassthrough(at: CGPoint(x: bar.midX, y: bar.midY))
        XCTAssertFalse(controller.panel.ignoresMouseEvents)
        controller.recordLeftPress(inside: false)
        XCTAssertTrue(controller.panel.ignoresMouseEvents)
        controller.currentLayout = layout(ComposerStatusBarSplitGap(gapMinXInBar: 180, gapMaxXInBar: 220))
        controller.syncDropReceiver()
        XCTAssertFalse(panel.isVisible)
        controller.currentLayout = layout()
        controller.syncDropReceiver()
        XCTAssertTrue(panel.isVisible)
        controller.hideForExternalWindowOcclusion()
        XCTAssertFalse(panel.isVisible)
        controller.panel.orderFrontRegardless()
        controller.syncDropReceiver()
        XCTAssertTrue(panel.isVisible)
        controller.fadeOutForPopupAvoidance()
        XCTAssertFalse(panel.isVisible)
        controller.hidePanelKeepingState()
        XCTAssertFalse(panel.isVisible)
    }

    func testCodexHasNoReceiver() {
        let controller = ComposerStatusBarController(hostProvider: CodexWindowProvider.shared) { EmptyView() }
        defer { controller.tearDown(destroyPanel: true) }
        XCTAssertNil(controller.dropReceiver)
    }
}
