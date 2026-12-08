import CoreGraphics
import Foundation

/// 萌宠停靠边沿切换的两段式转场阶段
public enum CornerPetEdgeTransitionPhase: String, Equatable, Sendable {
    /// 空闲稳定态（正常贴靠某一窗沿）
    case idle
    /// 第一段：在原窗沿内缩/沉入并平滑淡出消失（约 0.22s）
    case retracting
    /// 第二段：已定位至新窗沿，从新窗沿向外探头滑出显现（约 0.28s）
    case revealing
}

/// 单帧步进两段式转场状态机的输出指令与插值结果
public struct CornerPetEdgeTransitionStepResult: Equatable, Sendable {
    /// 当前阶段
    public let phase: CornerPetEdgeTransitionPhase
    /// 窗沿缩回进度（0.0 = 完全探出就位，1.0 = 完全沉入窗沿消失）
    public let retractProgress: Double
    /// 当前渲染透明度（0.0 = 完全隐身，1.0 = 完全显现）
    public let opacity: Double
    /// 是否应在当前帧立即将面板几何与停靠方向切换至目标边沿
    public let shouldCommitTargetLayout: Bool
    /// 本帧是否恰好完成整段转场并回归稳定态
    public let isCompleted: Bool

    public static let idle = CornerPetEdgeTransitionStepResult(
        phase: .idle,
        retractProgress: 0.0,
        opacity: 1.0,
        shouldCommitTargetLayout: false,
        isCompleted: false
    )
}

/// 顶沿 ↔ 侧边两段式真实转场状态机（纯逻辑、零 AppKit 依赖、支持防抖重入与中途反向取消）
public struct CornerPetEdgeTransitionStateMachine: Equatable, Sendable {
    /// 第一段缩回消失标准时长（秒，落在 0.20 ~ 0.24s 区间）
    public static let defaultRetractDurationSec: Double = 0.22
    /// 第二段探头滑出标准时长（秒，落在 0.26 ~ 0.30s 区间）
    public static let defaultRevealDurationSec: Double = 0.28

    public let retractDurationSec: Double
    public let revealDurationSec: Double

    public private(set) var phase: CornerPetEdgeTransitionPhase = .idle
    public private(set) var fromEdge: CornerPetResolvedDockEdge = .topRight
    public private(set) var targetEdge: CornerPetResolvedDockEdge = .topRight
    public private(set) var retractProgress: Double = 0.0
    public private(set) var opacity: Double = 1.0

    private var stageElapsedSec: Double = 0.0
    private var stageDurationSec: Double = 0.0
    private var stageStartProgress: Double = 0.0
    private var stageStartOpacity: Double = 1.0
    private var pendingCommitOnNextStep: Bool = false

    public var isActive: Bool {
        phase != .idle
    }

    public init(
        retractDurationSec: Double = CornerPetEdgeTransitionStateMachine.defaultRetractDurationSec,
        revealDurationSec: Double = CornerPetEdgeTransitionStateMachine.defaultRevealDurationSec
    ) {
        self.retractDurationSec = max(0.08, retractDurationSec)
        self.revealDurationSec = max(0.08, revealDurationSec)
    }

