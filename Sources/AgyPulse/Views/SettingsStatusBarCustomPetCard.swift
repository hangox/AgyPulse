import AgyPulseCore
import SwiftUI

/// 设置页图鉴中的「自定义宠物」卡片（右上角轻量自定徽标与快速编辑按钮）
struct SettingsStatusBarCustomPetCard: View {
    let pet: CustomPetDefinition
    let isSelected: Bool
    let renderStyle: ComposerStatusBarPetRenderStyle
    let isDarkHost: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent = SemanticTokens.accent
        let strokeColor = isSelected ? accent : Color.primary.opacity(0.08)
        let fillColor = isSelected ? SemanticTokens.accentTint : Color.primary.opacity(0.03)

        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) {
                VStack(spacing: 6) {
                    PetCardThumbnailCanvas(
                        companion: .husky,
                        customPet: pet,
                        renderStyle: renderStyle,
                        isDarkHost: isDarkHost,
                        height: 52
                    )
                    Text(pet.shortName)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? accent : .primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(7)
                .background(shape.fill(fillColor))
                .overlay(shape.strokeBorder(strokeColor, lineWidth: isSelected ? 1.5 : 0.75))
                .contentShape(shape)
            }
            .buttonStyle(.plain)

            HStack(spacing: 3) {
                Text(L10n.tr("自定", en: "Custom"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isSelected ? accent : .secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Capsule(style: .continuous).fill(.ultraThinMaterial))

                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("编辑自定义宠物「\(pet.name)」", en: "Edit custom pet \(pet.name)"))
            }
            .padding(10)
        }
    }
}

/// 图鉴末尾的「+ 自定义」虚线占位卡片，一键唤起类 Custom GPT 造宠表单
struct SettingsStatusBarCreateCustomPetCard: View {
    let isDarkHost: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let stroke = isDarkHost ? Color.white.opacity(0.18) : Color.black.opacity(0.14)
        let innerBg = isDarkHost ? Color.white.opacity(0.04) : Color.black.opacity(0.025)

        return Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(innerBg)
                        .frame(height: 52)
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(SemanticTokens.accent.opacity(0.85))
                }
                Text(L10n.tr("+ 自定义", en: "+ Custom"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SemanticTokens.accent)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(7)
            .background(shape.fill(Color.primary.opacity(0.015)))
            .overlay(
                shape.strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(stroke)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(L10n.tr("新建自定义宠物（捏宠 / Emoji / 像素矩阵）", en: "Create a custom pet"))
    }
}
