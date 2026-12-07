import CoreGraphics
import Foundation

/// 评估宿主窗口是否已结束 Space 切屏过渡并落位稳定的输入上下文
public struct HostWindowStabilityInput: Equatable, Sendable {
    public let snapshotWindowID: Int?
    public let snapshotFrameCocoa: CGRect?
    public let screenFramesCocoa: [CGRect]
    public let wasOverlayShowingHost: Bool
    public let isLeftMouseButtonPressed: Bool
    public let nowNs: UInt64

    public init(
        snapshotWindowID: Int?,
        snapshotFrameCocoa: CGRect?,
        screenFramesCocoa: [CGRect],
        wasOverlayShowingHost: Bool,
        isLeftMouseButtonPressed: Bool,
        nowNs: UInt64
    ) {
        self.snapshotWindowID = snapshotWindowID
        self.snapshotFrameCocoa = snapshotFrameCocoa
        self.screenFramesCocoa = screenFramesCocoa
        self.wasOverlayShowingHost = wasOverlayShowingHost
        self.isLeftMouseButtonPressed = isLeftMouseButtonPressed
        self.nowNs = nowNs
    }
}

/// 宿主窗口稳态评估决策结果
public enum HostWindowStabilityDecision: Equatable, Sendable {
    /// 已稳定落位，允许放行显示伴随浮窗
    case allow
    /// 仍处于 Space 滑动或离屏过渡期，抑制显示并在指定间隔后绕过缓存复检
    case suppress(recheckAfterNs: UInt64)
}

private struct StableWindowSample: Equatable, Sendable {
    let windowID: Int
    let frameCocoa: CGRect
    var stableSinceNs: UInt64
}

/// 防止 macOS 全屏 Space 滑动切屏中途抓到半截离屏坐标引发水滴闪烁飞跃的无副作用状态机
public struct SpaceTransitionStabilityGuard: Equatable, Sendable {
    /// 收到系统 `activeSpaceDidChangeNotification` 后最少静音冷却时间（320ms）
    public static let spaceNotificationMinCooldownNs: UInt64 = 320_000_000
    /// 宿主重现且落入单块屏幕内部后，需连续静止的最短时长（90ms）
    public static let reappearanceSettleHoldNs: UInt64 = 90_000_000
    /// 用户刻意将非全屏窗停在跨屏或越界位置时，连续静止满 240ms 后兜底放行，防止永久隐身
    public static let offScreenEdgeSettleHoldNs: UInt64 = 240_000_000
    /// 过渡期绕过缓存复检周期（70ms）
    public static let recheckIntervalNs: UInt64 = 70_000_000
    /// 单块屏幕最大交集面积占比阈值（低于 85% 视为仍在切屏滑动半路或明显越界）
    public static let minInScreenCoverageRatio: Double = 0.85
    /// 判定窗口几何坐标与宽高保持静止的像素容差（pt）
    public static let frameStabilityTolerancePt: CGFloat = 1.0
    /// 单轮过渡最长抑制硬上限（1.2s），避免极端场景下伴随浮窗长期不恢复
    public static let maxTransitionSuppressionNs: UInt64 = 1_200_000_000

    public private(set) var isSuppressing: Bool = false
    private var spaceCooldownUntilNs: UInt64 = 0
    private var transitionStartedNs: UInt64 = 0
    private var pendingStableSample: StableWindowSample?
    private var lastAllowedWindowID: Int?
    private var lastAllowedFrameCocoa: CGRect?

    public init() {}

    /// 计算窗口与任意单块独立屏幕的最大重叠面积占比（严禁使用所有屏幕并集，确保跨屏缝隙滑行可检出）
    public static func bestSingleScreenCoverageRatio(
        windowFrame: CGRect,
        screenFrames: [CGRect]
    ) -> Double {
        let windowArea = Double(windowFrame.width * windowFrame.height)
        guard !screenFrames.isEmpty, windowArea > 0, windowFrame.width > 0, windowFrame.height > 0 else {
            return 1.0
        }
        var maxIntersectionArea: Double = 0
        for screenFrame in screenFrames {
            let intersection = windowFrame.intersection(screenFrame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
                continue
            }
            let area = Double(intersection.width * intersection.height)
            if area > maxIntersectionArea {
                maxIntersectionArea = area
            }
        }
        return min(1.0, maxIntersectionArea / windowArea)
    }

