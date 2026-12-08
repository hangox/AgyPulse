import AgyPulseCore
import AppKit
import Darwin
import Foundation

/// 管理 ~/.config/agypulse/corner-pets/ 目录与子目录热重载监听、快速建宠、导出模板与废纸篓移除
@MainActor
final class CustomCornerPetCatalogCoordinator {
    var onCatalogChanged: (() -> Void)?

    private(set) var entries: [CustomCornerPetEntry] = []
    private(set) var issues: [CustomCornerPetLoadIssue] = []
    private(set) var catalogRevision: Int = 0

    let rootDirURL: URL
    let guideFileURL: URL
    private var watchSources: [DispatchSourceFileSystemObject] = []
    private var debounceTask: Task<Void, Never>?
    private var lastSignature: String = ""

    init(homeDir: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.rootDirURL = CornerPetCustomPaths.cornerPetsDirectoryURL(homeDir: homeDir)
        self.guideFileURL = CornerPetCustomPaths.guideFileURL(homeDir: homeDir)
    }

    func start() {
        try? CornerPetCustomSkinLoader.ensureDirectoryAndGuideIfNeeded(
            rootDirectoryURL: rootDirURL,
            guideFileURL: guideFileURL
        )
        reloadNow()
        refreshDirectoryWatchers()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        stopAllWatchers()
    }

    func reloadNow() {
        let result = CornerPetCustomSkinLoader.scan(rootDirectoryURL: rootDirURL)
        let signature = computeSignature(result)
        let changed = signature != lastSignature
        entries = result.entries
        issues = result.issues
        refreshDirectoryWatchers()
        if changed {
            lastSignature = signature
            catalogRevision &+= 1
            onCatalogChanged?()
        }
    }

    func openDirectory() {
        try? CornerPetCustomSkinLoader.ensureDirectoryAndGuideIfNeeded(
            rootDirectoryURL: rootDirURL,
            guideFileURL: guideFileURL
        )
        refreshDirectoryWatchers()
        NSWorkspace.shared.open(rootDirURL)
    }

    func revealSkinInFinder(id: String) {
        guard let dir = entries.first(where: { $0.spec.id == id })?.directoryURL else {
            openDirectory()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    @discardableResult
    func createQuickSkin(_ request: CustomCornerPetQuickCreateRequest) throws -> CustomCornerPetEntry {
        try CornerPetCustomSkinLoader.ensureDirectoryAndGuideIfNeeded(
            rootDirectoryURL: rootDirURL,
            guideFileURL: guideFileURL
        )
        let created = try CornerPetCustomSkinLoader.createQuickSkin(request, rootDirectoryURL: rootDirURL)
        reloadNow()
        return created
    }

    @discardableResult
    func exportStarterTemplate(referenceBodyImageURL: URL?) throws -> URL {
        let dir = try CornerPetCustomSkinLoader.exportStarterTemplate(
            referenceBodyImageURL: referenceBodyImageURL,
            rootDirectoryURL: rootDirURL,
            guideFileURL: guideFileURL
        )
        reloadNow()
        return dir
    }

    func trashSkin(id: String) throws {
        try CornerPetCustomSkinLoader.trashSkin(skinId: id, rootDirectoryURL: rootDirURL)
        reloadNow()
    }

    private func computeSignature(_ result: CustomCornerPetScanResult) -> String {
        let entrySig = result.entries.map(\.contentFingerprint).joined(separator: "|")
        let issueSig = result.issues.map { "\($0.folderName):\($0.message)" }.joined(separator: "|")
        return "\(entrySig)#\(issueSig)"
    }

    private func stopAllWatchers() {
        for source in watchSources {
            source.cancel()
        }
        watchSources.removeAll()
    }

    /// 监听根目录、合法皮肤子目录及其 side-peek/rig-layers 子目录（最多 36 个 FD，确保编辑内部文件也能热重载）
    private func refreshDirectoryWatchers() {
        stopAllWatchers()
        var urlsToWatch: [URL] = [rootDirURL]
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(
            at: rootDirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                urlsToWatch.append(child)
                for nestedName in ["side-peek", "rig-layers"] {
                    let nested = child.appendingPathComponent(nestedName, isDirectory: true)
                    var isNestedDir: ObjCBool = false
                    if fm.fileExists(atPath: nested.path, isDirectory: &isNestedDir), isNestedDir.boolValue {
                        urlsToWatch.append(nested)
                    }
                }
                if urlsToWatch.count >= 36 { break }
            }
        }

        for dirURL in urlsToWatch {
            let fd = open(dirURL.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend, .attrib],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedReload()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            watchSources.append(source)
        }
    }

    private func scheduleDebouncedReload() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self?.reloadNow()
        }
    }
}
