import AgyPulseCore
import AppKit
import ApplicationServices
import CoreGraphics
import os

/// 窗口几何快照（Cocoa 全局矩形、Quartz 原生矩形、精确 windowID、可选标题与实时路由信号）
struct WindowGeometrySnapshot {
    let windowID: Int?
    let frameCocoa: CGRect
    let frameQuartz: CGRect
    let title: String?
    let routeSignal: HostRouteSignal?
}

/// AXUIElement 与 CGWindowListCopyWindowInfo 底层窗口边界与 Z-Order 探针
public enum WindowGeometryProbe {
    static let minMainWindowWidth: CGFloat = 160
    static let minMainWindowHeight: CGFloat = 120
    static let maxAXGeometryMatchDistance: CGFloat = 80
    static let defaultWindowListCacheTtlNs: UInt64 = 180_000_000
    private static let overviewPIDsCacheTtlNs: UInt64 = 10_000_000_000

    private struct WindowList: Sendable {
        var entries: [ScreenWindowEntry] = []
        var timestamp: UInt64 = 0
    }

    private static let windowList = OSAllocatedUnfairLock(initialState: WindowList())
    private static let managerPIDs = OSAllocatedUnfairLock(initialState: Set<Int32>())
    static var cachedWindowManagerPIDs: Set<Int32> { managerPIDs.withLock { $0 } }
    @MainActor private static var cachedDockPIDs: Set<Int32> = []
    @MainActor private static var lastOverviewPIDsRefreshNs: UInt64 = 0

    @MainActor static func primaryScreenHeight() -> CGFloat {
        NSScreen.screens.first?.frame.height ?? 1080
    }

