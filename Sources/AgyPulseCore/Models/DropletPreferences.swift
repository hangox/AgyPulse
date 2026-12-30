import Foundation

/// 3D 透明水滴的背景明暗反色策略
public enum DropletContrastMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 按宿主本地主题显示，无法识别时跟随系统。
    case auto
    /// 亮底深字
    case lightBackdrop
    /// 暗底亮字
    case darkBackdrop

    public var nextCycledMode: Self {
        switch self {
        case .auto: .lightBackdrop
        case .lightBackdrop: .darkBackdrop
        case .darkBackdrop: .auto
        }
    }
}

/// 外圈上下文进度弧的上限分母模式
public enum ContextRingCapMode: String, Codable, Equatable, Sendable, CaseIterable {
    /// 实用 500k 上限（便于直观察觉长会话降智区间）
    case practical500k
    /// 按当前模型原生最大上下文窗口计算（Gemini/Orchestrator 1M，其余 200k）
    case modelWindow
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
}

/// 水滴外环向球体内部的光学扩散模式
public enum RingGlowStyle: String, Codable, Equatable, Sendable, CaseIterable {
    /// 纯线条：仅保留最外缘细线弧，不向内扩散
    case none
    /// 柔和扩散：沿进度弧向内折射轻度光晕，不遮挡中心数字
    case soft
    /// 浓郁光晕：强化内壁边缘色彩泛光，余光一目了然
    case vivid
}

/// 切换会话时 3D 水滴悬浮球的微动效方案（默认折射掠光）
public enum SessionSwitchAnimationStyle: String, Codable, Equatable, Sendable, CaseIterable {
    /// 静默切换（零光环闪烁、零文字压暗，仅保留平滑数字滚轮）
    case none
    /// 方案 C：球心数字微滚淡入 + 边缘晴海蓝亮环柔和收敛
    case dialSnap
    /// 方案 A：球外晴海蓝单圈水纹扩散消散 + 球内轻柔共鸣映光
    case liquidRipple
    /// 默认方案 B：球内 45° 斜向清澈高光掠过
    case refractSweep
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
    /// 统一状态条抽屉最小高度（pt）
    public static let minUnifiedDrawerHeight: Double = 360.0
    /// 统一状态条抽屉最大高度（pt）
    public static let maxUnifiedDrawerHeight: Double = 820.0
    /// 统一状态条抽屉默认高度（pt，供步骤详情与回顾记录更舒适地展示）
    public static let defaultUnifiedDrawerHeight: Double = 560.0
    /// 输入框顶部状态条整体缩放最小倍率（85%）
    public static let minStatusBarScale: Double = 0.85
    /// 输入框顶部状态条整体缩放最大倍率（150%）
    public static let maxStatusBarScale: Double = 1.50
    /// 输入框顶部状态条整体缩放默认倍率（100%）
    public static let defaultStatusBarScale: Double = 1.0
    /// 输入框顶部状态条快捷缩放预设档位
    public static let statusBarScalePresets: [Double] = [0.85, 1.0, 1.15, 1.25, 1.35, 1.50]
    /// 屋顶萌宠独立缩放最小倍率（75%）
    public static let minStatusBarPetScale: Double = 0.75
    /// 屋顶萌宠独立缩放最大倍率（200%）
    public static let maxStatusBarPetScale: Double = 2.00
    /// 屋顶萌宠独立缩放默认倍率（100%）
    public static let defaultStatusBarPetScale: Double = 1.0
    /// 屋顶萌宠独立缩放快捷预设档位
    public static let statusBarPetScalePresets: [Double] = [0.8, 1.0, 1.25, 1.5, 1.75, 2.0]
    /// 后台安检占比红线预设档位（百分比）
    public static let auditShareThresholdPresets: [Int] = [10, 20, 30]
    /// 后台安检默认占比红线（20%）
    public static let defaultAuditShareThresholdPercent: Int = 20
    /// 后台安检绝对量红线预设档位（千 tokens）
    public static let auditTokenThresholdKPresets: [Int] = [200, 300, 500]
    /// 后台安检默认绝对量红线（300K tokens）
    public static let defaultAuditTokenThresholdK: Int = 300
    /// SSD 异常写入预警红线预设档位（MB/s）
    public static let diskWriteWarningRatePresetsMBps: [Int] = [10, 20, 50]
    /// SSD 异常写入默认预警红线（20 MB/s）
    public static let defaultDiskWriteWarningRateMBps: Int = 20

