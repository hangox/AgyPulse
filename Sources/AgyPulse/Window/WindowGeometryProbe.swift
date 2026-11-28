import AgyPulseCore
import AppKit
import ApplicationServices
import CoreGraphics

/// 窗口几何快照（Cocoa 全局矩形、Quartz 原生矩形、精确 windowID、可选标题与实时路由信号）
struct WindowGeometrySnapshot {
    let windowID: Int?
    let frameCocoa: CGRect
    let frameQuartz: CGRect
    let title: String?
    let routeSignal: HostRouteSignal?
}

/// AXUIElement 与 CGWindowListCopyWindowInfo 底层窗口边界与 Z-Order 探针
@MainActor
enum WindowGeometryProbe {
    static let minMainWindowWidth: CGFloat = 160
    static let minMainWindowHeight: CGFloat = 120
    static let maxAXGeometryMatchDistance: CGFloat = 80
    static let defaultWindowListCacheTtlNs: UInt64 = 180_000_000
    private static let overviewPIDsCacheTtlNs: UInt64 = 10_000_000_000

    private static var cachedOnScreenWindows: [ScreenWindowEntry] = []
    private static var lastOnScreenWindowsReadNs: UInt64 = 0
    private static var cachedWindowManagerPIDs: Set<Int32> = []
    private static var cachedDockPIDs: Set<Int32> = []
    private static var lastOverviewPIDsRefreshNs: UInt64 = 0

    static func primaryScreenHeight() -> CGFloat {
        NSScreen.screens.first?.frame.height ?? 1080
    }

