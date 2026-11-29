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

    func testSamplingPriorityAndExplicitHostThemeOverride() {
        let darkHost = AntigravityThemeSnapshot(themeMode: .dark, surfaceBackgroundLuminance: 0.95)
        let lightHost = AntigravityThemeSnapshot(themeMode: .light, surfaceBackgroundLuminance: 0.05)

        // 1. 像素采样最高优先（有采样时压过宿主主题）
        XCTAssertFalse(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                sampledLuminance: 0.90,
                hostTheme: darkHost,
                systemIsDark: true,
                previousIsDark: true
            )
        )

        // 2. 无采样时宿主显式主题覆盖相反系统外观
        XCTAssertTrue(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                sampledLuminance: nil,
                hostTheme: darkHost,
                systemIsDark: false,
                previousIsDark: false
            )
        )
        XCTAssertFalse(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                sampledLuminance: nil,
                hostTheme: lightHost,
                systemIsDark: true,
                previousIsDark: true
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
                sampledLuminance: nil,
                hostTheme: inheritHost,
                systemIsDark: true,
                previousIsDark: false
            )
        )
        XCTAssertTrue(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .auto,
                sampledLuminance: nil,
                hostTheme: surfaceDarkOnly,
                systemIsDark: false,
                previousIsDark: false
            )
        )
        XCTAssertFalse(
            BackdropContrastEvaluator.resolveDarkBackdrop(
                mode: .lightBackdrop,
                sampledLuminance: 0.05,
                hostTheme: darkHost,
                systemIsDark: true,
                previousIsDark: true
            )
        )
    }

    func testBackdropLuminanceIgnoresTransparentPixelsAndUnpremultiplies() {
        // 全透明缓冲区应返回 nil，防止空窗被误判为纯黑底板
        let fullyTransparent: [UInt8] = [0, 0, 0, 0, 10, 10, 10, 127]
        XCTAssertNil(fullyTransparent.withUnsafeBufferPointer {
            BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0)
        })

        // 透明像素 (0,0,0,0) 与低 alpha 像素不应拉低纯白像素的亮度
        let mixedWhiteAndTransparent: [UInt8] = [
            0, 0, 0, 0,
            255, 255, 255, 255,
            0, 0, 0, 64,
        ]
        let whiteAvg = mixedWhiteAndTransparent.withUnsafeBufferPointer {
            BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0)
        }
        XCTAssertEqual(whiteAvg ?? -1, 1.0, accuracy: 0.001)

        // premultiplied 半透明纯白 (200, 200, 200, 200) 反预乘后应接近 1.0
        let premultipliedWhite: [UInt8] = [200, 200, 200, 200]
        let unpremultipliedLum = premultipliedWhite.withUnsafeBufferPointer {
            BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0)
        }
        XCTAssertEqual(unpremultipliedLum ?? -1, 1.0, accuracy: 0.001)

        // premultiplied 半透明中灰 (100, 100, 100, 200) 反预乘后应接近 0.5
        let premultipliedGray: [UInt8] = [100, 100, 100, 200]
        let grayLum = premultipliedGray.withUnsafeBufferPointer {
            BackdropContrastEvaluator.averageLuminance(rgba8Bytes: $0)
        }
        XCTAssertEqual(grayLum ?? -1, 0.5, accuracy: 0.001)
    }

    func testHostLocalSampleRectClampsToHostWindowAndDisplay() {
        let primaryDisplay = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let hostOnPrimary = CGRect(x: 200, y: 100, width: 1000, height: 800)

        // 采样框完全位于宿主窗口与主屏内
        let insideRect = BackdropContrastEvaluator.hostLocalSampleRect(
            targetQuartzRect: CGRect(x: 1140, y: 840, width: 42, height: 42),
            hostWindowQuartzRect: hostOnPrimary,
            displayQuartzRect: primaryDisplay
        )
        XCTAssertEqual(insideRect, CGRect(x: 1140, y: 840, width: 42, height: 42))

        // 采样框部分超出宿主窗口右边缘时，仅保留宿主窗口内部交集
        let partialRect = BackdropContrastEvaluator.hostLocalSampleRect(
            targetQuartzRect: CGRect(x: 1180, y: 500, width: 42, height: 42),
            hostWindowQuartzRect: hostOnPrimary,
            displayQuartzRect: primaryDisplay
        )
        XCTAssertEqual(partialRect, CGRect(x: 1180, y: 500, width: 20, height: 42))

        // 采样框完全在宿主窗口外，或交集宽度不足 2pt 时返回 nil
        XCTAssertNil(BackdropContrastEvaluator.hostLocalSampleRect(
            targetQuartzRect: CGRect(x: 1300, y: 500, width: 42, height: 42),
            hostWindowQuartzRect: hostOnPrimary,
            displayQuartzRect: primaryDisplay
        ))
        XCTAssertNil(BackdropContrastEvaluator.hostLocalSampleRect(
            targetQuartzRect: CGRect(x: 1199, y: 500, width: 42, height: 42),
            hostWindowQuartzRect: hostOnPrimary,
            displayQuartzRect: primaryDisplay
        ))

        // 位于主屏左侧的负坐标副屏应正确平移至显示器局部坐标
        let secondaryDisplay = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let hostOnSecondary = CGRect(x: -1600, y: 120, width: 1200, height: 800)
        let secondaryRect = BackdropContrastEvaluator.hostLocalSampleRect(
            targetQuartzRect: CGRect(x: -500, y: 860, width: 42, height: 42),
            hostWindowQuartzRect: hostOnSecondary,
            displayQuartzRect: secondaryDisplay
        )
        XCTAssertEqual(secondaryRect, CGRect(x: 1420, y: 860, width: 42, height: 42))
    }
}