    public var contrastMode: DropletContrastMode
    public var contextCapMode: ContextRingCapMode
    public var showSpeedUnit: Bool
    public var outerHairlineWidth: Double
    public var glassIntensity: LiquidGlassIntensity
    public var ringGlowStyle: RingGlowStyle
    public var showTaskHintPill: Bool
    /// 是否常驻显示右侧 3D 水滴悬浮球（关闭后仅保留输入框状态条，展开大面板时临时出现）
    public var showDroplet: Bool
    public var unifiedStatusBarEnabled: Bool = false
    /// 是否在 Antigravity 输入框正上方显示动态统计状态条
    public var showComposerStatusBar: Bool
    /// 是否同时在 ChatGPT (Codex) 桌面版输入框正上方显示动态统计状态条
    public var enableCodexStatusBar: Bool
    /// 是否将配额剩余百分比精确显示到 1 位小数（关闭后显示整数）
    public var showQuotaDecimals: Bool
    /// 应用界面语言（默认跟随系统，支持简体中文与英文即时切换）
    public var appLanguage: AppLanguage
    /// 输入框顶部状态条运行态动画样式（默认原版 1.5pt 纯底线）
    public var statusBarMotionStyle: ComposerStatusBarMotionStyle
    /// 最近一次启用过且记忆下来的状态条流光样式（关闭动画后再开启时一键恢复）
    public var lastEnabledStatusBarMotionStyle: ComposerStatusBarMotionStyle
    /// 输入框顶部状态条屋顶 3D 精致 Emoji 萌宠伴侣（与流光样式正交配置）
    public var statusBarPetCompanion: ComposerStatusBarPetCompanion
    /// 最近一次启用过且记忆下来的屋顶萌宠品种（关闭开关后再开启时一键恢复）
    public var lastEnabledStatusBarPetCompanion: ComposerStatusBarPetCompanion
    /// 输入框顶部状态条屋顶萌宠渲染画风（默认 3D Emoji）
    public var statusBarPetRenderStyle: ComposerStatusBarPetRenderStyle
    /// 当前选中的开放式自定义宠物 ID（非 nil 时覆盖内置伴侣）
    public var selectedCustomPetId: String?
    /// 最近一次选中过的自定义宠物 ID（开关切换时协同记忆恢复）
    public var lastSelectedCustomPetId: String?
    /// 任务完成庆祝动作风格（默认分档仪式感）
    public var statusBarPetCelebrationStyle: ComposerStatusBarPetCelebrationStyle
    /// 切换会话时水滴播放的微动效样式
    public var sessionSwitchAnimationStyle: SessionSwitchAnimationStyle
    /// 鼠标离开固定或展开大面板时的不透明度（0.20 ... 1.0）
    public var inactivePanelOpacity: Double
    /// 展开大面板整体等比缩放倍率（0.65 ... 1.35，纯整体缩放不做内容重排）
    public var hudScale: Double
    /// 展开大面板未缩放前的逻辑基准高度（360 ... 960，默认 492pt）
    public var hudHeight: Double
    /// 统一状态条抽屉用户偏好的高度（360 ... 820，默认 560pt）
    public var unifiedDrawerHeight: Double
    /// 是否启用小球上方后台安检高耗提醒
    public var backgroundAuditAlertEnabled: Bool
    /// 后台安检占本会话总计费比例红线（10 / 20 / 30）
    public var backgroundAuditShareThresholdPercent: Int
    /// 后台安检累计估算 token 红线（单位 K：200 / 300 / 500）
    public var backgroundAuditTokenThresholdK: Int
    /// 是否启用 SSD 异常高频写入监控与小球弹窗提醒
    public var diskWriteAlertEnabled: Bool
    /// SSD 异常写入预警红线（MB/s：10 / 20 / 50）
    public var diskWriteWarningRateMBps: Int
    /// 输入框顶部状态条整体缩放倍率（0.85 ... 1.50，默认 1.0）
    public var statusBarScale: Double
    /// 屋顶萌宠独立缩放倍率（0.75 ... 2.00，默认 1.0，实际渲染与状态条缩放相乘并安全夹紧）
    public var statusBarPetScale: Double
    /// 中国鳌拜拉雪橇牵引模式（默认 .beast 瑞兽拉车，可热切 .warrior 勇士亲拉）
    public var aobaiSleighPullMode: AobaiSleighPullMode
    /// 是否在 Swarm / 子代理协同会话期间启用屋顶多宠编队互动（默认开启）
    public var statusBarPetSwarmEnabled: Bool
    /// 按宿主独立覆写的状态条与屋顶萌宠配置（为空或未包含某宿主时完全继承全局默认）
    public var statusBarOverridesByHost: [ComposerHostProfile: StatusBarHostPreferences]

