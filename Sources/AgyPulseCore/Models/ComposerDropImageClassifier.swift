import Foundation

/// 拖入或剪贴板文件的智能分流计划（原生图片缩略图预览 vs 纯文本绝对路径）
public struct ComposerDropRoutingPlan: Equatable, Sendable {
    /// 走宿主原生缩略图附件粘贴（可点击预览）的本地图片绝对路径列表
    public let nativePreviewImagePaths: [String]
    /// 走纯文本绝对路径注入输入框的条目列表
    public let pathItems: [ComposerDroppedItem]

    public init(nativePreviewImagePaths: [String], pathItems: [ComposerDroppedItem]) {
        self.nativePreviewImagePaths = nativePreviewImagePaths
        self.pathItems = pathItems
    }

    public var isEmpty: Bool {
        nativePreviewImagePaths.isEmpty && pathItems.isEmpty
    }

    public var totalItemCount: Int {
        nativePreviewImagePaths.count + pathItems.count
    }

    public var isPureImagePreview: Bool {
        !nativePreviewImagePaths.isEmpty && pathItems.isEmpty
    }
}

/// 图片智能区分器：按 Antigravity 原生限制决定图片走可点击缩略图附件还是换行绝对路径
public enum ComposerDropImageClassifier {
    public static let maxNativePreviewImageCount = 5
    public static let maxNativePreviewTotalBytes: Int64 = 20 * 1_024 * 1_024
    public static let nativePreviewableExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg",
    ]

    /// 判断单个条目是否属于可安全走 Antigravity 原生预览缩略图通道的本地图片
    public static func isNativePreviewableImage(_ item: ComposerDroppedItem) -> Bool {
        guard case let .localPath(path, isDirectory, isPackage, sizeBytes) = item,
              !isDirectory, !isPackage else {
            return false
        }
        let ext = (path as NSString).pathExtension.lowercased()
        guard nativePreviewableExtensions.contains(ext),
              let bytes = sizeBytes else {
            return false
        }
        return bytes > 0 && bytes <= maxNativePreviewTotalBytes
    }

    /// 对一批拖入或剪贴板条目执行分流（按住 Option 键时强制全部走绝对路径）
    public static func buildRoutingPlan(
        for items: [ComposerDroppedItem],
        forcePathOnly: Bool = false
    ) -> ComposerDropRoutingPlan {
        guard !forcePathOnly else {
            return ComposerDropRoutingPlan(nativePreviewImagePaths: [], pathItems: items)
        }

        var imageItems: [ComposerDroppedItem] = []
        var otherItems: [ComposerDroppedItem] = []
        var totalImageBytes: Int64 = 0

        for item in items {
            if isNativePreviewableImage(item), let bytes = item.fileSizeBytes {
                imageItems.append(item)
                totalImageBytes += bytes
            } else {
                otherItems.append(item)
            }
        }

        guard !imageItems.isEmpty,
              imageItems.count <= maxNativePreviewImageCount,
              totalImageBytes <= maxNativePreviewTotalBytes else {
            return ComposerDropRoutingPlan(nativePreviewImagePaths: [], pathItems: items)
        }

        let previewPaths = imageItems.compactMap { item -> String? in
            guard case let .localPath(path, _, _, _) = item else { return nil }
            return ComposerPathDropFormatter.trimmingTrailingSlashes(from: path)
        }
        return ComposerDropRoutingPlan(nativePreviewImagePaths: previewPaths, pathItems: otherItems)
    }

    /// 根据智能分流计划生成状态条悬停预览文案
    public static func makeHoverPreviewSummary(
        for plan: ComposerDropRoutingPlan,
        sourceItems: [ComposerDroppedItem]
    ) -> ComposerDropPreviewSummary {
        let imgCount = plan.nativePreviewImagePaths.count
        let pathCount = plan.pathItems.count

        if imgCount > 0 && pathCount == 0 {
            return makePureImageHoverSummary(
                imageCount: imgCount,
                firstImage: sourceItems.first(where: { isNativePreviewableImage($0) })
            )
        }
        if imgCount > 0 && pathCount > 0 {
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr(
                    "松手添入 \(imgCount) 张预览图 + \(pathCount) 个路径",
                    en: "Drop \(imgCount) Previews + \(pathCount) Paths"
                ),
                detailLabel: L10n.tr("⌥ 全部填路径", en: "⌥ paths only"),
                itemCount: plan.totalItemCount,
                isImagePreview: true
            )
        }
        return ComposerPathDropFormatter.makeHoverPreviewSummary(for: plan.pathItems)
    }

    /// 根据分流计划生成写入完成后的短确认提示
    public static func makeConfirmedText(
        for plan: ComposerDropRoutingPlan,
        sourceItems: [ComposerDroppedItem]
    ) -> String {
        let imgCount = plan.nativePreviewImagePaths.count
        let pathCount = plan.pathItems.count

        if imgCount > 0 && pathCount == 0 {
            if imgCount == 1, let name = firstDisplayName(for: plan.nativePreviewImagePaths) {
                return L10n.tr("已添加预览图 · \(name)", en: "Preview Added · \(name)")
            }
            return L10n.tr("已添加 \(imgCount) 张预览图", en: "Added \(imgCount) Previews")
        }
        if imgCount > 0 && pathCount > 0 {
            return L10n.tr(
                "已添加 \(imgCount) 张预览图 + \(pathCount) 个路径",
                en: "Added \(imgCount) Previews + \(pathCount) Paths"
            )
        }
        return ComposerPathDropFormatter.makeConfirmedText(for: sourceItems)
    }

    /// 根据分流计划生成右键菜单顶部动态标题
    public static func makeClipboardMenuTitle(for plan: ComposerDropRoutingPlan) -> String {
        let imgCount = plan.nativePreviewImagePaths.count
        let pathCount = plan.pathItems.count

        if imgCount > 0 && pathCount == 0 {
            if imgCount == 1 {
                return L10n.tr("粘贴剪贴板图片预览", en: "Paste Image Preview from Clipboard")
            }
            return L10n.tr(
                "粘贴剪贴板图片预览（\(imgCount) 张）",
                en: "Paste Image Previews (\(imgCount))"
            )
        }
        if imgCount > 0 && pathCount > 0 {
            return L10n.tr(
                "粘贴 \(imgCount) 张预览图 + \(pathCount) 个路径",
                en: "Paste \(imgCount) Previews + \(pathCount) Paths"
            )
        }
        return ComposerPathDropFormatter.makeClipboardMenuTitle(for: plan.pathItems)
    }

    private static func makePureImageHoverSummary(
        imageCount: Int,
        firstImage: ComposerDroppedItem?
    ) -> ComposerDropPreviewSummary {
        let optHint = L10n.tr("⌥ 填路径", en: "⌥ for path")
        if imageCount == 1 {
            let detail: String
            if let firstImage, let bytes = firstImage.fileSizeBytes {
                let sizeText = ComposerPathDropFormatter.formatByteCount(bytes)
                detail = "\(firstImage.displayName) · \(sizeText) · \(optHint)"
            } else if let firstImage {
                detail = "\(firstImage.displayName) · \(optHint)"
            } else {
                detail = optHint
            }
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr("松手添加图片预览", en: "Drop for Image Preview"),
                detailLabel: detail,
                itemCount: 1,
                isImagePreview: true
            )
        }
        return ComposerDropPreviewSummary(
            primaryLabel: L10n.tr(
                "松手添加 \(imageCount) 张图片预览",
                en: "Drop \(imageCount) Images for Preview"
            ),
            detailLabel: optHint,
            itemCount: imageCount,
            isImagePreview: true
        )
    }

    private static func firstDisplayName(for paths: [String]) -> String? {
        guard let first = paths.first else { return nil }
        let name = (first as NSString).lastPathComponent
        return name.isEmpty ? first : name
    }
}
