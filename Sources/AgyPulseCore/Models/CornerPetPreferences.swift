import Foundation

/// 窗口右上角 2.5D 交互萌宠的独立持久化偏好设置
public struct CornerPetPreferences: Codable, Equatable, Sendable {
    public static let minScale: Double = 0.60
    public static let maxScale: Double = 1.60
    public static let defaultScale: Double = 1.00
    public static let scalePresets: [Double] = [0.75, 1.00, 1.25, 1.50]
    public static let minSideEdgeNormalizedY: Double = 0.14
    public static let maxSideEdgeNormalizedY: Double = 0.85
    public static let defaultSideEdgeNormalizedY: Double = CornerPetEdgeCalibration.goldenDefault.sideDefaultNormalizedY

    public var isEnabled: Bool
    public var selectedPet: CornerPetKind
    public var sizePreset: CornerPetSizePreset
    public var scale: Double
    public var avoidWindowCornerControls: Bool
    public var eyeTrackingEnabled: Bool
    public var typingReactionEnabled: Bool
    public var dockPosition: CornerPetDockPosition
    public var autoFallbackEdge: CornerPetAutoFallbackEdge
    public var sideEdgeNormalizedY: Double
    public var leftEdgeNormalizedY: Double
    public var rightEdgeNormalizedY: Double

    public static let defaultPreferences = CornerPetPreferences()

    /// 夹紧后的有效连续缩放倍率（60% ~ 160%）
    public var effectiveScale: Double {
        Self.clampScale(scale)
    }

    /// 夹紧后的有效侧边垂直锚点比例（14% ~ 85%）
    public var effectiveSideEdgeNormalizedY: Double {
        Self.clampSideEdgeNormalizedY(sideEdgeNormalizedY)
    }

    /// 读取指定左右侧边各自记忆的垂直锚点比例
    public func effectiveNormalizedY(for edge: CornerPetResolvedDockEdge) -> Double {
        switch edge {
        case .leftEdge:
            return Self.clampSideEdgeNormalizedY(leftEdgeNormalizedY)
        case .rightEdge:
            return Self.clampSideEdgeNormalizedY(rightEdgeNormalizedY)
        case .topRight, .bottomLeft:
            return effectiveSideEdgeNormalizedY
        }
    }

    /// 写入指定侧边的垂直停靠比例并同步兼容旧字段
    public mutating func setNormalizedY(_ value: Double, for edge: CornerPetResolvedDockEdge) {
        let clamped = Self.clampSideEdgeNormalizedY(value)
        switch edge {
        case .leftEdge:
            leftEdgeNormalizedY = clamped
            sideEdgeNormalizedY = clamped
        case .rightEdge:
            rightEdgeNormalizedY = clamped
            sideEdgeNormalizedY = clamped
        case .topRight, .bottomLeft:
            sideEdgeNormalizedY = clamped
        }
    }

