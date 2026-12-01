import Foundation

/// 开放式自定义宠物目录路径与严格白名单防穿越校验工具
public enum ComposerStatusBarPetPaths {
    public static func petsDirectoryURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
            .appendingPathComponent("pets", isDirectory: true)
    }

    public static func guideFileURL(
        homeDir: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
            .appendingPathComponent("PETS_GUIDE.md")
    }

    /// 严格白名单字符校验：仅允许字母 / 数字起始，后续允许字母 / 数字 / `-` / `_`，最长 64 字符，杜绝路径穿越
    public static func isValidPetId(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        if id.contains("..") || id.contains("/") || id.contains("\\") {
            return false
        }
        return id.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil
    }

    /// 解析受控宠物目录 URL，并二次校验解析后绝对路径严格落在 baseDir 内部
    public static func petDirectoryURL(
        for petId: String,
        petsDirectoryURL: URL = petsDirectoryURL()
    ) -> URL? {
        guard isValidPetId(petId) else { return nil }
        let baseStd = petsDirectoryURL.standardizedFileURL
        let targetStd = baseStd.appendingPathComponent(petId, isDirectory: true).standardizedFileURL
        let basePrefix = baseStd.path.hasSuffix("/") ? baseStd.path : baseStd.path + "/"
        guard targetStd.path.hasPrefix(basePrefix) else { return nil }
        return targetStd
    }

    public static func petConfigFileURL(
        for petId: String,
        petsDirectoryURL: URL = petsDirectoryURL()
    ) -> URL? {
        guard let dir = petDirectoryURL(for: petId, petsDirectoryURL: petsDirectoryURL) else {
            return nil
        }
        return dir.appendingPathComponent("pet.json")
    }
}

/// 单个自定义宠物加载异常记录（损坏单个 JSON 仅局部提示，绝不阻塞其余宠物与内置宠）
public struct CustomPetLoadIssue: Equatable, Sendable {
    public let folderName: String
    public let message: String

    public init(folderName: String, message: String) {
        self.folderName = folderName
        self.message = message
    }
}

public struct CustomPetCatalogScanResult: Equatable, Sendable {
    public let pets: [CustomPetDefinition]
    public let issues: [CustomPetLoadIssue]

    public init(pets: [CustomPetDefinition], issues: [CustomPetLoadIssue]) {
        self.pets = pets
        self.issues = issues
    }
}

public enum CustomPetCatalogError: LocalizedError, Sendable {
    case invalidPetId(String)
    case directoryEscapeBlocked
    case petNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPetId(let id):
            return L10n.tr(
                "宠物 ID「\(id)」格式无效，仅允许字母、数字、下划线和连字符",
                en: "Invalid pet id '\(id)'. Use letters, digits, '_' or '-' only."
            )
        case .directoryEscapeBlocked:
            return L10n.tr("目标路径超出宠物配置目录，已安全拦截", en: "Blocked unsafe path outside pets directory.")
        case .petNotFound(let id):
            return L10n.tr("找不到要移除的宠物「\(id)」", en: "Custom pet '\(id)' not found.")
        }
    }
}

/// 自定义宠物目录纯读写加载器（严格白名单校验 + 废纸篓安全移除）
public enum CustomPetDirectoryLoader {
    public static func ensureDirectoryAndGuideIfNeeded(
        petsDirectoryURL: URL = ComposerStatusBarPetPaths.petsDirectoryURL(),
        guideFileURL: URL = ComposerStatusBarPetPaths.guideFileURL()
    ) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: petsDirectoryURL.path) {
            try fm.createDirectory(at: petsDirectoryURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: guideFileURL.path) {
            try ComposerStatusBarPetTemplates.guideMarkdown.write(to: guideFileURL, atomically: true, encoding: .utf8)
        }
    }

    public static func scan(
        petsDirectoryURL: URL = ComposerStatusBarPetPaths.petsDirectoryURL()
    ) -> CustomPetCatalogScanResult {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: petsDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CustomPetCatalogScanResult(pets: [], issues: [])
        }

        let decoder = JSONDecoder()
        var pets: [CustomPetDefinition] = []
        var issues: [CustomPetLoadIssue] = []

        for dirURL in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let folderName = dirURL.lastPathComponent
            let isDir = (try? dirURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            guard ComposerStatusBarPetPaths.isValidPetId(folderName) else {
                issues.append(CustomPetLoadIssue(
                    folderName: folderName,
                    message: L10n.tr("目录名包含非法字符，已跳过", en: "Skipped folder with invalid name.")
                ))
                continue
            }
            let jsonURL = dirURL.appendingPathComponent("pet.json")
            guard fm.fileExists(atPath: jsonURL.path) else { continue }
            do {
                let data = try Data(contentsOf: jsonURL)
                var decoded = try decoder.decode(CustomPetDefinition.self, from: data)
                decoded.id = folderName
                if decoded.appearance.mode == .pixelMatrix && !decoded.appearance.pixelMatrix.isValid {
                    issues.append(CustomPetLoadIssue(
                        folderName: folderName,
                        message: L10n.tr("像素点阵行列不一致或超出 8×8～32×24", en: "Invalid pixelMatrix dimensions.")
                    ))
                    continue
                }
                pets.append(decoded)
            } catch {
                issues.append(CustomPetLoadIssue(folderName: folderName, message: error.localizedDescription))
            }
        }
        return CustomPetCatalogScanResult(pets: pets, issues: issues)
    }

    public static func save(
        _ pet: CustomPetDefinition,
        toPetsDirectory petsDirectoryURL: URL = ComposerStatusBarPetPaths.petsDirectoryURL()
    ) throws {
        guard ComposerStatusBarPetPaths.isValidPetId(pet.id) else {
            throw CustomPetCatalogError.invalidPetId(pet.id)
        }
        guard let dirURL = ComposerStatusBarPetPaths.petDirectoryURL(
            for: pet.id, petsDirectoryURL: petsDirectoryURL
        ),
              let jsonURL = ComposerStatusBarPetPaths.petConfigFileURL(
                  for: pet.id, petsDirectoryURL: petsDirectoryURL
              ) else {
            throw CustomPetCatalogError.directoryEscapeBlocked
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: dirURL.path) {
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pet)
        try data.write(to: jsonURL, options: [.atomic])
    }

    /// 安全删除：仅允许通过系统废纸篓移除，严禁永久硬删
    public static func delete(
        petId: String,
        inPetsDirectory petsDirectoryURL: URL = ComposerStatusBarPetPaths.petsDirectoryURL()
    ) throws {
        guard ComposerStatusBarPetPaths.isValidPetId(petId) else {
            throw CustomPetCatalogError.invalidPetId(petId)
        }
        guard let dirURL = ComposerStatusBarPetPaths.petDirectoryURL(
            for: petId, petsDirectoryURL: petsDirectoryURL
        ) else {
            throw CustomPetCatalogError.directoryEscapeBlocked
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: dirURL.path) else {
            throw CustomPetCatalogError.petNotFound(petId)
        }
        try fm.trashItem(at: dirURL, resultingItemURL: nil)
    }
}
