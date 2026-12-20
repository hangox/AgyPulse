import Foundation

/// 输入框状态条接收到的单个拖拽或剪贴板条目（仅持有路径与轻量元信息，绝不读取文件字节）
public struct ComposerDroppedItem: Equatable, Sendable {
    public let path: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let fileSizeBytes: Int64?

    public init(path: String, isDirectory: Bool, isPackage: Bool, fileSizeBytes: Int64?) {
        self.path = path
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.fileSizeBytes = fileSizeBytes
    }

    public var displayName: String {
        let trimmed = ComposerPathDropFormatter.trimmingTrailingSlashes(from: path)
        guard trimmed != "/" else { return "/" }
        let name = (trimmed as NSString).lastPathComponent
        return isDirectory && !isPackage ? name + "/" : name
    }
}

/// 状态条接收拖拽悬停时的摘要文案模型
public struct ComposerDropPreviewSummary: Equatable, Sendable {
    public let primaryLabel: String
    public let detailLabel: String?
    public let itemCount: Int

    public init(
        primaryLabel: String,
        detailLabel: String?,
        itemCount: Int
    ) {
        self.primaryLabel = primaryLabel
        self.detailLabel = detailLabel
        self.itemCount = itemCount
    }
}

/// 状态条拖拽接收与写入确认交互态
public enum ComposerDropHoverState: Equatable, Sendable {
    case inactive
    case hovering(ComposerDropPreviewSummary)
    case confirmed(String)
    case notice(String)

    public var isActive: Bool {
        if case .inactive = self { return false }
        return true
    }
}

/// Antigravity 输入框状态条零拷贝路径解析、引号转义、换行排版与提示文案纯函数工具集
public enum ComposerPathDropFormatter {
    /// 安全解析本地 file:// URL（自动无 UI 解引用 Finder 替身，仅读轻量 stat 元信息）
    public static func resolveFileURL(_ url: URL) -> ComposerDroppedItem? {
        let host = url.host()?.lowercased() ?? ""
        guard url.isFileURL, host.isEmpty || host == "localhost",
              url.path.hasPrefix("/"), !url.path.contains("\0") else { return nil }
        let resolvedURL = (try? URL(
            resolvingAliasFileAt: url,
            options: [.withoutUI, .withoutMounting]
        )) ?? url.standardizedFileURL

        let values = try? resolvedURL.resourceValues(forKeys: [
            .isDirectoryKey,
            .isPackageKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
        ])
        let isDirectory = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let sizeBytes = resolvedSizeBytes(from: values, isDirectory: isDirectory, isPackage: isPackage)
        let normalizedPath = normalizeLocalPath(
            resolvedURL.path(percentEncoded: false),
            isDirectory: isDirectory,
            isPackage: isPackage
        )
        guard !normalizedPath.isEmpty else { return nil }
        return ComposerDroppedItem(
            path: normalizedPath,
            isDirectory: isDirectory,
            isPackage: isPackage,
            fileSizeBytes: sizeBytes
        )
    }

    /// 格式化单个路径条目（绝不添加 @ 前缀或反引号包裹，防止触发宿主 @ 弹窗或 inline-code 光标锁死）
    public static func formatSingleItem(_ item: ComposerDroppedItem) -> String {
        let path = normalizeLocalPath(item.path, isDirectory: item.isDirectory, isPackage: item.isPackage)
        guard needsDoubleQuotes(path) else { return path }
        let escaped = path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// 生成光标处无损插入文本：保序去重；单项目同行空格衔接，多项目逐行换行排列
    public static func formatInsertionPayload(
        items: [ComposerDroppedItem],
        textBeforeCursor: String,
        textAfterCursor: String
    ) -> String {
        let entries = deduplicatedFormattedEntries(from: items)
        guard !entries.isEmpty else { return "" }

        if entries.count == 1 {
            let leading = needsSingleLeadingSpace(before: textBeforeCursor) ? " " : ""
            let trailing = needsSingleTrailingSpace(after: textAfterCursor) ? " " : ""
            return "\(leading)\(entries[0])\(trailing)"
        }

        let leading = (!textBeforeCursor.isEmpty && !textBeforeCursor.hasSuffix("\n")) ? "\n" : ""
        let trailing = textAfterCursor.hasPrefix("\n") ? "" : "\n"
        return "\(leading)\(entries.joined(separator: "\n"))\(trailing)"
    }

    /// 生成拖拽悬停时状态条内部展示的摘要信息
    public static func makeHoverPreviewSummary(for items: [ComposerDroppedItem]) -> ComposerDropPreviewSummary {
        let count = items.count
        guard let first = items.first else {
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr("松手填入路径", en: "Drop to Insert Path"),
                detailLabel: nil,
                itemCount: 0
            )
        }
        if count == 1 {
            let detail: String
            if let bytes = first.fileSizeBytes, bytes >= 0 {
                detail = "\(first.displayName) · \(formatByteCount(bytes))"
            } else {
                detail = first.displayName
            }
            return ComposerDropPreviewSummary(
                primaryLabel: L10n.tr("松手填入路径", en: "Drop to Insert Path"),
                detailLabel: detail,
                itemCount: 1
            )
        }
        return ComposerDropPreviewSummary(
            primaryLabel: L10n.tr("松手填入 \(count) 个路径", en: "Drop to Insert \(count) Paths"),
            detailLabel: "\(first.displayName) …",
            itemCount: count
        )
    }