    /// 将连续缩放倍率夹紧到合法区间并过滤非有限浮点值
    public static func clampScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultScale }
        return min(max(value, minScale), maxScale)
    }

    /// 将侧边垂直停靠比例夹紧到安全区间并过滤非有限浮点值
    public static func clampSideEdgeNormalizedY(_ value: Double) -> Double {
        guard value.isFinite else { return defaultSideEdgeNormalizedY }
        return min(max(value, minSideEdgeNormalizedY), maxSideEdgeNormalizedY)
    }

    /// 将连续缩放倍率格式化为百分比文本
    public static func formatScalePercent(_ scale: Double) -> String {
        "\(Int((clampScale(scale) * 100).rounded()))%"
    }

    public init(
        isEnabled: Bool = true,
        selectedPet: CornerPetKind = .goldenCat,
        sizePreset: CornerPetSizePreset = .standard,
        scale: Double? = nil,
        avoidWindowCornerControls: Bool = false,
        eyeTrackingEnabled: Bool = true,
        typingReactionEnabled: Bool = true,
        dockPosition: CornerPetDockPosition = .auto,
        autoFallbackEdge: CornerPetAutoFallbackEdge = .bottomLeft,
        sideEdgeNormalizedY: Double = defaultSideEdgeNormalizedY,
        leftEdgeNormalizedY: Double? = nil,
        rightEdgeNormalizedY: Double? = nil
    ) {
        self.isEnabled = isEnabled
        self.selectedPet = selectedPet
        self.sizePreset = sizePreset
        self.scale = Self.clampScale(scale ?? sizePreset.scaleFactor)
        self.avoidWindowCornerControls = avoidWindowCornerControls
        self.eyeTrackingEnabled = eyeTrackingEnabled
        self.typingReactionEnabled = typingReactionEnabled
        self.dockPosition = dockPosition
        self.autoFallbackEdge = autoFallbackEdge
        let clampedSideY = Self.clampSideEdgeNormalizedY(sideEdgeNormalizedY)
        self.sideEdgeNormalizedY = clampedSideY
        self.leftEdgeNormalizedY = Self.clampSideEdgeNormalizedY(leftEdgeNormalizedY ?? clampedSideY)
        self.rightEdgeNormalizedY = Self.clampSideEdgeNormalizedY(rightEdgeNormalizedY ?? clampedSideY)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let selectedPet = try container.decodeIfPresent(CornerPetKind.self, forKey: .selectedPet) ?? .goldenCat
        let sizePreset = try container.decodeIfPresent(CornerPetSizePreset.self, forKey: .sizePreset) ?? .standard
        let decodedScale = try container.decodeIfPresent(Double.self, forKey: .scale)
        let avoidControls = try container.decodeIfPresent(Bool.self, forKey: .avoidWindowCornerControls) ?? false
        let eyeTracking = try container.decodeIfPresent(Bool.self, forKey: .eyeTrackingEnabled) ?? true
        let typingReaction = try container.decodeIfPresent(Bool.self, forKey: .typingReactionEnabled) ?? true
        let dockPosition = try container.decodeIfPresent(CornerPetDockPosition.self, forKey: .dockPosition) ?? .auto
        let autoFallback = try container.decodeIfPresent(
            CornerPetAutoFallbackEdge.self,
            forKey: .autoFallbackEdge
        ) ?? .bottomLeft
        let sideY = try container.decodeIfPresent(Double.self, forKey: .sideEdgeNormalizedY)
            ?? Self.defaultSideEdgeNormalizedY
        let leftY = try container.decodeIfPresent(Double.self, forKey: .leftEdgeNormalizedY)
        let rightY = try container.decodeIfPresent(Double.self, forKey: .rightEdgeNormalizedY)
        self.init(
            isEnabled: isEnabled,
            selectedPet: selectedPet,
            sizePreset: sizePreset,
            scale: decodedScale ?? sizePreset.scaleFactor,
            avoidWindowCornerControls: avoidControls,
            eyeTrackingEnabled: eyeTracking,
            typingReactionEnabled: typingReaction,
            dockPosition: dockPosition,
            autoFallbackEdge: autoFallback,
            sideEdgeNormalizedY: sideY,
            leftEdgeNormalizedY: leftY,
            rightEdgeNormalizedY: rightY
        )
    }
}

/// 窗口右上角萌宠独立持久化仓库（使用独立 `cornerPet.` 键前缀，与水滴/状态条彻底隔离）
public final class CornerPetPreferencesStore: Sendable {
    public static let keyPrefix = "cornerPet."
    public static let isEnabledKey = "\(keyPrefix)isEnabled"
    public static let selectedPetKey = "\(keyPrefix)selectedPet"
    public static let sizePresetKey = "\(keyPrefix)sizePreset"
    public static let scaleKey = "\(keyPrefix)scale"
    public static let avoidWindowCornerControlsKey = "\(keyPrefix)avoidWindowCornerControls"
    public static let eyeTrackingEnabledKey = "\(keyPrefix)eyeTrackingEnabled"
    public static let typingReactionEnabledKey = "\(keyPrefix)typingReactionEnabled"
    public static let dockPositionKey = "\(keyPrefix)dockPosition"
    public static let autoFallbackEdgeKey = "\(keyPrefix)autoFallbackEdge"
    public static let sideEdgeNormalizedYKey = "\(keyPrefix)sideEdgeNormalizedY"
    public static let leftEdgeNormalizedYKey = "\(keyPrefix)leftEdgeNormalizedY"
    public static let rightEdgeNormalizedYKey = "\(keyPrefix)rightEdgeNormalizedY"

    /// UserDefaults 支持并发读取，允许单元测试注入隔离 suite
    nonisolated(unsafe) private let userDefaults: UserDefaults
    private let keyPrefixOverride: String

