import CoreGraphics
import Foundation

/// 动态状态条标准配置与脚本文件路径常量
public enum ComposerStatusBarConfigPaths {
    public static func defaultDirectoryURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDir.appendingPathComponent(".config/agypulse", isDirectory: true)
    }

    public static func configFileURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        defaultDirectoryURL(homeDir: homeDir).appendingPathComponent("statusline.json")
    }

    public static func sampleScriptURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        defaultDirectoryURL(homeDir: homeDir).appendingPathComponent("statusline.ts")
    }

    public static func guideFileURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        defaultDirectoryURL(homeDir: homeDir).appendingPathComponent("STATUSLINE_GUIDE.md")
    }
}

public enum ComposerStatusBarQuotaDisplayMode: String, Codable, Equatable, Sendable {
    case remaining
    case used
}

public enum ComposerStatusBarQuotaResetFormat: String, Codable, Equatable, Sendable {
    case countdown
    case clock
}

public enum ComposerStatusBarModelPriority: String, Codable, Equatable, Sendable {
    case sessionFirst
    case preselectedFirst
}

public enum ComposerStatusBarContextCapOverride: String, Codable, Equatable, Sendable {
    case inherit
    case practical500k
    case practical512k
    case modelWindow
}

public enum ComposerStatusBarItemType: String, Codable, Equatable, Sendable {
    case context
    case quota5h = "quota_5h"
    case quotaWeekly = "quota_weekly"
    case quotaGemini5h = "quota_gemini_5h"
    case quotaGeminiWeekly = "quota_gemini_weekly"
    case quotaClaude5h = "quota_claude_5h"
    case quotaClaudeWeekly = "quota_claude_weekly"
    case cache
    case compact
    case session
    case today
    case duration
    case model
    case speed
    case text
}

public enum ComposerStatusBarItemAlign: String, Codable, Equatable, Sendable {
    case left
    case right
}

public enum ComposerStatusBarToneName: String, Codable, Equatable, Sendable {
    case neutral, muted, accent, healthy, warning, critical, compacting

    public var tone: ComposerStatusBarTone {
        switch self {
        case .neutral: return .neutral
        case .muted: return .muted
        case .accent: return .accent
        case .healthy: return .healthy
        case .warning: return .warning
        case .critical: return .critical
        case .compacting: return .compacting
        }
    }
}

public struct ComposerStatusBarItemConfig: Codable, Equatable, Sendable {
    public var type: ComposerStatusBarItemType
    public var label: String?
    public var text: String?
    public var detail: String?
    public var showDetail: Bool?
    public var hideWhenZero: Bool?
    public var minWidth: CGFloat?
    public var align: ComposerStatusBarItemAlign?
    public var tone: ComposerStatusBarToneName?
    public var color: ComposerStatusBarAdaptiveHex?
    public var labelColor: ComposerStatusBarAdaptiveHex?
    public var detailColor: ComposerStatusBarAdaptiveHex?

    public init(
        type: ComposerStatusBarItemType,
        label: String? = nil,
        text: String? = nil,
        detail: String? = nil,
        showDetail: Bool? = nil,
        hideWhenZero: Bool? = nil,
        minWidth: CGFloat? = nil,
        align: ComposerStatusBarItemAlign? = nil,
        tone: ComposerStatusBarToneName? = nil,
        color: ComposerStatusBarAdaptiveHex? = nil,
        labelColor: ComposerStatusBarAdaptiveHex? = nil,
        detailColor: ComposerStatusBarAdaptiveHex? = nil
    ) {
        self.type = type
        self.label = label
        self.text = text
        self.detail = detail
        self.showDetail = showDetail
        self.hideWhenZero = hideWhenZero
        self.minWidth = minWidth
        self.align = align
        self.tone = tone
        self.color = color
        self.labelColor = labelColor
        self.detailColor = detailColor
    }
}

public struct ComposerStatusBarRowConfig: Codable, Equatable, Sendable {
    public var items: [ComposerStatusBarItemConfig]

    public init(items: [ComposerStatusBarItemConfig]) {
        self.items = items
    }
}

public struct ComposerStatusBarOptionsConfig: Codable, Equatable, Sendable {
    public var quotaDisplay: ComposerStatusBarQuotaDisplayMode?
    public var quotaResetFormat: ComposerStatusBarQuotaResetFormat?
    public var quotaModelPriority: ComposerStatusBarModelPriority?
    public var contextCapMode: ComposerStatusBarContextCapOverride?

