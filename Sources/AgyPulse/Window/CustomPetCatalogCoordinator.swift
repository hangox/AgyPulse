import AgyPulseCore
import AppKit
import Darwin
import Foundation

/// 管理 ~/.config/agypulse/pets/ 目录热重载监听、读写校验与废纸篓安全移除
@MainActor
final class CustomPetCatalogCoordinator {
    var onCatalogChanged: (() -> Void)?

    private(set) var pets: [CustomPetDefinition] = []
    private(set) var issues: [CustomPetLoadIssue] = []
    private(set) var catalogRevision: Int = 0

    private let petsDirURL: URL
    private let guideFileURL: URL
    private var dirWatchSource: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    private var lastSignature: String = ""

    init(homeDir: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.petsDirURL = ComposerStatusBarPetPaths.petsDirectoryURL(homeDir: homeDir)
        self.guideFileURL = ComposerStatusBarPetPaths.guideFileURL(homeDir: homeDir)
    }

    func start() {
        try? CustomPetDirectoryLoader.ensureDirectoryAndGuideIfNeeded(
            petsDirectoryURL: petsDirURL, guideFileURL: guideFileURL
        )
        reloadNow()
        startWatchingDirectory()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        dirWatchSource?.cancel()
        dirWatchSource = nil
    }

    func reloadNow() {
        let result = CustomPetDirectoryLoader.scan(petsDirectoryURL: petsDirURL)
        let signature = computeSignature(result)
        let changed = signature != lastSignature
        pets = result.pets
        issues = result.issues
        if changed {
            lastSignature = signature
            catalogRevision &+= 1
            onCatalogChanged?()
        }
    }

    func savePet(_ pet: CustomPetDefinition) throws {
        try CustomPetDirectoryLoader.ensureDirectoryAndGuideIfNeeded(
            petsDirectoryURL: petsDirURL, guideFileURL: guideFileURL
        )
        try CustomPetDirectoryLoader.save(pet, toPetsDirectory: petsDirURL)
        reloadNow()
    }

    func deletePet(id: String) throws {
        try CustomPetDirectoryLoader.delete(petId: id, inPetsDirectory: petsDirURL)
        reloadNow()
    }

    func openDirectory() {
        try? CustomPetDirectoryLoader.ensureDirectoryAndGuideIfNeeded(
            petsDirectoryURL: petsDirURL, guideFileURL: guideFileURL
        )
        NSWorkspace.shared.open(petsDirURL)
    }

    private func computeSignature(_ result: CustomPetCatalogScanResult) -> String {
        let petSig = result.pets.map(\.contentFingerprint).joined(separator: "|")
        let issueSig = result.issues.map { "\($0.folderName):\($0.message)" }.joined(separator: "|")
        return "\(petSig)#\(issueSig)"
    }

    private func startWatchingDirectory() {
        dirWatchSource?.cancel()
        dirWatchSource = nil
        let fd = open(petsDirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedReload()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        dirWatchSource = source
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