    /// 判定当前屏幕可见窗口栈是否处于调度中心（Ctrl+↑）、App Exposé（Ctrl+↓）或显示桌面接管态
    @MainActor static func isSystemDesktopOverviewActive(in windows: [ScreenWindowEntry]) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if lastOverviewPIDsRefreshNs == 0
            || nowNs < lastOverviewPIDsRefreshNs
            || (nowNs - lastOverviewPIDsRefreshNs) >= overviewPIDsCacheTtlNs {
            let managers = Set(
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager")
                    .map { Int32($0.processIdentifier) }
            )
            managerPIDs.withLock { $0 = managers }
            cachedDockPIDs = Set(
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
                    .map { Int32($0.processIdentifier) }
            )
            lastOverviewPIDsRefreshNs = nowNs
        }
        return SystemDesktopOverviewEvaluator.isSystemDesktopOverviewActive(
            windowsFrontToBack: windows,
            windowManagerPIDs: cachedWindowManagerPIDs,
            dockPIDs: cachedDockPIDs
        )
    }

    /// 位移通知只查指定宿主。多个伴随组件同一轮回调共享查询，松手复核始终取实时值。
    private struct FrameSample {
        let id: Int
        let time: TimeInterval
        let frame: CGRect
    }
    @MainActor private static var recentFrame: FrameSample?

    @MainActor static func liveFrame(windowID: Int, coalescing: Bool = false) -> CGRect? {
        guard windowID > 0 else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if coalescing, let recentFrame, recentFrame.id == windowID, now - recentFrame.time < 0.008 {
            return recentFrame.frame
        }
        guard let list = CGWindowListCopyWindowInfo(
                  [.optionIncludingWindow],
                  CGWindowID(windowID)
              ) as? [[String: Any]],
              let boundsDict = list.first?[kCGWindowBounds as String] as? NSDictionary,
              let quartzRect = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }
        let frame = ScreenCoordinateConverter.quartzToCocoa(
            rect: quartzRect,
            primaryScreenHeight: WindowGeometryProbe.primaryScreenHeight()
        )
        recentFrame = FrameSample(id: windowID, time: now, frame: frame)
        return frame
    }

    /// 仅从内存缓存查询指定窗口条目（不触发 CGWindowListCopyWindowInfo 系统调用）
    static func cachedOnScreenWindow(
        windowID: Int,
        maxAgeNs: UInt64 = defaultWindowListCacheTtlNs
    ) -> ScreenWindowEntry? {
        guard windowID > 0 else { return nil }
        return recentWindows(maxAgeNs: maxAgeNs)?.first { $0.windowID == windowID }
    }

    private static func recentWindows(maxAgeNs: UInt64) -> [ScreenWindowEntry]? {
        let now = DispatchTime.now().uptimeNanoseconds
        return windowList.withLock { cache in
            guard !cache.entries.isEmpty, now >= cache.timestamp, now - cache.timestamp < maxAgeNs else { return nil }
            return cache.entries
        }
    }

    /// 跨队列共享短期只读快照，锁内不执行窗口服务调用。实时路径仍可传 0 绕过缓存。
    static func readOnScreenWindowsFrontToBack(
        maxAgeNs: UInt64 = defaultWindowListCacheTtlNs
    ) -> [ScreenWindowEntry] {
        if let cached = recentWindows(maxAgeNs: maxAgeNs) { return cached }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var entries: [ScreenWindowEntry] = []
        entries.reserveCapacity(infoList.count)
        for entry in infoList {
            guard let windowID = (entry[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let quartzRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            entries.append(
                ScreenWindowEntry(
                    windowID: windowID,
                    ownerPID: ownerPID,
                    ownerName: ownerName,
                    layer: layer,
                    alpha: alpha,
                    boundsQuartz: quartzRect,
                    windowName: entry[kCGWindowName as String] as? String
                )
            )
        }
        windowList.withLock { [entries] cache in
            if nowNs >= cache.timestamp { cache = WindowList(entries: entries, timestamp: nowNs) }
        }
        return entries
    }

    /// 在屏幕可见窗口栈中精确解析目标主窗口 ID（优先匹配最接近 AX 几何矩形的窗体）
    static func resolveHostWindowID(
        pid: pid_t,
        preferredQuartzRect: CGRect?,
        in windows: [ScreenWindowEntry],
        excludingWindowIDs: Set<Int> = []
    ) -> Int? {
        let candidates = hostStack(pid: pid, windows: windows).candidates.compactMap { item in
            excludingWindowIDs.contains(item.entry.windowID) ? nil : item.entry
        }
        guard let preferred = preferredQuartzRect else {
            return candidates.first?.windowID
        }
        guard let best = candidates.min(by: { lhs, rhs in
            geometryDistance(lhs.boundsQuartz, preferred) < geometryDistance(rhs.boundsQuartz, preferred)
        }),
        geometryDistance(best.boundsQuartz, preferred) <= maxAXGeometryMatchDistance else {
            return nil
        }
        return best.windowID
    }

    /// 通道 A（已授权辅助功能）：遍历过滤模态框与原生文件面板后的主窗口列表，匹配 Z-Order 窗口 ID，并按需提取 AXWebArea.AXURL
    @MainActor static func readViaAccessibility(
        pid: pid_t,
        windows: [ScreenWindowEntry],
        shouldProbeRoute: Bool = true,
        cachedRouteSignal: HostRouteSignal? = nil,
        hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared
    ) -> WindowGeometrySnapshot? {
        let appElement = AXUIElementCreateApplication(pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: pid)
        let descriptor = hostProvider.core.descriptor
        for winElement in copyOrderedHostAXWindows(
            from: appElement,
            onScreenWindows: windows,
            pid: pid,
            descriptor: descriptor
        ) {
            guard let quartzRect = readAXWindowBoundsQuartz(winElement),
                  let resolvedWindowID = resolveHostWindowID(
                      pid: pid,
                      preferredQuartzRect: quartzRect,
                      in: windows
                  ) else {
                continue
            }
            let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
                rect: quartzRect,
                primaryScreenHeight: primaryScreenHeight()
            )
            let windowTitle = readAXWindowTitle(winElement)
            let routeSignal = (shouldProbeRoute && descriptor.supportsWindowURLRouteSignal)
                ? readAXWebAreaRouteSignal(
                    from: winElement,
                    windowFrameQuartz: quartzRect,
                    windowTitle: windowTitle
                )
                : cachedRouteSignal
            return WindowGeometrySnapshot(
                windowID: resolvedWindowID,
                frameCocoa: cocoaRect,
                frameQuartz: quartzRect,
                title: windowTitle,
                routeSignal: routeSignal
            )
        }
        return nil
    }

    /// 通道 B（零权限降级）：从同进程当前屏幕可见窗口中按面积优先锁定主窗口（过滤文件选择框/弹窗）
    @MainActor static func readViaCGWindowList(
        pid: pid_t,
        windows: [ScreenWindowEntry]
    ) -> WindowGeometrySnapshot? {
        guard let entry = WindowOcclusionEvaluator.selectPrimaryHostWindow(
            pid: Int32(pid),
            minWidth: minMainWindowWidth,
            minHeight: minMainWindowHeight,
            windowsFrontToBack: windows,
            windowManagerPIDs: cachedWindowManagerPIDs
        ) else {
            return nil
        }
        let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
            rect: entry.boundsQuartz,
            primaryScreenHeight: primaryScreenHeight()
        )
        let rawTitle = cleanTitle(of: entry)
        return WindowGeometrySnapshot(
            windowID: entry.windowID,
            frameCocoa: cocoaRect,
            frameQuartz: entry.boundsQuartz,
            title: rawTitle,
            routeSignal: nil
        )
    }

    static func hostStack(pid: pid_t, windows: [ScreenWindowEntry]) -> HostWindowStack {
        HostWindowStack(
            pid: pid, windows: windows, minWidth: minMainWindowWidth, minHeight: minMainWindowHeight,
            windowManagerPIDs: cachedWindowManagerPIDs
        )
    }

    static func cleanTitle(of entry: ScreenWindowEntry) -> String? {
        guard let rawName = entry.windowName else { return nil }
        let cleanTitle = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanTitle.isEmpty ? nil : cleanTitle
    }

    static func geometryDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        abs(lhs.midX - rhs.midX)
            + abs(lhs.midY - rhs.midY)
            + abs(lhs.width - rhs.width)
            + abs(lhs.height - rhs.height)
    }
}