    public init(
        quotaDisplay: ComposerStatusBarQuotaDisplayMode? = nil,
        quotaResetFormat: ComposerStatusBarQuotaResetFormat? = nil,
        quotaModelPriority: ComposerStatusBarModelPriority? = nil,
        contextCapMode: ComposerStatusBarContextCapOverride? = nil
    ) {
        self.quotaDisplay = quotaDisplay
        self.quotaResetFormat = quotaResetFormat
        self.quotaModelPriority = quotaModelPriority
        self.contextCapMode = contextCapMode
    }
}

public struct ComposerStatusBarStyleConfig: Codable, Equatable, Sendable {
    public var rowHeight: CGFloat?
    public var rowSpacing: CGFloat?
    public var verticalPadding: CGFloat?
    public var cornerRadius: CGFloat?
    public var horizontalPadding: CGFloat?
    public var itemSpacing: CGFloat?
    public var fontSize: CGFloat?
    public var labelFontSize: CGFloat?
    public var detailFontSize: CGFloat?
    public var showActivityDot: Bool?
    public var showDividers: Bool?
    public var maxWidth: CGFloat?
    public var backgroundTintHex: ComposerStatusBarAdaptiveHex?
    public var borderTintHex: ComposerStatusBarAdaptiveHex?

    public func resolvedStyleSpec(base: ComposerStatusBarStyleSpec = .defaultStyle) -> ComposerStatusBarStyleSpec {
        ComposerStatusBarStyleSpec(
            rowHeight: rowHeight ?? base.rowHeight,
            rowSpacing: rowSpacing ?? base.rowSpacing,
            verticalPadding: verticalPadding ?? base.verticalPadding,
            cornerRadius: cornerRadius ?? base.cornerRadius,
            horizontalPadding: horizontalPadding ?? base.horizontalPadding,
            itemSpacing: itemSpacing ?? base.itemSpacing,
            fontSize: fontSize ?? base.fontSize,
            labelFontSize: labelFontSize ?? base.labelFontSize,
            detailFontSize: detailFontSize ?? base.detailFontSize,
            showActivityDot: showActivityDot ?? base.showActivityDot,
            showDividers: showDividers ?? base.showDividers,
            maxWidth: maxWidth ?? base.maxWidth,
            backgroundTintHex: backgroundTintHex ?? base.backgroundTintHex,
            borderTintHex: borderTintHex ?? base.borderTintHex
        ).clamped()
    }
}

/// 用户主配置对象（对应 ~/.config/agypulse/statusline.json）
public struct ComposerStatusBarConfig: Codable, Equatable, Sendable {
    public var version: Int?
    public var enabled: Bool?
    public var command: String?
    public var timeoutMs: Int?
    public var minIntervalMs: Int?
    public var style: ComposerStatusBarStyleConfig?
    public var options: ComposerStatusBarOptionsConfig?
    public var rows: [ComposerStatusBarRowConfig]?

    public init(
        version: Int? = 1,
        enabled: Bool? = true,
        command: String? = nil,
        timeoutMs: Int? = nil,
        minIntervalMs: Int? = nil,
        style: ComposerStatusBarStyleConfig? = nil,
        options: ComposerStatusBarOptionsConfig? = nil,
        rows: [ComposerStatusBarRowConfig]? = nil
    ) {
        self.version = version
        self.enabled = enabled
        self.command = command
        self.timeoutMs = timeoutMs
        self.minIntervalMs = minIntervalMs
        self.style = style
        self.options = options
        self.rows = rows
    }
}

public extension ComposerStatusBarConfig {
    var isEffectivelyEnabled: Bool { enabled ?? true }
    var trimmedCommand: String? {
        guard let raw = command?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }
    var clampedTimeoutMs: Int { min(5000, max(300, timeoutMs ?? 1500)) }
    var clampedMinIntervalMs: Int { min(5000, max(150, minIntervalMs ?? 350)) }

    static func decode(from data: Data) throws -> ComposerStatusBarConfig {
        try JSONDecoder().decode(ComposerStatusBarConfig.self, from: data)
    }

    /// 尝试从 command 命令中提取引用的本地脚本路径，便于编辑脚本时一并触发热重载
    func resolvedCommandScriptURL(configDir: URL) -> URL? {
        guard let cmd = trimmedCommand else { return nil }
        let extensions = [".ts", ".js", ".mjs", ".cjs", ".py", ".sh", ".zsh"]
        for rawToken in splitCommandTokens(cmd) {
            let expanded = (rawToken as NSString).expandingTildeInPath
            guard extensions.contains(where: { expanded.lowercased().hasSuffix($0) }) else {
                continue
            }
            if expanded.hasPrefix("/") {
                return URL(fileURLWithPath: expanded)
            }
            return configDir.appendingPathComponent(expanded)
        }
        return nil
    }

    private func splitCommandTokens(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        for ch in command {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}
