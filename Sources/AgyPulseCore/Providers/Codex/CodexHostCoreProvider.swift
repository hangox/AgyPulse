import CoreGraphics
import Foundation

/// ChatGPT / Codex 桌面客户端平台特征描述实现
public struct CodexPlatformDescriptor: HostPlatformDescriptor, Sendable {
    public static let shared = CodexPlatformDescriptor()

    public let id: ComposerHostProfile = .codex
    public let bundleIdentifier = "com.openai.codex"
    public let displayName = "ChatGPT"
    public let supportsWindowURLRouteSignal = false
    public let supportsAntigravityPanelActions = false
    public let supportsComposerPathDrop = false

    public var hideStatusBarMenuTitle: String {
        L10n.tr("隐藏 ChatGPT 状态条", en: "Hide ChatGPT Status Bar")
    }

    public init() {}

    public func isPrimaryHostWebAreaURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("app://")
    }

    public func isEmbeddedPreviewWebAreaURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, !lower.hasPrefix("app://") else { return false }
        return lower.hasPrefix("file://")
            || lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
    }
}

/// ChatGPT (Codex) 宿主模态探测策略（放行右侧浏览器分屏 / zoom viewport 的 `pointer-events-none fixed inset-0` 全屏穿透壳）
public struct CodexModalPolicy: HostModalDetectionPolicy, Sendable {
    public static let shared = CodexModalPolicy()
    private static let modalHitRoles: Set<String> = ["AXDialog", "AXSheet", "AXPopover", "AXMenu", "AXWebDialog"]

    public init() {}

    public func shouldIgnorePortalNode(_ node: HostInternalModalNodeDescriptor) -> Bool {
        HostInternalModalEvaluator.isToastOrIgnoredPortal(node)
    }

    public func isPortalBackdropOverlay(_ node: HostInternalModalNodeDescriptor, hostQuartz: CGRect) -> Bool {
        if HostInternalModalEvaluator.isExplicitModalDialog(node, hostQuartz: hostQuartz) {
            return true
        }
        // 右侧内置浏览器分屏等全屏穿透承载层自身不构成阻断模态；保持不加入 ignore 以便继续扫描子树内弹窗
        if isNonSemanticPassthroughShell(node) {
            return false
        }
        return HostInternalModalEvaluator.isPortalBackdropOverlay(node, hostQuartz: hostQuartz)
    }

    public func isFocusedFullscreenModalAncestor(
        _ node: HostInternalModalNodeDescriptor,
        hostQuartz: CGRect
    ) -> Bool {
        if HostInternalModalEvaluator.isExplicitModalDialog(node, hostQuartz: hostQuartz) {
            return true
        }
        if isNonSemanticPassthroughShell(node) {
            return false
        }
        return HostInternalModalEvaluator.isFocusedFullscreenModalAncestor(node, hostQuartz: hostQuartz)
    }

    public func shouldCountRootStackFullscreenSibling(_ node: HostInternalModalNodeDescriptor) -> Bool {
        if isNonSemanticPassthroughShell(node) {
            return false
        }
        return node.hasVisibleContentChild
            || HostInternalModalEvaluator.hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
    }

    public func shouldTreatHitElementAsPassthrough(role: String, domId: String, classList: [String]) -> Bool {
        guard !Self.modalHitRoles.contains(role) else { return false }
        return HostInternalModalEvaluator.isPointerPassthroughLayer(classList)
            && !HostInternalModalEvaluator.hasModalBackdropKeyword(domId: domId, classList: classList)
    }

    private func isNonSemanticPassthroughShell(_ node: HostInternalModalNodeDescriptor) -> Bool {
        HostInternalModalEvaluator.isPointerPassthroughLayer(node.classList)
            && !HostInternalModalEvaluator.hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
    }
}

/// ChatGPT (Codex) 遥测计算策略（真实有效窗口不双重打折、独立 `"codex"` 配额账本与 600s OpenAI 默认缓存保鲜窗）
public struct CodexMetricsPolicy: HostMetricsPolicy, Sendable {
    public static let shared = CodexMetricsPolicy()
    public static let defaultFallbackContextWindowTokens = 258_400
    public static let defaultFallbackCacheTTLSec: Double = 600.0

    public init() {}

    public func contextCapTokens(
        for stats: ConversationStatsSnapshot,
        modelName: String,
        mode: ContextRingCapMode,
        overrideMode: ComposerStatusBarContextCapOverride?
    ) -> Int {
        _ = modelName
        _ = mode
        _ = overrideMode
        if let reported = stats.contextWindowTokens, reported > 0 {
            return reported
        }
        return Self.defaultFallbackContextWindowTokens
    }