// MARK: - Accessibility 属性读取

extension WindowGeometryProbe {
    static func readAXElementAttribute(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success,
              let valueRef,
              CFGetTypeID(valueRef) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(valueRef, to: AXUIElement.self)
    }

    static func readAXBoolAttribute(_ element: AXUIElement, attribute: String) -> Bool? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return nil
        }
        return (valueRef as? NSNumber)?.boolValue
    }

    static func readAXStringAttribute(_ element: AXUIElement, attribute: String) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return nil
        }
        return valueRef as? String
    }

    static func readAXStringArrayAttribute(_ element: AXUIElement, attribute: String) -> [String] {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return []
        }
        if let arr = valueRef as? [String] {
            return arr
        }
        if let single = valueRef as? String, !single.isEmpty {
            return [single]
        }
        return []
    }

    static func readAXWindowTitle(_ windowElement: AXUIElement) -> String? {
        guard let rawTitle = readAXStringAttribute(windowElement, attribute: kAXTitleAttribute) else {
            return nil
        }
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func readAXURLStringAttribute(_ element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &valueRef) == .success,
              let valueRef else {
            return nil
        }
        return urlString(valueRef)
    }

    static func urlString(_ valueRef: AnyObject?) -> String? {
        if let url = valueRef as? URL { return url.absoluteString }
        if let nsURL = valueRef as? NSURL { return nsURL.absoluteString }
        return valueRef as? String
    }

    static func readAXChildrenAttribute(_ element: AXUIElement) -> [AXUIElement] {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &valueRef) == .success,
              let children = valueRef as? [AXUIElement] else {
            return []
        }
        return children
    }

    /// 单次 IPC 读取元素 AXFrame（Quartz 全局坐标），不可用时回退 Position + Size
    static func readAXFrameQuartz(_ element: AXUIElement) -> CGRect? {
        var rect = CGRect.zero
        if readAXValue(element, attribute: "AXFrame", type: .cgRect, into: &rect) {
            return rect
        }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard readAXValue(element, attribute: kAXPositionAttribute, type: .cgPoint, into: &origin),
              readAXValue(element, attribute: kAXSizeAttribute, type: .cgSize, into: &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private static func readAXValue<T: BitwiseCopyable>(
        _ element: AXUIElement,
        attribute: String,
        type: AXValueType,
        into outValue: inout T
    ) -> Bool {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
              let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else {
            return false
        }
        return AXValueGetValue(unsafeDowncast(ref, to: AXValue.self), type, &outValue)
    }

    static func readAXWindowBoundsQuartz(_ windowElement: AXUIElement) -> CGRect? {
        guard let rect = readAXFrameQuartz(windowElement),
              rect.width >= minMainWindowWidth,
              rect.height >= minMainWindowHeight else {
            return nil
        }
        return rect
    }
}
