@testable import AgyPulseCore
import CoreGraphics
import Foundation
import XCTest

/// 设置窗口尺寸持久化与边界钳位单元测试
final class SettingsWindowSizeStoreTests: XCTestCase {
    private func makeIsolatedStore() -> (store: SettingsWindowSizeStore, suiteName: String) {
        let suiteName = "SettingsWindowSizeStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        return (SettingsWindowSizeStore(userDefaults: defaults), suiteName)
    }

    func testDefaultInitialSizeAndSaveLoadRoundTrip() {
        let (store, suiteName) = makeIsolatedStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        XCTAssertNil(store.load())
        XCTAssertEqual(store.resolvedInitialSize(), SettingsWindowSize.defaultSize)

        let custom = SettingsWindowSize(width: 1160.4, height: 840.6)
        store.save(custom)

        let loaded = store.load()
        XCTAssertEqual(loaded, SettingsWindowSize(width: 1160, height: 841))
        XCTAssertEqual(store.resolvedInitialSize(), SettingsWindowSize(width: 1160, height: 841))

        store.reset()
        XCTAssertNil(store.load())
        XCTAssertEqual(store.resolvedInitialSize(), SettingsWindowSize.defaultSize)
    }

    func testClampEnforcesMinMaxAndFallbackForInvalidValues() {
        let tooSmall = SettingsWindowSize(width: 300, height: 220)
        XCTAssertEqual(SettingsWindowSize.clamp(tooSmall), SettingsWindowSize.minSize)

        let tooLarge = SettingsWindowSize(width: 2400, height: 1800)
        XCTAssertEqual(SettingsWindowSize.clamp(tooLarge), SettingsWindowSize.maxSize)

        let nanSize = SettingsWindowSize(width: .nan, height: 600)
        XCTAssertEqual(SettingsWindowSize.clamp(nanSize), SettingsWindowSize.defaultSize)

        let zeroHeight = SettingsWindowSize(width: 720, height: 0)
        XCTAssertEqual(SettingsWindowSize.clamp(zeroHeight), SettingsWindowSize.defaultSize)
    }

    func testClampRespectsVisibleScreenFrameBudget() {
        let savedLarge = SettingsWindowSize(width: 1400, height: 1100)
        let compactVisibleScreen = CGSize(width: 1200, height: 800)
        let resolved = SettingsWindowSize.clamp(savedLarge, visibleFrameSize: compactVisibleScreen)

        XCTAssertEqual(resolved.width, 1176)
        XCTAssertEqual(resolved.height, 776)

        // 极小屏幕也不应导致上限跌破 minSize 造成 AppKit 约束冲突
        let tinyScreen = CGSize(width: 500, height: 420)
        let tinyResolved = SettingsWindowSize.clamp(savedLarge, visibleFrameSize: tinyScreen)
        XCTAssertEqual(tinyResolved, SettingsWindowSize.minSize)
    }
}
