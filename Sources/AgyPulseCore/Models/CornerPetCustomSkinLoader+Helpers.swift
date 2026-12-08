import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CustomSkinIssueMessage: Error {
    let message: String
}

extension CornerPetCustomSkinLoader {
    static func prepareTargetSkinDirectory(_ targetDir: URL, rootDirectoryURL: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: rootDirectoryURL.path) {
            try fm.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: targetDir.path) {
            try fm.trashItem(at: targetDir, resultingItemURL: nil)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
    }

    static func writeQuickSkinFiles(
        request: CustomCornerPetQuickCreateRequest,
        targetDir: URL,
        bodyMetrics: CustomSkinImageMetrics
    ) throws -> CustomCornerPetEntry {
        let fm = FileManager.default
        let bodyDst = targetDir.appendingPathComponent("body.png", isDirectory: false)
        try writeNormalizedPNG(from: request.bodyImageSourceURL, to: bodyDst)

        var sideSpec: CornerPetSidePeekSpec?
        var trackedFiles: [URL] = [bodyDst]
        if let sideURL = request.sidePeekImageSourceURL {
            let sideDir = targetDir.appendingPathComponent("side-peek", isDirectory: true)
            try fm.createDirectory(at: sideDir, withIntermediateDirectories: true)
            let sideDst = sideDir.appendingPathComponent("body.png", isDirectory: false)
            try writeNormalizedPNG(from: sideURL, to: sideDst)
            sideSpec = makeDefaultSidePeekSpec(relativeImagePath: "side-peek/body.png")
            trackedFiles.append(sideDst)
        }

        let trimmedZh = request.displayNameZh.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEn = request.displayNameEn.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedZh = trimmedZh.isEmpty ? request.skinId : trimmedZh
        let resolvedEn = trimmedEn.isEmpty ? resolvedZh : trimmedEn
        let manifest = CustomCornerPetManifestFile(
            schemaVersion: 1,
            id: request.skinId,
            displayNameZh: resolvedZh,
            displayNameEn: resolvedEn,
            symbolName: request.symbolName ?? (request.eyeStyle == .feline ? "cat.fill" : "dog.fill"),
            eyeStyle: request.eyeStyle,
            liveEyesEnabled: false,
            bodyImage: "body.png",
            sidePeek: sideSpec
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let jsonURL = targetDir.appendingPathComponent("skin.json", isDirectory: false)
        try encoder.encode(manifest).write(to: jsonURL, options: [.atomic])
        trackedFiles.append(jsonURL)

        let spec = buildRigSpec(
            folderName: request.skinId,
            manifest: manifest,
            bodyMetrics: bodyMetrics,
            autoDetectedSidePeek: nil
        )
        let fingerprint = computeDirectoryFingerprint(dirURL: targetDir, fileURLs: trackedFiles)
        return CustomCornerPetEntry(spec: spec, directoryURL: targetDir, contentFingerprint: fingerprint)
    }

    static func loadSingleSkinDirectory(
        folderName: String,
        dirURL: URL
    ) -> Result<CustomCornerPetEntry?, CustomSkinIssueMessage> {
        let decoded: (manifest: CustomCornerPetManifestFile, configURL: URL?)
        switch decodeManifestOrZeroConfig(folderName: folderName, dirURL: dirURL) {
        case .success(let value):
            guard let value else { return .success(nil) }
            decoded = value
        case .failure(let issue):
            return .failure(issue)
        }

        let relBody = decoded.manifest.bodyImage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "body.png"
        guard let bodyURL = CornerPetCustomPaths.resolveSafeAssetURL(
            relativePath: relBody, skinDirectoryURL: dirURL, skinId: folderName
        ) else {
            return .failure(CustomSkinIssueMessage(message: L10n.tr("找不到主贴图 \(relBody)", en: "Missing \(relBody)")))
        }
        guard let bodyMetrics = inspectSafeImageMetrics(at: bodyURL) else {
            return .failure(CustomSkinIssueMessage(
                message: L10n.tr("主贴图 \(relBody) 无效或超过 12MB / 2048px 限制", en: "Invalid main image \(relBody)")
            ))
        }

        var trackedFiles: [URL] = [bodyURL]
        if let configURL = decoded.configURL { trackedFiles.append(configURL) }
        if let assetIssue = validateReferencedAssets(
            manifest: decoded.manifest, folderName: folderName, dirURL: dirURL, trackedFiles: &trackedFiles
        ) {
            return .failure(assetIssue)
        }

        let autoSidePeek = detectAutoSidePeek(
            manifest: decoded.manifest, folderName: folderName, dirURL: dirURL, trackedFiles: &trackedFiles
        )
        let spec = buildRigSpec(
            folderName: folderName,
            manifest: decoded.manifest,
            bodyMetrics: bodyMetrics,
            autoDetectedSidePeek: autoSidePeek
        )
        let fingerprint = computeDirectoryFingerprint(dirURL: dirURL, fileURLs: trackedFiles)
        return .success(CustomCornerPetEntry(spec: spec, directoryURL: dirURL, contentFingerprint: fingerprint))
    }

    private static func decodeManifestOrZeroConfig(
        folderName: String,
        dirURL: URL
    ) -> Result<(manifest: CustomCornerPetManifestFile, configURL: URL?)?, CustomSkinIssueMessage> {
        let fm = FileManager.default
        let skinJSON = dirURL.appendingPathComponent("skin.json", isDirectory: false)
        let manifestJSON = dirURL.appendingPathComponent("manifest.json", isDirectory: false)
        let configURL = fm.fileExists(atPath: skinJSON.path)
            ? skinJSON
            : (fm.fileExists(atPath: manifestJSON.path) ? manifestJSON : nil)

        if let configURL {
            do {
                let decoded = try JSONDecoder().decode(CustomCornerPetManifestFile.self, from: Data(contentsOf: configURL))
                return .success((decoded, configURL))
            } catch {
                return .failure(CustomSkinIssueMessage(
                    message: L10n.tr(
                        "\(configURL.lastPathComponent) 解析失败：\(error.localizedDescription)",
                        en: "Failed to parse \(configURL.lastPathComponent): \(error.localizedDescription)"
                    )
                ))
            }
        }
        let zeroConfigBody = dirURL.appendingPathComponent("body.png", isDirectory: false)
        guard fm.fileExists(atPath: zeroConfigBody.path) else {
            return .success(nil)
        }
        let fallbackManifest = CustomCornerPetManifestFile(
            schemaVersion: 1, id: folderName, displayNameZh: folderName,
            displayNameEn: folderName, liveEyesEnabled: false, bodyImage: "body.png"
        )
        return .success((fallbackManifest, nil))
    }

    private static func detectAutoSidePeek(
        manifest: CustomCornerPetManifestFile,
        folderName: String,
        dirURL: URL,
        trackedFiles: inout [URL]
    ) -> CornerPetSidePeekSpec? {
        guard manifest.sidePeek == nil,
              let sideURL = CornerPetCustomPaths.resolveSafeAssetURL(
                  relativePath: "side-peek/body.png", skinDirectoryURL: dirURL, skinId: folderName
              ),
              inspectSafeImageMetrics(at: sideURL) != nil else {
            return nil
        }
        trackedFiles.append(sideURL)
        return makeDefaultSidePeekSpec(relativeImagePath: "side-peek/body.png")
    }

    static func validateReferencedAssets(
        manifest: CustomCornerPetManifestFile,
        folderName: String,
        dirURL: URL,
        trackedFiles: inout [URL]
    ) -> CustomSkinIssueMessage? {
        var requiredRelPaths: [String] = []
        if let happy = manifest.happyOverlayImage { requiredRelPaths.append(happy) }
        if let sleep = manifest.sleepOverlayImage { requiredRelPaths.append(sleep) }
        if let rig = manifest.layeredRig {
            requiredRelPaths.append(contentsOf: [
                rig.baseHeadBodyImage, rig.earLeftImage, rig.earRightImage, rig.pawLeftImage, rig.pawRightImage,
            ])
        }
        if let side = manifest.sidePeek {
            requiredRelPaths.append(side.image)
            if let base = side.baseHeadBodyImage { requiredRelPaths.append(base) }
            if let upper = side.pawUpperImage { requiredRelPaths.append(upper) }
            if let lower = side.pawLowerImage { requiredRelPaths.append(lower) }
        }
        if let multi = manifest.multiState {
            requiredRelPaths.append(contentsOf: multi.frames.values.map(\.image))
        }

        for rel in requiredRelPaths where !rel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let resolved = CornerPetCustomPaths.resolveSafeAssetURL(
                relativePath: rel,
                skinDirectoryURL: dirURL,
                skinId: folderName
            ), inspectSafeImageMetrics(at: resolved) != nil else {
                return CustomSkinIssueMessage(
                    message: L10n.tr(
                        "引用的资源文件缺失或不可读：\(rel)",
                        en: "Referenced image missing or unreadable: \(rel)"
                    )
                )
            }
            trackedFiles.append(resolved)
        }
        return nil
    }

