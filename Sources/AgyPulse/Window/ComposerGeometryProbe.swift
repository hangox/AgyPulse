import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 宿主聊天输入框 AX 节点缓存、参数化高速重绑与 @ / 弹窗避让探针（支持 Antigravity 与 ChatGPT/Codex）
public final class ComposerGeometryProbe {
    static let composerDOMIdentifier = "antigravity.agentSidePanelInputBox"
    static let composerCSSClassHint = "surface-composer"
    static let codexLiveHintsThrottleNs: UInt64 = 600_000_000
    static let coldProbeRetryCooldownNs: UInt64 = 320_000_000
    private var failedAttempts = 0
    static let minForcedPopupIntervalNs: UInt64 = 360_000_000
    static let minForcedFloatingIntervalNs: UInt64 = 400_000_000
    static let minForcedExposureIntervalNs: UInt64 = 320_000_000
    static let minValidWidth: CGFloat = 180
    static let minValidHeight: CGFloat = 40
    static let parentAncestorSearchDepth = 8
    static let popupProbeThrottleNs: UInt64 = 4_000_000_000
    static let popupRecoveryThrottleNs: UInt64 = 300_000_000
    static let floatingControlProbeThrottleNs: UInt64 = 3_500_000_000
    static let floatingControlActiveThrottleNs: UInt64 = 220_000_000
    static let expansionRecheckThrottleNs: UInt64 = 3_000_000_000
    static let exposureProbeThrottleNs: UInt64 = 600_000_000

    static func retryDelay(failures: Int) -> UInt64 {
        coldProbeRetryCooldownNs << min(3, max(0, failures - 2))
    }

    public struct CandidateMatch {
        let webArea: AXUIElement
        let composerElement: AXUIElement
        let textFieldElement: AXUIElement
        let stackWrapperElement: AXUIElement?
        let descriptor: ComposerCandidateDescriptor
    }

    let hostProvider: any HostWindowProvider
    var screenHeight: CGFloat = 0
    // 每次同步解算单独持有，重绑、取消和提前返回都不能复用上一轮的可见性。
    var roundNodes = AXProbeNodes()
    var lastFloatingComposerRect: CGRect?
    var cachedScrollButton: AXUIElement?
    var cachedScrollButtonSince: TimeInterval?
    var cachedPID: pid_t = 0
    var cachedHostWindowID: Int?
    var cachedWebArea: AXUIElement?
    var cachedComposerElement: AXUIElement?
    var cachedTextFieldElement: AXUIElement?
    var cachedStackWrapperElement: AXUIElement?
    var cachedCandidateSignals = ComposerSemanticSignals()
    private var lastFailedColdProbeNs: UInt64 = 0
    var lastExposureProbeUptimeNs: UInt64 = 0
    var cachedComposerExposed = true
    var cachedComposerExclusionVerified = false
    var popupScan = ComposerPopupGate()
    var floatingScan = ComposerTreeScanGate()
    var lastPopupProbeUptimeNs: UInt64 = 0
    var cachedPopupObscured = false
    var lastFloatingControlProbeUptimeNs: UInt64 = 0
    var cachedFloatingControlQuartz: CGRect?
    var lastComposerRectQuartz: CGRect?
    var lastWrapperRectQuartz: CGRect?
    var lastExpandedEffectiveQuartz: CGRect?
    var lastExpansionProbeUptimeNs: UInt64 = 0
    var lastCodexHintsProbeUptimeNs: UInt64 = 0
    var cachedCodexLiveHints: CodexComposerLiveHints?
    var staleHoverGhostSignatures: Set<ComposerHoverGhostSignature> = []

    init(hostProvider: any HostWindowProvider = AntigravityWindowProvider.shared) {
        self.hostProvider = hostProvider
    }

