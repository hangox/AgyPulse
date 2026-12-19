import CoreGraphics
import Foundation

/// 输入框状态条配额匹配结果（5h 短窗 + 7d 周窗）
public struct ComposerStatusBarMatchedQuotaPair: Equatable, Sendable {
    public let groupPrefix: String
    public let bucket5h: QuotaBucket?
    public let bucketWeekly: QuotaBucket?

    public init(groupPrefix: String, bucket5h: QuotaBucket?, bucketWeekly: QuotaBucket?) {
        self.groupPrefix = groupPrefix
        self.bucket5h = bucket5h
        self.bucketWeekly = bucketWeekly
    }
}

/// 宿主应用元信息与网页宿主特征描述契约
public protocol HostPlatformDescriptor: Sendable {
    var id: ComposerHostProfile { get }
    var bundleIdentifier: String { get }
    var displayName: String { get }
    var supportsWindowURLRouteSignal: Bool { get }
    var supportsAntigravityPanelActions: Bool { get }
    var supportsComposerPathDrop: Bool { get }
    var hideStatusBarMenuTitle: String { get }
    func isPrimaryHostWebAreaURL(_ rawURL: String) -> Bool
    func isEmbeddedPreviewWebAreaURL(_ rawURL: String) -> Bool
}

/// 宿主应用内部模态弹窗与穿透层探测策略契约
public protocol HostModalDetectionPolicy: Sendable {
    func shouldIgnorePortalNode(_ node: HostInternalModalNodeDescriptor) -> Bool
    func isPortalBackdropOverlay(_ node: HostInternalModalNodeDescriptor, hostQuartz: CGRect) -> Bool
    func isFocusedFullscreenModalAncestor(_ node: HostInternalModalNodeDescriptor, hostQuartz: CGRect) -> Bool
    func shouldCountRootStackFullscreenSibling(_ node: HostInternalModalNodeDescriptor) -> Bool
    func shouldTreatHitElementAsPassthrough(role: String, domId: String, classList: [String]) -> Bool
}

/// 宿主遥测计算口径契约（上下文窗口、自动压缩线、配额归组与缓存保鲜默认窗口）
public protocol HostMetricsPolicy: Sendable {
    func contextCapTokens(
        for stats: ConversationStatsSnapshot,
        modelName: String,
        mode: ContextRingCapMode,
        overrideMode: ComposerStatusBarContextCapOverride?
    ) -> Int
    func autoCompactTokens(for stats: ConversationStatsSnapshot, modelName: String, capTokens: Int) -> Int
    func matchQuotaPair(forModelName modelName: String, quotas: [QuotaBucket]) -> ComposerStatusBarMatchedQuotaPair
    func normalizedQuotaGroupKey(from rawGroup: String) -> String
    func quotaGroupDisplayName(forGroupPrefix groupPrefix: String, bucket: QuotaBucket?) -> String
    func shortQuotaTooltipGroupName(for bucket: QuotaBucket) -> String
    func evaluateCacheFreshness(
        stats: ConversationStatsSnapshot,
        profile: CacheTTLProfileSnapshot,
        now: Date
    ) -> CacheFreshnessStatus?
}

/// AygPulseCore 宿主抽象 Provider（聚合平台描述、模态判定与指标计算策略）
public protocol HostCoreProvider: Sendable {
    var descriptor: any HostPlatformDescriptor { get }
    var modalPolicy: any HostModalDetectionPolicy { get }
    var metricsPolicy: any HostMetricsPolicy { get }
}

/// 宿主 Core Provider 注册表
public enum HostCoreProviderRegistry: Sendable {
    public static func provider(for id: ComposerHostProfile) -> any HostCoreProvider {
        switch id {
        case .antigravity:
            return AntigravityHostCoreProvider.shared
        case .codex:
            return CodexHostCoreProvider.shared
        }
    }
}