    static func buildRigSpec(
        folderName: String,
        manifest: CustomCornerPetManifestFile,
        bodyMetrics: CustomSkinImageMetrics,
        autoDetectedSidePeek: CornerPetSidePeekSpec?
    ) -> CornerPetRigSpec {
        let nameZh = manifest.displayNameZh?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameEn = manifest.displayNameEn?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedZh = (nameZh?.isEmpty == false ? nameZh! : folderName)
        let resolvedEn = (nameEn?.isEmpty == false ? nameEn! : resolvedZh)
        let resolvedBodyPath = manifest.bodyImage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "body.png"

        let aspect = Double(bodyMetrics.pixelWidth) / Double(max(1, bodyMetrics.pixelHeight))
        let defaultSize = resolveDefaultStageSize(aspect: aspect)
        let widthPt = manifest.baseWidthPt ?? defaultSize.width
        let heightPt = manifest.baseHeightPt ?? defaultSize.height
        let pawAnchorY = manifest.pawAnchorNormalizedY ?? bodyMetrics.bottomOpaqueNormalizedY
        let hasExplicitEyesOrRig = manifest.eyes != nil || manifest.layeredRig != nil
        let resolvedLiveEyes = manifest.liveEyesEnabled ?? hasExplicitEyesOrRig

        return CornerPetRigSpec(
            id: folderName,
            displayNameZh: resolvedZh,
            displayNameEn: resolvedEn,
            symbolName: manifest.symbolName,
            eyeStyle: manifest.eyeStyle ?? .canine,
            liveEyesEnabled: resolvedLiveEyes,
            isCustomSkin: true,
            bodyImage: resolvedBodyPath,
            happyOverlayImage: manifest.happyOverlayImage,
            sleepOverlayImage: manifest.sleepOverlayImage,
            baseWidthPt: widthPt,
            baseHeightPt: heightPt,
            pawAnchorNormalizedY: pawAnchorY,
            rightEdgeInsetPt: manifest.rightEdgeInsetPt ?? 28.0,
            eyes: manifest.eyes ?? fallbackTopEyesSpec,
            pettingZone: manifest.pettingZone ?? CornerPetNormalizedRect(minX: 0.25, minY: 0.06, maxX: 0.75, maxY: 0.34),
            avoidancePeekOffsetNormalizedY: manifest.avoidancePeekOffsetNormalizedY ?? 0.0,
            breathingPivotNormalizedY: manifest.breathingPivotNormalizedY ?? pawAnchorY,
            breathingAmplitude: manifest.breathingAmplitude ?? 0.015,
            multiState: manifest.multiState,
            layeredRig: manifest.layeredRig,
            sidePeek: manifest.sidePeek ?? autoDetectedSidePeek
        )
    }

