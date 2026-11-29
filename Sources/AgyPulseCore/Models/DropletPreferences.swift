import Foundation

/// 3D 透明水滴的背景明暗反色策略
public enum DropletContrastMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 自动反色：有屏幕采样权限时按水滴底层局部亮度反色，否则跟随系统外观
    case auto
    /// 强制暗底白字反色模式
    case darkBackdrop
    /// 强制亮底黑字模式
    case lightBackdrop

    /// 中文显示标题
    public var displayTitle: String {
        switch self {
        case .auto:
            return "自动反色"
        case .darkBackdrop:
            return "强制暗底白字"
        case .lightBackdrop:
            return "强制亮底黑字"
        }
    }

    /// 右键菜单摘要短标签
    public var shortAppearanceTitle: String {
        switch self {
        case .auto:
            return "自动"
        case .lightBackdrop:
            return "浅色"
        case .darkBackdrop:
            return "深色"
        }
    }

    /// 右键外观子菜单条目中文标题
    public var contextMenuItemTitle: String {
        switch self {
        case .auto:
            return "自动跟随背景"
        case .lightBackdrop:
            return "浅色外观"
        case .darkBackdrop:
            return "深色外观"
        }
    }
}

/// 外圈上下文进度弧的上限分母模式
public enum ContextRingCapMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 实用 500k 上限（便于直观察觉长会话降智区间）
    case practical500k
    /// 按当前模型原生最大上下文窗口计算（Gemini/Orchestrator 1M，其余 200k）
    case modelWindow

    /// 中文显示标题
    public var displayTitle: String {
        switch self {
        case .practical500k:
            return "实用 500k 上限"
        case .modelWindow:
            return "模型原生窗口"
        }
    }
}

/// 展开大面板液态玻璃通透程度（实时调节光学垫层与系统 .clear / .regular 材质）
public enum LiquidGlassIntensity: String, Codable, Equatable, Sendable, CaseIterable {
    /// 极透水晶：最小光学填充 + 原生 .clear 折射
    case ultraClear
    /// 清透均衡：默认 .clear 液态玻璃与适度光学衬影
    case clear
    /// 柔雾通透：保留 .clear 边缘折射并强化内部雾面衬底
    case frosted
    /// 原生厚磨砂：使用系统原生 .regular 磨砂玻璃
    case regular

    /// 中文显示标题
    public var displayTitle: String {
        switch self {
        case .ultraClear:
            return "极透水晶"
        case .clear:
            return "清透均衡"
        case .frosted:
            return "柔雾通透"
        case .regular:
            return "原生厚磨砂"
        }
    }

    /// 设置页与预览卡片用的简短标签
    public var shortTitle: String {
        switch self {
        case .ultraClear:
            return "极透水晶"
        case .clear:
            return "清透均衡"
        case .frosted:
            return "柔雾通透"
        case .regular:
            return "厚磨砂"
        }
    }

    /// 面向用户的档位特征说明文案
    public var detailDescription: String {
        switch self {
        case .ultraClear:
            return "极低光学遮蔽，最大程度透出底层代码与壁纸纹理"
        case .clear:
            return "兼具透明折射与轻量文字衬影，日常阅读最均衡的默认档位"
        case .frosted:
            return "保留边缘液态玻璃光泽，同时加厚内部柔雾以提升复杂背景可读性"
        case .regular:
            return "接近系统原生磨砂质感，在复杂彩色背景下抗干扰能力最强"
        }
    }
}

/// 水滴外环向球体内部的光学扩散模式
public enum RingGlowStyle: String, Codable, Equatable, Sendable, CaseIterable {
    /// 纯线条：仅保留最外缘细线弧，不向内扩散
    case none
    /// 柔和扩散：沿进度弧向内折射轻度光晕，不遮挡中心数字
    case soft
    /// 浓郁光晕：强化内壁边缘色彩泛光，余光一目了然
    case vivid

