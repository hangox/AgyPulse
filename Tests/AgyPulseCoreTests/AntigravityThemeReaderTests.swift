import CoreGraphics
import Foundation
import XCTest
@testable import AgyPulseCore

/// 零权限 Antigravity 主题读取与三层深浅色自动决策单元测试
final class AntigravityThemeReaderTests: XCTestCase {
    func testParseThemeModeFromConfigData() {
        let darkData = Data(#"{"userSettings":{"themeMode":"THEME_MODE_DARK"}}"#.utf8)
        XCTAssertEqual(AntigravityThemeReader.parseThemeMode(fromConfigData: darkData), .dark)

        let lightData = Data(#"{"userSettings":{"themeMode":"theme_mode_light"}}"#.utf8)
        XCTAssertEqual(AntigravityThemeReader.parseThemeMode(fromConfigData: lightData), .light)

        let inheritData = Data(#"{"userSettings":{"themeMode":"THEME_MODE_INHERIT"}}"#.utf8)
        XCTAssertEqual(AntigravityThemeReader.parseThemeMode(fromConfigData: inheritData), .inheritSystem)

        let missingData = Data(#"{"userSettings":{}}"#.utf8)
        XCTAssertEqual(AntigravityThemeReader.parseThemeMode(fromConfigData: missingData), .unknown)

        let invalidData = Data("{not valid json".utf8)
        XCTAssertEqual(AntigravityThemeReader.parseThemeMode(fromConfigData: invalidData), .unknown)
    }

    func testParseSurfaceLuminanceFromAppStorageData() {
        let whiteData = Data(##"{"hubSurfaceBackgroundColor":"#FFFFFF"}"##.utf8)
        let whiteLum = AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: whiteData)
        XCTAssertEqual(whiteLum ?? -1, 1.0, accuracy: 0.001)

        let blackData = Data(##"{"hubSurfaceBackgroundColor":"#000000"}"##.utf8)
        let blackLum = AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: blackData)
        XCTAssertEqual(blackLum ?? -1, 0.0, accuracy: 0.001)

        let darkEditorData = Data(##"{"hubSurfaceBackgroundColor":"#1E1E1E"}"##.utf8)
        let darkLum = AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: darkEditorData)
        XCTAssertLessThan(darkLum ?? 1.0, 0.2)

        let shortHexData = Data(##"{"hubSurfaceBackgroundColor":"#fff"}"##.utf8)
        XCTAssertEqual(
            AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: shortHexData) ?? -1,
            1.0,
            accuracy: 0.001
        )

        let alphaHexData = Data(##"{"hubSurfaceBackgroundColor":"#112233FF"}"##.utf8)
        XCTAssertNotNil(AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: alphaHexData))

        let badHexData = Data(#"{"hubSurfaceBackgroundColor":"rgb(0,0,0)"}"#.utf8)
        XCTAssertNil(AntigravityThemeReader.parseSurfaceLuminance(fromAppStorageData: badHexData))
    }

    func testReaderReadsFilesAndRefreshesOnModification() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agypulse-theme-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        let storageURL = tempDir.appendingPathComponent("app_storage.json")
        let reader = AntigravityThemeReader(configURL: configURL, appStorageURL: storageURL)

        XCTAssertEqual(reader.readSnapshot(), .unavailable)

        try "{\"userSettings\":{\"themeMode\":\"THEME_MODE_LIGHT\"}}"
            .write(to: configURL, atomically: true, encoding: .utf8)
        try "{\"hubSurfaceBackgroundColor\":\"#FFFFFF\"}"
            .write(to: storageURL, atomically: true, encoding: .utf8)

        let first = reader.readSnapshot()
        XCTAssertEqual(first.themeMode, .light)
        XCTAssertEqual(first.surfaceBackgroundLuminance ?? -1, 1.0, accuracy: 0.001)

        let futureDate = Date().addingTimeInterval(5)
        try "{\"userSettings\":{\"themeMode\":\"THEME_MODE_DARK\"}}"
            .write(to: configURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: futureDate], ofItemAtPath: configURL.path)

        let updated = reader.readSnapshot()
        XCTAssertEqual(updated.themeMode, .dark)
    }

    func testExplicitThemeOverridesOppositeSystemAppearance() {
        let darkHost = AntigravityThemeSnapshot(themeMode: .dark, surfaceBackgroundLuminance: 0.95)
        let lightHost = AntigravityThemeSnapshot(themeMode: .light, surfaceBackgroundLuminance: 0.05)

        XCTAssertTrue(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                hostTheme: darkHost,
                systemIsDark: false
            )
        )
        XCTAssertFalse(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                hostTheme: lightHost,
                systemIsDark: true
            )
        )
    }

    func testHostInheritAndSurfaceFallbackAndManualOverride() {
        let darkHost = AntigravityThemeSnapshot(themeMode: .dark, surfaceBackgroundLuminance: 0.95)
        let inheritHost = AntigravityThemeSnapshot(themeMode: .inheritSystem, surfaceBackgroundLuminance: 0.1)
        let surfaceDarkOnly = AntigravityThemeSnapshot(themeMode: .unknown, surfaceBackgroundLuminance: 0.1)

        // inheritSystem 跟随系统，unknown 降级看底色亮度再回退系统
        XCTAssertTrue(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                hostTheme: inheritHost,
                systemIsDark: true
            )
        )
        XCTAssertTrue(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                hostTheme: surfaceDarkOnly,
                systemIsDark: false
            )
        )
        XCTAssertFalse(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .lightBackdrop,
                hostTheme: darkHost,
                systemIsDark: true
            )
        )
    }

    func testUnavailableAndSystemThemesAlwaysFollowSystemAppearance() {
        let system = AntigravityThemeSnapshot(themeMode: .inheritSystem, surfaceBackgroundLuminance: 0.02)
        let neutral = AntigravityThemeSnapshot(themeMode: .unknown, surfaceBackgroundLuminance: 0.5)
        for theme in [AntigravityThemeSnapshot.unavailable, system, neutral] {
            for dark in [true, false] {
                XCTAssertEqual(BackdropContrastEvaluator.resolveDarkBackdrop(
                    mode: .auto, hostTheme: theme, systemIsDark: dark
                ), dark)
            }
        }
    }

    func testUnknownThemeUsesOnlyLocalSurfaceColorBeforeSystemFallback() {
        for (value, dark) in [(0.05, true), (0.95, false)] {
            let theme = AntigravityThemeSnapshot(themeMode: .unknown, surfaceBackgroundLuminance: value)
            XCTAssertEqual(BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto, hostTheme: theme, systemIsDark: !dark
            ), dark)
        }
    }
}
