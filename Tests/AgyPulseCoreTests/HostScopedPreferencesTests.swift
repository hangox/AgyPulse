import AgyPulseCore
import Foundation
import Testing

struct HostScopedPreferencesTests {
    @Test func cornerPetDefaultsAndHostInheritanceWorkCleanly() {
        var scoped = CornerPetScopedPreferences.defaultScoped
        #expect(scoped.resolved(for: .antigravity) == scoped.globalDefault)
        #expect(scoped.resolved(for: .codex) == scoped.globalDefault)
        #expect(!scoped.hasCustomOverride(for: .codex))

        scoped.update(for: .globalDefault) {
            $0.selectedPet = .corgiRedScarf
            $0.scale = 1.25
        }
        #expect(scoped.resolved(for: .antigravity).selectedPet == .corgiRedScarf)
        #expect(scoped.resolved(for: .codex).selectedPet == .corgiRedScarf)
        #expect(scoped.resolved(for: .codex).scale == 1.25)

        scoped.update(for: .host(.codex)) {
            $0.selectedPet = .huskyHeterochromia
            $0.scale = 0.85
            $0.dockPosition = .bottomLeft
        }
        #expect(scoped.hasCustomOverride(for: .codex))
        #expect(!scoped.hasCustomOverride(for: .antigravity))
        #expect(scoped.resolved(for: .codex).selectedPet == .huskyHeterochromia)
        #expect(scoped.resolved(for: .codex).scale == 0.85)
        #expect(scoped.resolved(for: .codex).dockPosition == .bottomLeft)
        #expect(scoped.resolved(for: .antigravity).selectedPet == .corgiRedScarf)
        #expect(scoped.globalDefault.selectedPet == .corgiRedScarf)

        scoped.clearOverride(for: .codex)
        #expect(!scoped.hasCustomOverride(for: .codex))
        #expect(scoped.resolved(for: .codex).selectedPet == .corgiRedScarf)
    }

    @Test func cornerPetInteractiveAndSanitizationRespectOverrides() throws {
        var scoped = CornerPetScopedPreferences.defaultScoped
        scoped.updateInteractiveHost(.antigravity) { $0.dockPosition = .bottomLeft }
        #expect(!scoped.hasCustomOverride(for: .antigravity))
        #expect(scoped.resolved(for: .codex).dockPosition == .bottomLeft)

        let customPet = try #require(CornerPetKind(rawValue: "custom-shiba"))
        scoped.enableOverride(for: .codex)
        scoped.updateInteractiveHost(.codex) {
            $0.selectedPet = customPet
            $0.isEnabled = false
        }
        #expect(scoped.globalDefault.selectedPet == .goldenCat)
        #expect(scoped.resolved(for: .antigravity).isEnabled)
        #expect(!scoped.resolved(for: .codex).isEnabled)
        #expect(scoped.isEnabledForAnyHost)

        let changed = scoped.replaceRetiredOrInvalidPets(validIDs: [CornerPetKind.goldenCat.rawValue])
        #expect(changed)
        #expect(scoped.resolved(for: .codex).selectedPet == .goldenCat)
    }

    @Test func cornerPetStorePersistsLegacyAndScopedSmoothly() {
        let suiteName = "com.agypulse.tests.cornerpet.scoped.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CornerPetPreferencesStore(userDefaults: defaults)
        var legacy = CornerPetPreferences.defaultPreferences
        legacy.selectedPet = .corgiCaramelBowtie
        legacy.scale = 1.3
        store.save(legacy)

        var loaded = store.loadScoped()
        #expect(loaded.globalDefault.selectedPet == .corgiCaramelBowtie)
        #expect(loaded.overridesByHost.isEmpty)
        #expect(loaded.resolved(for: .codex).selectedPet == .corgiCaramelBowtie)

        loaded.update(for: .host(.codex)) {
            $0.selectedPet = .samoyedSmile
            $0.isEnabled = false
        }
        store.saveScoped(loaded)
        let roundTrip = store.loadScoped()
        #expect(roundTrip.resolved(for: .codex).selectedPet == .samoyedSmile)
        #expect(!roundTrip.resolved(for: .codex).isEnabled)
        #expect(roundTrip.resolved(for: .antigravity).selectedPet == .corgiCaramelBowtie)
        #expect(defaults.data(forKey: CornerPetPreferencesStore.overridesByHostKey) != nil)

        var cleared = roundTrip
        cleared.clearOverride(for: .codex)
        store.saveScoped(cleared)
        #expect(defaults.data(forKey: CornerPetPreferencesStore.overridesByHostKey) == nil)
    }