    /// 中文显示标题
    public var displayTitle: String {
        switch self {
        case .none:
            return "纯线条"
        case .soft:
            return "柔和扩散"
        case .vivid:
            return "浓郁光晕"
        }
    }
}

/// 切换会话时 3D 水滴悬浮球的微动效方案（默认关闭，静默切换无闪烁）
public enum SessionSwitchAnimationStyle: String, Codable, Equatable, Sendable, CaseIterable {
    /// 默认：静默切换（零光环闪烁、零文字压暗，仅保留平滑数字滚轮）
    case none
    /// 方案 C：球心数字微滚淡入 + 边缘晴海蓝亮环柔和收敛
    case dialSnap
    /// 方案 A：球外晴海蓝单圈水纹扩散消散 + 球内轻柔共鸣映光
    case liquidRipple
    /// 方案 B：球内 45° 斜向清澈高光掠过
    case refractSweep

    /// 设置页菜单展示标题
    public var displayTitle: String {
        switch self {
        case .none:
            return "关闭（静默切换）"
        case .dialSnap:
            return "精密拨盘"
        case .liquidRipple:
            return "液滴涟漪"
        case .refractSweep:
            return "折射掠光"
        }
    }

    /// 紧凑短标题
    public var shortTitle: String {
        switch self {
        case .none:
            return "关闭"
        case .dialSnap:
            return "精密拨盘"
        case .liquidRipple:
            return "液滴涟漪"
        case .refractSweep:
            return "折射掠光"
        }
    }
}

/// 3D 水滴与液态玻璃视觉偏好设置（持久化存储于 UserDefaults）
public struct DropletDisplayPreferences: Codable, Equatable, Sendable {
    /// 可选外环粗细快捷预设（单位 pt）
    public static let ringWidthPresets: [Double] = [0.5, 0.75, 1.0, 1.5]
    /// 默认外环线宽（1.0pt 确保 Retina 下清晰易辨）
    public static let defaultRingWidth: Double = 1.0
    /// 鼠标离开展开大面板后允许调暗到的最低不透明度（20%）
    public static let minInactivePanelOpacity: Double = 0.20
    /// 鼠标离开展开大面板时的默认不透明度（100% 不自动淡化）
    public static let defaultInactivePanelOpacity: Double = 1.0
    /// 展开大面板整体等比缩放最小倍率（65%）
    public static let minHudScale: Double = 0.65
    /// 展开大面板整体等比缩放最大倍率（135%）
    public static let maxHudScale: Double = 1.35
    /// 展开大面板整体等比缩放默认倍率（100%）
    public static let defaultHudScale: Double = 1.0
    /// 展开大面板逻辑基准最小高度（pt）
    public static let minHudHeight: Double = 360.0
    /// 展开大面板逻辑基准最大高度（pt）
    public static let maxHudHeight: Double = 960.0
    /// 展开大面板逻辑基准默认高度（pt）
    public static let defaultHudHeight: Double = 492.0

    public var contrastMode: DropletContrastMode
    public var contextCapMode: ContextRingCapMode
    public var showSpeedUnit: Bool
    public var outerHairlineWidth: Double
    public var glassIntensity: LiquidGlassIntensity
    public var ringGlowStyle: RingGlowStyle
    public var showTaskHintPill: Bool
    /// 是否在 Antigravity 输入框正上方显示动态统计状态条
    public var showComposerStatusBar: Bool
    /// 输入框顶部状态条运行态动画样式（默认原版 1.5pt 纯底线）
    public var statusBarMotionStyle: ComposerStatusBarMotionStyle
    /// 切换会话时水滴播放的微动效样式
    public var sessionSwitchAnimationStyle: SessionSwitchAnimationStyle
    /// 鼠标离开固定或展开大面板时的不透明度（0.20 ... 1.0）
    public var inactivePanelOpacity: Double
    /// 展开大面板整体等比缩放倍率（0.65 ... 1.35，纯整体缩放不做内容重排）
    public var hudScale: Double
    /// 展开大面板未缩放前的逻辑基准高度（360 ... 960，默认 492pt）
    public var hudHeight: Double

