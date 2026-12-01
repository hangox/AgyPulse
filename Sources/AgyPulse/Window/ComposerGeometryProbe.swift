import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// Antigravity 聊天输入框 AX 节点缓存、参数化高速重绑与 @ / 弹窗避让探针
@MainActor
final class ComposerGeometryProbe {
    static let composerDOMIdentifier = "antigravity.agentSidePanelInputBox"
    static let composerCSSClassHint = "surface-composer"
    static let coldProbeRetryCooldownNs: UInt64 = 250_000_000
    static let minValidWidth: CGFloat = 180
    static let minValidHeight: CGFloat = 40
    static let parentAncestorSearchDepth = 8
    static let popupProbeThrottleNs: UInt64 = 4_000_000_000
    static let popupRecoveryThrottleNs: UInt64 = 300_000_000
    static let floatingControlProbeThrottleNs: UInt64 = 3_500_000_000
    static let floatingControlActiveThrottleNs: UInt64 = 220_000_000
    static let expansionRecheckThrottleNs: UInt64 = 3_000_000_000

    struct CandidateMatch {
        let webArea: AXUIElement
        let composerElement: AXUIElement
        let stackWrapperElement: AXUIElement?
        let descriptor: ComposerCandidateDescriptor
    }

    var cachedPID: pid_t = 0
    var cachedHostWindowID: Int?
    var cachedWebArea: AXUIElement?
    var cachedComposerElement: AXUIElement?
    var cachedStackWrapperElement: AXUIElement?
    private var manualAXEnabledPIDs: Set<pid_t> = []
    private var lastFailedColdProbeNs: UInt64 = 0
    var lastPopupProbeUptimeNs: UInt64 = 0
    var cachedPopupObscured = false
    var lastFloatingControlProbeUptimeNs: UInt64 = 0
    var cachedFloatingControlQuartz: CGRect?
    var lastComposerRectQuartz: CGRect?
    var lastWrapperRectQuartz: CGRect?
    var lastExpandedEffectiveQuartz: CGRect?
    var lastExpansionProbeUptimeNs: UInt64 = 0
    var staleHoverGhostSignatures: Set<ComposerHoverGhostSignature> = []

    struct ProbeOptions {
        let forceRebind: Bool
        let forcePopupCheck: Bool
        let forceFloatingControlCheck: Bool
        let isHostActive: Bool
        let expectedBarHeight: CGFloat
        let pointerQuartz: CGPoint?
        let isPointerOnStatusBar: Bool
    }

    /// 探测指定宿主窗口内当前活跃聊天输入框在全局 Cocoa 坐标系下的真实矩形（默认 350ms 节流弹窗扫描，热路径零 Portal 遍历）
    func probe(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        forceRebind: Bool = false,
        forcePopupCheck: Bool = false,
        forceFloatingControlCheck: Bool = false,
        isHostActive: Bool = true,
        expectedBarHeight: CGFloat = ComposerStatusBarLayoutCalculator.barHeight,
        pointerQuartz: CGPoint? = nil,
        isPointerOnStatusBar: Bool = false
    ) -> ComposerAnchorSnapshot? {
        guard pid > 0, hostWindowID > 0 else {
            resetCache()
            return nil
        }

        if cachedPID != pid || cachedHostWindowID != hostWindowID {
            clearCachedNodes()
        }

        let options = ProbeOptions(
            forceRebind: forceRebind,
            forcePopupCheck: forcePopupCheck,
            forceFloatingControlCheck: forceFloatingControlCheck,
            isHostActive: isHostActive,
            expectedBarHeight: expectedBarHeight,
            pointerQuartz: pointerQuartz,
            isPointerOnStatusBar: isPointerOnStatusBar
        )
        if !forceRebind,
           cachedComposerElement != nil,
           let fastSnapshot = resolveSnapshotFromCachedNodes(
               pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
           ) {
            return fastSnapshot
        }

        return rebindWithFallbackIfNeeded(
            pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
        )
    }

    /// 清空全部缓存的 AX 句柄（隐藏、失焦或宿主切换时调用）
    func resetCache() {
        cachedPID = 0
        cachedHostWindowID = nil
        lastFailedColdProbeNs = 0
        clearCachedNodes()
    }

    func searchComposerTextFields(in webArea: AXUIElement) -> [AXUIElement] {
        let predicate: [String: Any] = [
            "AXDirection": "AXDirectionNext",
            "AXImmediateDescendantsOnly": false,
            "AXResultsLimit": 24,
            "AXSearchKey": "AXTextFieldSearchKey",
        ]
        var resultRef: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(
            webArea,
            "AXUIElementsForSearchPredicate" as CFString,
            predicate as CFDictionary,
            &resultRef
        )
        guard err == .success, let found = resultRef as? [AXUIElement] else {
            return []
        }
        return found
    }

    func isValidComposerFrame(_ rect: CGRect, insideHostQuartz host: CGRect) -> Bool {
        guard rect.width >= Self.minValidWidth,
              rect.height >= Self.minValidHeight,
              rect.width <= host.width + 8,
              rect.height <= host.height + 8 else {
            return false
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return host.insetBy(dx: -8, dy: -8).contains(center)
    }
}

private struct FallbackComposerNodes {
    let webArea: AXUIElement?
    let composer: AXUIElement
    let wrapper: AXUIElement?
}

private extension ComposerGeometryProbe {
    func clearCachedNodes() {
        cachedWebArea = nil
        cachedComposerElement = nil
        cachedStackWrapperElement = nil
        lastPopupProbeUptimeNs = 0
        cachedPopupObscured = false
        lastFloatingControlProbeUptimeNs = 0
        cachedFloatingControlQuartz = nil
        lastComposerRectQuartz = nil
        lastWrapperRectQuartz = nil
        lastExpandedEffectiveQuartz = nil
        lastExpansionProbeUptimeNs = 0
        staleHoverGhostSignatures.removeAll()
    }