    static func resolveDefaultStageSize(aspect: Double) -> (width: Double, height: Double) {
        let clampedAspect = min(max(aspect, 0.55), 2.2)
        if clampedAspect >= 1.25 {
            let width = 180.0
            let height = min(160.0, max(92.0, (width / clampedAspect).rounded()))
            return (width, height)
        }
        let height = 128.0
        let width = min(200.0, max(96.0, (height * clampedAspect).rounded()))
        return (width, height)
    }

    static func inspectSafeImageMetrics(at url: URL) -> CustomSkinImageMetrics? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let byteSize = (attrs[.size] as? NSNumber)?.intValue,
              byteSize > 0,
              byteSize <= CornerPetCustomPaths.maxImageFileBytes else {
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0,
              width <= CornerPetCustomPaths.maxImagePixelDimension,
              height <= CornerPetCustomPaths.maxImagePixelDimension,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let bottomY = estimateBottomOpaqueNormalizedY(cgImage: cgImage)
        return CustomSkinImageMetrics(pixelWidth: width, pixelHeight: height, bottomOpaqueNormalizedY: bottomY)
    }

    static func estimateBottomOpaqueNormalizedY(cgImage: CGImage) -> Double {
        let sampleW = min(max(cgImage.width, 1), 192)
        let sampleH = min(max(cgImage.height, 1), 192)
        var alphaBytes = [UInt8](repeating: 0, count: sampleW * sampleH)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &alphaBytes,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ) else {
            return 0.92
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var lastOpaqueRow: Int?
        for row in stride(from: sampleH - 1, through: 0, by: -1) {
            let offset = row * sampleW
            let rowHasOpaque = (0..<sampleW).contains { col in alphaBytes[offset + col] > 24 }
            if rowHasOpaque {
                lastOpaqueRow = row
                break
            }
        }
        guard let lastRow = lastOpaqueRow else { return 0.92 }
        let ratio = Double(lastRow + 1) / Double(sampleH)
        if ratio >= 0.985 {
            return 0.96
        }
        return min(max(ratio, 0.78), 0.97)
    }

