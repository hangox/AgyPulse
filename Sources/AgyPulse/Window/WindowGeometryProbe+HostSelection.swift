import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 构造无障碍窗口候选描述符所需的宿主进程上下文
struct AXWindowDescriptorContext {
    let pid: pid_t
    let focusedElement: AXUIElement?
    let mainElement: AXUIElement?
    let onScreenWindows: [ScreenWindowEntry]
}

extension WindowGeometryProbe {
    /// 探测指定无障碍窗口的 `AXWebArea` 归属分类（区分本地宿主页与外站浏览器弹窗）
    static func probeHostWebAreaMatch(
        in windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> HostWebAreaMatch {
        classifyCandidateAXWebAreas(from: windowElement, descriptor: descriptor).match
    }

    /// 判断指定无障碍窗口子树中是否存在有效 `AXWebArea`（原生文件选择框不含该节点）
    static func hasAXWebArea(
        in windowElement: AXUIElement,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> Bool {
        probeHostWebAreaMatch(in: windowElement, descriptor: descriptor) != .absent
    }

    /// 收集去重并严格过滤 `NSOpenPanel` / 无 `AXWebArea` 子窗口后的合法宿主主窗口有序列表
    static func copyOrderedHostAXWindows(
        from appElement: AXUIElement,
        onScreenWindows: [ScreenWindowEntry] = [],
        pid: pid_t = 0,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> [AXUIElement] {
        collectOrderedHostEntries(
            from: appElement,
            onScreenWindows: onScreenWindows,
            pid: pid,
            requireOnScreenMatch: false,
            descriptor: descriptor
        ).map(\.element)
    }

    /// 共享的有序宿主窗口收集与过滤核心（复用单窗与多窗两条路径）
    static func collectOrderedHostEntries(
        from appElement: AXUIElement,
        onScreenWindows: [ScreenWindowEntry],
        pid: pid_t,
        requireOnScreenMatch: Bool,
        descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    ) -> [ResolvedHostAXWindow] {
        let focusedWin = readAXElementAttribute(appElement, attribute: kAXFocusedWindowAttribute)
        let mainWin = readAXElementAttribute(appElement, attribute: kAXMainWindowAttribute)
        let rawWindows = collectUniqueAXWindows(from: appElement, focused: focusedWin, mainWin: mainWin)
        guard !rawWindows.isEmpty else { return [] }

        let basePairs = buildBaseWindowPairs(
            rawWindows: rawWindows,
            context: AXWindowDescriptorContext(
                pid: pid,
                focusedElement: focusedWin,
                mainElement: mainWin,
                onScreenWindows: onScreenWindows
            ),
            deduplicateWindowIDs: requireOnScreenMatch
        )
        guard !basePairs.isEmpty else { return [] }

        if canUseSingleMainWindowFastPath(pairs: basePairs, focusedWin: focusedWin, mainWin: mainWin) {
            let only = basePairs[0]
            let zIdx = only.desc.windowID.flatMap { wid in onScreenWindows.firstIndex { $0.windowID == wid } }
            if requireOnScreenMatch && (only.desc.windowID == nil || zIdx == nil) {
                return []
            }
            return [ResolvedHostAXWindow(element: only.element, descriptor: only.desc, windowID: only.desc.windowID, zOrderIndex: zIdx)]
        }

        let enriched = enrichEligibleDescriptors(
            from: basePairs,
            requireOnScreenMatch: requireOnScreenMatch,
            descriptor: descriptor
        )
        let orderedPairs = HostWindowCandidateEvaluator.resolveOrderedHostPairs(
            basePairs: basePairs,
            enriched: enriched
        )
        return orderedPairs.compactMap { pair in
            let desc = pair.desc
            let zIdx = desc.windowID.flatMap { wid in onScreenWindows.firstIndex { $0.windowID == wid } }
            if requireOnScreenMatch && (desc.windowID == nil || zIdx == nil) {
                return nil
            }
            return ResolvedHostAXWindow(element: pair.element, descriptor: desc, windowID: desc.windowID, zOrderIndex: zIdx)
        }
    }

    private static func buildBaseWindowPairs(
        rawWindows: [AXUIElement],
        context: AXWindowDescriptorContext,
        deduplicateWindowIDs: Bool
    ) -> [(element: AXUIElement, desc: HostAXWindowDescriptor)] {
        var usedWindowIDs: Set<Int> = []
        var result: [(element: AXUIElement, desc: HostAXWindowDescriptor)] = []
        result.reserveCapacity(rawWindows.count)
        for element in rawWindows {
            // 使用压缩后数组的连续下标 result.count，避免跳过无 frame 窗口后出现越界与错位
            guard let desc = buildAXWindowDescriptor(
                element,
                index: result.count,
                context: context,
                probeWebArea: false,
                excludingWindowIDs: deduplicateWindowIDs ? usedWindowIDs : []
            ) else {
                continue
            }
            if deduplicateWindowIDs, let wid = desc.windowID {
                usedWindowIDs.insert(wid)
            }
            result.append((element, desc))
        }
        return result
    }

    private static func enrichEligibleDescriptors(
        from pairs: [(element: AXUIElement, desc: HostAXWindowDescriptor)],
        requireOnScreenMatch: Bool,
        descriptor: any HostPlatformDescriptor
    ) -> [HostAXWindowDescriptor] {
        var result: [HostAXWindowDescriptor] = []
        result.reserveCapacity(pairs.count)
        for pair in pairs {
            let desc = pair.desc
            guard HostWindowCandidateEvaluator.isEligibleHostAXWindow(desc),
                  !requireOnScreenMatch || desc.windowID != nil,
                  desc.frameQuartz.width >= minMainWindowWidth,
                  desc.frameQuartz.height >= minMainWindowHeight else {
                continue
            }
            result.append(desc.withWebAreaMatch(probeHostWebAreaMatch(in: pair.element, descriptor: descriptor)))
        }
        return result
    }

    /// 构造共享的 `HostAXWindowDescriptor`，供主窗口筛选与原生模态弹窗探针共用（消除重复 AX 读取）
    static func buildAXWindowDescriptor(
        _ element: AXUIElement,
        index: Int,
        context: AXWindowDescriptorContext,
        probeWebArea: Bool,
        excludingWindowIDs: Set<Int> = []
    ) -> HostAXWindowDescriptor? {
        guard let bounds = readAXFrameQuartz(element) else {
            return nil
        }
        let role = readAXStringAttribute(element, attribute: kAXRoleAttribute)
        let subrole = readAXStringAttribute(element, attribute: kAXSubroleAttribute)
        let identifier = readAXStringAttribute(element, attribute: kAXIdentifierAttribute)
        let title = readAXWindowTitle(element)
        let isMinimized = readAXBoolAttribute(element, attribute: kAXMinimizedAttribute) == true
        let isModal = readAXBoolAttribute(element, attribute: kAXModalAttribute) == true
        let isFocused = context.focusedElement.map { CFEqual($0, element) } ?? false
        let isMain = context.mainElement.map { CFEqual($0, element) } ?? false
        let windowID = context.pid > 0
            ? resolveHostWindowID(
                pid: context.pid,
                preferredQuartzRect: bounds,
                in: context.onScreenWindows,
                excludingWindowIDs: excludingWindowIDs
            )
            : nil
        let webAreaMatch: HostWebAreaMatch? = probeWebArea ? probeHostWebAreaMatch(in: element) : nil
        let hasWebArea = webAreaMatch.map { $0 != .absent }

        return HostAXWindowDescriptor(
            index: index,
            frameQuartz: bounds,
            role: role,
            subrole: subrole,
            windowID: windowID,
            identifier: identifier,
            title: title,
            isMinimized: isMinimized,
            isModal: isModal,
            isFocusedWindow: isFocused,
            isMainWindow: isMain,
            hasWebArea: hasWebArea,
            webAreaMatch: webAreaMatch
        )
    }

    /// 查找指定几何矩形在屏幕 Z-Order 列表中对应的同进程下标（不限 layer，兼容浮动面板）
    static func screenZOrderIndex(
        pid: pid_t,
        preferredQuartzRect: CGRect,
        in windows: [ScreenWindowEntry]
    ) -> Int? {
        var bestIdx: Int?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, entry) in windows.enumerated() where entry.ownerPID == Int32(pid) {
            let dist = geometryDistance(entry.boundsQuartz, preferredQuartzRect)
            if dist <= maxAXGeometryMatchDistance && dist < bestDist {
                bestDist = dist
                bestIdx = idx
            }
        }
        return bestIdx
    }
}

private extension WindowGeometryProbe {
    static func canUseSingleMainWindowFastPath(
        pairs: [(element: AXUIElement, desc: HostAXWindowDescriptor)],
        focusedWin: AXUIElement?,
        mainWin: AXUIElement?
    ) -> Bool {
        guard pairs.count == 1 else { return false }
        if let focusedWin, let mainWin, !CFEqual(focusedWin, mainWin) {
            return false
        }
        let only = pairs[0].desc
        guard HostWindowCandidateEvaluator.isEligibleHostAXWindow(only),
              only.title != nil,
              only.frameQuartz.width >= 960,
              only.frameQuartz.height >= 640 else {
            return false
        }
        return true
    }

    static func collectUniqueAXWindows(
        from appElement: AXUIElement,
        focused: AXUIElement?,
        mainWin: AXUIElement?
    ) -> [AXUIElement] {
        var result: [AXUIElement] = []
        func appendIfUnique(_ candidate: AXUIElement?) {
            guard let candidate, !result.contains(where: { CFEqual($0, candidate) }) else {
                return
            }
            result.append(candidate)
        }
        appendIfUnique(focused)
        appendIfUnique(mainWin)
        var listRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &listRef) == .success,
           let windows = listRef as? [AXUIElement] {
            windows.forEach { appendIfUnique($0) }
        }
        return result
    }
}
