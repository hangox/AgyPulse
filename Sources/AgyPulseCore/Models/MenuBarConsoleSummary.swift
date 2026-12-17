import Foundation

/// 菜单栏快捷控台实时状态语义色调
public enum MenuBarStatusTone: String, Equatable, Sendable {
    case active
    case idle
    case inactive
}

/// 菜单栏快捷控台摘要视图模型（纯逻辑可测结构）
public struct MenuBarConsoleSummary: Equatable, Sendable {
    public let statusTone: MenuBarStatusTone
    public let statusSubtitle: String
    public let sessionTitle: String
    public let metricsLine: String
    public let canCopySummary: Bool

    public init(
        statusTone: MenuBarStatusTone,
        statusSubtitle: String,
        sessionTitle: String,
        metricsLine: String,
        canCopySummary: Bool
    ) {
        self.statusTone = statusTone
        self.statusSubtitle = statusSubtitle
        self.sessionTitle = sessionTitle
        self.metricsLine = metricsLine
        self.canCopySummary = canCopySummary
    }

    /// 根据当前遥测快照、手动隐藏开关、组件显隐开关与宿主窗口追踪状态生成控台展示摘要
    public static func evaluate(
        snapshot: TelemetrySnapshot,
        isManuallyHidden: Bool,
        hasHostWindow: Bool,
        isDropletEnabled: Bool = true,
        isStatusBarEnabled: Bool = true
    ) -> MenuBarConsoleSummary {
        let modelName = resolvedModelName(from: snapshot)
        let (tone, subtitle) = resolvedHeaderStatus(
            snapshot: snapshot,
            isManuallyHidden: isManuallyHidden,
            hasHostWindow: hasHostWindow,
            anyWidgetEnabled: isDropletEnabled || isStatusBarEnabled,
            modelName: modelName
        )

        if hasHostWindow || snapshot.stats.totalSteps > 0 {
            let title = snapshot.conversationTitle.isEmpty
                ? L10n.tr("自动跟随活跃会话", en: "Following active session")
                : snapshot.conversationTitle
            let metrics: String
            let canCopy: Bool
            if snapshot.stats.totalSteps > 0 {
                let summary = snapshot.stats.summary
                let ctxText = TelemetryCopyFormatter.formatCompactTokens(summary.latestContextTokens)
                let outText = TelemetryCopyFormatter.formatCompactVolumeTokens(summary.sumOutput)
                let format = L10n.tr("%.1f tok/s · 上下文 %@ · 输出 %@", en: "%.1f tok/s · Ctx %@ · Out %@")
                metrics = String(
                    format: format,
                    summary.latestStreamTps,
                    ctxText,
                    outText
                )
                canCopy = true
            } else {
                metrics = L10n.tr("等待新会话产生遥测数据", en: "Waiting for session telemetry")
                canCopy = false
            }
            return MenuBarConsoleSummary(
                statusTone: tone,
                statusSubtitle: subtitle,
                sessionTitle: title,
                metricsLine: metrics,
                canCopySummary: canCopy
            )
        }

        return MenuBarConsoleSummary(
            statusTone: tone,
            statusSubtitle: subtitle,
            sessionTitle: L10n.tr("未检测到活跃窗口", en: "No active window detected"),
            metricsLine: L10n.tr("打开或切回 Antigravity 后自动跟随显示", en: "Open or focus Antigravity to start tracking"),
            canCopySummary: false
        )
    }

    private static func resolvedModelName(from snapshot: TelemetrySnapshot) -> String {
        TelemetryCopyFormatter.resolvedDisplayModel(
            stats: snapshot.stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: L10n.tr("未选定模型", en: "No model selected")
        )
    }

    private static func resolvedHeaderStatus(
        snapshot: TelemetrySnapshot,
        isManuallyHidden: Bool,
        hasHostWindow: Bool,
        anyWidgetEnabled: Bool,
        modelName: String
    ) -> (MenuBarStatusTone, String) {
        if isManuallyHidden {
            return (.inactive, L10n.tr("伴随浮窗已隐藏", en: "Floating widget hidden"))
        }
        if !anyWidgetEnabled {
            return (.inactive, L10n.tr("水滴与状态条均已关闭", en: "Droplet & status bar off"))
        }
        guard hasHostWindow else {
            return (.inactive, L10n.tr("等待 Antigravity 活跃窗口", en: "Waiting for Antigravity window"))
        }
        switch snapshot.stats.liveActivity.state {
        case .idle:
            return (.idle, L10n.tr("待机中 · \(modelName)", en: "Idle · \(modelName)"))
        case .thinking, .streaming, .tool:
            return (.active, L10n.tr("运行中 · \(modelName)", en: "Active · \(modelName)"))
        case .compacting:
            return (.active, L10n.tr("压缩上下文中 · \(modelName)", en: "Compacting · \(modelName)"))
        }
    }
}
