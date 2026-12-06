import CoreGraphics
import Foundation

/// 输入框单点 AX 穿透命中归属结果
public enum ComposerPointHitOutcome: Equatable, Sendable {
    /// 命中目标输入框、外层包装容器、其后代入力控件或本进程伴随浮窗
    case exposedOrSelfCompanion
    /// 命中宿主同进程内与输入框无关的上层覆盖视图（如最大化辅助面板或 Lightbox）
    case coveredBySameAppOverlay
    /// 跨进程 AX 瞬态未就绪或无结果（保守视为未明确覆盖，避免误隐藏）
    case inconclusive
}

/// 聊天输入框同应用覆盖可见性与迷你悬浮胶囊纯逻辑判定器
public enum ComposerExposureEvaluator: Sendable {
    /// 为输入框正文区域生成左 1/4、中心、右 1/4 三个横向探测点（Quartz 屏幕坐标系）
    public static func sampleHitTestPointsQuartz(
        for composerRectQuartz: CGRect,
        hostFrameQuartz: CGRect
    ) -> [CGPoint] {
        guard composerRectQuartz.width >= 16,
              composerRectQuartz.height >= 16,
              hostFrameQuartz.width >= 16,
              hostFrameQuartz.height >= 16 else {
            return []
        }
        let sampleY = composerRectQuartz.minY + min(24.0, composerRectQuartz.height * 0.35)
        let clampedY = min(hostFrameQuartz.maxY - 2.0, max(hostFrameQuartz.minY + 2.0, sampleY))
        let rawXs = [
            composerRectQuartz.minX + composerRectQuartz.width * 0.25,
            composerRectQuartz.midX,
            composerRectQuartz.minX + composerRectQuartz.width * 0.75,
        ]
        return rawXs.map { rawX in
            let clampedX = min(hostFrameQuartz.maxX - 2.0, max(hostFrameQuartz.minX + 2.0, rawX))
            return CGPoint(x: clampedX, y: clampedY)
        }
    }

    /// 综合多点穿透结果：仅当所有有效采样点均命中同宿主无关覆盖层时判定输入框不可见
    public static func isComposerExposed(hitOutcomes: [ComposerPointHitOutcome]) -> Bool {
        guard !hitOutcomes.isEmpty else { return true }
        let hasExposedOrUncertain = hitOutcomes.contains {
            $0 == .exposedOrSelfCompanion || $0 == .inconclusive
        }
        return hasExposedOrUncertain
    }

    /// 过滤右侧面板最大化时底部居中的极简迷你悬浮胶囊（`[ Ask anything 🎤 ]`，无完整工具栏）
    public static func isCollapsedFloatingAskCapsule(
        frameQuartz: CGRect,
        signals: ComposerSemanticSignals,
        hostFrameQuartz: CGRect
    ) -> Bool {
        guard frameQuartz.width > 0,
              frameQuartz.height > 0,
              hostFrameQuartz.width > 0,
              hostFrameQuartz.height > 0 else {
            return false
        }
        let isCompactCapsule = frameQuartz.height < 52 && frameQuartz.width < 280
        let lacksFullToolbar = !signals.hasModelSelector && !signals.hasPermissionSelector
        let nearBottom = frameQuartz.maxY >= hostFrameQuartz.maxY - 96
        let centerOffsetRatio = abs(frameQuartz.midX - hostFrameQuartz.midX) / max(hostFrameQuartz.width, 1)
        let isCentered = centerOffsetRatio <= 0.22
        return isCompactCapsule && lacksFullToolbar && nearBottom && isCentered
    }
}

/// 主聊天输入框跨面板纯函数筛选器：彻底排除 Subagent 框、迷你折叠胶囊并在焦点切到右侧分屏时锁定左侧主会话框
public enum ComposerCandidateEvaluator: Sendable {
    public static func score(
        candidate: ComposerCandidateDescriptor,
        hostFrameQuartz: CGRect
    ) -> Int? {
        if candidate.signals.hasSubagentPlaceholder {
            return nil
        }
        if ComposerExposureEvaluator.isCollapsedFloatingAskCapsule(
            frameQuartz: candidate.frameQuartz,
            signals: candidate.signals,
            hostFrameQuartz: hostFrameQuartz
        ) {
            return nil
        }

        var total = candidate.tier.rawValue
        if candidate.signals.hasModelSelector { total += 200 }
        if candidate.signals.hasPermissionSelector { total += 120 }
        if candidate.signals.hasMainPlaceholder { total += 80 }
        if candidate.frameQuartz.midY >= hostFrameQuartz.minY + hostFrameQuartz.height * 0.35 {
            total += 15
        }
        if candidate.isFocused { total += 25 }
        return total
    }

    public static func selectBestCandidateIndex(
        from candidates: [ComposerCandidateDescriptor],
        hostFrameQuartz: CGRect
    ) -> Int? {
        var best: (descriptor: ComposerCandidateDescriptor, score: Int)?
        for candidate in candidates {
            guard let candidateScore = score(candidate: candidate, hostFrameQuartz: hostFrameQuartz) else {
                continue
            }
            guard let currentBest = best else {
                best = (candidate, candidateScore)
                continue
            }
            if isBetterCandidate(candidate, score: candidateScore, than: currentBest.descriptor, score: currentBest.score) {
                best = (candidate, candidateScore)
            }
        }
        return best?.descriptor.id
    }

    public static func isBetterCandidate(
        _ lhs: ComposerCandidateDescriptor,
        score lhsScore: Int,
        than rhs: ComposerCandidateDescriptor,
        score rhsScore: Int
    ) -> Bool {
        if lhsScore != rhsScore {
            return lhsScore > rhsScore
        }
        if abs(lhs.frameQuartz.minX - rhs.frameQuartz.minX) > 4.0 {
            return lhs.frameQuartz.minX < rhs.frameQuartz.minX
        }
        let lhsArea = lhs.frameQuartz.width * lhs.frameQuartz.height
        let rhsArea = rhs.frameQuartz.width * rhs.frameQuartz.height
        return lhsArea > rhsArea
    }
}