    public init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = CornerPetPreferencesStore.keyPrefix
    ) {
        self.userDefaults = userDefaults
        self.keyPrefixOverride = keyPrefix
    }

    /// 读取持久化偏好；未设置的字段使用默认值，旧版仅存 `sideEdgeNormalizedY` 时自动同步作为左右初始值
    public func load() -> CornerPetPreferences {
        let defaults = CornerPetPreferences.defaultPreferences
        let enabled = readBool(suffix: "isEnabled", fallback: defaults.isEnabled)
        let selectedPet = userDefaults.string(forKey: storageKey("selectedPet"))
            .flatMap(CornerPetKind.init(rawValue:)) ?? defaults.selectedPet
        let sizePreset = userDefaults.string(forKey: storageKey("sizePreset"))
            .flatMap(CornerPetSizePreset.init(rawValue:)) ?? defaults.sizePreset
        let scale = readDouble(suffix: "scale", clamp: CornerPetPreferences.clampScale, fallback: sizePreset.scaleFactor)
        let avoidControls = readBool(suffix: "avoidWindowCornerControls", fallback: defaults.avoidWindowCornerControls)
        let eyeTracking = readBool(suffix: "eyeTrackingEnabled", fallback: defaults.eyeTrackingEnabled)
        let typingReaction = readBool(suffix: "typingReactionEnabled", fallback: defaults.typingReactionEnabled)
        let dockPosition = userDefaults.string(forKey: storageKey("dockPosition"))
            .flatMap(CornerPetDockPosition.init(rawValue:)) ?? defaults.dockPosition
        let autoFallback = userDefaults.string(forKey: storageKey("autoFallbackEdge"))
            .flatMap(CornerPetAutoFallbackEdge.init(rawValue:)) ?? defaults.autoFallbackEdge
        let sideY = readDouble(
            suffix: "sideEdgeNormalizedY",
            clamp: CornerPetPreferences.clampSideEdgeNormalizedY,
            fallback: defaults.sideEdgeNormalizedY
        )
        let leftY = readDouble(
            suffix: "leftEdgeNormalizedY",
            clamp: CornerPetPreferences.clampSideEdgeNormalizedY,
            fallback: sideY
        )
        let rightY = readDouble(
            suffix: "rightEdgeNormalizedY",
            clamp: CornerPetPreferences.clampSideEdgeNormalizedY,
            fallback: sideY
        )

        return CornerPetPreferences(
            isEnabled: enabled,
            selectedPet: selectedPet,
            sizePreset: sizePreset,
            scale: scale,
            avoidWindowCornerControls: avoidControls,
            eyeTrackingEnabled: eyeTracking,
            typingReactionEnabled: typingReaction,
            dockPosition: dockPosition,
            autoFallbackEdge: autoFallback,
            sideEdgeNormalizedY: sideY,
            leftEdgeNormalizedY: leftY,
            rightEdgeNormalizedY: rightY
        )
    }

    /// 持久化保存全部萌宠偏好字段
    public func save(_ preferences: CornerPetPreferences) {
        userDefaults.set(preferences.isEnabled, forKey: storageKey("isEnabled"))
        userDefaults.set(preferences.selectedPet.rawValue, forKey: storageKey("selectedPet"))
        userDefaults.set(preferences.sizePreset.rawValue, forKey: storageKey("sizePreset"))
        userDefaults.set(preferences.effectiveScale, forKey: storageKey("scale"))
        userDefaults.set(preferences.avoidWindowCornerControls, forKey: storageKey("avoidWindowCornerControls"))
        userDefaults.set(preferences.eyeTrackingEnabled, forKey: storageKey("eyeTrackingEnabled"))
        userDefaults.set(preferences.typingReactionEnabled, forKey: storageKey("typingReactionEnabled"))
        userDefaults.set(preferences.dockPosition.rawValue, forKey: storageKey("dockPosition"))
        userDefaults.set(preferences.autoFallbackEdge.rawValue, forKey: storageKey("autoFallbackEdge"))
        userDefaults.set(preferences.effectiveSideEdgeNormalizedY, forKey: storageKey("sideEdgeNormalizedY"))
        userDefaults.set(preferences.effectiveNormalizedY(for: .leftEdge), forKey: storageKey("leftEdgeNormalizedY"))
        userDefaults.set(preferences.effectiveNormalizedY(for: .rightEdge), forKey: storageKey("rightEdgeNormalizedY"))
    }

    /// 恢复为默认配置并立即持久化
    @discardableResult
    public func resetToDefault() -> CornerPetPreferences {
        let fallback = CornerPetPreferences.defaultPreferences
        save(fallback)
        return fallback
    }

    private func storageKey(_ suffix: String) -> String {
        "\(keyPrefixOverride)\(suffix)"
    }

    private func readBool(suffix: String, fallback: Bool) -> Bool {
        let key = storageKey(suffix)
        guard userDefaults.object(forKey: key) != nil else {
            return fallback
        }
        return userDefaults.bool(forKey: key)
    }

    private func readDouble(suffix: String, clamp: (Double) -> Double, fallback: Double) -> Double {
        let key = storageKey(suffix)
        guard userDefaults.object(forKey: key) != nil else {
            return clamp(fallback)
        }
        return clamp(userDefaults.double(forKey: key))
    }
}
