import AgyPulseCore
import SwiftUI

/// 输入框状态条单层 Liquid Glass 内部的路径拖拽接收预览与确认提示视图（严禁嵌套第二层 .glassEffect）
struct ComposerStatusBarDropOverlayView: View {
    let state: ComposerDropHoverState
    let style: ComposerStatusBarStyleSpec
    let isDarkBackdrop: Bool

    var body: some View {
        switch state {
        case .inactive:
            EmptyView()
        case let .hovering(summary):
            contentRow(
                iconName: "arrow.down.doc.fill",
                primary: summary.primaryLabel,
                detail: summary.detailLabel,
                accent: accentColor(isConfirmed: false)
            )
        case let .notice(text):
            contentRow(iconName: "info.circle.fill", primary: text, detail: nil, accent: SemanticTokens.accent)
        case let .confirmed(text):
            contentRow(
                iconName: "checkmark.circle.fill",
                primary: text,
                detail: nil,
                accent: accentColor(isConfirmed: true)
            )
        }
    }

    private func contentRow(
        iconName: String,
        primary: String,
        detail: String?,
        accent: Color
    ) -> some View {
        let primaryColor = isDarkBackdrop
            ? Color.white.opacity(0.95)
            : Color.black.opacity(0.88)
        let secondaryColor = isDarkBackdrop
            ? Color.white.opacity(0.70)
            : Color.black.opacity(0.58)
        let fontSize = max(10.5, 11.2 * style.uiScale)

        return HStack(spacing: 6 * style.uiScale) {
            Image(systemName: iconName)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(accent)

            Text(primary)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            if let detail, !detail.isEmpty {
                Text("·")
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(secondaryColor.opacity(0.7))

                Text(detail)
                    .font(.system(size: max(10.0, 10.6 * style.uiScale), weight: .regular, design: .monospaced))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, style.horizontalPadding)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func accentColor(isConfirmed: Bool) -> Color {
        if isConfirmed {
            return isDarkBackdrop
                ? Color(red: 0.34, green: 0.88, blue: 0.56)
                : Color(red: 0.11, green: 0.62, blue: 0.33)
        }
        return SemanticTokens.accent
    }
}

/// 路径拖拽悬停/确认态对应的单层玻璃内部微光底色与高亮描边计算
enum ComposerStatusBarDropVisualStyle {
    static func tintFillColor(
        for state: ComposerDropHoverState,
        isDarkBackdrop: Bool
    ) -> Color? {
        switch state {
        case .inactive:
            return nil
        case .hovering, .notice:
            return SemanticTokens.accent.opacity(isDarkBackdrop ? 0.20 : 0.13)
        case .confirmed:
            let base = isDarkBackdrop
                ? Color(red: 0.28, green: 0.82, blue: 0.52)
                : Color(red: 0.12, green: 0.64, blue: 0.34)
            return base.opacity(isDarkBackdrop ? 0.18 : 0.12)
        }
    }

    static func borderGradient(
        for state: ComposerDropHoverState,
        isDarkBackdrop: Bool
    ) -> LinearGradient? {
        let color: Color
        switch state {
        case .inactive:
            return nil
        case .hovering, .notice:
            color = SemanticTokens.accent.opacity(isDarkBackdrop ? 0.78 : 0.62)
        case .confirmed:
            let base = isDarkBackdrop
                ? Color(red: 0.34, green: 0.88, blue: 0.56)
                : Color(red: 0.11, green: 0.62, blue: 0.33)
            color = base.opacity(isDarkBackdrop ? 0.70 : 0.54)
        }
        return LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom)
    }
}
