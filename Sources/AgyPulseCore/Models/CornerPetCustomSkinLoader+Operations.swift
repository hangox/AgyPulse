import CoreGraphics
import Foundation
import ImageIO

/// 窗口大宠物自定义皮肤目录扫描、快速导图入库与废纸篓安全移除
public enum CornerPetCustomSkinLoader {
    public static func ensureDirectoryAndGuideIfNeeded(
        rootDirectoryURL: URL = CornerPetCustomPaths.cornerPetsDirectoryURL(),
        guideFileURL: URL = CornerPetCustomPaths.guideFileURL()
    ) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: rootDirectoryURL.path) {
            try fm.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: guideFileURL.path) {
            try CornerPetCustomSkinTemplates.guideMarkdown.write(
                to: guideFileURL,
                atomically: true,
                encoding: .utf8
            )
        }
    }

    public static func scan(
        rootDirectoryURL: URL = CornerPetCustomPaths.cornerPetsDirectoryURL(),
        builtInIDs: Set<String> = Set(CornerPetRigManifest.bundled.pets.map(\.id))
    ) -> CustomCornerPetScanResult {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: rootDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CustomCornerPetScanResult(entries: [], issues: [])
        }

        var entries: [CustomCornerPetEntry] = []
        var issues: [CustomCornerPetLoadIssue] = []

        for dirURL in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let folderName = dirURL.lastPathComponent
            let values = try? dirURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true else { continue }
            if values?.isSymbolicLink == true {
                issues.append(CustomCornerPetLoadIssue(
                    folderName: folderName,
                    message: L10n.tr("不支持符号链接目录，已安全跳过", en: "Skipped symbolic link directory.")
                ))
                continue
            }
            guard CornerPetCustomPaths.isValidSkinId(folderName) else {
                issues.append(CustomCornerPetLoadIssue(
                    folderName: folderName,
                    message: L10n.tr(
                        "目录名仅允许字母、数字、'-' 与 '_'，已跳过",
                        en: "Folder name allows letters, digits, '-' and '_' only."
                    )
                ))
                continue
            }
            guard !builtInIDs.contains(folderName) else {
                issues.append(CustomCornerPetLoadIssue(
                    folderName: folderName,
                    message: L10n.tr("与官方内置角色 ID 重名，已跳过", en: "Conflicts with built-in pet ID.")
                ))
                continue
            }

            switch loadSingleSkinDirectory(folderName: folderName, dirURL: dirURL) {
            case .success(let entry):
                if let entry { entries.append(entry) }
            case .failure(let issueError):
                issues.append(CustomCornerPetLoadIssue(folderName: folderName, message: issueError.message))
            }
        }
        return CustomCornerPetScanResult(entries: entries, issues: issues)
    }

    /// 极简导图建宠：验证图片并拷贝进 ~/.config/agypulse/corner-pets/<skinId>/，自动写好精简 skin.json
    @discardableResult
    public static func createQuickSkin(
        _ request: CustomCornerPetQuickCreateRequest,
        rootDirectoryURL: URL = CornerPetCustomPaths.cornerPetsDirectoryURL(),
        builtInIDs: Set<String> = Set(CornerPetRigManifest.bundled.pets.map(\.id))
    ) throws -> CustomCornerPetEntry {
        let skinId = request.skinId
        guard CornerPetCustomPaths.isValidSkinId(skinId) else {
            throw CustomCornerPetCatalogError.invalidSkinId(skinId)
        }
        guard !builtInIDs.contains(skinId) else {
            throw CustomCornerPetCatalogError.conflictsWithBuiltIn(skinId)
        }
        guard let targetDir = CornerPetCustomPaths.skinDirectoryURL(for: skinId, rootDirectoryURL: rootDirectoryURL) else {
            throw CustomCornerPetCatalogError.directoryEscapeBlocked
        }
        guard let bodyMetrics = inspectSafeImageMetrics(at: request.bodyImageSourceURL) else {
            throw CustomCornerPetCatalogError.invalidImageFile(request.bodyImageSourceURL.lastPathComponent)
        }
        if let sideURL = request.sidePeekImageSourceURL, inspectSafeImageMetrics(at: sideURL) == nil {
            throw CustomCornerPetCatalogError.invalidImageFile(sideURL.lastPathComponent)
        }

        try prepareTargetSkinDirectory(targetDir, rootDirectoryURL: rootDirectoryURL)
        return try writeQuickSkinFiles(request: request, targetDir: targetDir, bodyMetrics: bodyMetrics)
    }

    /// 导出可直接对照编辑的示例模板目录（若已有同名则自动顺延后缀）
    public static func exportStarterTemplate(
        preferredId: String = "custom-pet-template",
        referenceBodyImageURL: URL?,
        rootDirectoryURL: URL = CornerPetCustomPaths.cornerPetsDirectoryURL(),
        guideFileURL: URL = CornerPetCustomPaths.guideFileURL()
    ) throws -> URL {
        try ensureDirectoryAndGuideIfNeeded(rootDirectoryURL: rootDirectoryURL, guideFileURL: guideFileURL)
        let existing = Set(scan(rootDirectoryURL: rootDirectoryURL).entries.map(\.spec.id))
        let resolvedId = nextAvailableSkinId(base: preferredId, existingIds: existing)
        guard let dirURL = CornerPetCustomPaths.skinDirectoryURL(
            for: resolvedId,
            rootDirectoryURL: rootDirectoryURL
        ) else {
            throw CustomCornerPetCatalogError.directoryEscapeBlocked
        }
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        if let refURL = referenceBodyImageURL, FileManager.default.fileExists(atPath: refURL.path) {
            let dst = dirURL.appendingPathComponent("body.png", isDirectory: false)
            if FileManager.default.fileExists(atPath: dst.path) {
                try FileManager.default.trashItem(at: dst, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: refURL, to: dst)
        }
        let templateJSON = """
        {
          "schemaVersion": 1,
          "displayNameZh": "我的自定义萌宠",
          "displayNameEn": "My Custom Pet",
          "symbolName": "pawprint.fill",
          "eyeStyle": "canine",
          "bodyImage": "body.png",
          "liveEyesEnabled": false
        }
        """
        try templateJSON.write(to: dirURL.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)
        return dirURL
    }

    /// 安全删除：仅允许通过系统废纸篓移除，严禁硬删
    public static func trashSkin(
        skinId: String,
        rootDirectoryURL: URL = CornerPetCustomPaths.cornerPetsDirectoryURL()
    ) throws {
        guard CornerPetCustomPaths.isValidSkinId(skinId) else {
            throw CustomCornerPetCatalogError.invalidSkinId(skinId)
        }
        guard let dirURL = CornerPetCustomPaths.skinDirectoryURL(
            for: skinId,
            rootDirectoryURL: rootDirectoryURL
        ) else {
            throw CustomCornerPetCatalogError.directoryEscapeBlocked
        }
        guard FileManager.default.fileExists(atPath: dirURL.path) else {
            throw CustomCornerPetCatalogError.skinNotFound(skinId)
        }
        try FileManager.default.trashItem(at: dirURL, resultingItemURL: nil)
    }

    /// 根据用户输入名称自动生成合法唯一的 skinId
    public static func slugifySkinId(from name: String, existingIds: Set<String>) -> String {
        let lower = name.lowercased()
        let allowed = lower.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                return Character(scalar)
            }
            if scalar == "-" || scalar == "_" || CharacterSet.whitespaces.contains(scalar) {
                return "-"
            }
            return "-"
        }
        let collapsed = String(allowed)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        let candidate = collapsed.isEmpty ? "custom-pet" : String(collapsed.prefix(48))
        return nextAvailableSkinId(base: candidate, existingIds: existingIds)
    }
}