    static func writeNormalizedPNG(from sourceURL: URL, to destinationURL: URL) throws {
        if sourceURL.pathExtension.lowercased() == "png" {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            return
        }
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let dest = CGImageDestinationCreateWithURL(
                  destinationURL as CFURL,
                  UTType.png.identifier as CFString,
                  1,
                  nil
              ) else {
            throw CustomCornerPetCatalogError.invalidImageFile(sourceURL.lastPathComponent)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw CustomCornerPetCatalogError.invalidImageFile(sourceURL.lastPathComponent)
        }
    }

    static func makeDefaultSidePeekSpec(relativeImagePath: String) -> CornerPetSidePeekSpec {
        CornerPetSidePeekSpec(
            image: relativeImagePath,
            baseWidthPt: 144,
            baseHeightPt: 144,
            wallAnchorNormalizedX: 0.9375,
            contentStartNormalizedX: 0.25,
            pawOverhangMaxNormalizedX: 0.9375,
            eyes: CornerPetSidePeekSpec.fallbackSideEyesSpec,
            liveEyesEnabled: false,
            headBaseTiltRadians: -0.58,
            pettingZone: CornerPetNormalizedRect(minX: 0.25, minY: 0.12, maxX: 0.85, maxY: 0.56)
        )
    }

    static func nextAvailableSkinId(base: String, existingIds: Set<String>) -> String {
        let sanitized = CornerPetCustomPaths.isValidSkinId(base) ? base : "custom-pet"
        if !existingIds.contains(sanitized) { return sanitized }
        for index in 2...999 {
            let candidate = "\(sanitized)-\(index)"
            if !existingIds.contains(candidate) {
                return candidate
            }
        }
        return "\(sanitized)-\(Int(Date().timeIntervalSince1970))"
    }

    static func computeDirectoryFingerprint(dirURL: URL, fileURLs: [URL]) -> String {
        let fm = FileManager.default
        let uniqueURLs = Array(Set(fileURLs.map(\.standardizedFileURL)))
            .sorted { $0.path < $1.path }
        let parts = uniqueURLs.map { url -> String in
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(url.lastPathComponent):\(size):\(Int64((mtime * 1000).rounded()))"
        }
        return "\(dirURL.lastPathComponent)#\(parts.joined(separator: "|"))"
    }

    static let fallbackTopEyesSpec = CornerPetEyesSpec(
        left: CornerPetEyeSpec(centerX: 0.43, centerY: 0.36, radiusX: 0.04, radiusY: 0.045),
        right: CornerPetEyeSpec(centerX: 0.57, centerY: 0.36, radiusX: 0.04, radiusY: 0.045),
        maxOffsetRatio: 0.22,
        pupilColorHex: "#14100E",
        irisRingColorHex: "#5A3214",
        highlightColorHex: "#FFFFFF",
        eyelidColorHex: "#E8C39E"
    )
}