    public func autoCompactTokens(for stats: ConversationStatsSnapshot, modelName: String, capTokens: Int) -> Int {
        _ = modelName
        let safeCap = max(1, capTokens)
        if let reported = stats.contextWindowTokens, reported > 0 {
            return min(safeCap, reported)
        }
        return safeCap
    }

    public func matchQuotaPair(
        forModelName modelName: String,
        quotas: [QuotaBucket]
    ) -> ComposerStatusBarMatchedQuotaPair {
        _ = modelName
        guard !quotas.isEmpty else {
            return ComposerStatusBarMatchedQuotaPair(
                groupPrefix: "GPT",
                bucket5h: nil,
                bucketWeekly: nil
            )
        }
        let chosenBuckets = quotas.filter { $0.group == quotas.first?.group }
        let b5h = chosenBuckets.first { $0.window.lowercased() == "5h" }
        let bWeekly = chosenBuckets.first {
            let w = $0.window.lowercased()
            return w == "weekly" || w == "week"
        }
        return ComposerStatusBarMatchedQuotaPair(
            groupPrefix: resolveGroupPrefix(from: chosenBuckets.first),
            bucket5h: b5h,
            bucketWeekly: bWeekly
        )
    }

    public func normalizedQuotaGroupKey(from rawGroup: String) -> String {
        _ = rawGroup
        return "codex"
    }

    public func quotaGroupDisplayName(forGroupPrefix groupPrefix: String, bucket: QuotaBucket?) -> String {
        let trimmed = groupPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != "GPT" {
            return trimmed
        }
        return "GPT"
    }

    public func shortQuotaTooltipGroupName(for bucket: QuotaBucket) -> String {
        let trimmed = bucket.group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "ChatGPT" }
        if let parenStart = trimmed.firstIndex(of: "("), parenStart > trimmed.startIndex {
            return trimmed
        }
        return "ChatGPT"
    }

    public func evaluateCacheFreshness(
        stats: ConversationStatsSnapshot,
        profile: CacheTTLProfileSnapshot,
        now: Date
    ) -> CacheFreshnessStatus? {
        guard stats.totalSteps > 0,
              stats.liveActivity.state == .idle,
              stats.summary.latestContextTokens >= CacheTTLEstimator.minContextTokens,
              let endedAtSec = stats.summary.latestStepEndedAtSec,
              endedAtSec > 0 else {
            return nil
        }
        let idleSec = max(0, now.timeIntervalSince1970 - endedAtSec)
        let resolved = profile.resolveEstimate(forModelId: stats.summary.latestStepModelId)
        let effectiveEstimate: CacheTTLEstimate
        if resolved.source == .defaultFallback {
            effectiveEstimate = CacheTTLEstimate(
                thresholdSec: Self.defaultFallbackCacheTTLSec,
                sampleCount: resolved.sampleCount,
                expiredSampleCount: resolved.expiredSampleCount,
                source: .defaultFallback
            )
        } else {
            effectiveEstimate = resolved
        }
        return CacheFreshnessStatus(
            isLikelyExpired: idleSec >= effectiveEstimate.thresholdSec,
            idleSec: idleSec,
            estimate: effectiveEstimate
        )
    }

    private func resolveGroupPrefix(from bucket: QuotaBucket?) -> String {
        guard let rawGroup = bucket?.group.trimmingCharacters(in: .whitespacesAndNewlines), !rawGroup.isEmpty else {
            return "GPT"
        }
        if let open = rawGroup.firstIndex(of: "("),
           let close = rawGroup.lastIndex(of: ")"),
           close > rawGroup.index(after: open) {
            let inner = rawGroup[rawGroup.index(after: open) ..< close]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty {
                return inner
            }
        }
        return "GPT"
    }
}

/// ChatGPT / Codex 宿主 Core Provider 单例入口
public struct CodexHostCoreProvider: HostCoreProvider, Sendable {
    public static let shared = CodexHostCoreProvider()

    public let descriptor: any HostPlatformDescriptor = CodexPlatformDescriptor.shared
    public let modalPolicy: any HostModalDetectionPolicy = CodexModalPolicy.shared
    public let metricsPolicy: any HostMetricsPolicy = CodexMetricsPolicy.shared

    public init() {}
}