    /// 判定当前屏幕可见窗口栈是否处于调度中心（Ctrl+↑）、App Exposé（Ctrl+↓）或显示桌面接管态
    static func isSystemDesktopOverviewActive(in windows: [ScreenWindowEntry]) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if lastOverviewPIDsRefreshNs == 0
            || nowNs < lastOverviewPIDsRefreshNs
            || (nowNs - lastOverviewPIDsRefreshNs) >= overviewPIDsCacheTtlNs {
            cachedWindowManagerPIDs = Set(
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager")
                    .map { Int32($0.processIdentifier) }
            )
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

    /// 仅从内存缓存查询指定窗口条目（不触发 CGWindowListCopyWindowInfo 系统调用）
    static func cachedOnScreenWindow(
        windowID: Int,
        maxAgeNs: UInt64 = defaultWindowListCacheTtlNs
    ) -> ScreenWindowEntry? {
        guard windowID > 0, !cachedOnScreenWindows.isEmpty else { return nil }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        guard nowNs >= lastOnScreenWindowsReadNs,
              (nowNs - lastOnScreenWindowsReadNs) < maxAgeNs else {
            return nil
        }
        return cachedOnScreenWindows.first { $0.windowID == windowID }
    }

    /// 一次性读取当前屏幕按 Z-Order 从前到后排列的可见窗口列表（默认共享 100ms 短 TTL 缓存，事件实时路径可传 0 绕过）
    static func readOnScreenWindowsFrontToBack(
        maxAgeNs: UInt64 = defaultWindowListCacheTtlNs
    ) -> [ScreenWindowEntry] {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if maxAgeNs > 0,
           !cachedOnScreenWindows.isEmpty,
           nowNs >= lastOnScreenWindowsReadNs,
           (nowNs - lastOnScreenWindowsReadNs) < maxAgeNs {
            return cachedOnScreenWindows
        }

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
                    boundsQuartz: quartzRect
                )
            )
        }
        cachedOnScreenWindows = entries
        lastOnScreenWindowsReadNs = nowNs
        return entries
    }

    /// 在屏幕可见窗口栈中精确解析目标主窗口 ID（优先匹配最接近 AX 几何矩形的窗体）
    static func resolveHostWindowID(
        pid: pid_t,
        preferredQuartzRect: CGRect?,
        in windows: [ScreenWindowEntry]
    ) -> Int? {
        let candidates = windows.filter { entry in
            entry.ownerPID == Int32(pid)
                && entry.layer == 0
                && entry.boundsQuartz.width >= minMainWindowWidth
                && entry.boundsQuartz.height >= minMainWindowHeight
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
    static func readViaAccessibility(
        pid: pid_t,
        windows: [ScreenWindowEntry],
        shouldProbeRoute: Bool = true,
        cachedRouteSignal: HostRouteSignal? = nil
    ) -> WindowGeometrySnapshot? {
        let appElement = AXUIElementCreateApplication(pid)
        for winElement in copyOrderedHostAXWindows(from: appElement, onScreenWindows: windows, pid: pid) {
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
            let routeSignal = shouldProbeRoute
                ? readAXWebAreaRouteSignal(from: winElement)
                : cachedRouteSignal
            return WindowGeometrySnapshot(
                windowID: resolvedWindowID,
                frameCocoa: cocoaRect,
                frameQuartz: quartzRect,
                title: readAXWindowTitle(winElement),
                routeSignal: routeSignal
            )
        }
        return nil
    }

    /// 通道 B（零权限降级）：从同进程当前屏幕可见窗口中按面积优先锁定主窗口（过滤文件选择框/弹窗）
    static func readViaCGWindowList(
        pid: pid_t,
        windows: [ScreenWindowEntry]
    ) -> WindowGeometrySnapshot? {
        guard let entry = WindowOcclusionEvaluator.selectPrimaryHostWindow(
            pid: Int32(pid),
            minWidth: minMainWindowWidth,
            minHeight: minMainWindowHeight,
            windowsFrontToBack: windows
        ) else {
            return nil
        }
        let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
            rect: entry.boundsQuartz,
            primaryScreenHeight: primaryScreenHeight()
        )
        let rawTitle = readCGWindowTitle(windowID: entry.windowID)
        return WindowGeometrySnapshot(
            windowID: entry.windowID,
            frameCocoa: cocoaRect,
            frameQuartz: entry.boundsQuartz,
            title: rawTitle,
            routeSignal: nil
        )
    }

    private static func readCGWindowTitle(windowID: Int) -> String? {
        guard let list = CGWindowListCopyWindowInfo(
            [.optionIncludingWindow],
            CGWindowID(windowID)
        ) as? [[String: Any]],
        let rawName = list.first?[kCGWindowName as String] as? String else {
            return nil
        }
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

// MARK: - Accessibility AXWebArea.AXURL 路由提取与属性读取

extension WindowGeometryProbe {
    private static let ignoredSubtreeRoles: Set<String> = [
        "AXOutline", "AXTable", "AXMenu", "AXMenuBar",
        "AXToolbar", "AXStaticText", "AXImage", "AXButton",
    ]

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

    /// 浅层有界 BFS 收集全部候选 AXWebArea（本地 127.0.0.1/localhost 主宿主页优先，避免被内嵌浏览器页面截胡）
    static func collectCandidateAXWebAreas(from windowElement: AXUIElement) -> [AXUIElement] {
        let maxDepth = 12
        let maxVisitedNodes = 150
        var queue: [(element: AXUIElement, depth: Int)] = [(windowElement, 0)]
        var cursor = 0
        var primaryHostAreas: [AXUIElement] = []
        var secondaryHttpAreas: [AXUIElement] = []
        var fallbackAreas: [AXUIElement] = []

        while cursor < queue.count && cursor < maxVisitedNodes {
            let current = queue[cursor]
            cursor += 1
            let role = readAXStringAttribute(current.element, attribute: kAXRoleAttribute)
            if role == "AXWebArea" {
                let urlText = readAXURLStringAttribute(current.element) ?? ""
                if isLoopbackHostURL(urlText) {
                    primaryHostAreas.append(current.element)
                } else if urlText.hasPrefix("http://") || urlText.hasPrefix("https://") {
                    secondaryHttpAreas.append(current.element)
                } else if !readAXChildrenAttribute(current.element).isEmpty {
                    fallbackAreas.append(current.element)
                }
                continue
            }
            if let role, ignoredSubtreeRoles.contains(role) {
                continue
            }
            guard current.depth < maxDepth else { continue }
            for child in readAXChildrenAttribute(current.element) {
                if queue.count >= maxVisitedNodes { break }
                queue.append((child, current.depth + 1))
            }
        }
        return primaryHostAreas + secondaryHttpAreas + fallbackAreas
    }

    /// 从主窗口 AXWebArea.AXURL 提取当前活跃会话路由信号
    static func readAXWebAreaRouteSignal(from windowElement: AXUIElement) -> HostRouteSignal? {
        for webArea in collectCandidateAXWebAreas(from: windowElement) {
            if let urlText = readAXURLStringAttribute(webArea),
               let signal = ActiveSessionResolver.parseHostRouteSignal(fromAXURL: urlText) {
                return signal
            }
        }
        return nil
    }

    private static func isLoopbackHostURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("https://127.0.0.1")
            || lower.hasPrefix("http://127.0.0.1")
            || lower.hasPrefix("https://localhost")
            || lower.hasPrefix("http://localhost")
    }

    static func readAXURLStringAttribute(_ element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &valueRef) == .success,
              let valueRef else {
            return nil
        }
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
