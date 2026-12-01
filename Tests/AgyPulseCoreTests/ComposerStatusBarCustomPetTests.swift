import Foundation
import XCTest
@testable import AgyPulseCore

/// 第一期开放式自定义宠物协议、安全路径防穿越、废纸篓删除与偏好设置兼容单测
final class ComposerStatusBarCustomPetTests: XCTestCase {
    func testPetIdAllowlistAndDirectoryTraversalProtection() {
        XCTAssertTrue(ComposerStatusBarPetPaths.isValidPetId("cyber_cat"))
        XCTAssertTrue(ComposerStatusBarPetPaths.isValidPetId("fox-01"))
        XCTAssertTrue(ComposerStatusBarPetPaths.isValidPetId("A"))

        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId(""))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId("../evil"))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId("foo/bar"))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId("foo\\bar"))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId(".hidden"))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId("中文宠物"))
        XCTAssertFalse(ComposerStatusBarPetPaths.isValidPetId(String(repeating: "a", count: 65)))

        let tempBase = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agypulse-path-test")
        XCTAssertNil(ComposerStatusBarPetPaths.petConfigFileURL(for: "../escape", petsDirectoryURL: tempBase))
        let validURL = ComposerStatusBarPetPaths.petConfigFileURL(for: "cyber_cat", petsDirectoryURL: tempBase)
        XCTAssertEqual(validURL?.lastPathComponent, "pet.json")
        XCTAssertTrue(validURL?.path.hasPrefix(tempBase.standardizedFileURL.path) ?? false)
    }

    func testSpeciesFallbackAndThreeAppearanceModesRoundTrip() throws {
        // 未知 species（预留丧尸/僵尸等非猫狗角色）安全回退 .custom，大写 CAT 归一化为 .cat
        let customSpeciesJSON = Data("{\"id\":\"jiangshi_01\",\"name\":\"小僵尸\",\"species\":\"jiangshi\"}".utf8)
        let decodedUnknown = try JSONDecoder().decode(CustomPetDefinition.self, from: customSpeciesJSON)
        XCTAssertEqual(decodedUnknown.species, .custom)

        let upperSpeciesJSON = Data("{\"id\":\"cat_upper\",\"name\":\"大猫\",\"species\":\"CAT\"}".utf8)
        let decodedCat = try JSONDecoder().decode(CustomPetDefinition.self, from: upperSpeciesJSON)
        XCTAssertEqual(decodedCat.species, .cat)

        // 3 种外观模式编解码往返 + 像素矩阵尺寸校验
        let validRows = Array(repeating: "..XXXX..", count: 8)
        let validPixel = CustomPetPixelMatrixSpec(palette: ["X": "#7C3AED"], frames: [validRows])
        XCTAssertTrue(validPixel.isValid)

        let tooSmallPixel = CustomPetPixelMatrixSpec(palette: ["X": "#000000"], frames: [["XX", "XX"]])
        XCTAssertFalse(tooSmallPixel.isValid)

        let jaggedPixel = CustomPetPixelMatrixSpec(
            palette: ["X": "#000000"],
            frames: [[
                "XXXXXXXX", "XXXXXXX", "XXXXXXXX", "XXXXXXXX",
                "XXXXXXXX", "XXXXXXXX", "XXXXXXXX", "XXXXXXXX"
            ]]
        )
        XCTAssertFalse(jaggedPixel.isValid)

        for mode in CustomPetAppearanceMode.allCases {
            let def = CustomPetDefinition(
                id: "mode_\(mode.rawValue)",
                name: "Test \(mode.rawValue)",
                species: .custom,
                appearance: CustomPetAppearanceSpec(mode: mode, emoji: "🦊", pixelMatrix: validPixel),
                treat: CustomPetTreatSpec(kind: .emoji, label: "电池", emoji: "🔋"),
                speech: CustomPetSpeechSpec(completedLight: ["轻完成！"], completedHeavy: ["大功告成！"])
            )
            let data = try JSONEncoder().encode(def)
            let decoded = try JSONDecoder().decode(CustomPetDefinition.self, from: data)
            XCTAssertEqual(decoded.appearance.mode, mode)
            XCTAssertEqual(decoded.pickSpeech(for: .completedLight), "轻完成！")
            XCTAssertEqual(decoded.pickSpeech(for: .completedHeavy), "大功告成！")
        }
    }

    func testDirectoryLoaderIsolatesCorruptJSONSavesAndTrashesSafely() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("agypulse-pets-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let goodPet = CustomPetDefinition(
            id: "good_fox",
            name: "小狐狸",
            species: .custom,
            appearance: CustomPetAppearanceSpec(mode: .emoji, emoji: "🦊")
        )
        try CustomPetDirectoryLoader.save(goodPet, toPetsDirectory: tempRoot)

        // 写入损坏 JSON 与尺寸非法像素宠物，确保不会拖垮合法宠物加载
        let badDir = tempRoot.appendingPathComponent("broken_pet", isDirectory: true)
        try fm.createDirectory(at: badDir, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: badDir.appendingPathComponent("pet.json"))

        let badPixelDir = tempRoot.appendingPathComponent("bad_pixel", isDirectory: true)
        try fm.createDirectory(at: badPixelDir, withIntermediateDirectories: true)
        let badPixelPet = CustomPetDefinition(
            id: "bad_pixel",
            name: "坏点阵",
            appearance: CustomPetAppearanceSpec(
                mode: .pixelMatrix,
                pixelMatrix: CustomPetPixelMatrixSpec(palette: [:], frames: [[".."]])
            )
        )
        try JSONEncoder().encode(badPixelPet).write(to: badPixelDir.appendingPathComponent("pet.json"))

        let scanResult = CustomPetDirectoryLoader.scan(petsDirectoryURL: tempRoot)
        XCTAssertEqual(scanResult.pets.map(\.id), ["good_fox"])
        XCTAssertEqual(scanResult.issues.count, 2)

        // 通过废纸篓安全移除 good_fox
        try CustomPetDirectoryLoader.delete(petId: "good_fox", inPetsDirectory: tempRoot)
        XCTAssertFalse(fm.fileExists(atPath: tempRoot.appendingPathComponent("good_fox").path))

        // 删除后在废纸篓中仍可确认该行为走的是 trashItem 语义，并顺便再次扫描确认已从目录移除
        let afterDelete = CustomPetDirectoryLoader.scan(petsDirectoryURL: tempRoot)
        XCTAssertTrue(afterDelete.pets.isEmpty)
    }

    func testDropletPreferencesBackwardCompatibilityAndShowDropletPreservation() throws {
        // 1. 缺失新字段的旧版 JSON 解码，必须完整保留原有 showDroplet 并回退默认新值
        let legacyJSON = Data("{\"showDroplet\":false,\"statusBarPetCompanion\":\"shiba\"}".utf8)
        let decodedLegacy = try JSONDecoder().decode(DropletDisplayPreferences.self, from: legacyJSON)
        XCTAssertFalse(decodedLegacy.showDroplet)
        XCTAssertEqual(decodedLegacy.statusBarPetCompanion, .shiba)
        XCTAssertNil(decodedLegacy.selectedCustomPetId)
        XCTAssertNil(decodedLegacy.lastSelectedCustomPetId)
        XCTAssertEqual(decodedLegacy.statusBarPetCelebrationStyle, .tieredCeremony)

        // 2. 独立 suite 往返持久化
        let suiteName = "AgyPulseCustomPetPrefs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.showDroplet = false
        prefs.selectedCustomPetId = "cyber_cat"
        prefs.lastSelectedCustomPetId = "cyber_cat"
        prefs.statusBarPetCelebrationStyle = .joyfulSprint

        let store = DropletPreferencesStore(userDefaults: defaults)
        store.save(prefs)
        let reloaded = store.load()

        XCTAssertFalse(reloaded.showDroplet)
        XCTAssertEqual(reloaded.selectedCustomPetId, "cyber_cat")
        XCTAssertEqual(reloaded.lastSelectedCustomPetId, "cyber_cat")
        XCTAssertEqual(reloaded.statusBarPetCelebrationStyle, .joyfulSprint)
    }
}
