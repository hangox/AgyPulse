import Foundation

/// 触发「跳过权限引导后果确认」弹窗的入口类型
public enum OnboardingSkipTrigger: String, Equatable, Sendable, Identifiable {
    /// 第 1 步欢迎页左下角点击「跳过引导」
    case skipWizard
    /// 第 2 步权限页未授予辅助功能权限时点击「继续」
    case continueWithoutPermission

    public var id: String { rawValue }
}

/// 缺失系统权限时对 AgyPulse 功能的影响分级
public enum OnboardingFeatureImpactLevel: Equatable, Sendable {
    /// 完全不可用 / 不显示（如输入框顶部状态条）
    case blocked
    /// 降级运行（如 250ms 轮询或手动外观反色）
    case degraded
    /// 正常可用（如 3D 水滴与展开大面板）
    case available
}

/// 跳过权限引导时的单项功能影响描述
public struct OnboardingSkipConsequenceItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let symbolName: String
    public let title: String
    public let badgeText: String
    public let detail: String
    public let impactLevel: OnboardingFeatureImpactLevel

    public init(
        id: String,
        symbolName: String,
        title: String,
        badgeText: String,
        detail: String,
        impactLevel: OnboardingFeatureImpactLevel
    ) {
        self.id = id
        self.symbolName = symbolName
        self.title = title
        self.badgeText = badgeText
        self.detail = detail
        self.impactLevel = impactLevel
    }
}

/// 跳过引导后果确认弹窗的纯值展示方案
public struct OnboardingSkipWarningPlan: Equatable, Sendable, Identifiable {
    public var id: String { trigger.rawValue }
    public let trigger: OnboardingSkipTrigger
    public let shouldPresent: Bool
    public let title: String
    public let subtitle: String
    public let primaryActionTitle: String
    public let secondaryActionTitle: String
    public let isAccessibilityMissing: Bool
    public let isScreenCaptureMissing: Bool
    public let items: [OnboardingSkipConsequenceItem]

    public init(
        trigger: OnboardingSkipTrigger,
        shouldPresent: Bool,
        title: String,
        subtitle: String,
        primaryActionTitle: String,
        secondaryActionTitle: String,
        isAccessibilityMissing: Bool,
        isScreenCaptureMissing: Bool,
        items: [OnboardingSkipConsequenceItem]
    ) {
        self.trigger = trigger
        self.shouldPresent = shouldPresent
        self.title = title
        self.subtitle = subtitle
        self.primaryActionTitle = primaryActionTitle
        self.secondaryActionTitle = secondaryActionTitle
        self.isAccessibilityMissing = isAccessibilityMissing
        self.isScreenCaptureMissing = isScreenCaptureMissing
        self.items = items
    }
}

/// 跳过引导 / 未授权继续时的后果评估器（纯函数，无 UI 依赖）
public enum OnboardingSkipWarningEvaluator {
    /// 根据触发入口与当前系统权限状态生成后果确认方案
    public static func evaluate(
        trigger: OnboardingSkipTrigger,
        isAccessibilityTrusted: Bool,
        isScreenCaptureTrusted: Bool,
        hasAcknowledgedMissingAccessibility: Bool = false
    ) -> OnboardingSkipWarningPlan {
        let isAccessibilityMissing = !isAccessibilityTrusted
        let isScreenCaptureMissing = !isScreenCaptureTrusted
        let shouldPresent: Bool = switch trigger {
        case .skipWizard:
            isAccessibilityMissing || isScreenCaptureMissing
        case .continueWithoutPermission:
            isAccessibilityMissing && !hasAcknowledgedMissingAccessibility
        }

        let copy = resolveCopy(
            trigger: trigger,
            isAccessibilityMissing: isAccessibilityMissing
        )
        let items = buildItems(
            isAccessibilityMissing: isAccessibilityMissing,
            isScreenCaptureMissing: isScreenCaptureMissing
        )

        return OnboardingSkipWarningPlan(
            trigger: trigger,
            shouldPresent: shouldPresent,
            title: copy.title,
            subtitle: copy.subtitle,
            primaryActionTitle: copy.primaryActionTitle,
            secondaryActionTitle: copy.secondaryActionTitle,
            isAccessibilityMissing: isAccessibilityMissing,
            isScreenCaptureMissing: isScreenCaptureMissing,
            items: items
        )
    }

    private struct ResolvedCopy {
        let title: String
        let subtitle: String
        let primaryActionTitle: String
        let secondaryActionTitle: String
    }

    private static func resolveCopy(
        trigger: OnboardingSkipTrigger,
        isAccessibilityMissing: Bool
    ) -> ResolvedCopy {
        switch trigger {
        case .skipWizard:
            if isAccessibilityMissing {
                return ResolvedCopy(
                    title: "确定要跳过权限引导吗？",
                    subtitle: "未开启「辅助功能」时，输入框顶部状态条将无法显示；随时可在设置或菜单栏补开。",
                    primaryActionTitle: "去开启权限",
                    secondaryActionTitle: "仍要跳过"
                )
            }
            return ResolvedCopy(
                title: "确定要跳过反色权限吗？",
                subtitle: "未开启「屏幕录制」时，3D 水滴将无法随代码区明暗自动反色；随时可在设置中补开。",
                primaryActionTitle: "去开启权限",
                secondaryActionTitle: "仍要跳过"
            )
        case .continueWithoutPermission:
            return ResolvedCopy(
                title: "暂未开启「辅助功能」权限",
                subtitle: "未开启该权限时，输入框顶部状态条将不会显示；你仍可先体验 3D 水滴，稍后在设置中补开。",
                primaryActionTitle: "立即去授权…",
                secondaryActionTitle: "暂不开启，继续"
            )
        }
    }

    private static func buildItems(
        isAccessibilityMissing: Bool,
        isScreenCaptureMissing: Bool
    ) -> [OnboardingSkipConsequenceItem] {
        var items: [OnboardingSkipConsequenceItem] = []
        if isAccessibilityMissing {
            items.append(
                OnboardingSkipConsequenceItem(
                    id: "composer-status-bar",
                    symbolName: "rectangle.bottomthird.inset.filled",
                    title: "输入框顶部状态条",
                    badgeText: "暂不显示",
                    detail: "需「辅助功能」定位 Antigravity 输入框并避让弹窗",
                    impactLevel: .blocked
                )
            )
            items.append(
                OnboardingSkipConsequenceItem(
                    id: "window-follow",
                    symbolName: "macwindow.on.rectangle",
                    title: "窗口跟随与切会话",
                    badgeText: "降级轮询",
                    detail: "降级为 250ms 轮询，暂不支持 0.1s 切会话同步",
                    impactLevel: .degraded
                )
            )
        }
        if isScreenCaptureMissing {
            items.append(
                OnboardingSkipConsequenceItem(
                    id: "backdrop-contrast",
                    symbolName: "circle.lefthalf.filled",
                    title: "水滴背景自动反色",
                    badgeText: "手动外观",
                    detail: "暂不按代码区明暗自动反色，可右键切换深浅外观",
                    impactLevel: .degraded
                )
            )
        }
        items.append(
            OnboardingSkipConsequenceItem(
                id: "droplet-and-hud",
                symbolName: "drop.fill",
                title: "3D 水滴与展开大面板",
                badgeText: "正常可用",
                detail: "仍可贴边显示水滴并悬停/单击展开实时统计面板",
                impactLevel: .available
            )
        )
        return items
    }
}