    struct ProbeOptions {
        let forceRebind: Bool
        let forcePopupCheck: Bool
        let forceFloatingControlCheck: Bool
        let isHostActive: Bool
        let expectedBarHeight: CGFloat
        let pointerQuartz: CGPoint?
        let isPointerOnStatusBar: Bool
        let popupIntent: ComposerPopupIntent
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
        isPointerOnStatusBar: Bool = false,
        popupIntent: ComposerPopupIntent = .routine
    ) -> ComposerAnchorSnapshot? {
        guard pid > 0, hostWindowID > 0 else {
            resetCache()
            return nil
        }

        if cachedPID != pid || cachedHostWindowID != hostWindowID {
            cachedPID = pid
            cachedHostWindowID = hostWindowID
            lastFailedColdProbeNs = 0
            failedAttempts = 0
            clearCachedNodes(clearGhostSignatures: true)
        }

        let options = ProbeOptions(
            forceRebind: forceRebind,
            forcePopupCheck: forcePopupCheck,
            forceFloatingControlCheck: forceFloatingControlCheck,
            isHostActive: isHostActive,
            expectedBarHeight: expectedBarHeight,
            pointerQuartz: pointerQuartz,
            isPointerOnStatusBar: isPointerOnStatusBar, popupIntent: popupIntent
        )
        if !forceRebind,
           cachedComposerElement != nil,
           let fastSnapshot = resolveSnapshotFromCachedNodes(
               pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
           ) {
            return fastSnapshot
        }

        guard !Task.isCancelled else { return nil }
        return rebindWithFallbackIfNeeded(
            pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
        )
    }

    /// 清空全部缓存的 AX 句柄（隐藏、失焦或宿主切换时调用）
    func resetCache() {
        roundNodes = AXProbeNodes()
        cachedPID = 0
        cachedHostWindowID = nil
        lastFailedColdProbeNs = 0
        failedAttempts = 0
        clearCachedNodes(clearGhostSignatures: true)
    }
}

private struct FallbackComposerNodes {
    let webArea: AXUIElement?
    let composer: AXUIElement
    let textField: AXUIElement?
    let wrapper: AXUIElement?
}

private extension ComposerGeometryProbe {
    func clearCachedNodes(clearGhostSignatures: Bool = false) {
        cachedWebArea = nil
        cachedComposerElement = nil
        cachedTextFieldElement = nil
        cachedStackWrapperElement = nil
        cachedCandidateSignals = ComposerSemanticSignals()
        lastExposureProbeUptimeNs = 0
        cachedComposerExposed = true
        cachedComposerExclusionVerified = false
        popupScan = ComposerPopupGate()
        floatingScan = ComposerTreeScanGate()
        lastPopupProbeUptimeNs = 0
        cachedPopupObscured = false
        lastFloatingControlProbeUptimeNs = 0
        lastFloatingComposerRect = nil
        cachedFloatingControlQuartz = nil
        cachedScrollButton = nil
        lastComposerRectQuartz = nil
        lastWrapperRectQuartz = nil
        lastExpandedEffectiveQuartz = nil
        lastExpansionProbeUptimeNs = 0
        lastCodexHintsProbeUptimeNs = 0
        cachedCodexLiveHints = nil
        if clearGhostSignatures {
            staleHoverGhostSignatures.removeAll()
        }
    }

    func rebindWithFallbackIfNeeded(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        options: ProbeOptions
    ) -> ComposerAnchorSnapshot? {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if !options.forceRebind,
           lastFailedColdProbeNs > 0,
           nowNs >= lastFailedColdProbeNs,
           (nowNs - lastFailedColdProbeNs) < Self.retryDelay(failures: failedAttempts) {
            return nil
        }

        let fallbackNodes: FallbackComposerNodes? = cachedComposerElement.flatMap { composer in
            guard options.forceRebind else { return nil }
            return FallbackComposerNodes(
                webArea: cachedWebArea,
                composer: composer,
                textField: cachedTextFieldElement,
                wrapper: cachedStackWrapperElement
            )
        }

        clearCachedNodes()
        if rebindComposerNodes(pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz),
           let reboundSnapshot = resolveSnapshotFromCachedNodes(
               pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
           ) {
            lastFailedColdProbeNs = 0
            failedAttempts = 0
            return reboundSnapshot
        }

        clearCachedNodes()
        if let fallbackNodes {
            cachedPID = pid
            cachedHostWindowID = hostWindowID
            cachedWebArea = fallbackNodes.webArea
            cachedComposerElement = fallbackNodes.composer
            cachedTextFieldElement = fallbackNodes.textField
            cachedStackWrapperElement = fallbackNodes.wrapper
            if let fallbackSnapshot = resolveSnapshotFromCachedNodes(
                pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz, options: options
            ) {
                lastFailedColdProbeNs = 0
                failedAttempts = 0
                return fallbackSnapshot
            }
            clearCachedNodes()
        }
        failedAttempts = min(5, failedAttempts + 1)
        lastFailedColdProbeNs = DispatchTime.now().uptimeNanoseconds
        return nil
    }