    /// 启动或重入顶沿 ↔ 侧边两段式转场
    ///
    /// - Parameters:
    ///   - currentEdge: 面板当前物理所处窗沿
    ///   - nextEdge: 希望切换到的目标窗沿
    ///   - isCurrentlyHidden: 当前面板是否已经处于不可见状态（例如拖窗先淡出）
    ///   - reduceMotion: 是否开启了系统减少动态效果无障碍降级
    /// - Returns: 立即生效的状态快照与是否需要同步提交目标布局的指令
    @discardableResult
    public mutating func beginTransition(
        from currentEdge: CornerPetResolvedDockEdge,
        to nextEdge: CornerPetResolvedDockEdge,
        isCurrentlyHidden: Bool = false,
        reduceMotion: Bool = false
    ) -> CornerPetEdgeTransitionStepResult {
        if reduceMotion {
            reset()
            return CornerPetEdgeTransitionStepResult(
                phase: .idle,
                retractProgress: 0.0,
                opacity: 1.0,
                shouldCommitTargetLayout: true,
                isCompleted: true
            )
        }

        if isCurrentlyHidden && phase == .idle {
            // 若面板已淡出隐身，直接定位到新窗沿并执行第二段探头滑出显现
            fromEdge = currentEdge
            targetEdge = nextEdge
            startRevealingStage(fromRetractProgress: 1.0, startOpacity: 0.0)
            return CornerPetEdgeTransitionStepResult(
                phase: phase,
                retractProgress: retractProgress,
                opacity: opacity,
                shouldCommitTargetLayout: true,
                isCompleted: false
            )
        }

        switch phase {
        case .idle:
            guard currentEdge != nextEdge else {
                return .idle
            }
            fromEdge = currentEdge
            targetEdge = nextEdge
            startRetractingStage(fromRetractProgress: 0.0, startOpacity: 1.0)
            return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)

        case .retracting:
            if nextEdge == fromEdge {
                // 缩回原窗沿途中用户反向切回原边沿：无需搬移面板，直接原地探回
                targetEdge = nextEdge
                startRevealingStage(fromRetractProgress: retractProgress, startOpacity: opacity)
                return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)
            }
            // 同向切换或切换至第三边沿：保持当前缩回节奏不打断
            targetEdge = nextEdge
            return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)

        case .revealing:
            if nextEdge == targetEdge {
                // 目标边沿未变化，保持当前探出节奏
                return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)
            }
            // 正在新窗沿探出途中再次反向切换：先从当前进度缩回当前窗沿，完全消失后再切回新目标
            fromEdge = targetEdge
            targetEdge = nextEdge
            startRetractingStage(fromRetractProgress: retractProgress, startOpacity: opacity)
            return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)
        }
    }

    /// 推进单帧两段式转场时间线
    @discardableResult
    public mutating func step(dt: TimeInterval) -> CornerPetEdgeTransitionStepResult {
        guard phase != .idle else {
            return .idle
        }
        let clampedDt = min(max(dt, 0.0), 1.0 / 15.0)
        stageElapsedSec += clampedDt

        switch phase {
        case .idle:
            return .idle

        case .retracting:
            let ratio = stageDurationSec > 1e-6 ? min(1.0, stageElapsedSec / stageDurationSec) : 1.0
            let eased = easeInCubic(ratio)
            retractProgress = stageStartProgress + (1.0 - stageStartProgress) * eased
            let fadeRatio = min(1.0, ratio / 0.92)
            opacity = stageStartOpacity * (1.0 - easeInQuad(fadeRatio))

            if ratio >= 1.0 - 1e-6 {
                retractProgress = 1.0
                opacity = 0.0
                startRevealingStage(fromRetractProgress: 1.0, startOpacity: 0.0)
                return currentSnapshot(shouldCommitTargetLayout: true, isCompleted: false)
            }
            return currentSnapshot(shouldCommitTargetLayout: false, isCompleted: false)

        case .revealing:
            let ratio = stageDurationSec > 1e-6 ? min(1.0, stageElapsedSec / stageDurationSec) : 1.0
            let eased = easeOutCubic(ratio)
            retractProgress = stageStartProgress * (1.0 - eased)
            // 前 68% 时间内丝滑恢复满不透明度，确保探头滑出末段保持实体质感
            let fadeRatio = min(1.0, ratio / 0.68)
            opacity = stageStartOpacity + (1.0 - stageStartOpacity) * easeOutQuad(fadeRatio)

            let commitFlag = pendingCommitOnNextStep
            pendingCommitOnNextStep = false

            if ratio >= 1.0 - 1e-6 {
                reset()
                return CornerPetEdgeTransitionStepResult(
                    phase: .idle,
                    retractProgress: 0.0,
                    opacity: 1.0,
                    shouldCommitTargetLayout: commitFlag,
                    isCompleted: true
                )
            }
            return currentSnapshot(shouldCommitTargetLayout: commitFlag, isCompleted: false)
        }
    }

    /// 立即中止并清空转场状态，回到正常显现态
    public mutating func reset() {
        phase = .idle
        retractProgress = 0.0
        opacity = 1.0
        stageElapsedSec = 0.0
        stageDurationSec = 0.0
        stageStartProgress = 0.0
        stageStartOpacity = 1.0
        pendingCommitOnNextStep = false
    }
}

private extension CornerPetEdgeTransitionStateMachine {
    mutating func startRetractingStage(fromRetractProgress startProgress: Double, startOpacity: Double) {
        let clampedStart = min(max(startProgress, 0.0), 1.0)
        phase = .retracting
        stageElapsedSec = 0.0
        stageStartProgress = clampedStart
        stageStartOpacity = min(max(startOpacity, 0.0), 1.0)
        retractProgress = clampedStart
        opacity = stageStartOpacity
        stageDurationSec = retractDurationSec * max(0.25, 1.0 - clampedStart)
        pendingCommitOnNextStep = false
    }

    mutating func startRevealingStage(fromRetractProgress startProgress: Double, startOpacity: Double) {
        let clampedStart = min(max(startProgress, 0.0), 1.0)
        phase = .revealing
        stageElapsedSec = 0.0
        stageStartProgress = clampedStart
        stageStartOpacity = min(max(startOpacity, 0.0), 1.0)
        retractProgress = clampedStart
        opacity = stageStartOpacity
        stageDurationSec = revealDurationSec * max(0.30, clampedStart)
        pendingCommitOnNextStep = false
    }

    func currentSnapshot(shouldCommitTargetLayout: Bool, isCompleted: Bool) -> CornerPetEdgeTransitionStepResult {
        CornerPetEdgeTransitionStepResult(
            phase: phase,
            retractProgress: retractProgress,
            opacity: opacity,
            shouldCommitTargetLayout: shouldCommitTargetLayout,
            isCompleted: isCompleted
        )
    }

    func easeInQuad(_ t: Double) -> Double {
        let x = min(max(t, 0.0), 1.0)
        return x * x
    }

    func easeOutQuad(_ t: Double) -> Double {
        let x = min(max(t, 0.0), 1.0)
        return 1.0 - (1.0 - x) * (1.0 - x)
    }

    func easeInCubic(_ t: Double) -> Double {
        let x = min(max(t, 0.0), 1.0)
        return x * x * x
    }

    func easeOutCubic(_ t: Double) -> Double {
        let x = min(max(t, 0.0), 1.0)
        return 1.0 - pow(1.0 - x, 3.0)
    }
}