    public static let defaultPreferences = DropletDisplayPreferences(
        contrastMode: .auto,
        contextCapMode: .practical500k,
        showSpeedUnit: true,
        outerHairlineWidth: defaultRingWidth,
        glassIntensity: .clear,
        ringGlowStyle: .soft,
        showTaskHintPill: true,
        showDroplet: true,
        showComposerStatusBar: true,
        enableCodexStatusBar: true,
        showQuotaDecimals: true,
        appLanguage: .system,
        statusBarMotionStyle: .defaultStyle,
        lastEnabledStatusBarMotionStyle: .defaultStyle,
        statusBarPetCompanion: .defaultStyle,
        lastEnabledStatusBarPetCompanion: .defaultStyle,
        statusBarPetRenderStyle: .defaultStyle,
        selectedCustomPetId: nil,
        lastSelectedCustomPetId: nil,
        statusBarPetCelebrationStyle: .defaultStyle,
        sessionSwitchAnimationStyle: .refractSweep,
        inactivePanelOpacity: defaultInactivePanelOpacity,
        hudScale: defaultHudScale,
        hudHeight: defaultHudHeight,
        unifiedDrawerHeight: defaultUnifiedDrawerHeight,
        backgroundAuditAlertEnabled: true,
        backgroundAuditShareThresholdPercent: defaultAuditShareThresholdPercent,
        backgroundAuditTokenThresholdK: defaultAuditTokenThresholdK,
        diskWriteAlertEnabled: true,
        diskWriteWarningRateMBps: defaultDiskWriteWarningRateMBps,
        statusBarScale: defaultStatusBarScale,
        statusBarPetScale: defaultStatusBarPetScale,
        aobaiSleighPullMode: .defaultMode,
        statusBarPetSwarmEnabled: true,
        statusBarOverridesByHost: [:]
    )

