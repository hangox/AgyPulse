import CoreGraphics
import Foundation

/// 多窗口宿主候选描述符（零 AppKit 副作用，供焦点记忆与防抢窗策略使用）
public struct HostWindowSelectionCandidate: Equatable, Sendable {
    public let windowID: Int
    public let zOrderIndex: Int
    public let boundsQuartz: CGRect
    public let isFocused: Bool
    public let isMain: Bool

    public init(
        windowID: Int,
        zOrderIndex: Int,
        boundsQuartz: CGRect,
        isFocused: Bool = false,
        isMain: Bool = false
    ) {
        self.windowID = windowID
        self.zOrderIndex = zOrderIndex
        self.boundsQuartz = boundsQuartz
        self.isFocused = isFocused
        self.isMain = isMain
    }
}

/// 多窗口宿主主目标选择结果
public struct HostWindowSelectionResult: Equatable, Sendable {
    public let selectedWindowID: Int?
    public let nextLastFocusedHostWindowID: Int?

    public init(selectedWindowID: Int?, nextLastFocusedHostWindowID: Int?) {
        self.selectedWindowID = selectedWindowID
        self.nextLastFocusedHostWindowID = nextLastFocusedHostWindowID
    }
}

/// 多窗口焦点记忆与防抢窗纯逻辑策略
public enum HostWindowSelectionPolicy: Sendable {
    /// 从当前在屏可见主窗口中选择主目标窗口：
    /// - 前台活跃且存在明确的 AX 聚焦/主窗信号时即时切换并更新 `lastFocusedHostWindowID`
    /// - 退到后台或降级为无焦点信息的 `CGWindowList` 通道时优先锁定 `lastFocusedHostWindowID`，避免被面积更大的非聚焦窗抢走目标
    /// - 仅当 `lastFocusedHostWindowID` 关闭、最小化或离开当前 Space（不在在屏候选中）时回退至剩余 Z-Order 最前可见窗
    public static func selectTargetHostWindow(
        candidates: [HostWindowSelectionCandidate],
        isAntigravityActive: Bool,
        lastFocusedHostWindowID: Int?
    ) -> HostWindowSelectionResult {
        guard !candidates.isEmpty else {
            return HostWindowSelectionResult(selectedWindowID: nil, nextLastFocusedHostWindowID: nil)
        }

        let frontmost = candidates.min(by: { $0.zOrderIndex < $1.zOrderIndex }) ?? candidates[0]
        let remembered = lastFocusedHostWindowID.flatMap { rememberedID in
            candidates.first(where: { $0.windowID == rememberedID })
        }

        if isAntigravityActive {
            if let focused = candidates
                .filter(\.isFocused)
                .min(by: { $0.zOrderIndex < $1.zOrderIndex }) {
                return HostWindowSelectionResult(
                    selectedWindowID: focused.windowID,
                    nextLastFocusedHostWindowID: focused.windowID
                )
            }
            if let main = candidates
                .filter(\.isMain)
                .min(by: { $0.zOrderIndex < $1.zOrderIndex }) {
                return HostWindowSelectionResult(
                    selectedWindowID: main.windowID,
                    nextLastFocusedHostWindowID: main.windowID
                )
            }
            if let remembered {
                return HostWindowSelectionResult(
                    selectedWindowID: remembered.windowID,
                    nextLastFocusedHostWindowID: remembered.windowID
                )
            }
            return HostWindowSelectionResult(
                selectedWindowID: frontmost.windowID,
                nextLastFocusedHostWindowID: frontmost.windowID
            )
        }

        if let remembered {
            return HostWindowSelectionResult(
                selectedWindowID: remembered.windowID,
                nextLastFocusedHostWindowID: remembered.windowID
            )
        }

        return HostWindowSelectionResult(
            selectedWindowID: frontmost.windowID,
            nextLastFocusedHostWindowID: frontmost.windowID
        )
    }
}