    func resolveSnapshotFromCachedNodes(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect,
        options: ProbeOptions
    ) -> ComposerAnchorSnapshot? {
        defer { roundNodes = AXProbeNodes() }
        guard let valid = resolveValidExposedComposer(
            pid: pid, hostFrameQuartz: hostFrameQuartz, options: options
        ) else {
            return nil
        }

        guard !Task.isCancelled else { return nil }
        let effectiveQuartz = resolveEffectiveComposerRect(
            composer: valid.composer,
            composerRect: valid.rect,
            hostFrameQuartz: hostFrameQuartz,
            forceRebind: options.forceRebind
        )

        let obscured = resolvePopupOverlapWithThrottle(
            pid: pid, hostWindowID: hostWindowID, hostFrameQuartz: hostFrameQuartz,
            effectiveQuartz: effectiveQuartz, options: options
        )
        guard !Task.isCancelled else { return nil }
        let primaryScreenHeight = screenHeight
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
        let codexHints = resolveLiveHintsWithThrottle(
            composer: valid.composer,
            stackWrapper: cachedStackWrapperElement,
            force: options.forceRebind
        )
        return ComposerAnchorSnapshot(
            composerFrameCocoa: cocoaRect,
            hostWindowID: hostWindowID,
            isObscuredByPopup: obscured,
            floatingCenterControlFrameCocoa: floatingControlCocoa,
            codexLiveHints: codexHints
        )
    }

    private func resolveValidExposedComposer(
        pid: pid_t,
        hostFrameQuartz: CGRect,
        options: ProbeOptions
    ) -> (composer: AXUIElement, rect: CGRect)? {
        guard let composer = cachedComposerElement,
              let composerRect = WindowGeometryProbe.readAXFrameQuartz(composer),
              isValidComposerFrame(composerRect, insideHostQuartz: hostFrameQuartz),
              !ComposerExposureEvaluator.isCollapsedFloatingAskCapsule(
                  frameQuartz: composerRect,
                  signals: cachedCandidateSignals,
                  hostFrameQuartz: hostFrameQuartz
              ) else {
            return nil
        }

        if options.forceRebind || !cachedComposerExclusionVerified {
            if hostProvider.isCachedComposerExcluded(composer) {
                clearCachedNodes()
                return nil
            }
            cachedComposerExclusionVerified = true
        }

        let isExposed = resolveComposerExposureWithThrottle(
            context: ExposureCheckInput(
                pid: pid,
                composer: composer,
                stackWrapper: cachedStackWrapperElement,
                composerRect: composerRect,
                hostFrameQuartz: hostFrameQuartz
            ),
            options: options
        )
        guard isExposed else {
            clearCachedNodes()
            return nil
        }
        return (composer, composerRect)
    }
}

extension ComposerGeometryProbe {
    func rebindComposerNodes(
        pid: pid_t,
        hostWindowID: Int,
        hostFrameQuartz: CGRect
    ) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        _ = hostProvider.activateAccessibility(appElement: appElement, pid: pid)
        guard let hostWindow = findMatchingAXWindow(from: appElement, hostFrameQuartz: hostFrameQuartz) else {
            return false
        }
        let classification = WindowGeometryProbe.classifyCandidateAXWebAreas(
            from: hostWindow,
            descriptor: hostProvider.core.descriptor
        )
        let webAreas = hostProvider.selectCandidateWebAreas(from: classification)
        guard !webAreas.isEmpty else {
            return false
        }

        var allMatches: [CandidateMatch] = []
        for webArea in webAreas {
            guard !Task.isCancelled else { return false }
            if WindowGeometryProbe.readAXChildrenAttribute(webArea).isEmpty {
                _ = hostProvider.activateAccessibility(appElement: appElement, pid: pid)
                continue
            }
            let matches = hostProvider.collectComposerCandidates(
                in: webArea,
                hostFrameQuartz: hostFrameQuartz,
                startingID: allMatches.count,
                probe: self
            )
            allMatches.append(contentsOf: matches)
        }
        guard let bestMatch = selectExposedBestCandidate(
            from: allMatches,
            pid: pid,
            hostFrameQuartz: hostFrameQuartz
        ) else {
            return false
        }
        cachedPID = pid
        cachedHostWindowID = hostWindowID
        cachedWebArea = bestMatch.webArea
        cachedComposerElement = bestMatch.composerElement
        cachedTextFieldElement = bestMatch.textFieldElement
        cachedStackWrapperElement = bestMatch.stackWrapperElement
        cachedCandidateSignals = bestMatch.descriptor.signals
        lastExposureProbeUptimeNs = DispatchTime.now().uptimeNanoseconds
        cachedComposerExposed = true
        cachedComposerExclusionVerified = true
        return true
    }
}
