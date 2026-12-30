import AgyPulseCore
import SwiftUI

/// 长面板使用全局偏好，抽屉沿用设置页现有的宿主作用域。菜单打开期间也不缓存选中值。
@MainActor
struct CompanionAppearanceControls {
    let viewModel: OverlayViewModel
    var host: ComposerHostProfile?

    private var scope: HostPreferenceScope {
        host.map { viewModel.interactiveStatusBarScope(for: $0) } ?? .globalDefault
    }

    var mode: DropletContrastMode {
        guard let host else { return viewModel.dropletPreferences.contrastMode }
        return viewModel.resolvedStatusBarPreferences(for: host).contrastMode
    }

    var intensity: LiquidGlassIntensity {
        guard let host else { return viewModel.dropletPreferences.glassIntensity }
        return viewModel.resolvedStatusBarPreferences(for: host).glassIntensity
    }

    func cycle() {
        selectMode(mode.nextCycledMode)
    }

    func selectMode(_ value: DropletContrastMode) {
        viewModel.setStatusBarContrastMode(value, for: scope)
    }

    func selectIntensity(_ value: LiquidGlassIntensity) {
        viewModel.setStatusBarGlassIntensity(value, for: scope)
    }
}

struct CompanionAppearanceButton: View {
    let controls: CompanionAppearanceControls
    let isDark: Bool
    var compact = false
    @State private var hovered = false

    var body: some View {
        let mode = controls.mode
        let intensity = controls.intensity
        let help = L10n.tr(
            "当前为\(mode.displayTitle) · \(intensity.displayTitle)\n单击切换外观，右键选择外观与玻璃清晰度。",
            en: "\(mode.displayTitle) · \(intensity.displayTitle)\nClick to cycle appearance. Right-click for appearance and glass clarity."
        )
        Group {
            if compact {
                Button(action: controls.cycle) {
                    Image(systemName: mode.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SemanticTokens.textSecondarySpec.color(isDark: isDark))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(hovered ? 0.10 : 0)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .help(help)
            } else {
                HUDHeaderCircleButton(
                    symbolName: mode.symbolName, iconColor: SemanticTokens.textSecondary,
                    isDarkBackdrop: isDark, helpText: help, action: controls.cycle
                )
            }
        }
        .fixedSize()
        .accessibilityLabel(Text(L10n.tr("切换外观", en: "Switch appearance")))
        .accessibilityValue(Text("\(mode.displayTitle) · \(intensity.displayTitle)"))
        .contextMenu {
            Picker(
                L10n.tr("外观", en: "Appearance"),
                selection: Binding(get: { controls.mode }, set: controls.selectMode)
            ) {
                ForEach(DropletContrastMode.allCases, id: \.self) { item in
                    Label(item.displayTitle, systemImage: item.symbolName).tag(item)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker(
                L10n.tr("玻璃清晰度", en: "Glass clarity"),
                selection: Binding(get: { controls.intensity }, set: controls.selectIntensity)
            ) {
                ForEach(controls.viewModel.availableGlassIntensities, id: \.self) { item in
                    Text(item.displayTitle).tag(item)
                }
            }
            .pickerStyle(.inline)
        }
    }
}
