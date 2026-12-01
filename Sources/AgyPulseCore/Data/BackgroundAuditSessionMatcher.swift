import Foundation

/// 后台安检日志与会话 SQLite 步骤毫秒级对齐纯函数引擎
public enum BackgroundAuditSessionMatcher {
    private static let ruleALeadWindowSec: TimeInterval = -0.10
    private static let ruleATrailWindowSec: TimeInterval = 0.35
    private static let ruleBLeadWindowSec: TimeInterval = -0.05
    private static let ruleBTrailWindowSec: TimeInterval = 0.35
    private static let strictTightMatchThresholdSec: TimeInterval = 0.08
    private static let ruleATimeTieWindowSec: TimeInterval = 0.005
    private static let stepHintTolerance = 15

    fileprivate struct RuleACandidate {
        let anchor: SessionStepTimingAnchor
        let timeDist: Double
        let stepDist: Int
    }

    /// 从全局安检日志事件中精准匹配属于当前会话步骤的时间锚点并附加步骤摘要
    public static func match(
        events: [BackgroundAuditEvent],
        anchors: [SessionStepTimingAnchor]
    ) -> [BackgroundAuditEvent] {
        guard !events.isEmpty, !anchors.isEmpty,
              let bounds = timeBounds(of: anchors) else {
            return []
        }

        let lowerBound = bounds.minSec - 30.0
        let upperBound = bounds.maxSec + 60.0
        var matched: [BackgroundAuditEvent] = []

        for event in events {
            let eventStartSec = (event.precheckStartTime ?? event.timestamp).timeIntervalSince1970
            guard eventStartSec >= lowerBound && eventStartSec <= upperBound else {
                continue
            }
            if let anchor = matchAnchor(for: event, eventStartSec: eventStartSec, in: anchors) {
                matched.append(event.attachingStepMatch(anchor))
            }
        }

        return matched.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp < rhs.timestamp
            }
            return (lhs.matchedStepIdx ?? 0) < (rhs.matchedStepIdx ?? 0)
        }
    }
}

private extension BackgroundAuditSessionMatcher {
    static func timeBounds(of anchors: [SessionStepTimingAnchor]) -> (minSec: Double, maxSec: Double)? {
        var minVal = Double.greatestFiniteMagnitude
        var maxVal = -Double.greatestFiniteMagnitude
        var found = false

        for anchor in anchors {
            for ts in [anchor.createdAtSec, anchor.execStartSec, anchor.completedAtSec] where ts > 0 {
                found = true
                if ts < minVal { minVal = ts }
                if ts > maxVal { maxVal = ts }
            }
        }
        return found ? (minVal, maxVal) : nil
    }

    static func matchAnchor(
        for event: BackgroundAuditEvent,
        eventStartSec: Double,
        in anchors: [SessionStepTimingAnchor]
    ) -> SessionStepTimingAnchor? {
        if let hitA = matchRuleA(for: event, eventStartSec: eventStartSec, in: anchors) {
            return hitA
        }
        if let completedAt = event.completedAt {
            return matchRuleB(
                for: event,
                completedSec: completedAt.timeIntervalSince1970,
                in: anchors
            )
        }
        return nil
    }

    static func matchRuleA(
        for event: BackgroundAuditEvent,
        eventStartSec: Double,
        in anchors: [SessionStepTimingAnchor]
    ) -> SessionStepTimingAnchor? {
        let completedSec = event.completedAt?.timeIntervalSince1970
        var best: RuleACandidate?

        for anchor in anchors where anchor.execStartSec > 0 {
            let delta = eventStartSec - anchor.execStartSec
            guard delta >= ruleALeadWindowSec && delta <= ruleATrailWindowSec else {
                continue
            }
            let timeDist = abs(delta)
            if timeDist > strictTightMatchThresholdSec,
               let completedSec,
               anchor.completedAtSec > 0,
               anchor.completedAtSec < completedSec - 0.15 {
                continue
            }
            if let stepHint = event.stepNumber,
               abs(anchor.idx - stepHint) > stepHintTolerance {
                continue
            }

            let stepDist = event.stepNumber.map { abs(anchor.idx - $0) } ?? 0
            let candidate = RuleACandidate(anchor: anchor, timeDist: timeDist, stepDist: stepDist)
            if let currentBest = best {
                if isBetterRuleACandidate(candidate, over: currentBest) {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best?.anchor
    }

    static func isBetterRuleACandidate(_ lhs: RuleACandidate, over rhs: RuleACandidate) -> Bool {
        if abs(lhs.timeDist - rhs.timeDist) > ruleATimeTieWindowSec {
            return lhs.timeDist < rhs.timeDist
        }
        let lhsIsTool = lhs.anchor.stepType == 132
        let rhsIsTool = rhs.anchor.stepType == 132
        if lhsIsTool != rhsIsTool {
            return lhsIsTool
        }
        if lhs.stepDist != rhs.stepDist {
            return lhs.stepDist < rhs.stepDist
        }
        return lhs.timeDist < rhs.timeDist
    }

    static func matchRuleB(
        for event: BackgroundAuditEvent,
        completedSec: Double,
        in anchors: [SessionStepTimingAnchor]
    ) -> SessionStepTimingAnchor? {
        var bestAnchor: SessionStepTimingAnchor?
        var bestTimeDist = Double.greatestFiniteMagnitude

        for anchor in anchors where anchor.createdAtSec > 0 {
            let delta = anchor.createdAtSec - completedSec
            guard delta >= ruleBLeadWindowSec && delta <= ruleBTrailWindowSec else {
                continue
            }
            if let stepHint = event.stepNumber,
               abs(anchor.idx - stepHint) > stepHintTolerance {
                continue
            }
            let timeDist = abs(delta)
            if timeDist < bestTimeDist {
                bestTimeDist = timeDist
                bestAnchor = anchor
            }
        }
        return bestAnchor
    }
}