    @Test func statusBarHostOverridesDecodeLegacyAndEncodeDictionaryObject() throws {
        let legacyJSON = #"{"showDroplet":false,"showComposerStatusBar":true,"statusBarPetCompanion":"husky"}"#
        let decodedLegacy = try JSONDecoder().decode(DropletDisplayPreferences.self, from: Data(legacyJSON.utf8))
        #expect(!decodedLegacy.showDroplet)
        #expect(decodedLegacy.statusBarOverridesByHost.isEmpty)
        #expect(decodedLegacy.resolvedStatusBarHostPreferences(for: .codex).statusBarPetCompanion == .husky)

        var prefs = decodedLegacy
        prefs.updateStatusBar(for: .host(.codex)) { slice in
            slice.statusBarPetCompanion = .orangeCat
            slice.selectedCustomPetId = "my-custom-fox"
            slice.lastSelectedCustomPetId = "my-custom-fox"
            slice.contrastMode = .lightBackdrop
            slice.glassIntensity = .frosted
            slice.statusBarScale = 1.25
        }

        let encodedData = try JSONEncoder().encode(prefs)
        let jsonObject = try JSONSerialization.jsonObject(with: encodedData) as? [String: Any]
        let overridesDict = jsonObject?["statusBarOverridesByHost"] as? [String: Any]
        #expect(overridesDict?["codex"] != nil)

        let roundTrip = try JSONDecoder().decode(DropletDisplayPreferences.self, from: encodedData)
        #expect(roundTrip.hasStatusBarOverride(for: .codex))
        #expect(!roundTrip.hasStatusBarOverride(for: .antigravity))

        let codexFull = roundTrip.resolvedPreferencesForStatusBar(host: .codex)
        #expect(codexFull.statusBarPetCompanion == .orangeCat)
        #expect(codexFull.selectedCustomPetId == "my-custom-fox")
        #expect(codexFull.contrastMode == .lightBackdrop)
        #expect(codexFull.glassIntensity == .frosted)
        #expect(codexFull.statusBarScale == 1.25)

        let agyFull = roundTrip.resolvedPreferencesForStatusBar(host: .antigravity)
        #expect(agyFull.statusBarPetCompanion == .husky)
        #expect(agyFull.selectedCustomPetId == nil)
        #expect(agyFull.contrastMode == .auto)
    }

    @Test func statusBarCustomPetReconcileAndResetWorkAcrossHosts() {
        var prefs = DropletDisplayPreferences.defaultPreferences
        prefs.updateStatusBar(for: .globalDefault) { slice in
            slice.selectedCustomPetId = "shared-fox"
            slice.lastSelectedCustomPetId = "shared-fox"
        }
        prefs.updateStatusBar(for: .host(.codex)) { slice in
            slice.selectedCustomPetId = "codex-shiba"
            slice.lastSelectedCustomPetId = "codex-shiba"
            slice.showComposerStatusBar = false
        }

        prefs.reconcileCustomPetDeletion(deletedId: "codex-shiba")
        #expect(prefs.selectedCustomPetId == "shared-fox")
        #expect(prefs.resolvedStatusBarHostPreferences(for: .codex).selectedCustomPetId == nil)
        #expect(prefs.resolvedStatusBarHostPreferences(for: .codex).lastSelectedCustomPetId == nil)
        #expect(!prefs.resolvedStatusBarHostPreferences(for: .codex).showComposerStatusBar)

        prefs.clearStatusBarOverride(for: .codex)
        #expect(!prefs.hasStatusBarOverride(for: .codex))
        #expect(prefs.resolvedStatusBarHostPreferences(for: .codex).showComposerStatusBar)
        #expect(prefs.resolvedStatusBarHostPreferences(for: .codex).selectedCustomPetId == "shared-fox")
    }
}
