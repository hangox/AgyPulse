import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 输入框多点 AX 穿透可见性探测扩展（识别同应用最大化辅助面板/Lightbox 覆盖并触发隐藏）
extension ComposerGeometryProbe {
    private static let exposureAncestorMaxDepth = 12

    struct ExposureHitContext {
        let target: ComposerHostHitTarget
        let composer: AXUIElement
        let stackWrapper: AXUIElement?
    }

    func resolveComposerExposureWithThrottle(
        context: ExposureCheckInput,
        options: ProbeOptions
    ) -> Bool {
        let nowNs = DispatchTime.now().uptimeNanoseconds
        let dueByThrottle = lastExposureProbeUptimeNs == 0
            || nowNs < lastExposureProbeUptimeNs
            || (nowNs - lastExposureProbeUptimeNs) >= Self.exposureProbeThrottleNs
        let forcedPopupAllowed = options.forcePopupCheck && (
            lastExposureProbeUptimeNs == 0
                || nowNs < lastExposureProbeUptimeNs
                || (nowNs - lastExposureProbeUptimeNs) >= Self.minForcedExposureIntervalNs
        )
        let forceCheck = options.forceRebind || forcedPopupAllowed
        if forceCheck || ((options.isHostActive || !cachedComposerExposed) && dueByThrottle) {
            cachedComposerExposed = checkComposerExposedInAX(
                pid: context.pid,
                composer: context.composer,
                stackWrapper: context.stackWrapper,
                composerRect: context.composerRect,
                hostFrameQuartz: context.hostFrameQuartz
            )
            lastExposureProbeUptimeNs = nowNs
        }
        return cachedComposerExposed
    }

    struct ExposureCheckInput {
        let pid: pid_t
        let composer: AXUIElement
        let stackWrapper: AXUIElement?
        let composerRect: CGRect
        let hostFrameQuartz: CGRect
    }

    func checkComposerExposedInAX(
        pid: pid_t,
        composer: AXUIElement,
        stackWrapper: AXUIElement?,
        composerRect: CGRect,
        hostFrameQuartz: CGRect
    ) -> Bool {
        let samplePoints = ComposerExposureEvaluator.sampleHitTestPointsQuartz(
            for: composerRect,
            hostFrameQuartz: hostFrameQuartz
        )
        guard !samplePoints.isEmpty else { return true }

        guard let target = ComposerHostHitTarget(pid: pid) else { return false }
        let hitCtx = ExposureHitContext(
            target: target,
            composer: composer,
            stackWrapper: stackWrapper
        )
        var outcomes: [ComposerPointHitOutcome] = []
        outcomes.reserveCapacity(samplePoints.count)
        for point in samplePoints {
            if Task.isCancelled { return false }
            let outcome = evaluateExposureSamplePoint(point, context: hitCtx)
            outcomes.append(outcome)
            if outcome == .exposedOrSelfCompanion {
                // 任意一点已确认暴露或命中伴随自身，早退免去剩余 IPC
                return true
            }
        }
        return ComposerExposureEvaluator.isComposerExposed(hitOutcomes: outcomes)
    }

    /// 按优先级逐个筛选候选输入框（确保在重绑时跳过已被覆盖的隐藏输入框）
    func selectExposedBestCandidate(
        from matches: [CandidateMatch],
        pid: pid_t,
        hostFrameQuartz: CGRect
    ) -> CandidateMatch? {
        let scored = matches.compactMap { match -> (match: CandidateMatch, score: Int)? in
            guard let score = ComposerCandidateEvaluator.score(
                candidate: match.descriptor,
                hostFrameQuartz: hostFrameQuartz
            ) else {
                return nil
            }
            return (match, score)
        }
        let sorted = scored.sorted { lhs, rhs in
            ComposerCandidateEvaluator.isBetterCandidate(
                lhs.match.descriptor,
                score: lhs.score,
                than: rhs.match.descriptor,
                score: rhs.score
            )
        }
        for item in sorted {
            let match = item.match
            if checkComposerExposedInAX(
                pid: pid,
                composer: match.composerElement,
                stackWrapper: match.stackWrapperElement,
                composerRect: match.descriptor.frameQuartz,
                hostFrameQuartz: hostFrameQuartz
            ) {
                return match
            }
        }
        return nil
    }
}

private extension ComposerGeometryProbe {
    func evaluateExposureSamplePoint(_ point: CGPoint, context: ExposureHitContext) -> ComposerPointHitOutcome {
        guard let hitElement = context.target.element(x: Float(point.x), y: Float(point.y)) else {
            return .inconclusive
        }
        return classifyHostHitElement(hitElement, composer: context.composer, stackWrapper: context.stackWrapper)
    }

    func classifyHostHitElement(
        _ hitElement: AXUIElement,
        composer: AXUIElement,
        stackWrapper: AXUIElement?
    ) -> ComposerPointHitOutcome {
        let startRole = WindowGeometryProbe.readAXStringAttribute(hitElement, attribute: kAXRoleAttribute) ?? ""
        if startRole == "AXWindow" || startRole == "AXApplication" {
            return .inconclusive
        }
        if startRole == "AXTextArea" || startRole == "AXTextField" {
            return .exposedOrSelfCompanion
        }
        if isNonModalPassthroughHitElement(hitElement, startRole: startRole) {
            return .inconclusive
        }

        let modalPolicy = hostProvider.core.modalPolicy
        var cursor: AXUIElement? = hitElement
        for _ in 0 ..< Self.exposureAncestorMaxDepth {
            guard let node = cursor else { break }
            if CFEqual(node, composer) || (stackWrapper != nil && CFEqual(node, stackWrapper!)) {
                return .exposedOrSelfCompanion
            }
            let domId = WindowGeometryProbe.readAXStringAttribute(node, attribute: "AXDOMIdentifier") ?? ""
            let classList = WindowGeometryProbe.readAXStringArrayAttribute(node, attribute: "AXDOMClassList")
            if hostProvider.isComposerExposureElement(node, domId: domId, classList: classList) {
                return .exposedOrSelfCompanion
            }
            let role = WindowGeometryProbe.readAXStringAttribute(node, attribute: kAXRoleAttribute) ?? ""
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" {
                break
            }
            cursor = WindowGeometryProbe.readAXElementAttribute(node, attribute: kAXParentAttribute)
        }
        _ = modalPolicy
        return .coveredBySameAppOverlay
    }

    func isNonModalPassthroughHitElement(_ element: AXUIElement, startRole: String) -> Bool {
        let classes = WindowGeometryProbe.readAXStringArrayAttribute(element, attribute: "AXDOMClassList")
        let domId = WindowGeometryProbe.readAXStringAttribute(element, attribute: "AXDOMIdentifier") ?? ""
        return hostProvider.core.modalPolicy.shouldTreatHitElementAsPassthrough(
            role: startRole,
            domId: domId,
            classList: classes
        )
    }
}

/// 后台定点查询只能发送给外部宿主。全局 AX 命中自己的浮窗会在调用线程同步进入 AppKit。
struct ComposerHostHitTarget {
    private let application: AXUIElement
    private let pid: pid_t

    init?(pid: pid_t) {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        self.pid = pid
        application = AXUIElementCreateApplication(pid)
    }

    func element(x: Float, y: Float) -> AXUIElement? {
        guard !Task.isCancelled else { return nil }
        var hit: AXUIElement?
        var owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(application, x, y, &hit) == .success,
              let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid else { return nil }
        return hit
    }
}
