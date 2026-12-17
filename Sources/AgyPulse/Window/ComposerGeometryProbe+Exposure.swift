import AgyPulseCore
import ApplicationServices
import CoreGraphics
import Foundation

/// 输入框多点 AX 穿透可见性探测扩展（识别同应用最大化辅助面板/Lightbox 覆盖并触发隐藏）
extension ComposerGeometryProbe {
    private static let exposureAncestorMaxDepth = 12

    struct ExposureHitContext {
        let appElement: AXUIElement
        let systemWide: AXUIElement
        let ownPID: pid_t
        let hostPID: pid_t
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

        let hitCtx = ExposureHitContext(
            appElement: AXUIElementCreateApplication(pid),
            systemWide: AXUIElementCreateSystemWide(),
            ownPID: ProcessInfo.processInfo.processIdentifier,
            hostPID: pid,
            composer: composer,
            stackWrapper: stackWrapper
        )
        var outcomes: [ComposerPointHitOutcome] = []
        outcomes.reserveCapacity(samplePoints.count)
        for point in samplePoints {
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
        let x = Float(point.x)
        let y = Float(point.y)
        var sysHit: AXUIElement?
        if AXUIElementCopyElementAtPosition(context.systemWide, x, y, &sysHit) == .success, let sysElement = sysHit {
            var hitPid: pid_t = 0
            if AXUIElementGetPid(sysElement, &hitPid) == .success {
                if hitPid == context.ownPID {
                    return .exposedOrSelfCompanion
                }
                if hitPid == context.hostPID {
                    return classifyHostHitElement(sysElement, composer: context.composer, stackWrapper: context.stackWrapper)
                }
            }
        }

        var appHit: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(context.appElement, x, y, &appHit)
        guard err == .success, let hitElement = appHit else {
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
