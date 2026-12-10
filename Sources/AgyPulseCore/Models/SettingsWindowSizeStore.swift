import CoreGraphics
import Foundation

/// 设置窗口逻辑尺寸值对象（以内容区域 pt 为单位，避免包含系统标题栏高度差异）
public struct SettingsWindowSize: Equatable, Codable, Sendable {
    public var width: Double
    public var height: Double

    /// 设置窗口默认、最小、最大内容尺寸（全仓单一真源）
    public static let defaultSize = SettingsWindowSize(width: 700, height: 560)
    public static let minSize = SettingsWindowSize(width: 640, height: 480)
    public static let maxSize = SettingsWindowSize(width: 1600, height: 1200)
    /// 按屏幕可见区域收缩上限时保留的安全边距（pt）
    public static let screenMarginPt: Double = 24

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public init(cgSize: CGSize) {
        self.width = Double(cgSize.width)
        self.height = Double(cgSize.height)
    }

    /// 转为 AppKit / CoreGraphics 使用的 CGSize
    public var cgSize: CGSize {
        CGSize(width: width, height: height)
    }

    /// 将任意输入尺寸钳位至合法范围，并按当前屏幕可见区（若提供）安全收缩上限后取整防抖
    public static func clamp(
        _ size: SettingsWindowSize,
        visibleFrameSize: CGSize? = nil
    ) -> SettingsWindowSize {
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return clamp(defaultSize, visibleFrameSize: visibleFrameSize)
        }

        var effectiveMaxWidth = maxSize.width
        var effectiveMaxHeight = maxSize.height
        if let visibleFrameSize,
           visibleFrameSize.width.isFinite, visibleFrameSize.height.isFinite,
           visibleFrameSize.width > 0, visibleFrameSize.height > 0 {
            let safeW = max(minSize.width, Double(visibleFrameSize.width) - screenMarginPt)
            let safeH = max(minSize.height, Double(visibleFrameSize.height) - screenMarginPt)
            effectiveMaxWidth = min(effectiveMaxWidth, safeW)
            effectiveMaxHeight = min(effectiveMaxHeight, safeH)
        }

        let clampedW = min(max(size.width, minSize.width), effectiveMaxWidth).rounded()
        let clampedH = min(max(size.height, minSize.height), effectiveMaxHeight).rounded()
        return SettingsWindowSize(width: clampedW, height: clampedH)
    }
}

/// 设置窗口尺寸持久化仓库（负责保存与恢复用户上次拖拽调整的设置页宽高）
public final class SettingsWindowSizeStore: Sendable {
    public static let defaultStorageKey = "agypulse.settings.windowSize.v1"

    /// UserDefaults 本身支持跨线程安全读写，允许单测注入独立 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    public let storageKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = SettingsWindowSizeStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取上次保存的原始尺寸（未记录或解码失败返回 nil）
    public func load() -> SettingsWindowSize? {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(SettingsWindowSize.self, from: data),
              decoded.width.isFinite, decoded.height.isFinite,
              decoded.width > 0, decoded.height > 0 else {
            return nil
        }
        return decoded
    }

    /// 结合当前屏幕可见区域解析初始窗口内容尺寸（未保存过时回退默认 700×560）
    public func resolvedInitialSize(visibleFrameSize: CGSize? = nil) -> SettingsWindowSize {
        let base = load() ?? .defaultSize
        return SettingsWindowSize.clamp(base, visibleFrameSize: visibleFrameSize)
    }

    /// 持久化用户调整后的窗口内容尺寸（先做标准钳位与取整）
    public func save(_ size: SettingsWindowSize) {
        let clamped = SettingsWindowSize.clamp(size)
        guard let data = try? JSONEncoder().encode(clamped) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    /// 清除保存的窗口尺寸（恢复默认）
    public func reset() {
        userDefaults.removeObject(forKey: storageKey)
    }
}
