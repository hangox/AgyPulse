import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 单个枚举到的宿主在屏常规主窗口快照
struct HostWindowCandidateSnapshot: @unchecked Sendable {
    let windowID: Int
    let zOrderIndex: Int
    let frameCocoa: CGRect
    let frameQuartz: CGRect
    let title: String?
    let isFocused: Bool
    let isMain: Bool
    let axElement: AXUIElement?
}

/// 已解析屏幕窗口 ID 与 Z-Order 的合法宿主无障碍窗口条目
struct ResolvedHostAXWindow {
    let element: AXUIElement
    let descriptor: HostAXWindowDescriptor
    let windowID: Int?
    let zOrderIndex: Int?
}

extension WindowGeometryProbe {
    /// 通道 A（已授权辅助功能）：枚举当前屏幕上全部可见且合法的宿主常规主窗口（含焦点标记与 AX 引用）
    @MainActor static func enumerateAccessibilityHostWindows(
        pid: pid_t,
        windows: [ScreenWindowEntry],
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared
    ) -> [HostWindowCandidateSnapshot] {
        enumerateAccessibilityHostWindows(
            pid: pid,
            windows: windows,
            primaryScreenHeight: primaryScreenHeight(),
            hostProvider: hostProvider
        )
    }

    /// 后台线程安全的通道 A 重载：由调用方传入已采集的主屏高度，避免跨线程读取 `NSScreen.screens`
    static func enumerateAccessibilityHostWindows(
        pid: pid_t,
        windows: [ScreenWindowEntry],
        primaryScreenHeight screenHeight: CGFloat,
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared
    ) -> [HostWindowCandidateSnapshot] {
        let appElement = AXUIElementCreateApplication(pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: pid)
        let entries = collectOrderedHostEntries(
            from: appElement,
            onScreenWindows: windows,
            pid: pid,
            requireOnScreenMatch: true,
            descriptor: hostProvider.core.descriptor
        )
        var seenWindowIDs: Set<Int> = []
        var result: [HostWindowCandidateSnapshot] = []
        result.reserveCapacity(entries.count)
        for item in entries {
            guard let wid = item.windowID,
                  let zIdx = item.zOrderIndex,
                  seenWindowIDs.insert(wid).inserted else {
                continue
            }
            let quartzRect = item.descriptor.frameQuartz
            let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
                rect: quartzRect,
                primaryScreenHeight: screenHeight
            )
            result.append(
                HostWindowCandidateSnapshot(
                    windowID: wid,
                    zOrderIndex: zIdx,
                    frameCocoa: cocoaRect,
                    frameQuartz: quartzRect,
                    title: item.descriptor.title,
                    isFocused: item.descriptor.isFocusedWindow,
                    isMain: item.descriptor.isMainWindow,
                    axElement: item.element
                )
            )
        }
        return result.sorted(by: { $0.zOrderIndex < $1.zOrderIndex })
    }

    /// 通道 B（零权限降级）：从同进程当前屏幕可见窗口栈中按 Z-Order 枚举常规主窗口列表（排除外站弹窗标题）
    @MainActor static func enumerateCGWindowListHostWindows(
        pid: pid_t,
        windows: [ScreenWindowEntry]
    ) -> [HostWindowCandidateSnapshot] {
        enumerateCGWindowListHostWindows(
            pid: pid,
            windows: windows,
            primaryScreenHeight: primaryScreenHeight()
        )
    }

    /// 后台线程安全的通道 B 重载：由调用方传入已采集的主屏高度，避免跨线程读取 `NSScreen.screens`
    static func enumerateCGWindowListHostWindows(
        pid: pid_t,
        windows: [ScreenWindowEntry],
        primaryScreenHeight screenHeight: CGFloat
    ) -> [HostWindowCandidateSnapshot] {
        var result: [HostWindowCandidateSnapshot] = []
        for (zIdx, entry) in windows.enumerated() {
            guard entry.ownerPID == Int32(pid),
                  entry.layer == 0,
                  entry.alpha > WindowOcclusionEvaluator.minVisibleAlpha,
                  entry.boundsQuartz.width >= minMainWindowWidth,
                  entry.boundsQuartz.height >= minMainWindowHeight else {
                continue
            }
            let title = readCGWindowTitle(windowID: entry.windowID)
            if HostWindowCandidateEvaluator.isExternalBrowserPopupTitle(title) {
                continue
            }
            let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
                rect: entry.boundsQuartz,
                primaryScreenHeight: screenHeight
            )
            result.append(
                HostWindowCandidateSnapshot(
                    windowID: entry.windowID,
                    zOrderIndex: zIdx,
                    frameCocoa: cocoaRect,
                    frameQuartz: entry.boundsQuartz,
                    title: title,
                    isFocused: false,
                    isMain: false,
                    axElement: nil
                )
            )
        }
        return result
    }
}
