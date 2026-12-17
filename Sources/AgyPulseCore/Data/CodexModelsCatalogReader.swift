import Foundation
import os

/// Codex 本地模型缓存条目（源自 `~/.codex/models_cache.json`，纯运行时动态加载）
public struct CodexModelCatalogEntry: Equatable, Sendable {
    public let slug: String
    public let displayName: String
    public let contextWindow: Int?
    public let effectiveContextWindowPercent: Int?

    public init(
        slug: String,
        displayName: String,
        contextWindow: Int? = nil,
        effectiveContextWindowPercent: Int? = nil
    ) {
        self.slug = slug
        self.displayName = displayName
        self.contextWindow = contextWindow
        self.effectiveContextWindowPercent = effectiveContextWindowPercent
    }
}

/// 只读解析 `~/.codex/models_cache.json` 并按文件指纹缓存（零硬编码模型代号）
public final class CodexModelsCatalogReader: @unchecked Sendable {
    private struct CacheState {
        var stamp: FileStamp?
        var entriesBySlug: [String: CodexModelCatalogEntry] = [:]
    }

    public let cacheFileURL: URL
    private let lock = OSAllocatedUnfairLock(initialState: CacheState())

    public init(
        codexDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    ) {
        self.cacheFileURL = codexDir.appendingPathComponent("models_cache.json")
    }

    public init(cacheFileURL: URL) {
        self.cacheFileURL = cacheFileURL
    }

    /// 查找指定 slug 对应的动态模型元数据（忽略大小写）
    public func entry(forSlug slug: String) -> CodexModelCatalogEntry? {
        let key = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        return loadEntriesIfNeeded()[key]
    }

    /// 将模型 slug 解析为可读显示名（优先使用动态缓存中的 display_name，缺失时通用规则美化）
    public func displayName(forSlug slug: String) -> String {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "-" }
        if let cached = entry(forSlug: trimmed), !cached.displayName.isEmpty {
            return Self.normalizeDisplayName(cached.displayName)
        }
        return Self.fallbackFormatSlug(trimmed)
    }

    /// 解析指定 slug 对应的原始上下文窗口上限（无记录时返回 nil）
    public func contextWindow(forSlug slug: String) -> Int? {
        entry(forSlug: slug)?.contextWindow
    }

    /// 按 slug 或显示名解析应用过 `effective_context_window_percent` 后的有效上下文窗口上限
    public func effectiveContextWindow(forSlugOrDisplayName identifier: String) -> Int? {
        let key = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        let entries = loadEntriesIfNeeded()
        let matched = entries[key] ?? entries.values.first {
            Self.normalizeDisplayName($0.displayName).lowercased() == key
                || $0.displayName.lowercased() == key
        }
        guard let item = matched, let rawWindow = item.contextWindow, rawWindow > 0 else {
            return nil
        }
        let effectivePct = item.effectiveContextWindowPercent ?? 100
        return max(1, Int((Double(rawWindow) * Double(effectivePct) / 100.0).rounded()))
    }

    /// 为 Codex 模型 slug 分配稳定正整数 ID（落于 `100_000 ..< 999_999`，与 Antigravity 枚举 ID 物理隔离）
    public func stableModelId(forSlug slug: String) -> Int {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in normalized.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return 100_000 + Int(hash % 899_999)
    }

    /// 解析 JSON 数据为按小写 slug 索引的模型目录字典
    public static func parseCatalogData(_ data: Data) -> [String: CodexModelCatalogEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else {
            return [:]
        }
        var result: [String: CodexModelCatalogEntry] = [:]
        result.reserveCapacity(models.count)
        for item in models {
            guard let rawSlug = item["slug"] as? String else { continue }
            let slug = rawSlug.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !slug.isEmpty else { continue }
            let rawDisplay = (item["display_name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (rawDisplay?.isEmpty == false) ? rawDisplay! : fallbackFormatSlug(slug)
            let contextWindow = (item["context_window"] as? NSNumber)?.intValue
            let effectivePct = (item["effective_context_window_percent"] as? NSNumber)?.intValue
            result[slug.lowercased()] = CodexModelCatalogEntry(
                slug: slug,
                displayName: displayName,
                contextWindow: (contextWindow ?? 0) > 0 ? contextWindow : nil,
                effectiveContextWindowPercent: (effectivePct ?? 0) > 0 ? effectivePct : nil
            )
        }
        return result
    }

    /// 通用 slug 可读化兜底（不依赖任何静态模型映射表）
    public static func fallbackFormatSlug(_ slug: String) -> String {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "-" }
        let parts = trimmed.split(separator: "-")
        guard !parts.isEmpty else { return trimmed }
        var formatted: [String] = []
        for part in parts {
            let lower = part.lowercased()
            if lower == "gpt" {
                formatted.append("GPT")
            } else if part.first?.isNumber == true {
                if let prev = formatted.last, prev == "GPT" {
                    formatted[formatted.count - 1] = "GPT-\(part)"
                } else {
                    formatted.append(String(part))
                }
            } else {
                formatted.append(lower.prefix(1).uppercased() + lower.dropFirst())
            }
        }
        return formatted.joined(separator: " ")
    }

    private static func normalizeDisplayName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadEntriesIfNeeded() -> [String: CodexModelCatalogEntry] {
        let currentStamp = SQLiteDatabaseHelper.fileStamp(atPath: cacheFileURL.path)
        let cached: [String: CodexModelCatalogEntry]? = lock.withLock { state in
            guard state.stamp == currentStamp else { return nil }
            return state.entriesBySlug
        }
        if let cached {
            return cached
        }

        let parsed: [String: CodexModelCatalogEntry]
        if currentStamp != nil, let data = try? Data(contentsOf: cacheFileURL) {
            parsed = Self.parseCatalogData(data)
        } else {
            parsed = [:]
        }
        lock.withLock { state in
            state.stamp = currentStamp
            state.entriesBySlug = parsed
        }
        return parsed
    }
}