    /// 将字节数格式化为简洁人类可读体积（KB / MB / GB）
    public static func formatByteCount(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        if clamped < 1_024 {
            return "\(clamped) B"
        }
        let kb = Double(clamped) / 1_024.0
        if kb < 1_024 {
            return kb < 10 ? String(format: "%.1f KB", kb) : String(format: "%.0f KB", kb)
        }
        let mb = kb / 1_024.0
        if mb < 1_024 {
            return mb < 10 ? String(format: "%.1f MB", mb) : String(format: "%.0f MB", mb)
        }
        let gb = mb / 1_024.0
        return gb < 10 ? String(format: "%.2f GB", gb) : String(format: "%.1f GB", gb)
    }

    /// 去除路径末尾多余斜杠（保留根目录 "/"）
    public static func trimmingTrailingSlashes(from path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private static func normalizeLocalPath(_ rawPath: String, isDirectory: Bool, isPackage: Bool) -> String {
        guard !rawPath.isEmpty else { return "" }
        let trimmed = trimmingTrailingSlashes(from: rawPath)
        if isDirectory && !isPackage && trimmed != "/" {
            return "\(trimmed)/"
        }
        return trimmed
    }

    private static func resolvedSizeBytes(
        from values: URLResourceValues?,
        isDirectory: Bool,
        isPackage: Bool
    ) -> Int64? {
        guard !isDirectory || isPackage else { return nil }
        if let fileSize = values?.fileSize {
            return Int64(fileSize)
        }
        if let allocated = values?.totalFileAllocatedSize {
            return Int64(allocated)
        }
        return nil
    }

    private static func needsDoubleQuotes(_ path: String) -> Bool {
        path.contains { char in
            char.isWhitespace || char == "\"" || char == "`"
        }
    }

    private static func deduplicatedFormattedEntries(from items: [ComposerDroppedItem]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(items.count)
        for item in items {
            let formatted = formatSingleItem(item)
            guard !formatted.isEmpty, seen.insert(formatted).inserted else { continue }
            result.append(formatted)
        }
        return result
    }

    private static func needsSingleLeadingSpace(before textBeforeCursor: String) -> Bool {
        guard let last = textBeforeCursor.last else { return false }
        return !last.isWhitespace
    }

    private static func needsSingleTrailingSpace(after textAfterCursor: String) -> Bool {
        guard let first = textAfterCursor.first else { return true }
        return !first.isWhitespace
    }
}

extension ComposerPathDropFormatter {
    /// 验证选区两侧原文和完整路径，容许编辑器吞掉排版用的末尾换行。
    public static func confirmsInsertion(before: String, after: String?, payload: String, prefix: String, suffix: String) -> Bool {
        guard let after, after != before, !payload.isEmpty else { return false }
        let paths = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !paths.isEmpty, after.components(separatedBy: paths).count > before.components(separatedBy: paths).count else {
            return false
        }
        if after == prefix + payload + suffix { return true }
        return payload.hasSuffix("\n") && after == prefix + payload.dropLast() + suffix
    }
}
