import CoreGraphics
import Foundation
import ImageIO

/// 窗口大宠物开放自定义皮肤目录路径与防穿越安全校验工具
public enum CornerPetCustomPaths {
    public static let maxImageFileBytes: Int = 12 * 1024 * 1024
    public static let maxImagePixelDimension: Int = 2048

    public static func cornerPetsDirectoryURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
            .appendingPathComponent("corner-pets", isDirectory: true)
    }

    public static func guideFileURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
            .appendingPathComponent("CORNER_PETS_GUIDE.md", isDirectory: false)
    }

    /// 严格白名单校验：仅允许字母或数字起始，后续允许字母/数字/`-`/`_`，最长 64 字符
    public static func isValidSkinId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        if id.contains("..") || id.contains("/") || id.contains("\\") {
            return false
        }
        return id.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil
    }

    /// 解析并二次校验皮肤目录必须严格落在 rootDirectoryURL 内部
    public static func skinDirectoryURL(
        for skinId: String,
        rootDirectoryURL: URL = cornerPetsDirectoryURL()
    ) -> URL? {
        guard isValidSkinId(skinId) else { return nil }
        let baseStd = rootDirectoryURL.resolvingSymlinksInPath().standardizedFileURL
        let targetStd = baseStd.appendingPathComponent(skinId, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let basePrefix = baseStd.path.hasSuffix("/") ? baseStd.path : baseStd.path + "/"
        guard targetStd.path.hasPrefix(basePrefix) else { return nil }
        return targetStd
    }

    /// 解析并校验自定义皮肤内部素材文件路径（禁止绝对路径、.. 与符号链接逃逸）
    public static func resolveSafeAssetURL(
        relativePath: String,
        skinDirectoryURL: URL,
        skinId: String
    ) -> URL? {
        var trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains(".."),
              !trimmed.contains("\\") else {
            return nil
        }
        if trimmed.hasPrefix("./") {
            trimmed = String(trimmed.dropFirst(2))
        }
        let idPrefix = "\(skinId)/"
        if trimmed.hasPrefix(idPrefix) {
            trimmed = String(trimmed.dropFirst(idPrefix.count))
        }
        guard !trimmed.isEmpty else { return nil }

        let baseResolved = skinDirectoryURL.resolvingSymlinksInPath().standardizedFileURL
        let candidate = skinDirectoryURL.appendingPathComponent(trimmed, isDirectory: false)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        let candidateResolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let basePrefix = baseResolved.path.hasSuffix("/") ? baseResolved.path : baseResolved.path + "/"
        guard candidateResolved.path.hasPrefix(basePrefix) else { return nil }
        return candidateResolved
    }
}

/// 已加载的单个自定义大宠物皮肤条目
public struct CustomCornerPetEntry: Equatable, Sendable {
    public let spec: CornerPetRigSpec
    public let directoryURL: URL
    public let contentFingerprint: String

    public init(spec: CornerPetRigSpec, directoryURL: URL, contentFingerprint: String) {
        self.spec = spec
        self.directoryURL = directoryURL
        self.contentFingerprint = contentFingerprint
    }
}

/// 单个自定义皮肤加载异常诊断（局部提示，绝不阻塞内置大宠物与其余正常皮肤）
public struct CustomCornerPetLoadIssue: Equatable, Sendable, Identifiable {
    public var id: String { "\(folderName):\(message)" }
    public let folderName: String
    public let message: String

    public init(folderName: String, message: String) {
        self.folderName = folderName
        self.message = message
    }
}

/// 自定义大宠物目录扫描结果
public struct CustomCornerPetScanResult: Equatable, Sendable {
    public let entries: [CustomCornerPetEntry]
    public let issues: [CustomCornerPetLoadIssue]

    public init(entries: [CustomCornerPetEntry], issues: [CustomCornerPetLoadIssue]) {
        self.entries = entries
        self.issues = issues
    }
}

