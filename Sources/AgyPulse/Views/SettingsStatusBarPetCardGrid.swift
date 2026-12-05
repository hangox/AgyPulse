import AgyPulseCore
import AppKit
import SwiftUI

/// 萌宠图鉴与画风缩略图缓存（避免设置页滚动或切换时重复绘制位图）
@MainActor
enum SettingsStatusBarPetThumbnailCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func thumbnail(
        companion: ComposerStatusBarPetCompanion,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat,
        aobaiPullMode: AobaiSleighPullMode = .defaultMode
    ) -> NSImage? {
        let modeSuffix = companion == .aobaiSleigh ? aobaiPullMode.rawValue : "std"
        let rawKey = [
            companion.rawValue,
            modeSuffix,
            renderStyle.rawValue,
            "\(isDark ? 1 : 0)",
            "\(Int(size.width))x\(Int(size.height))-\(scale)"
        ].joined(separator: "-")
        let key = rawKey as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let image = ComposerStatusBarPetRenderer.renderThumbnail(
            companion: companion,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale,
            aobaiPullMode: aobaiPullMode
        ) else {
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }

    static func thumbnail(
        customPet: CustomPetDefinition,
        renderStyle: ComposerStatusBarPetRenderStyle,
        isDark: Bool,
        size: CGSize,
        scale: CGFloat
    ) -> NSImage? {
        let rawKey = [
            "custom",
            customPet.contentFingerprint,
            renderStyle.rawValue,
            "\(isDark ? 1 : 0)",
            "\(Int(size.width))x\(Int(size.height))-\(scale)"
        ].joined(separator: "-")
        let key = rawKey as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        guard let image = ComposerStatusBarPetRenderer.renderThumbnail(
            customPet: customPet,
            renderStyle: renderStyle,
            isDark: isDark,
            size: size,
            scale: scale
        ) else {
            return nil
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 4 列铺开的屋顶萌宠伴侣图鉴（13 只官方内置萌宠 + 自定义宠物与「+ 自定义」入口）
struct SettingsStatusBarPetPickerGrid: View {
    let selectedCompanion: ComposerStatusBarPetCompanion
    var selectedCustomPetId: String?
    var customPets: [CustomPetDefinition] = []
    let renderStyle: ComposerStatusBarPetRenderStyle
    var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    let isDarkHost: Bool
    let onSelect: (ComposerStatusBarPetCompanion) -> Void
    var onSelectCustom: ((CustomPetDefinition) -> Void)?
    var onEditCustom: ((CustomPetDefinition) -> Void)?
    var onCreateCustom: (() -> Void)?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(ComposerStatusBarPetCompanion.enabledCases) { companion in
                petCard(for: companion)
            }
            ForEach(customPets) { pet in
                SettingsStatusBarCustomPetCard(
                    pet: pet,
                    isSelected: selectedCustomPetId == pet.id,
                    renderStyle: renderStyle,
                    isDarkHost: isDarkHost,
                    onSelect: { onSelectCustom?(pet) },
                    onEdit: { onEditCustom?(pet) }
                )
            }
            if let onCreateCustom {
                SettingsStatusBarCreateCustomPetCard(
                    isDarkHost: isDarkHost,
                    action: onCreateCustom
                )
            }
        }
        .padding(.vertical, 4)
    }

    private func petCard(for companion: ComposerStatusBarPetCompanion) -> some View {
        let isSelected = selectedCustomPetId == nil && selectedCompanion == companion
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let accent = SemanticTokens.accent
        let strokeColor = isSelected ? accent : Color.primary.opacity(0.08)
        let fillColor = isSelected ? SemanticTokens.accentTint : Color.primary.opacity(0.03)

        return Button {
            onSelect(companion)
        } label: {
            VStack(spacing: 6) {
                PetCardThumbnailCanvas(
                    companion: companion,
                    renderStyle: renderStyle,
                    aobaiPullMode: aobaiPullMode,
                    isDarkHost: isDarkHost,
                    height: 52
                )
                Text(companion.shortTitle)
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
    }
}

struct PetCardThumbnailCanvas: View {
    let companion: ComposerStatusBarPetCompanion
    var customPet: CustomPetDefinition?
    let renderStyle: ComposerStatusBarPetRenderStyle
    var aobaiPullMode: AobaiSleighPullMode = .defaultMode
    let isDarkHost: Bool
    let height: CGFloat

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let bg = isDarkHost ? Color(red: 0.082, green: 0.094, blue: 0.122) : Color(red: 0.949, green: 0.961, blue: 0.980)
        let border = isDarkHost ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.14) : Color.black.opacity(0.08)
        let glassFill = isDarkHost ? Color(red: 0.125, green: 0.149, blue: 0.200).opacity(0.82) : Color.white.opacity(0.86)
        let glassStroke = isDarkHost ? SemanticTokens.darkCoolEdgeBase.color.opacity(0.24) : Color.black.opacity(0.10)
        let beamColor = SemanticTokens.accentSpec.color(isDark: isDarkHost)
        let usesPixelInterp = customPet?.appearance.mode == .pixelMatrix

        return ZStack(alignment: .bottom) {
            bg

            // 模拟横条底部屋顶底座
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(glassFill)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(glassStroke, lineWidth: 0.6))
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [beamColor.opacity(0), beamColor.opacity(0.85), beamColor.opacity(0)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .frame(width: 44, height: 1.4)
                }
                .frame(height: 11)
                .padding(.horizontal, 10)
                .padding(.bottom, 5)

            if let nsImage = renderedImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(usesPixelInterp ? .none : .high)
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: height)
                    .padding(.horizontal, companion.isSleigh && customPet == nil ? 3 : 0)
                    .offset(y: -2)
            }
        }
        .frame(height: height)
        .clipShape(outerShape)
        .overlay(outerShape.strokeBorder(border, lineWidth: 0.6))
    }

    private var renderedImage: NSImage? {
        let isSleigh = customPet == nil && companion.isSleigh
        let size = CGSize(width: isSleigh ? 112 : 96, height: height)
        let scale = max(2.0, displayScale)
        if let customPet {
            return SettingsStatusBarPetThumbnailCache.thumbnail(
                customPet: customPet, renderStyle: renderStyle, isDark: isDarkHost, size: size, scale: scale
            )
        }
        return SettingsStatusBarPetThumbnailCache.thumbnail(
            companion: companion,
            renderStyle: renderStyle,
            isDark: isDarkHost,
            size: size,
            scale: scale,
            aobaiPullMode: aobaiPullMode
        )
    }
}
