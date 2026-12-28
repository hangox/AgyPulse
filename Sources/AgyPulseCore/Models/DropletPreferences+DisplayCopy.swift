import Foundation

public extension DropletContrastMode {
    /// 本地化显示标题
    var displayTitle: String {
        switch self {
        case .auto:
            return L10n.tr("自动（跟随宿主）", en: "Auto (Follow Host)")
        case .darkBackdrop:
            return L10n.tr("深色（暗底亮字）", en: "Dark (Light Text)")
        case .lightBackdrop:
            return L10n.tr("浅色（亮底深字）", en: "Light (Dark Text)")
        }
    }

    var symbolName: String {
        switch self {
        case .auto: "circle.lefthalf.filled"
        case .lightBackdrop: "sun.max.fill"
        case .darkBackdrop: "moon.fill"
        }
    }

    /// 右键菜单摘要短标签
    var shortAppearanceTitle: String {
        switch self {
        case .auto:
            return L10n.tr("自动", en: "Auto")
        case .lightBackdrop:
            return L10n.tr("浅色", en: "Light")
        case .darkBackdrop:
            return L10n.tr("深色", en: "Dark")
        }
    }

    /// 右键外观子菜单条目本地化标题
    var contextMenuItemTitle: String {
        switch self {
        case .auto:
            return L10n.tr("自动跟随宿主", en: "Follow Host")
        case .lightBackdrop:
            return L10n.tr("浅色外观", en: "Light Appearance")
        case .darkBackdrop:
            return L10n.tr("深色外观", en: "Dark Appearance")
        }
    }
}

public extension ContextRingCapMode {
    /// 本地化显示标题
    var displayTitle: String {
        switch self {
        case .practical500k:
            return L10n.tr("实用 500k 上限", en: "Practical 500k Cap")
        case .modelWindow:
            return L10n.tr("模型原生窗口", en: "Model Native Window")
        }
    }
}

public extension LiquidGlassIntensity {
    /// 本地化显示标题
    var displayTitle: String {
        switch self {
        case .ultraClear:
            return L10n.tr("极透水晶", en: "Ultra Clear")
        case .clear:
            return L10n.tr("清透均衡", en: "Clear")
        case .frosted:
            return L10n.tr("柔雾通透", en: "Frosted")
        case .regular:
            return L10n.tr("原生厚磨砂", en: "Regular Glass")
        }
    }

    /// 设置页与预览卡片用的简短标签
    var shortTitle: String {
        switch self {
        case .ultraClear:
            return L10n.tr("极透水晶", en: "Ultra Clear")
        case .clear:
            return L10n.tr("清透均衡", en: "Clear")
        case .frosted:
            return L10n.tr("柔雾通透", en: "Frosted")
        case .regular:
            return L10n.tr("厚磨砂", en: "Regular")
        }
    }

    /// 面向用户的档位特征说明文案
    var detailDescription: String {
        switch self {
        case .ultraClear:
            return L10n.tr(
                "极低光学遮蔽，最大程度透出底层代码与壁纸纹理",
                en: "Minimal optical tint, letting underlying code and wallpaper shine through"
            )
        case .clear:
            return L10n.tr(
                "兼具透明折射与轻量文字衬影，日常阅读最均衡的默认档位",
                en: "Balanced clear refraction and subtle text backing for everyday readability"
            )
        case .frosted:
            return L10n.tr(
                "保留边缘液态玻璃光泽，同时加厚内部柔雾以提升复杂背景可读性",
                en: "Preserves liquid glass edge highlights with richer frost over busy backgrounds"
            )
        case .regular:
            return L10n.tr(
                "接近系统原生磨砂质感，在复杂彩色背景下抗干扰能力最强",
                en: "System-native frosted material offering maximum legibility over vivid backdrops"
            )
        }
    }
}

public extension RingGlowStyle {
    /// 本地化显示标题
    var displayTitle: String {
        switch self {
        case .none:
            return L10n.tr("纯线条", en: "Hairline Only")
        case .soft:
            return L10n.tr("柔和扩散", en: "Soft Glow")
        case .vivid:
            return L10n.tr("浓郁光晕", en: "Vivid Glow")
        }
    }
}

public extension SessionSwitchAnimationStyle {
    /// 设置页菜单展示标题
    var displayTitle: String {
        switch self {
        case .none:
            return L10n.tr("关闭（静默切换）", en: "Off (Silent)")
        case .dialSnap:
            return L10n.tr("精密拨盘", en: "Dial Snap")
        case .liquidRipple:
            return L10n.tr("液滴涟漪", en: "Liquid Ripple")
        case .refractSweep:
            return L10n.tr("折射掠光", en: "Refract Sweep")
        }
    }

    /// 紧凑短标题
    var shortTitle: String {
        switch self {
        case .none:
            return L10n.tr("关闭", en: "Off")
        case .dialSnap:
            return L10n.tr("精密拨盘", en: "Dial Snap")
        case .liquidRipple:
            return L10n.tr("液滴涟漪", en: "Liquid Ripple")
        case .refractSweep:
            return L10n.tr("折射掠光", en: "Refract Sweep")
        }
    }
}