    public static let defaultPreferences = DropletDisplayPreferences(
        contrastMode: .auto,
        contextCapMode: .practical500k,
        showSpeedUnit: true,
        outerHairlineWidth: defaultRingWidth,
        glassIntensity: .clear,
        ringGlowStyle: .soft,
        showTaskHintPill: true,
        showComposerStatusBar: true,
        statusBarMotionStyle: .defaultStyle,
        sessionSwitchAnimationStyle: .none,
        inactivePanelOpacity: defaultInactivePanelOpacity,
        hudScale: defaultHudScale,
        hudHeight: defaultHudHeight
    )

    public init(
        contrastMode: DropletContrastMode = .auto,
        contextCapMode: ContextRingCapMode = .practical500k,
        showSpeedUnit: Bool = true,
        outerHairlineWidth: Double = DropletDisplayPreferences.defaultRingWidth,
        glassIntensity: LiquidGlassIntensity = .clear,
        ringGlowStyle: RingGlowStyle = .soft,
        showTaskHintPill: Bool = true,
        showComposerStatusBar: Bool = true,
        statusBarMotionStyle: ComposerStatusBarMotionStyle = .defaultStyle,
        sessionSwitchAnimationStyle: SessionSwitchAnimationStyle = .none,
        inactivePanelOpacity: Double = DropletDisplayPreferences.defaultInactivePanelOpacity,
        hudScale: Double = DropletDisplayPreferences.defaultHudScale,
        hudHeight: Double = DropletDisplayPreferences.defaultHudHeight
    ) {
        self.contrastMode = contrastMode
        self.contextCapMode = contextCapMode
        self.showSpeedUnit = showSpeedUnit
        self.outerHairlineWidth = Self.clampRingWidth(outerHairlineWidth)
        self.glassIntensity = glassIntensity
        self.ringGlowStyle = ringGlowStyle
        self.showTaskHintPill = showTaskHintPill
        self.showComposerStatusBar = showComposerStatusBar
        self.statusBarMotionStyle = statusBarMotionStyle
        self.sessionSwitchAnimationStyle = sessionSwitchAnimationStyle
        self.inactivePanelOpacity = Self.clampInactivePanelOpacity(inactivePanelOpacity)
        self.hudScale = Self.clampHudScale(hudScale)
        self.hudHeight = Self.clampHudHeight(hudHeight)
    }

    /// 向后兼容解码：历史配置缺少新字段时安全回退默认值，避免丢失既有设置
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let contrast = try container.decodeIfPresent(DropletContrastMode.self, forKey: .contrastMode)
        let cap = try container.decodeIfPresent(ContextRingCapMode.self, forKey: .contextCapMode)
        let showUnit = try container.decodeIfPresent(Bool.self, forKey: .showSpeedUnit)
        let ringWidth = try container.decodeIfPresent(Double.self, forKey: .outerHairlineWidth)
        let intensity = try container.decodeIfPresent(LiquidGlassIntensity.self, forKey: .glassIntensity)
        let glowStyle = try container.decodeIfPresent(RingGlowStyle.self, forKey: .ringGlowStyle)
        let showHint = try container.decodeIfPresent(Bool.self, forKey: .showTaskHintPill)
        let showComposerBar = try container.decodeIfPresent(Bool.self, forKey: .showComposerStatusBar)
        let statusMotion = try container.decodeIfPresent(
            ComposerStatusBarMotionStyle.self,
            forKey: .statusBarMotionStyle
        )
        let switchAnim = try container.decodeIfPresent(
            SessionSwitchAnimationStyle.self,
            forKey: .sessionSwitchAnimationStyle
        )
        let leaveOpacity = try container.decodeIfPresent(Double.self, forKey: .inactivePanelOpacity)
        let savedHudScale = try container.decodeIfPresent(Double.self, forKey: .hudScale)
        let savedHudHeight = try container.decodeIfPresent(Double.self, forKey: .hudHeight)

