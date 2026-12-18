import AgyPulseCore
import ApplicationServices
import CoreGraphics

/// AppKit 层宿主窗口无障碍与输入框适配 Provider 协议
@MainActor
public protocol HostWindowProvider: AnyObject {
    var core: any HostCoreProvider { get }
    func activateAccessibility(appElement: AXUIElement, pid: pid_t) -> Bool
    func selectCandidateWebAreas(
        from classification: WindowGeometryProbe.AXWebAreaClassification
    ) -> [AXUIElement]
    func collectComposerCandidates(
        in webArea: AXUIElement,
        hostFrameQuartz: CGRect,
        startingID: Int,
        probe: ComposerGeometryProbe
    ) -> [ComposerGeometryProbe.CandidateMatch]
    func readLiveHintsIfSupported(
        composer: AXUIElement,
        stackWrapper: AXUIElement?
    ) -> CodexComposerLiveHints?
    func isComposerExposureElement(_ node: AXUIElement, domId: String, classList: [String]) -> Bool
    func isCachedComposerExcluded(_ composer: AXUIElement) -> Bool
}

public extension HostWindowProvider {
    func isCachedComposerExcluded(_ composer: AXUIElement) -> Bool {
        _ = composer
        return false
    }
}

@MainActor
enum HostWindowProviderRegistry {
    static func provider(for id: ComposerHostProfile) -> any HostWindowProvider {
        switch id {
        case .antigravity:
            return AntigravityWindowProvider.shared
        case .codex:
            return CodexWindowProvider.shared
        }
    }
}