    /// 系统触发 Space 切换通知时立即进入静默冷却期
    public mutating func beginSpaceTransition(nowNs: UInt64) {
        isSuppressing = true
        spaceCooldownUntilNs = nowNs &+ Self.spaceNotificationMinCooldownNs
        transitionStartedNs = nowNs
        pendingStableSample = nil
        lastAllowedWindowID = nil
        lastAllowedFrameCocoa = nil
    }

    /// 重置所有过渡状态与采样缓存
    public mutating func reset() {
        clearTransitionSuppression()
        lastAllowedWindowID = nil
        lastAllowedFrameCocoa = nil
    }

    /// 评估 `activeSpaceDidChangeNotification` 到达时是否需要抑制，避免动画结束后的迟到落地回执误打灭已停稳浮窗
    public mutating func evaluateSpaceDidChangeNotification(
        _ input: HostWindowStabilityInput
    ) -> HostWindowStabilityDecision {
        guard let windowID = input.snapshotWindowID,
              let frame = input.snapshotFrameCocoa else {
            beginSpaceTransition(nowNs: input.nowNs)
            return .suppress(recheckAfterNs: Self.recheckIntervalNs)
        }

        let coverage = Self.bestSingleScreenCoverageRatio(
            windowFrame: frame,
            screenFrames: input.screenFramesCocoa
        )
        let isInScreen = coverage >= Self.minInScreenCoverageRatio

        // 情形 A：浮窗已停稳放行且同一宿主在同一屏内静止不动，属于系统迟到的落地通知，直接放行不打断
        if input.wasOverlayShowingHost,
           !isSuppressing,
           windowID == lastAllowedWindowID,
           let allowedFrame = lastAllowedFrameCocoa,
           !hasMovedOrResized(allowedFrame, frame),
           isInScreen {
            lastAllowedFrameCocoa = frame
            return .allow
        }

        // 情形 B：已在过渡抑制期且宿主已经落回屏内静止采样中，沿用既有静止计时不追加 320ms 冷却
        if isSuppressing,
           isInScreen,
           let existing = pendingStableSample,
           existing.windowID == windowID,
           !hasMovedOrResized(existing.frameCocoa, frame) {
            return evaluate(input)
        }

        // 情形 C：真实切走、切换了宿主窗口或仍在半路滑行，立刻抑制并进入冷却
        beginSpaceTransition(nowNs: input.nowNs)
        pendingStableSample = StableWindowSample(windowID: windowID, frameCocoa: frame, stableSinceNs: input.nowNs)
        return .suppress(recheckAfterNs: Self.recheckIntervalNs)
    }