/// 共享多窗宿主投影辅助工具（统一水滴、状态条与萌宠三件套的单窗状态投影，消除重复）
public enum CompanionHostProjection: Sendable {
    /// 解析有效在屏宿主窗口列表（兼容未填充 visibleHostWindows 的单窗快照）
    public static func resolveEffectiveVisibleHosts(from tracked: TrackedWindowState) -> [TrackedHostWindow] {
        if !tracked.visibleHostWindows.isEmpty {
            return tracked.visibleHostWindows
        }
        guard let hostID = tracked.hostWindowID,
              let hostFrame = tracked.hostFrameCocoa else {
            return []
        }
        return [
            TrackedHostWindow(
                windowID: hostID,
                frameCocoa: hostFrame,
                frameQuartz: .zero,
                title: tracked.windowTitle,
                isFocused: tracked.isAntigravityActive,
                isOccludedByFrontWindow: tracked.isOccludedByFrontWindow
            ),
        ]
    }

    /// 为指定宿主窗口构造独立的 `TrackedWindowState` 单窗投影
    public static func projectState(
        for host: TrackedHostWindow,
        in tracked: TrackedWindowState
    ) -> TrackedWindowState {
        let isPrimaryTarget = (host.windowID == tracked.hostWindowID)
        let isFocusedWindow = tracked.isAntigravityActive && host.isFocused
        return TrackedWindowState(
            isAntigravityActive: isFocusedWindow,
            hostWindowID: host.windowID,
            hostFrameCocoa: host.frameCocoa,
            windowTitle: host.title,
            hostRouteSignal: isPrimaryTarget ? tracked.hostRouteSignal : nil,
            isAccessibilityTrusted: tracked.isAccessibilityTrusted,
            isOccludedByFrontWindow: host.isOccludedByFrontWindow,
            isPointerHoveringExposedHost: isPrimaryTarget ? tracked.isPointerHoveringExposedHost : false,
            isSettingsPreviewActive: isPrimaryTarget ? tracked.isSettingsPreviewActive : false,
            isSystemDesktopOverviewActive: tracked.isSystemDesktopOverviewActive,
            isSpaceTransitionActive: tracked.isSpaceTransitionActive,
            isHostInternalModalActive: isPrimaryTarget ? tracked.isHostInternalModalActive : false,
            visibleHostWindows: [host]
        )
    }
}

/// 单个多窗伴随组件（水滴 / 状态条）在当前帧的目标状态规划
public struct CompanionPoolItemPlan: Equatable, Sendable {
    public let hostWindowID: Int
    public let projectedTrackedState: TrackedWindowState
    public let isFocusedHost: Bool
    public let isPrimaryTarget: Bool

    public init(
        hostWindowID: Int,
        projectedTrackedState: TrackedWindowState,
        isFocusedHost: Bool,
        isPrimaryTarget: Bool
    ) {
        self.hostWindowID = hostWindowID
        self.projectedTrackedState = projectedTrackedState
        self.isFocusedHost = isFocusedHost
        self.isPrimaryTarget = isPrimaryTarget
    }
}

/// 多窗伴随组件（水滴 / 状态条）增删与投影规划结果
public struct CompanionWindowPoolPlan: Equatable, Sendable {
    public let windowIDsToTearDown: [Int]
    public let items: [CompanionPoolItemPlan]

    public init(windowIDsToTearDown: [Int], items: [CompanionPoolItemPlan]) {
        self.windowIDsToTearDown = windowIDsToTearDown
        self.items = items
    }
}

