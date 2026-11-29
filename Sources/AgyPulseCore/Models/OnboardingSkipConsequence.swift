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
                    title: L10n.tr("确定要跳过权限引导吗？", en: "Skip permission setup?"),
                    subtitle: L10n.tr(
                        "未开启「辅助功能」时，输入框顶部状态条将无法显示；随时可在设置或菜单栏补开。",
                        en: "Without Accessibility permission, the composer status bar will be hidden. "
                            + "You can enable it anytime in Settings or the menu bar."
                    ),
                    primaryActionTitle: L10n.tr("去开启权限", en: "Enable Permissions"),
                    secondaryActionTitle: L10n.tr("仍要跳过", en: "Skip Anyway")
                )
            }
            return ResolvedCopy(
                title: L10n.tr("确定要跳过反色权限吗？", en: "Skip auto-contrast permission?"),
                subtitle: L10n.tr(
                    "未开启「屏幕录制」时，3D 水滴将无法随代码区明暗自动反色；随时可在设置中补开。",
                    en: "Without Screen Recording permission, the 3D droplet won't adapt contrast automatically. "
                        + "You can enable it anytime in Settings."
                ),
                primaryActionTitle: L10n.tr("去开启权限", en: "Enable Permission"),
                secondaryActionTitle: L10n.tr("仍要跳过", en: "Skip Anyway")
            )
        case .continueWithoutPermission:
            return ResolvedCopy(
                title: L10n.tr("暂未开启「辅助功能」权限", en: "Accessibility Permission Not Enabled"),
                subtitle: L10n.tr(
                    "未开启该权限时，输入框顶部状态条将不会显示；你仍可先体验 3D 水滴，稍后在设置中补开。",
                    en: "Without this permission, the composer status bar won't appear. "
                        + "You can still use the 3D droplet and grant access later in Settings."
                ),
                primaryActionTitle: L10n.tr("立即去授权…", en: "Grant Access…"),
                secondaryActionTitle: L10n.tr("暂不开启，继续", en: "Continue Without It")
            )
        }
    }

    private static func buildItems(
        isAccessibilityMissing: Bool,
        isScreenCaptureMissing: Bool
    ) -> [OnboardingSkipConsequenceItem] {
        var items: [OnboardingSkipConsequenceItem] = []
        if isAccessibilityMissing {
            items.append(contentsOf: accessibilityConsequenceItems())
        }
        if isScreenCaptureMissing {
            items.append(screenCaptureConsequenceItem())
        }
        items.append(
            OnboardingSkipConsequenceItem(
                id: "droplet-and-hud",
                symbolName: "drop.fill",
                title: L10n.tr("3D 水滴与展开大面板", en: "3D Droplet & Expanded HUD"),
                badgeText: L10n.tr("正常可用", en: "Available"),
                detail: L10n.tr(
                    "仍可贴边显示水滴并悬停/单击展开实时统计面板",
                    en: "The floating droplet and expandable stats HUD remain available"
                ),
                impactLevel: .available
            )
        )
        return items
    }

    private static func accessibilityConsequenceItems() -> [OnboardingSkipConsequenceItem] {
        [
            OnboardingSkipConsequenceItem(
                id: "composer-status-bar",
                symbolName: "rectangle.bottomthird.inset.filled",
                title: L10n.tr("输入框顶部状态条", en: "Composer Status Bar"),
                badgeText: L10n.tr("暂不显示", en: "Hidden"),
                detail: L10n.tr(
                    "需「辅助功能」定位 Antigravity 输入框并避让弹窗",
                    en: "Requires Accessibility to locate the Antigravity composer and avoid popups"
                ),
                impactLevel: .blocked
            ),
            OnboardingSkipConsequenceItem(
                id: "window-follow",
                symbolName: "macwindow.on.rectangle",
                title: L10n.tr("窗口跟随与切会话", en: "Window Follow & Session Sync"),
                badgeText: L10n.tr("降级轮询", en: "Polling Fallback"),
                detail: L10n.tr(
                    "降级为 250ms 轮询，暂不支持 0.1s 切会话同步",
                    en: "Falls back to 250ms polling instead of 0.1s instant sync"
                ),
                impactLevel: .degraded
            ),
        ]
    }

    private static func screenCaptureConsequenceItem() -> OnboardingSkipConsequenceItem {
        OnboardingSkipConsequenceItem(
            id: "backdrop-contrast",
            symbolName: "circle.lefthalf.filled",
            title: L10n.tr("水滴背景自动反色", en: "Auto Backdrop Contrast"),
            badgeText: L10n.tr("手动外观", en: "Manual Theme"),
            detail: L10n.tr(
                "暂不按代码区明暗自动反色，可右键切换深浅外观",
                en: "Won't auto-adapt to editor brightness; switch manually via context menu"
            ),
            impactLevel: .degraded
        )
    }
}
