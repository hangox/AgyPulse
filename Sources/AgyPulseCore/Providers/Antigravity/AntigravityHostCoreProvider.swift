import CoreGraphics
import Foundation

/// Antigravity 桌面客户端平台特征描述实现
public struct AntigravityPlatformDescriptor: HostPlatformDescriptor, Sendable {
    public static let shared = AntigravityPlatformDescriptor()

    public let id: ComposerHostProfile = .antigravity
    public let bundleIdentifier = "com.google.antigravity"
    public let displayName = "Antigravity"
    public let supportsWindowURLRouteSignal = true
    public let supportsAntigravityPanelActions = true
    public let supportsComposerPathDrop = true

    public var hideStatusBarMenuTitle: String {
        L10n.tr("隐藏反反重力条", en: "Hide Composer Status Bar")
    }

    public init() {}

    public func isPrimaryHostWebAreaURL(_ rawURL: String) -> Bool {
        HostWindowCandidateEvaluator.isLoopbackHostURL(rawURL)
    }

    public func isEmbeddedPreviewWebAreaURL(_ rawURL: String) -> Bool {
        let lower = rawURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, !isPrimaryHostWebAreaURL(lower) else { return false }
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }
}

/// Antigravity 宿主模态遮罩判定策略（严格维持既有灯箱、Sheet 与全屏焦点祖先语义）
public struct AntigravityModalPolicy: HostModalDetectionPolicy, Sendable {
    public static let shared = AntigravityModalPolicy()

    public init() {}

    public func shouldIgnorePortalNode(_ node: HostInternalModalNodeDescriptor) -> Bool {
        HostInternalModalEvaluator.isToastOrIgnoredPortal(node)
    }

    public func isPortalBackdropOverlay(_ node: HostInternalModalNodeDescriptor, hostQuartz: CGRect) -> Bool {
        HostInternalModalEvaluator.isPortalBackdropOverlay(node, hostQuartz: hostQuartz)
    }

    public func isFocusedFullscreenModalAncestor(
        _ node: HostInternalModalNodeDescriptor,
        hostQuartz: CGRect
    ) -> Bool {
        HostInternalModalEvaluator.isFocusedFullscreenModalAncestor(node, hostQuartz: hostQuartz)
    }

    public func shouldCountRootStackFullscreenSibling(_ node: HostInternalModalNodeDescriptor) -> Bool {
        node.hasVisibleContentChild
            || HostInternalModalEvaluator.hasModalBackdropKeyword(domId: node.domId, classList: node.classList)
    }

    public func shouldTreatHitElementAsPassthrough(role: String, domId: String, classList: [String]) -> Bool {
        false
    }
}

/// Antigravity 遥测计算策略（Gemini/Claude 双组配额、500k/1M/200k 上下文上限与 300s 缓存参考窗口）
public struct AntigravityMetricsPolicy: HostMetricsPolicy, Sendable {
    public static let shared = AntigravityMetricsPolicy()

    public init() {}

    public func contextCapTokens(
        for stats: ConversationStatsSnapshot,
        modelName: String,
        mode: ContextRingCapMode,
        overrideMode: ComposerStatusBarContextCapOverride?
    ) -> Int {
        if let reported = stats.contextWindowTokens, reported > 0 {
            return reported
        }
        let resolvedMode: ContextRingCapMode
        switch overrideMode ?? .inherit {
        case .inherit:
            resolvedMode = mode
        case .practical500k:
            resolvedMode = .practical500k
        case .modelWindow:
            resolvedMode = .modelWindow
        case .practical512k:
            let lower = modelName.lowercased()
            if lower.contains("flash-lite") || lower.contains("flash") {
                return 262_144
            }
            if lower.contains("gemini") || lower.contains("orchestrator") {
                return 524_288
            }
            return MiniDotRingEvaluator.standardWindowCapTokens
        }
        switch resolvedMode {
        case .practical500k:
            return MiniDotRingEvaluator.practicalCapTokens
        case .modelWindow:
            let lower = modelName.lowercased()
            if lower.contains("gemini") || lower.contains("orchestrator") {
                return MiniDotRingEvaluator.largeWindowCapTokens
            }
            return MiniDotRingEvaluator.standardWindowCapTokens
        }
    }

