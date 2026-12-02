import Foundation

/// 输入框顶部状态条开关交互动作语义
public enum ComposerStatusBarToggleAction: Equatable, Sendable {
    /// 已获辅助功能权限，直接切换持久化偏好开关
    case togglePreference
    /// 尚未获得辅助功能权限，引导打开授权说明与系统设置
    case requestAccessibilityPermission
}

/// 输入框顶部状态条在右键菜单与快捷控台中的统一展示决策模型
public struct ComposerStatusBarTogglePresentation: Equatable, Sendable {
    public let isVisuallyActive: Bool
    public let tapAction: ComposerStatusBarToggleAction
    public let contextMenuTitle: String
    public let contextMenuSymbolName: String
    public let controlCenterStateText: String

    public init(
        isVisuallyActive: Bool,
        tapAction: ComposerStatusBarToggleAction,
        contextMenuTitle: String,
        contextMenuSymbolName: String,
        controlCenterStateText: String
    ) {
        self.isVisuallyActive = isVisuallyActive
        self.tapAction = tapAction
        self.contextMenuTitle = contextMenuTitle
        self.contextMenuSymbolName = contextMenuSymbolName
        self.controlCenterStateText = controlCenterStateText
    }

    /// 根据持久化开关偏好与辅助功能授权状态计算菜单与控台的展示态及点击行为
    public static func evaluate(
        preferenceEnabled: Bool,
        isAccessibilityTrusted: Bool
    ) -> ComposerStatusBarTogglePresentation {
        if !isAccessibilityTrusted {
            return ComposerStatusBarTogglePresentation(
                isVisuallyActive: false,
                tapAction: .requestAccessibilityPermission,
                contextMenuTitle: L10n.tr(
                    "输入框顶部状态条（需辅助功能权限）",
                    en: "Composer Status Bar (Accessibility Required)"
                ),
                contextMenuSymbolName: "exclamationmark.triangle",
                controlCenterStateText: L10n.tr("需授权", en: "Grant")
            )
        }

        return ComposerStatusBarTogglePresentation(
            isVisuallyActive: preferenceEnabled,
            tapAction: .togglePreference,
            contextMenuTitle: L10n.tr("输入框顶部状态条", en: "Composer Status Bar"),
            contextMenuSymbolName: "rectangle.bottomthird.inset.filled",
            controlCenterStateText: preferenceEnabled
                ? L10n.tr("已开启", en: "On")
                : L10n.tr("关闭", en: "Off")
        )
    }
}
