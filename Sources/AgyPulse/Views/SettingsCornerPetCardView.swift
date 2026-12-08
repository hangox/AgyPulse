import AgyPulseCore
import SwiftUI

/// 窗口大宠物设置页图鉴卡片：支持官方形象、自定义皮肤徽标与卡片操作菜单
struct SettingsCornerPetCardView: View {
    let spec: CornerPetRigSpec
    let isSelected: Bool
    let onSelect: () -> Void
    let onRevealInFinder: (() -> Void)?
    let onTrash: (() -> Void)?

    var body: some View {
        let kind = CornerPetKind(rawValue: spec.id) ?? .goldenCat
        let visual = CornerPetAssetLoader.shared.loadVisual(for: kind)

        ZStack(alignment: .top) {
            Button(action: onSelect) {
                VStack(spacing: 6) {
                    Image(nsImage: visual.bodyImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(height: 62)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                    Text(spec.localizedDisplayName)
                        .font(.callout.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(cardBackground)
                .overlay(cardBorder)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                if spec.isCustomSkin {
                    Text(L10n.tr("自定", en: "Custom"))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(isSelected ? SemanticTokens.accent : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule(style: .continuous).fill(.ultraThinMaterial))
                }
                Spacer(minLength: 0)

                if spec.isCustomSkin {
                    customMenuButton
                } else if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(SemanticTokens.accent)
                }
            }
            .padding(7)
        }
        .contextMenu {
            if spec.isCustomSkin {
                if let onRevealInFinder {
                    Button(L10n.tr("在访达中显示", en: "Reveal in Finder"), action: onRevealInFinder)
                }
                if let onTrash {
                    Button(L10n.tr("移到废纸篓", en: "Move to Trash"), role: .destructive, action: onTrash)
                }
            }
        }
    }

    private var customMenuButton: some View {
        Menu {
            if let onRevealInFinder {
                Button(L10n.tr("在访达中显示", en: "Reveal in Finder"), action: onRevealInFinder)
            }
            if let onTrash {
                Divider()
                Button(L10n.tr("移到废纸篓", en: "Move to Trash"), role: .destructive, action: onTrash)
            }
        } label: {
            HStack(spacing: 3) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(SemanticTokens.accent)
                }
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isSelected ? SemanticTokens.accent.opacity(0.10) : Color.primary.opacity(0.035))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(
                isSelected ? SemanticTokens.accent : Color.primary.opacity(0.08),
                lineWidth: isSelected ? 1.5 : 0.75
            )
    }
}

/// 图鉴末尾的「+ 自定义」虚线占位卡片
struct SettingsCornerPetCreateCardView: View {
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                        .frame(height: 62)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(SemanticTokens.accent.opacity(0.85))
                }
                .padding(.top, 8)

                Text(L10n.tr("+ 自定义", en: "+ Custom"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(SemanticTokens.accent)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(shape.fill(Color.primary.opacity(0.015)))
            .overlay(
                shape.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(Color.primary.opacity(0.16))
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(L10n.tr("快速导入透明 PNG 生成自定义大宠物", en: "Quickly import a transparent PNG as a custom pet"))
    }
}