    func rebindWithFallbackIfNeeded(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        options: ProbeOptions
    ) -> ComposerAnchorSnapshot? {
        let fallbackNodes: FallbackComposerNodes? = cachedComposerElement.flatMap { composer in
            guard options.forceRebind else { return nil }
            return FallbackComposerNodes(webArea: cachedWebArea, composer: composer, wrapper: cachedStackWrapperElement)
        }

        clearCachedNodes()
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !options.forceRebind,
           nowNs >= lastFailedColdProbeNs,
           (nowNs - lastFailedColdProbeNs) < Self.coldProbeRetryCooldownNs {
            return nil
        }

        if rebindComposerNodes(pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz),
           let reboundSnapshot = resolveSnapshotFromCachedNodes(
               pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
           ) {
            return reboundSnapshot
        }

        clearCachedNodes()
        if let fallbackNodes {
            cachedPID = pid
            cachedHostWindowID = hostWindowID
            cachedWebArea = fallbackNodes.webArea
            cachedComposerElement = fallbackNodes.composer
            cachedStackWrapperElement = fallbackNodes.wrapper
            if let fallbackSnapshot = resolveSnapshotFromCachedNodes(
                pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
            ) {
                return fallbackSnapshot
            }
            clearCachedNodes()
        }
        lastFailedColdProbeNs = nowNs
        return nil
    }

    func resolveSnapshotFromCachedNodes(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        options: ProbeOptions
    ) -> ComposerAnchorSnapshot? {
        guard let composer = cachedComposerElement,
              let composerRect = WindowGeometryProbe.readAXFrameQuartz(composer),
              isValidComposerFrame(composerRect, insideHostQuartz: hostFrameQuartz) else {
            return nil
        }

        let effectiveQuartz = resolveEffectiveComposerRect(
            composer: composer,
            composerRect: composerRect,
            hostFrameQuartz: hostFrameQuartz,
            forceRebind: options.forceRebind
        )

        let obscured = resolvePopupOverlapWithThrottle(
            pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz,
            effectiveQuartz: effectiveQuartz, options: options
        )
        let primaryScreenHeight = WindowGeometryProbe.primaryScreenHeight()
        let floatingControlCocoa = obscured ? nil : resolveFloatingControlWithThrottle(
            pid: pid,
            hostFrameQuartz: hostFrameQuartz,
            effectiveQuartz: effectiveQuartz,
            options: options
        ).map {
            ScreenCoordinateConverter.quartzToCocoa(
                rect: $0,
                primaryScreenHeight: primaryScreenHeight
            )
        }
        let cocoaRect = ScreenCoordinateConverter.quartzToCocoa(
            rect: effectiveQuartz,
            primaryScreenHeight: primaryScreenHeight
        )
        return ComposerAnchorSnapshot(
            composerFrameCocoa: cocoaRect,
            hostWindowID: hostWindowID,
            isObscuredByPopup: obscured,
            floatingCenterControlFrameCocoa: floatingControlCocoa
        )
    }

    func rebindComposerNodes(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect
    ) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        guard let hostWindow = findMatchingAXWindow(from: appElement, hostFrameQuartz: hostFrameQuartz) else {
            return false
        }
        let webAreas = WindowGeometryProbe.collectCandidateAXWebAreas(from: hostWindow)
        guard !webAreas.isEmpty else {
            return false
        }

        var allMatches: [CandidateMatch] = []
        for webArea in webAreas {
            if WindowGeometryProbe.readAXChildrenAttribute(webArea).isEmpty {
                enableManualAccessibilityIfNeeded(appElement: appElement, pid: pid)
                continue
            }
            let matches = collectComposerCandidates(
                in: webArea,
                hostFrameQuartz: hostFrameQuartz,
                startingID: allMatches.count
            )
            allMatches.append(contentsOf: matches)
        }
        guard let bestMatch = selectGlobalBestCandidate(
            from: allMatches,
            hostFrameQuartz: hostFrameQuartz
        ) else {
            return false
        }
        cachedPID = pid
        cachedHostWindowID = hostWindowID
        cachedWebArea = bestMatch.webArea
        cachedComposerElement = bestMatch.composerElement
        cachedStackWrapperElement = bestMatch.stackWrapperElement
        return true
    }

    func findMatchingAXWindow(
        from appElement: AXUIElement,
        hostFrameQuartz: CGRect
    ) -> AXUIElement? {
        let windows = WindowGeometryProbe.copyOrderedHostAXWindows(from: appElement)
        var bestWin: AXUIElement?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for win in windows {
            guard let bounds = WindowGeometryProbe.readAXFrameQuartz(win) else { continue }
            let dist = WindowGeometryProbe.geometryDistance(bounds, hostFrameQuartz)
            if dist <= WindowGeometryProbe.maxAXGeometryMatchDistance && dist < bestDist {
                bestDist = dist
                bestWin = win
            }
        }
        return bestWin ?? windows.first
    }

    func enableManualAccessibilityIfNeeded(appElement: AXUIElement, pid: pid_t) {
        guard !manualAXEnabledPIDs.contains(pid) else { return }
        manualAXEnabledPIDs.insert(pid)
        _ = AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
    }
}