/// 水滴与状态栏多窗实例池纯逻辑规划器（零 AppKit 副作用，支持确定性单测）
public enum CompanionWindowPoolPlanner: Sendable {
    /// 根据最新追踪状态与当前池内宿主 ID 集合，计算待释放旧实例及各可见宿主目标状态
    public static func planPool(
        tracked: TrackedWindowState,
        existingPoolHostIDs: Set<Int>,
        isFeatureEnabled: Bool = true
    ) -> CompanionWindowPoolPlan {
        guard isFeatureEnabled else {
            return CompanionWindowPoolPlan(
                windowIDsToTearDown: existingPoolHostIDs.sorted(),
                items: []
            )
        }
        let effectiveHosts = CompanionHostProjection.resolveEffectiveVisibleHosts(from: tracked)
        let activeIDs = Set(effectiveHosts.map(\.windowID))
        let toTearDown = existingPoolHostIDs.subtracting(activeIDs).sorted()

        let items = effectiveHosts.map { host in
            CompanionPoolItemPlan(
                hostWindowID: host.windowID,
                projectedTrackedState: CompanionHostProjection.projectState(for: host, in: tracked),
                isFocusedHost: tracked.isAntigravityActive && host.isFocused,
                isPrimaryTarget: host.windowID == tracked.hostWindowID
            )
        }
        return CompanionWindowPoolPlan(windowIDsToTearDown: toTearDown, items: items)
    }
}

/// 单个多窗萌宠池实例在当前帧的目标状态规划
public struct CornerPetPoolItemPlan: Equatable, Sendable {
    public let hostWindowID: Int
    public let projectedTrackedState: TrackedWindowState
    public let isFocusedHost: Bool
    public let isTypingInteractive: Bool
    public let isPowerSavingPassive: Bool
    public let aiState: CornerPetAIState

    public init(
        hostWindowID: Int,
        projectedTrackedState: TrackedWindowState,
        isFocusedHost: Bool,
        isTypingInteractive: Bool,
        isPowerSavingPassive: Bool,
        aiState: CornerPetAIState
    ) {
        self.hostWindowID = hostWindowID
        self.projectedTrackedState = projectedTrackedState
        self.isFocusedHost = isFocusedHost
        self.isTypingInteractive = isTypingInteractive
        self.isPowerSavingPassive = isPowerSavingPassive
        self.aiState = aiState
    }
}

/// 多窗萌宠实例池增删与每窗状态分发纯逻辑规划结果
public struct CornerPetPoolPlan: Equatable, Sendable {
    public let windowIDsToTearDown: [Int]
    public let items: [CornerPetPoolItemPlan]

    public init(windowIDsToTearDown: [Int], items: [CornerPetPoolItemPlan]) {
        self.windowIDsToTearDown = windowIDsToTearDown
        self.items = items
    }
}

/// 多窗萌宠实例池纯逻辑规划器（零 AppKit 副作用，支持确定性单测）
public enum CornerPetPoolPlanner: Sendable {
    /// 根据最新追踪状态与当前池内宿主 ID 集合，计算需要销毁的旧实例与各可见宿主窗口的目标状态
    public static func planPool(
        tracked: TrackedWindowState,
        existingPoolHostIDs: Set<Int>,
        isPetEnabled: Bool,
        primaryAIState: CornerPetAIState
    ) -> CornerPetPoolPlan {
        guard isPetEnabled else {
            return CornerPetPoolPlan(
                windowIDsToTearDown: existingPoolHostIDs.sorted(),
                items: []
            )
        }

        let effectiveHosts = CompanionHostProjection.resolveEffectiveVisibleHosts(from: tracked)
        let activeIDs = Set(effectiveHosts.map(\.windowID))
        let toTearDown = existingPoolHostIDs.subtracting(activeIDs).sorted()

        let items: [CornerPetPoolItemPlan] = effectiveHosts.map { host in
            let isPrimaryTarget = (host.windowID == tracked.hostWindowID)
            let isFocusedWindow = tracked.isAntigravityActive && host.isFocused
            let isHighFreqInteractive = isFocusedWindow || (tracked.isSettingsPreviewActive && isPrimaryTarget)
            let projected = CompanionHostProjection.projectState(for: host, in: tracked)
            return CornerPetPoolItemPlan(
                hostWindowID: host.windowID,
                projectedTrackedState: projected,
                isFocusedHost: isHighFreqInteractive,
                isTypingInteractive: isFocusedWindow,
                isPowerSavingPassive: !isHighFreqInteractive,
                aiState: isPrimaryTarget ? primaryAIState : .idle
            )
        }

        return CornerPetPoolPlan(windowIDsToTearDown: toTearDown, items: items)
    }
}
