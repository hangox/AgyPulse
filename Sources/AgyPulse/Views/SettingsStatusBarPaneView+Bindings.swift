import AgyPulseCore
import SwiftUI

/// 「状态条」设置分栏的宿主作用域头部视图与分宿主偏好 Binding 集合
extension SettingsStatusBarPaneView {
    var hostScopeHeaderSection: some View {
        let isOverridden = selectedScope.hostProfile.map { viewModel.hasStatusBarCustomOverride(for: $0) } ?? false
        return SettingsHostScopeHeaderView(
            selectedScope: $selectedScope,
            customOverrideHosts: viewModel.statusBarCustomOverrideHosts,
            isSelectedHostOverridden: isOverridden,
            targetSummaryZh: "状态条与屋顶萌宠",
            targetSummaryEn: "status bar & rooftop pet",
            onEnableOverride: { viewModel.enableStatusBarCustomOverride(for: $0) },
            onResetToDefault: { viewModel.clearStatusBarCustomOverride(for: $0) }
        )
    }

    var shouldShowCodexSupportToggle: Bool {
        selectedScope == .globalDefault && (
            viewModel.dropletPreferences.showComposerStatusBar
                || viewModel.resolvedStatusBarPreferences(for: .antigravity).showComposerStatusBar
                || viewModel.resolvedStatusBarPreferences(for: .codex).showComposerStatusBar
                || CornerPetCoordinator.shared.scopedPreferences.isEnabledForAnyHost
        )
    }

    var statusBarTargetDescription: String {
        let gap = Int(ComposerStatusBarLayoutCalculator.verticalGap)
        switch selectedScope {
        case .globalDefault:
            return L10n.tr(
                "贴靠输入框正上方 \(gap)pt，随输入高度实时跟随并自动避让局部菜单与内部弹窗",
                en: "Docks \(gap)pt above the composer, tracking height and avoiding popups"
            )
        case .host(let host):
            return L10n.tr(
                "贴靠 \(host.displayName) 输入框正上方 \(gap)pt，随输入高度实时跟随并自动避让局部菜单与内部弹窗",
                en: "Docks \(gap)pt above the \(host.displayName) composer, tracking height and avoiding popups"
            )
        }
    }

    var showComposerStatusBarBinding: Binding<Bool> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).showComposerStatusBar },
            set: { viewModel.setShowComposerStatusBar($0, for: selectedScope) }
        )
    }

    var enableCodexStatusBarBinding: Binding<Bool> {
        Binding(
            get: { viewModel.dropletPreferences.enableCodexStatusBar },
            set: { viewModel.setEnableCodexStatusBar($0) }
        )
    }

    var shouldShowPathDropToggle: Bool {
        selectedScope != .host(.codex)
    }

    var swapComposerAndStatusBarDropBinding: Binding<Bool> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).swapComposerAndStatusBarDrop },
            set: { viewModel.setSwapComposerAndStatusBarDrop($0, for: selectedScope) }
        )
    }

    var showQuotaDecimalsBinding: Binding<Bool> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).showQuotaDecimals },
            set: { viewModel.setShowQuotaDecimals($0, for: selectedScope) }
        )
    }

    var statusBarScaleBinding: Binding<Double> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).statusBarScale },
            set: { viewModel.setStatusBarScale($0, persist: false, for: selectedScope) }
        )
    }

    var statusBarMotionEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).statusBarMotionStyle.isEnabled },
            set: { viewModel.setStatusBarMotionEnabled($0, for: selectedScope) }
        )
    }

    var statusBarContrastModeBinding: Binding<DropletContrastMode> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).contrastMode },
            set: { viewModel.setStatusBarContrastMode($0, for: selectedScope) }
        )
    }

    var statusBarGlassIntensityBinding: Binding<LiquidGlassIntensity> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).glassIntensity },
            set: { viewModel.setStatusBarGlassIntensity($0, for: selectedScope) }
        )
    }

    var statusBarPetSwarmEnabledBinding: Binding<Bool> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).statusBarPetSwarmEnabled },
            set: { viewModel.setStatusBarPetSwarmEnabled($0, for: selectedScope) }
        )
    }

    var statusBarPetEnabledBinding: Binding<Bool> {
        Binding(
            get: {
                let prefs = viewModel.resolvedStatusBarPreferences(for: selectedScope)
                return prefs.statusBarPetCompanion.isEnabled || viewModel.activeCustomPet(for: selectedScope) != nil
            },
            set: { viewModel.setStatusBarPetEnabled($0, for: selectedScope) }
        )
    }

    var statusBarPetScaleBinding: Binding<Double> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).statusBarPetScale },
            set: { viewModel.setStatusBarPetScale($0, persist: false, for: selectedScope) }
        )
    }

    var celebrationStyleBinding: Binding<ComposerStatusBarPetCelebrationStyle> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).statusBarPetCelebrationStyle },
            set: { viewModel.setStatusBarPetCelebrationStyle($0, for: selectedScope) }
        )
    }

    var aobaiPullModeBinding: Binding<AobaiSleighPullMode> {
        Binding(
            get: { viewModel.resolvedStatusBarPreferences(for: selectedScope).aobaiSleighPullMode },
            set: { viewModel.setAobaiSleighPullMode($0, for: selectedScope) }
        )
    }
}