        self.contrastMode = contrast ?? .auto
        self.contextCapMode = cap ?? .practical500k
        self.showSpeedUnit = showUnit ?? true
        self.outerHairlineWidth = Self.clampRingWidth(ringWidth ?? Self.defaultRingWidth)
        self.glassIntensity = intensity ?? .clear
        self.ringGlowStyle = glowStyle ?? .soft
        self.showTaskHintPill = showHint ?? true
        self.showComposerStatusBar = showComposerBar ?? true
        self.statusBarMotionStyle = statusMotion ?? .defaultStyle
        self.sessionSwitchAnimationStyle = switchAnim ?? .none
        self.inactivePanelOpacity = Self.clampInactivePanelOpacity(leaveOpacity ?? Self.defaultInactivePanelOpacity)
        self.hudScale = Self.clampHudScale(savedHudScale ?? Self.defaultHudScale)
        self.hudHeight = Self.clampHudHeight(savedHudHeight ?? Self.defaultHudHeight)
    }

    /// 将线宽安全夹紧在 0.5 ... 2.5 pt 区间内
    public static func clampRingWidth(_ width: Double) -> Double {
        guard width.isFinite else { return defaultRingWidth }
        return min(max(width, 0.5), 2.5)
    }

    /// 将外环线宽格式化为干净的文案（如 "0.75 pt"、"1.0 pt"）
    public static func formatRingWidth(_ width: Double) -> String {
        let clamped = clampRingWidth(width)
        if abs((clamped * 100).rounded() - (clamped * 10).rounded() * 10) > 0.5 {
            return String(format: "%.2f pt", clamped)
        }
        return String(format: "%.1f pt", clamped)
    }

    /// 将离开不透明度安全夹紧在 0.20 ... 1.0 区间内
    public static func clampInactivePanelOpacity(_ opacity: Double) -> Double {
        guard opacity.isFinite else { return defaultInactivePanelOpacity }
        return min(max(opacity, minInactivePanelOpacity), 1.0)
    }

    /// 将不透明度格式化为整数百分比标签（如 "65%"、"100%"）
    public static func formatOpacityPercent(_ opacity: Double) -> String {
        let percent = Int((clampInactivePanelOpacity(opacity) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 根据面板是否处于展开态以及鼠标/菜单/拖拽是否活跃，计算窗口最终生效的不透明度
    public func resolvedPanelAlpha(isExpanded: Bool, isPointerActive: Bool) -> Double {
        guard isExpanded else { return 1.0 }
        return isPointerActive ? 1.0 : Self.clampInactivePanelOpacity(inactivePanelOpacity)
    }

    /// 根据鼠标/菜单/拖拽是否活跃计算展开大面板最终生效的不透明度
    public func resolvedExpandedPanelOpacity(isPointerActive: Bool) -> Double {
        resolvedPanelAlpha(isExpanded: true, isPointerActive: isPointerActive)
    }

    /// 将大浮窗整体缩放倍率安全夹紧在 0.65 ... 1.35 区间内
    public static func clampHudScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultHudScale }
        return min(max(scale, minHudScale), maxHudScale)
    }

    /// 将大浮窗缩放倍率格式化为整数百分比（如 "85%"、"100%"、"125%"）
    public static func formatScalePercent(_ scale: Double) -> String {
        let percent = Int((clampHudScale(scale) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 将大浮窗逻辑基准高度安全夹紧在 360 ... 960 pt 区间内
    public static func clampHudHeight(_ height: Double) -> Double {
        guard height.isFinite else { return defaultHudHeight }
        return min(max(height, minHudHeight), maxHudHeight)
    }

    /// 将大浮窗逻辑基准高度格式化为整数点单位（如 "492 pt"、"720 pt"）
    public static func formatHudHeight(_ height: Double) -> String {
        let roundedPt = Int(clampHudHeight(height).rounded())
        return "\(roundedPt) pt"
    }
}
