import Foundation

/// DropletDisplayPreferences 的数值夹紧、格式化与后台安检配置导出扩展
public extension DropletDisplayPreferences {
    /// 导出给后台安检评估器的配置结构
    var backgroundAuditAlertConfig: BackgroundAuditAlertConfig {
        BackgroundAuditAlertConfig(
            isEnabled: backgroundAuditAlertEnabled,
            shareThresholdPercent: backgroundAuditShareThresholdPercent,
            tokenThresholdK: backgroundAuditTokenThresholdK
        )
    }

    /// 导出给 SSD 异常写入监控器的配置结构
    var diskWriteAlertConfig: DiskWriteAlertConfig {
        DiskWriteAlertConfig(
            isEnabled: diskWriteAlertEnabled,
            warningRateMBps: Double(Self.clampDiskWriteWarningRateMBps(diskWriteWarningRateMBps))
        )
    }

    /// 将 SSD 异常写入预警红线安全夹紧在 5 ... 500（MB/s）区间内
    static func clampDiskWriteWarningRateMBps(_ rateMBps: Int) -> Int {
        min(max(rateMBps, 5), 500)
    }

    /// 将安检占比红线安全夹紧在 5 ... 80 区间内
    static func clampAuditShareThreshold(_ percent: Int) -> Int {
        min(max(percent, 5), 80)
    }

    /// 将安检绝对量红线安全夹紧在 50 ... 2000（K tokens）区间内
    static func clampAuditTokenThresholdK(_ tokensK: Int) -> Int {
        min(max(tokensK, 50), 2000)
    }

    /// 将线宽安全夹紧在 0.5 ... 2.5 pt 区间内
    static func clampRingWidth(_ width: Double) -> Double {
        guard width.isFinite else { return defaultRingWidth }
        return min(max(width, 0.5), 2.5)
    }

    /// 将外环线宽格式化为干净的文案（如 "0.75 pt"、"1.0 pt"）
    static func formatRingWidth(_ width: Double) -> String {
        let clamped = clampRingWidth(width)
        if abs((clamped * 100).rounded() - (clamped * 10).rounded() * 10) > 0.5 {
            return String(format: "%.2f pt", clamped)
        }
        return String(format: "%.1f pt", clamped)
    }

    /// 将离开不透明度安全夹紧在 0.20 ... 1.0 区间内
    static func clampInactivePanelOpacity(_ opacity: Double) -> Double {
        guard opacity.isFinite else { return defaultInactivePanelOpacity }
        return min(max(opacity, minInactivePanelOpacity), 1.0)
    }

    /// 将不透明度格式化为整数百分比标签（如 "65%"、"100%"）
    static func formatOpacityPercent(_ opacity: Double) -> String {
        let percent = Int((clampInactivePanelOpacity(opacity) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 根据面板是否处于展开态以及鼠标/菜单/拖拽是否活跃，计算窗口最终生效的不透明度
    func resolvedPanelAlpha(isExpanded: Bool, isPointerActive: Bool) -> Double {
        guard isExpanded else { return 1.0 }
        return isPointerActive ? 1.0 : Self.clampInactivePanelOpacity(inactivePanelOpacity)
    }

    /// 根据鼠标/菜单/拖拽是否活跃计算展开大面板最终生效的不透明度
    func resolvedExpandedPanelOpacity(isPointerActive: Bool) -> Double {
        resolvedPanelAlpha(isExpanded: true, isPointerActive: isPointerActive)
    }

    /// 将大浮窗整体缩放倍率安全夹紧在 0.65 ... 1.35 区间内
    static func clampHudScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultHudScale }
        return min(max(scale, minHudScale), maxHudScale)
    }

    /// 将大浮窗缩放倍率格式化为整数百分比（如 "85%"、"100%"、"125%"）
    static func formatScalePercent(_ scale: Double) -> String {
        let percent = Int((clampHudScale(scale) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 将大浮窗逻辑基准高度安全夹紧在 360 ... 960 pt 区间内
    static func clampHudHeight(_ height: Double) -> Double {
        guard height.isFinite else { return defaultHudHeight }
        return min(max(height, minHudHeight), maxHudHeight)
    }

    /// 将大浮窗逻辑基准高度格式化为整数点单位（如 "492 pt"、"720 pt"）
    static func formatHudHeight(_ height: Double) -> String {
        let roundedPt = Int(clampHudHeight(height).rounded())
        return "\(roundedPt) pt"
    }

    /// 将统一状态条抽屉高度安全夹紧在 360 ... 820 pt 区间内
    static func clampUnifiedDrawerHeight(_ height: Double) -> Double {
        guard height.isFinite else { return defaultUnifiedDrawerHeight }
        return min(max(height, minUnifiedDrawerHeight), maxUnifiedDrawerHeight)
    }

    /// 将统一状态条抽屉高度格式化为整数点单位（如 "560 pt"）
    static func formatUnifiedDrawerHeight(_ height: Double) -> String {
        let roundedPt = Int(clampUnifiedDrawerHeight(height).rounded())
        return "\(roundedPt) pt"
    }

    /// 将状态条整体缩放倍率安全夹紧在 0.85 ... 1.50 区间内
    static func clampStatusBarScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultStatusBarScale }
        return min(max(scale, minStatusBarScale), maxStatusBarScale)
    }

    /// 将状态条缩放倍率格式化为整数百分比（如 "100%"、"125%"）
    static func formatStatusBarScalePercent(_ scale: Double) -> String {
        let percent = Int((clampStatusBarScale(scale) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 将屋顶萌宠独立缩放倍率安全夹紧在 0.75 ... 2.00 区间内
    static func clampStatusBarPetScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return defaultStatusBarPetScale }
        return min(max(scale, minStatusBarPetScale), maxStatusBarPetScale)
    }

    /// 将屋顶萌宠独立缩放倍率格式化为整数百分比（如 "100%"、"160%"）
    static func formatStatusBarPetScalePercent(_ scale: Double) -> String {
        let percent = Int((clampStatusBarPetScale(scale) * 100.0).rounded())
        return "\(percent)%"
    }

    /// 计算最终生效的屋顶萌宠缩放倍率（状态条缩放 × 萌宠独立缩放，安全夹紧在 0.65 ... 2.50）
    static func resolvedEffectivePetScale(statusBarScale: Double, petScale: Double) -> CGFloat {
        let combined = clampStatusBarScale(statusBarScale) * clampStatusBarPetScale(petScale)
        return CGFloat(min(max(combined, 0.65), 2.50))
    }
}