/// 自定义皮肤目录操作错误
public enum CustomCornerPetCatalogError: LocalizedError, Sendable {
    case invalidSkinId(String)
    case conflictsWithBuiltIn(String)
    case directoryEscapeBlocked
    case skinNotFound(String)
    case invalidImageFile(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSkinId(let id):
            return L10n.tr(
                "皮肤 ID「\(id)」格式无效，仅允许字母、数字、连字符和下划线",
                en: "Invalid skin ID '\(id)'. Use letters, digits, '-' or '_' only."
            )
        case .conflictsWithBuiltIn(let id):
            return L10n.tr(
                "皮肤 ID「\(id)」与官方内置角色重名，请更换其它 ID",
                en: "Skin ID '\(id)' conflicts with a built-in pet."
            )
        case .directoryEscapeBlocked:
            return L10n.tr("目标路径超出皮肤配置目录，已安全拦截", en: "Blocked unsafe path outside corner-pets directory.")
        case .skinNotFound(let id):
            return L10n.tr("找不到皮肤「\(id)」", en: "Custom skin '\(id)' not found.")
        case .invalidImageFile(let path):
            return L10n.tr(
                "图片无法读取或超过 12MB / 2048px 限制：\(path)",
                en: "Unreadable image or exceeds 12MB / 2048px limit: \(path)"
            )
        }
    }
}

/// 极简自定义皮肤 manifest 结构（支持只写名称 + bodyImage，其余字段全部自动补全默认值）
public struct CustomCornerPetManifestFile: Codable, Equatable, Sendable {
    public var schemaVersion: Int?
    public var id: String?
    public var displayNameZh: String?
    public var displayNameEn: String?
    public var symbolName: String?
    public var eyeStyle: CornerPetEyeStyle?
    public var liveEyesEnabled: Bool?
    public var bodyImage: String?
    public var happyOverlayImage: String?
    public var sleepOverlayImage: String?
    public var baseWidthPt: Double?
    public var baseHeightPt: Double?
    public var pawAnchorNormalizedY: Double?
    public var rightEdgeInsetPt: Double?
    public var eyes: CornerPetEyesSpec?
    public var pettingZone: CornerPetNormalizedRect?
    public var avoidancePeekOffsetNormalizedY: Double?
    public var breathingPivotNormalizedY: Double?
    public var breathingAmplitude: Double?
    public var multiState: CornerPetMultiStateSpec?
    public var layeredRig: CornerPetLayeredRigSpec?
    public var sidePeek: CornerPetSidePeekSpec?

    public init(
        schemaVersion: Int? = 1,
        id: String? = nil,
        displayNameZh: String? = nil,
        displayNameEn: String? = nil,
        symbolName: String? = nil,
        eyeStyle: CornerPetEyeStyle? = nil,
        liveEyesEnabled: Bool? = nil,
        bodyImage: String? = nil,
        sidePeek: CornerPetSidePeekSpec? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.displayNameZh = displayNameZh
        self.displayNameEn = displayNameEn
        self.symbolName = symbolName
        self.eyeStyle = eyeStyle
        self.liveEyesEnabled = liveEyesEnabled
        self.bodyImage = bodyImage
        self.sidePeek = sidePeek
    }
}

/// 图像尺寸与贴墙基线探测结果
struct CustomSkinImageMetrics {
    let pixelWidth: Int
    let pixelHeight: Int
    let bottomOpaqueNormalizedY: Double
}

/// 快速导图建宠参数集合
public struct CustomCornerPetQuickCreateRequest: Sendable {
    public let skinId: String
    public let displayNameZh: String
    public let displayNameEn: String
    public let eyeStyle: CornerPetEyeStyle
    public let symbolName: String?
    public let bodyImageSourceURL: URL
    public let sidePeekImageSourceURL: URL?

    public init(
        skinId: String,
        displayNameZh: String,
        displayNameEn: String,
        eyeStyle: CornerPetEyeStyle,
        symbolName: String? = nil,
        bodyImageSourceURL: URL,
        sidePeekImageSourceURL: URL? = nil
    ) {
        self.skinId = skinId
        self.displayNameZh = displayNameZh
        self.displayNameEn = displayNameEn
        self.eyeStyle = eyeStyle
        self.symbolName = symbolName
        self.bodyImageSourceURL = bodyImageSourceURL
        self.sidePeekImageSourceURL = sidePeekImageSourceURL
    }
}
