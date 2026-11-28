import Foundation

/// Antigravity 宿主应用当前配置的主题外观偏好
public enum AntigravityThemePreference: String, Equatable, Sendable {
    case dark
    case light
    case inheritSystem
    case unknown
}

/// 从 Antigravity 本地配置文件解析出的明暗主题快照
public struct AntigravityThemeSnapshot: Equatable, Sendable {
    public let themeMode: AntigravityThemePreference
    public let surfaceBackgroundLuminance: Double?

    public static let unavailable = AntigravityThemeSnapshot(
        themeMode: .unknown,
        surfaceBackgroundLuminance: nil
    )

    public init(
        themeMode: AntigravityThemePreference,
        surfaceBackgroundLuminance: Double?
    ) {
        self.themeMode = themeMode
        self.surfaceBackgroundLuminance = surfaceBackgroundLuminance
    }
}

private struct FileFingerprint: Equatable {
    let exists: Bool
    let modificationDate: Date?
    let fileSize: UInt64?
}

/// 零权限读取 Antigravity 本地主题配置（config.json 的 themeMode 与 app_storage.json 的表面背景色）
public final class AntigravityThemeReader: @unchecked Sendable {
    private let configURL: URL
    private let appStorageURL: URL
    private let lock = NSLock()

    private var cachedConfigFingerprint: FileFingerprint?
    private var cachedThemeMode: AntigravityThemePreference = .unknown
    private var cachedStorageFingerprint: FileFingerprint?
    private var cachedSurfaceLuminance: Double?

    /// 按指定 `.gemini/antigravity` 数据目录构造（自动推导 `~/.gemini/config/config.json` 与 `Application Support/Antigravity/app_storage.json`）
    public convenience init(
        antigravityDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity"),
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        let configURL = antigravityDir
            .deletingLastPathComponent()
            .appendingPathComponent("config/config.json")
        let storageURL = homeDir
            .appendingPathComponent("Library/Application Support/Antigravity/app_storage.json")
        self.init(configURL: configURL, appStorageURL: storageURL)
    }

    public init(configURL: URL, appStorageURL: URL) {
        self.configURL = configURL
        self.appStorageURL = appStorageURL
    }

    /// 读取最新 Antigravity 主题快照；通过 (mtime, size) 缓存避免重复磁盘读取，缺失或损坏时静默回退
    public func readSnapshot() -> AntigravityThemeSnapshot {
        lock.lock()
        defer { lock.unlock() }

        let configFp = readFingerprint(for: configURL)
        if configFp != cachedConfigFingerprint {
            cachedConfigFingerprint = configFp
            if configFp.exists, let data = try? Data(contentsOf: configURL) {
                cachedThemeMode = Self.parseThemeMode(fromConfigData: data)
            } else {
                cachedThemeMode = .unknown
            }
        }

        let storageFp = readFingerprint(for: appStorageURL)
        if storageFp != cachedStorageFingerprint {
            cachedStorageFingerprint = storageFp
            if storageFp.exists, let data = try? Data(contentsOf: appStorageURL) {
                cachedSurfaceLuminance = Self.parseSurfaceLuminance(fromAppStorageData: data)
            } else {
                cachedSurfaceLuminance = nil
            }
        }

        return AntigravityThemeSnapshot(
            themeMode: cachedThemeMode,
            surfaceBackgroundLuminance: cachedSurfaceLuminance
        )
    }

    /// 从 config.json 原始数据提取 `userSettings.themeMode` 语义枚举
    public static func parseThemeMode(fromConfigData data: Data) -> AntigravityThemePreference {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settings = root["userSettings"] as? [String: Any],
              let rawMode = settings["themeMode"] as? String else {
            return .unknown
        }
        let normalized = rawMode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return .unknown }
        if normalized.contains("INHERIT") || normalized.contains("SYSTEM") || normalized.contains("AUTO") {
            return .inheritSystem
        }
        if normalized.contains("DARK") {
            return .dark
        }
        if normalized.contains("LIGHT") {
            return .light
        }
        return .unknown
    }

    /// 从 app_storage.json 提取 `hubSurfaceBackgroundColor` 十六进制色值并计算 BT.709 相对亮度
    public static func parseSurfaceLuminance(fromAppStorageData data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawHex = root["hubSurfaceBackgroundColor"] as? String else {
            return nil
        }
        return parseHexColorLuminance(rawHex)
    }

    private func readFingerprint(for url: URL) -> FileFingerprint {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return FileFingerprint(exists: false, modificationDate: nil, fileSize: nil)
        }
        let mtime = attrs[.modificationDate] as? Date
        let size = (attrs[.size] as? NSNumber)?.uint64Value
        return FileFingerprint(exists: true, modificationDate: mtime, fileSize: size)
    }

    private static func parseHexColorLuminance(_ rawHex: String) -> Double? {
        var hex = rawHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        if hex.count == 3 || hex.count == 4 {
            let expanded = hex.prefix(3).map { "\($0)\($0)" }.joined()
            return computeRgbHexLuminance(expanded)
        }
        if hex.count == 6 || hex.count == 8 {
            return computeRgbHexLuminance(String(hex.prefix(6)))
        }
        return nil
    }

    private static func computeRgbHexLuminance(_ sixCharHex: String) -> Double? {
        guard sixCharHex.count == 6, let rgb = UInt32(sixCharHex, radix: 16) else {
            return nil
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return BackdropContrastEvaluator.relativeLuminance(red: r, green: g, blue: b)
    }
}