    public func autoCompactTokens(for stats: ConversationStatsSnapshot, modelName: String, capTokens: Int) -> Int {
        let safeCap = max(1, capTokens)
        if let reported = stats.contextWindowTokens, reported > 0 {
            return min(safeCap, max(1, Int((Double(reported) * 0.95).rounded())))
        }
        let lower = modelName.lowercased()
        let threshold = lower.contains("claude")
            ? MiniDotRingEvaluator.standardWindowCapTokens
            : MiniDotRingEvaluator.practicalCapTokens
        return min(safeCap, threshold)
    }

    public func matchQuotaPair(
        forModelName modelName: String,
        quotas: [QuotaBucket]
    ) -> ComposerStatusBarMatchedQuotaPair {
        guard !quotas.isEmpty else {
            return ComposerStatusBarMatchedQuotaPair(
                groupPrefix: L10n.tr("配额", en: "Quota"),
                bucket5h: nil,
                bucketWeekly: nil
            )
        }
        let lowerModel = modelName.lowercased()
        let prefersThirdParty = lowerModel.contains("claude")
            || lowerModel.contains("gpt")
            || lowerModel.contains("opus")
            || lowerModel.contains("sonnet")

        let preferredBuckets = quotas.filter { bucket in
            let groupLower = bucket.group.lowercased()
            let idLower = bucket.id.lowercased()
            if prefersThirdParty {
                return groupLower.contains("claude") || groupLower.contains("gpt") || idLower.contains("3p")
            }
            return groupLower.contains("gemini") || idLower.contains("gemini")
        }
        let chosenBuckets = preferredBuckets.isEmpty
            ? quotas.filter { $0.group == quotas.first?.group }
            : preferredBuckets

        let prefix = resolveGroupPrefix(buckets: chosenBuckets, prefersThirdParty: prefersThirdParty)
        let b5h = chosenBuckets.first { $0.window.lowercased() == "5h" }
        let bWeekly = chosenBuckets.first {
            let w = $0.window.lowercased()
            return w == "weekly" || w == "week"
        }
        return ComposerStatusBarMatchedQuotaPair(groupPrefix: prefix, bucket5h: b5h, bucketWeekly: bWeekly)
    }

    public func normalizedQuotaGroupKey(from rawGroup: String) -> String {
        let lower = rawGroup.lowercased()
        if lower.contains("claude") || lower.contains("gpt") || lower.contains("3p") {
            return "claude"
        }
        return "gemini"
    }

    public func quotaGroupDisplayName(forGroupPrefix groupPrefix: String, bucket: QuotaBucket?) -> String {
        let key = normalizedQuotaGroupKey(from: groupPrefix)
        return key == "claude" ? "Claude" : "Gemini"
    }

    public func shortQuotaTooltipGroupName(for bucket: QuotaBucket) -> String {
        let groupLower = bucket.group.lowercased()
        return groupLower.contains("gemini") ? "Gemini" : "Claude/GPT"
    }

    public func evaluateCacheFreshness(
        stats: ConversationStatsSnapshot,
        profile: CacheTTLProfileSnapshot,
        now: Date
    ) -> CacheFreshnessStatus? {
        CacheFreshnessEvaluator.evaluate(stats: stats, profile: profile, now: now)
    }

    private func resolveGroupPrefix(buckets: [QuotaBucket], prefersThirdParty: Bool) -> String {
        if let firstGroup = buckets.first?.group.lowercased() {
            if firstGroup.contains("gemini") { return "Gemini" }
            if firstGroup.contains("claude") { return "Claude" }
        }
        if let firstId = buckets.first?.id.lowercased() {
            if firstId.contains("gemini") { return "Gemini" }
            if firstId.contains("3p") { return "Claude" }
        }
        return prefersThirdParty ? "Claude" : "Gemini"
    }
}

/// Antigravity 宿主 Core Provider 单例入口
public struct AntigravityHostCoreProvider: HostCoreProvider, Sendable {
    public static let shared = AntigravityHostCoreProvider()

    public let descriptor: any HostPlatformDescriptor = AntigravityPlatformDescriptor.shared
    public let modalPolicy: any HostModalDetectionPolicy = AntigravityModalPolicy.shared
    public let metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared

    public init() {}
}