    /// 评估当前采样帧应直接放行还是抑制等待宿主停稳
    public mutating func evaluate(_ input: HostWindowStabilityInput) -> HostWindowStabilityDecision {
        guard let windowID = input.snapshotWindowID,
              let frame = input.snapshotFrameCocoa else {
            return handleInvisibleHost(nowNs: input.nowNs)
        }

        let coverage = Self.bestSingleScreenCoverageRatio(
            windowFrame: frame,
            screenFrames: input.screenFramesCocoa
        )
        let isPartiallyOffScreen = coverage < Self.minInScreenCoverageRatio

        if !isSuppressing {
            let isSameSettledWindow: Bool = {
                guard input.wasOverlayShowingHost,
                      windowID == lastAllowedWindowID,
                      let allowedFrame = lastAllowedFrameCocoa else {
                    return false
                }
                return !hasMovedOrResized(allowedFrame, frame)
            }()
            let reappeared = !input.wasOverlayShowingHost
            let nonDragSuddenOffScreen = !input.isLeftMouseButtonPressed
                && isPartiallyOffScreen
                && !isSameSettledWindow
            guard reappeared || nonDragSuddenOffScreen else {
                recordAllowedSnapshot(windowID: windowID, frame: frame)
                return .allow
            }
            enterSuppression(windowID: windowID, frame: frame, nowNs: input.nowNs)
            return .suppress(recheckAfterNs: Self.recheckIntervalNs)
        }

        if hasReachedHardTimeout(nowNs: input.nowNs) {
            clearTransitionSuppression()
            recordAllowedSnapshot(windowID: windowID, frame: frame)
            return .allow
        }

        updatePendingSample(windowID: windowID, frame: frame, nowNs: input.nowNs)

        if input.nowNs < spaceCooldownUntilNs {
            let delay = clampedDelayNs(remainingNs: spaceCooldownUntilNs - input.nowNs, paddingNs: 15_000_000)
            return .suppress(recheckAfterNs: delay)
        }

        let stableSince = pendingStableSample?.stableSinceNs ?? input.nowNs
        let stableDuration = input.nowNs >= stableSince ? (input.nowNs - stableSince) : 0
        let requiredHold = isPartiallyOffScreen ? Self.offScreenEdgeSettleHoldNs : Self.reappearanceSettleHoldNs
        if stableDuration >= requiredHold {
            clearTransitionSuppression()
            recordAllowedSnapshot(windowID: windowID, frame: frame)
            return .allow
        }

        let delay = clampedDelayNs(remainingNs: requiredHold - stableDuration, paddingNs: 10_000_000)
        return .suppress(recheckAfterNs: delay)
    }
}

private extension SpaceTransitionStabilityGuard {
    mutating func clearTransitionSuppression() {
        isSuppressing = false
        spaceCooldownUntilNs = 0
        transitionStartedNs = 0
        pendingStableSample = nil
    }

    mutating func recordAllowedSnapshot(windowID: Int, frame: CGRect) {
        lastAllowedWindowID = windowID
        lastAllowedFrameCocoa = frame
    }

    mutating func handleInvisibleHost(nowNs: UInt64) -> HostWindowStabilityDecision {
        pendingStableSample = nil
        if nowNs < spaceCooldownUntilNs {
            isSuppressing = true
            let delay = clampedDelayNs(remainingNs: spaceCooldownUntilNs - nowNs, paddingNs: 15_000_000)
            return .suppress(recheckAfterNs: delay)
        }
        reset()
        return .allow
    }

    mutating func enterSuppression(windowID: Int, frame: CGRect, nowNs: UInt64) {
        isSuppressing = true
        transitionStartedNs = nowNs
        pendingStableSample = StableWindowSample(windowID: windowID, frameCocoa: frame, stableSinceNs: nowNs)
        lastAllowedWindowID = nil
        lastAllowedFrameCocoa = nil
    }

    func hasReachedHardTimeout(nowNs: UInt64) -> Bool {
        guard nowNs >= spaceCooldownUntilNs, nowNs >= transitionStartedNs else {
            return false
        }
        return (nowNs - transitionStartedNs) >= Self.maxTransitionSuppressionNs
    }

    mutating func updatePendingSample(windowID: Int, frame: CGRect, nowNs: UInt64) {
        guard let existing = pendingStableSample,
              existing.windowID == windowID,
              !hasMovedOrResized(existing.frameCocoa, frame) else {
            pendingStableSample = StableWindowSample(windowID: windowID, frameCocoa: frame, stableSinceNs: nowNs)
            return
        }
    }

    func hasMovedOrResized(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) > Self.frameStabilityTolerancePt
            || abs(lhs.minY - rhs.minY) > Self.frameStabilityTolerancePt
            || abs(lhs.width - rhs.width) > Self.frameStabilityTolerancePt
            || abs(lhs.height - rhs.height) > Self.frameStabilityTolerancePt
    }

    func clampedDelayNs(remainingNs: UInt64, paddingNs: UInt64) -> UInt64 {
        min(Self.recheckIntervalNs, max(15_000_000, remainingNs &+ paddingNs))
    }
}