    public init(
        contrastMode: DropletContrastMode = .auto,
        contextCapMode: ContextRingCapMode = .practical500k,
        showSpeedUnit: Bool = true,
        outerHairlineWidth: Double = DropletDisplayPreferences.defaultRingWidth,
        glassIntensity: LiquidGlassIntensity = .clear,
        ringGlowStyle: RingGlowStyle = .soft,
        showTaskHintPill: Bool = true,
        showDroplet: Bool = true,
        unifiedStatusBarEnabled: Bool = false,
        showComposerStatusBar: Bool = true,
        enableCodexStatusBar: Bool = true,
        showQuotaDecimals: Bool = true,
        appLanguage: AppLanguage = .system,
        statusBarMotionStyle: ComposerStatusBarMotionStyle = .defaultStyle,
        lastEnabledStatusBarMotionStyle: ComposerStatusBarMotionStyle? = nil,
        statusBarPetCompanion: ComposerStatusBarPetCompanion = .defaultStyle,
        lastEnabledStatusBarPetCompanion: ComposerStatusBarPetCompanion? = nil,
        statusBarPetRenderStyle: ComposerStatusBarPetRenderStyle = .defaultStyle,
        selectedCustomPetId: String? = nil,
        lastSelectedCustomPetId: String? = nil,
        statusBarPetCelebrationStyle: ComposerStatusBarPetCelebrationStyle = .defaultStyle,
        sessionSwitchAnimationStyle: SessionSwitchAnimationStyle = .refractSweep,
        inactivePanelOpacity: Double = DropletDisplayPreferences.defaultInactivePanelOpacity,
        hudScale: Double = DropletDisplayPreferences.defaultHudScale,
        hudHeight: Double = DropletDisplayPreferences.defaultHudHeight,
        unifiedDrawerHeight: Double = DropletDisplayPreferences.defaultUnifiedDrawerHeight,
        backgroundAuditAlertEnabled: Bool = true,
        backgroundAuditShareThresholdPercent: Int = DropletDisplayPreferences.defaultAuditShareThresholdPercent,
        backgroundAuditTokenThresholdK: Int = DropletDisplayPreferences.defaultAuditTokenThresholdK,
        diskWriteAlertEnabled: Bool = true,
        diskWriteWarningRateMBps: Int = DropletDisplayPreferences.defaultDiskWriteWarningRateMBps,
        statusBarScale: Double = DropletDisplayPreferences.defaultStatusBarScale,
        statusBarPetScale: Double = DropletDisplayPreferences.defaultStatusBarPetScale,
        aobaiSleighPullMode: AobaiSleighPullMode = .defaultMode,
        statusBarPetSwarmEnabled: Bool = true,
        statusBarOverridesByHost: [ComposerHostProfile: StatusBarHostPreferences] = [:]
    ) {
        self.contrastMode = contrastMode
        self.contextCapMode = contextCapMode
        self.showSpeedUnit = showSpeedUnit
        self.outerHairlineWidth = Self.clampRingWidth(outerHairlineWidth)
        self.glassIntensity = glassIntensity
        self.ringGlowStyle = ringGlowStyle
        self.showTaskHintPill = showTaskHintPill
        self.showDroplet = showDroplet
        self.unifiedStatusBarEnabled = unifiedStatusBarEnabled
        self.showComposerStatusBar = showComposerStatusBar
        self.enableCodexStatusBar = enableCodexStatusBar
        self.showQuotaDecimals = showQuotaDecimals
        self.appLanguage = appLanguage
        self.statusBarMotionStyle = statusBarMotionStyle
        self.lastEnabledStatusBarMotionStyle = Self.resolveLastEnabledMotion(
            candidate: lastEnabledStatusBarMotionStyle,
            current: statusBarMotionStyle
        )
        self.statusBarPetCompanion = statusBarPetCompanion
        self.lastEnabledStatusBarPetCompanion = Self.resolveLastEnabledPet(
            candidate: lastEnabledStatusBarPetCompanion,
            current: statusBarPetCompanion
        )
        self.statusBarPetRenderStyle = statusBarPetRenderStyle
        self.selectedCustomPetId = selectedCustomPetId
        self.lastSelectedCustomPetId = lastSelectedCustomPetId
        self.statusBarPetCelebrationStyle = statusBarPetCelebrationStyle
        self.sessionSwitchAnimationStyle = sessionSwitchAnimationStyle
        self.inactivePanelOpacity = Self.clampInactivePanelOpacity(inactivePanelOpacity)
        self.hudScale = Self.clampHudScale(hudScale)
        self.hudHeight = Self.clampHudHeight(hudHeight)
        self.unifiedDrawerHeight = Self.clampUnifiedDrawerHeight(unifiedDrawerHeight)
        self.backgroundAuditAlertEnabled = backgroundAuditAlertEnabled
        self.backgroundAuditShareThresholdPercent = Self.clampAuditShareThreshold(backgroundAuditShareThresholdPercent)
        self.backgroundAuditTokenThresholdK = Self.clampAuditTokenThresholdK(backgroundAuditTokenThresholdK)
        self.diskWriteAlertEnabled = diskWriteAlertEnabled
        self.diskWriteWarningRateMBps = Self.clampDiskWriteWarningRateMBps(diskWriteWarningRateMBps)
        self.statusBarScale = Self.clampStatusBarScale(statusBarScale)
        self.statusBarPetScale = Self.clampStatusBarPetScale(statusBarPetScale)
        self.aobaiSleighPullMode = aobaiSleighPullMode
        self.statusBarPetSwarmEnabled = statusBarPetSwarmEnabled
        self.statusBarOverridesByHost = statusBarOverridesByHost
    }

