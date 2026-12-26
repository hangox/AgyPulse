import AppKit
import XCTest

/// XCTest 不运行 NSApplication 主循环，需要分发 AppKit 窗口状态事件才能收到真实遮挡通知。
@MainActor
func waitForPanelVisibility(_ panel: NSWindow) async throws {
    for _ in 0..<40 {
        while let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        if panel.occlusionState.contains(.visible) { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("窗口上屏后仍未收到可见通知")
}
