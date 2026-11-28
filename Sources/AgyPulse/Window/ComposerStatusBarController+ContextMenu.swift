import AppKit

/// ComposerStatusBarController 右键快捷菜单扩展（含详情面板、配置打开与 AI 定制提示词复制）
extension ComposerStatusBarController {
    func buildContextMenu() -> NSMenu {
        struct MenuItemSpec {
            let title: String
            let symbol: String
            let action: Selector
        }
        let specs: [MenuItemSpec?] = [
            MenuItemSpec(title: "展开 / 收起详情大面板", symbol: "rectangle.expand.vertical", action: #selector(handleMenuToggleDetails)),
            MenuItemSpec(title: "立即刷新统计", symbol: "arrow.clockwise", action: #selector(handleMenuRefreshTelemetry)),
            nil,
            MenuItemSpec(title: "自定义状态条配置…", symbol: "slider.horizontal.3", action: #selector(handleMenuOpenCustomConfig)),
            MenuItemSpec(title: "复制 AI 定制提示词", symbol: "sparkles", action: #selector(handleMenuCopyAIPrompt)),
            nil,
            MenuItemSpec(title: "隐藏输入框状态条", symbol: "eye.slash", action: #selector(handleMenuHideStatusBar)),
            MenuItemSpec(title: "外观与更多设置…", symbol: "gearshape", action: #selector(handleMenuOpenSettings)),
        ]
        let menu = NSMenu(title: "输入框状态条")
        for spec in specs {
            if let spec {
                menu.addItem(makeMenuItem(title: spec.title, symbol: spec.symbol, action: spec.action))
            } else {
                menu.addItem(.separator())
            }
        }
        return menu
    }

    private func makeMenuItem(title: String, symbol: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }

    @objc func handleMenuToggleDetails() { onToggleDetailsPanel?() }
    @objc func handleMenuRefreshTelemetry() { onRefreshTelemetry?() }
    @objc func handleMenuOpenCustomConfig() { onOpenCustomConfig?() }
    @objc func handleMenuCopyAIPrompt() { onCopyAIPrompt?() }
    @objc func handleMenuHideStatusBar() { onHideStatusBar?() }
    @objc func handleMenuOpenSettings() { onOpenSettings?() }
}
