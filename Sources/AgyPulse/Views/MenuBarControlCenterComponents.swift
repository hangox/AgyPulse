import AgyPulseCore
import SwiftUI

/// 控制中心顶部绿色拨动开关样式：绕过非激活 `.accessory` 窗口下原生 `NSSwitch` 被强行灰显的限制
struct ControlCenterSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ControlCenterSwitchBody(isOn: configuration.$isOn)
    }
}

/// 控制中心自定义胶囊拨动开关渲染体
private struct ControlCenterSwitchBody: View {
    @Binding var isOn: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let isDark = colorScheme == .dark
        let inactiveFill = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(isHovered ? 1.0 : 0.90)
            : Color.primary.opacity(isHovered ? 0.20 : 0.16)
        let activeFill = SemanticTokens.successSpec.color(isDark: isDark)
        let trackStroke = isOn
            ? Color.white.opacity(isDark ? 0.14 : 0.20)
            : (isDark
                ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.16)
                : Color.primary.opacity(0.08))
        let thumbShadow = Color.black.opacity(isDark ? 0.30 : 0.16)

        Button {
            if reduceMotion {
                isOn.toggle()
            } else {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                    isOn.toggle()
                }
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? activeFill : inactiveFill)
                    .overlay(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(isOn && isHovered ? 0.08 : 0))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(trackStroke, lineWidth: 0.5)
                    )

                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: 22, height: 18)
                    .shadow(color: thumbShadow, radius: 1.5, x: 0, y: 1)
                    .padding(2)
            }
            .frame(width: 38, height: 22)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? L10n.tr("已开启", en: "On") : L10n.tr("已关闭", en: "Off"))
    }
}

/// 控制中心轻量状态横幅（复用至软件更新、权限提醒与求 Star，保持统一圆角与高对比语义色）
struct ControlCenterAlertBanner: View {
    let symbolName: String
    let title: String
    let actionTitle: String
    let tintColor: Color
    let fillColor: Color
    var onDismiss: (() -> Void)?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .regular))
                    Text(title)
                        .font(.system(size: 12, weight: .regular))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        Text(actionTitle)
                            .font(.system(size: 12, weight: .regular))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .medium))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(0.72)
                .accessibilityLabel(L10n.tr("不再提示", en: "Dismiss"))
                .help(L10n.tr("不再提示", en: "Don't ask again"))
            }
        }
        .foregroundStyle(tintColor)
        .padding(.leading, 9)
        .padding(.trailing, onDismiss == nil ? 9 : 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tintColor.opacity(0.28), lineWidth: 1)
        )
    }
}

/// 控制中心样式开关行：左侧圆形系统蓝/灰底图标 + 标题 + 右侧轻量状态文字
struct ControlCenterToggleRow: View {
    let title: String
    let stateText: String
    let symbolName: String
    let isActive: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let isDark = colorScheme == .dark
        let inactiveIconBg = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.76)
            : Color.primary.opacity(0.08)
        let hoverBg = isDark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.54)
            : Color.primary.opacity(0.055)

        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(isActive ? SemanticTokens.accent : inactiveIconBg)
                    Image(systemName: symbolName)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(isActive ? Color.white : Color.primary)
                }
                .frame(width: 26, height: 26)

                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)

                Spacer(minLength: 4)

                Text(stateText)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? hoverBg : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// 底部操作行：标准左侧标题 + 可选右侧快捷键提示 + 圆角悬停高亮
struct ControlCenterFooterRow: View {
    let title: String
    let shortcutText: String?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let hoverBg = colorScheme == .dark
            ? SemanticTokens.bgSubtleSpec.dark.color.opacity(0.54)
            : Color.primary.opacity(0.055)

        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Spacer()
                if let shortcutText {
                    Text(shortcutText)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? hoverBg : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
