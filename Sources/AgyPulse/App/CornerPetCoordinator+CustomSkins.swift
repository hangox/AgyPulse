import AgyPulseCore
import AppKit
import Foundation

/// CornerPetCoordinator 的自定义大宠物皮肤管理、热重载同步与 AI 提示词复制扩展
extension CornerPetCoordinator {
    /// 已加载的全部大宠物清单（官方角色 + ~/.config/agypulse/corner-pets/ 自定义皮肤）
    public var allPetSpecs: [CornerPetRigSpec] {
        _ = customCatalogRevision
        return CornerPetAssetLoader.shared.loadManifest().pets
    }

    /// 仅返回当前自定义皮肤目录内的有效角色列表
    public var customPetSpecs: [CornerPetRigSpec] {
        allPetSpecs.filter(\.isCustomSkin)
    }

    /// 当前选中萌宠的显示名称（兼容动态自定义皮肤）
    public var selectedPetDisplayTitle: String {
        _ = customCatalogRevision
        let spec = CornerPetAssetLoader.shared.loadManifest().spec(for: preferences.selectedPet)
        return spec.localizedDisplayName
    }

    /// 当前选中萌宠的 SF Symbol 图标名（兼容动态自定义皮肤）
    public var selectedPetSymbolName: String {
        _ = customCatalogRevision
        let spec = CornerPetAssetLoader.shared.loadManifest().spec(for: preferences.selectedPet)
        return spec.resolvedSymbolName
    }

    /// 供导出示例模板使用的内置参考图路径
    var customSkinReferenceBodyURL: URL? {
        CornerPetAssetLoader.shared.builtInAssetURL(relativePath: "corgi-red-scarf/body.png")
    }

    func startCustomCatalogObserverIfNeeded() {
        customCatalogCoordinator.onCatalogChanged = { [weak self] in
            self?.handleCustomCatalogChanged()
        }
        customCatalogCoordinator.start()
        handleCustomCatalogChanged()
    }

    func handleCustomCatalogChanged() {
        let entries = customCatalogCoordinator.entries
        CornerPetAssetLoader.shared.updateCustomEntries(entries)
        customSkinIssues = customCatalogCoordinator.issues
        customCatalogRevision &+= 1

        let allValidIDs = Set(CornerPetAssetLoader.shared.loadManifest().pets.map(\.id))
        var sanitized = scopedPreferences
        if sanitized.replaceRetiredOrInvalidPets(validIDs: allValidIDs, fallback: .goldenCat) {
            applyScopedPreferences(sanitized, persist: true, forceSyncPool: false)
            return
        }

        for controller in panelControllers.values {
            controller.reloadCurrentPetVisual()
        }
    }

    public func openCustomSkinsDirectory() {
        customCatalogCoordinator.openDirectory()
    }

    public func reloadCustomSkins() {
        customCatalogCoordinator.reloadNow()
        handleCustomCatalogChanged()
    }

    public func revealCustomSkinInFinder(id: String) {
        customCatalogCoordinator.revealSkinInFinder(id: id)
    }

    @discardableResult
    public func createQuickCustomSkin(
        _ request: CustomCornerPetQuickCreateRequest,
        selectingFor scope: HostPreferenceScope = .globalDefault
    ) throws -> CustomCornerPetEntry {
        let entry = try customCatalogCoordinator.createQuickSkin(request)
        handleCustomCatalogChanged()
        if let kind = entry.spec.petKind {
            setSelectedPet(kind, for: scope)
            if !preferences(for: scope).isEnabled {
                setEnabled(true, for: scope)
            }
        }
        return entry
    }

    @discardableResult
    public func exportCustomSkinTemplate() throws -> URL {
        let dir = try customCatalogCoordinator.exportStarterTemplate(
            referenceBodyImageURL: customSkinReferenceBodyURL
        )
        handleCustomCatalogChanged()
        NSWorkspace.shared.activateFileViewerSelecting([dir])
        return dir
    }

    public func trashCustomSkin(id: String) throws {
        try customCatalogCoordinator.trashSkin(id: id)
        handleCustomCatalogChanged()
    }

    public func copyImageGenAIPrompt() {
        copyToPasteboard(CornerPetCustomSkinTemplates.imageGenerationAIPrompt())
    }

    public func copyAgentBuildAIPrompt() {
        copyToPasteboard(CornerPetCustomSkinTemplates.agentFullBuildAIPrompt())
    }

    public func copyMinimalSkinJSONSample() {
        copyToPasteboard(CornerPetCustomSkinTemplates.minimalSkinJSONSample)
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