    /// 向后兼容解码：历史配置缺少新字段时安全回退默认值，避免丢失既有设置
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawSel: String? = try c.opt(.selectedCustomPetId)
        let rawLast: String? = try c.opt(.lastSelectedCustomPetId)
        let validSel = rawSel.flatMap { ComposerStatusBarPetPaths.isValidPetId($0) ? $0 : nil }
        let validLast = rawLast.flatMap { ComposerStatusBarPetPaths.isValidPetId($0) ? $0 : nil } ?? validSel
        self.init(
            contrastMode: try c.val(.contrastMode, .auto),
            contextCapMode: try c.val(.contextCapMode, .practical500k),
            showSpeedUnit: try c.val(.showSpeedUnit, true),
            outerHairlineWidth: try c.val(.outerHairlineWidth, Self.defaultRingWidth),
            glassIntensity: try c.val(.glassIntensity, .clear),
            ringGlowStyle: try c.val(.ringGlowStyle, .soft),
            showTaskHintPill: try c.val(.showTaskHintPill, true),
            showDroplet: try c.val(.showDroplet, true),
            unifiedStatusBarEnabled: try c.val(.unifiedStatusBarEnabled, false),
            showComposerStatusBar: try c.val(.showComposerStatusBar, true),
            enableCodexStatusBar: try c.val(.enableCodexStatusBar, true),
            showQuotaDecimals: try c.val(.showQuotaDecimals, true),
            appLanguage: try c.val(.appLanguage, .system),
            statusBarMotionStyle: try c.val(.statusBarMotionStyle, .defaultStyle),
            lastEnabledStatusBarMotionStyle: try c.opt(.lastEnabledStatusBarMotionStyle),
            statusBarPetCompanion: try c.val(.statusBarPetCompanion, .defaultStyle),
            lastEnabledStatusBarPetCompanion: try c.opt(.lastEnabledStatusBarPetCompanion),
            statusBarPetRenderStyle: try c.val(.statusBarPetRenderStyle, .defaultStyle),
            selectedCustomPetId: validSel,
            lastSelectedCustomPetId: validLast,
            statusBarPetCelebrationStyle: try c.val(.statusBarPetCelebrationStyle, .defaultStyle),
            sessionSwitchAnimationStyle: try c.val(.sessionSwitchAnimationStyle, .refractSweep),
            inactivePanelOpacity: try c.val(.inactivePanelOpacity, Self.defaultInactivePanelOpacity),
            hudScale: try c.val(.hudScale, Self.defaultHudScale),
            hudHeight: try c.val(.hudHeight, Self.defaultHudHeight),
            unifiedDrawerHeight: try c.val(.unifiedDrawerHeight, Self.defaultUnifiedDrawerHeight),
            backgroundAuditAlertEnabled: try c.val(.backgroundAuditAlertEnabled, true),
            backgroundAuditShareThresholdPercent: try c.val(
                .backgroundAuditShareThresholdPercent, Self.defaultAuditShareThresholdPercent
            ),
            backgroundAuditTokenThresholdK: try c.val(.backgroundAuditTokenThresholdK, Self.defaultAuditTokenThresholdK),
            diskWriteAlertEnabled: try c.val(.diskWriteAlertEnabled, true),
            diskWriteWarningRateMBps: try c.val(.diskWriteWarningRateMBps, Self.defaultDiskWriteWarningRateMBps),
            statusBarScale: try c.val(.statusBarScale, Self.defaultStatusBarScale),
            statusBarPetScale: try c.val(.statusBarPetScale, Self.defaultStatusBarPetScale),
            aobaiSleighPullMode: try c.val(.aobaiSleighPullMode, .defaultMode),
            statusBarPetSwarmEnabled: try c.val(.statusBarPetSwarmEnabled, true),
            statusBarOverridesByHost: try c.val(.statusBarOverridesByHost, [:])
        )
    }

    private static func resolveLastEnabledMotion(
        candidate: ComposerStatusBarMotionStyle?,
        current: ComposerStatusBarMotionStyle
    ) -> ComposerStatusBarMotionStyle {
        if let candidate, candidate.isEnabled { return candidate }
        return current.isEnabled ? current : .defaultStyle
    }

    private static func resolveLastEnabledPet(
        candidate: ComposerStatusBarPetCompanion?,
        current: ComposerStatusBarPetCompanion
    ) -> ComposerStatusBarPetCompanion {
        if let candidate, candidate.isEnabled { return candidate }
        return current.isEnabled ? current : .defaultStyle
    }
}

private extension KeyedDecodingContainer {
    func opt<T: Decodable>(_ key: K) throws -> T? {
        try decodeIfPresent(T.self, forKey: key)
    }

    func val<T: Decodable>(_ key: K, _ fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}
