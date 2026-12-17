import AgyPulseCore
import Foundation

/// OverlayViewModel 的「全局默认 + 按宿主可选独立配置」状态条与屋顶萌宠偏好扩展
extension OverlayViewModel {
    /// 解析指定宿主最终生效的状态条与屋顶萌宠配置
    func resolvedStatusBarPreferences(for host: ComposerHostProfile) -> StatusBarHostPreferences {
        dropletPreferences.resolvedStatusBarHostPreferences(for: host)
    }

    /// 解析设置页当前选中作用域展示的状态条与屋顶萌宠配置
    func resolvedStatusBarPreferences(for scope: HostPreferenceScope) -> StatusBarHostPreferences {
        dropletPreferences.resolvedStatusBarHostPreferences(for: scope)
    }

    /// 生成应用指定宿主覆写后的完整 `DropletDisplayPreferences`（用于评估引擎与抽屉）
    func resolvedDropletPreferencesForStatusBar(host: ComposerHostProfile) -> DropletDisplayPreferences {
        dropletPreferences.resolvedPreferencesForStatusBar(host: host)
    }

    /// 生成应用指定作用域覆写后的完整 `DropletDisplayPreferences`（用于设置页实时预览）
    func resolvedDropletPreferencesForStatusBar(scope: HostPreferenceScope) -> DropletDisplayPreferences {
        dropletPreferences.resolvedPreferencesForStatusBar(scope: scope)
    }

    /// 当前各宿主开启独立状态条配置的状态集合
    var statusBarCustomOverrideHosts: Set<ComposerHostProfile> {
        dropletPreferences.customStatusBarOverrideHosts
    }

    /// 指定宿主是否已开启状态条与屋顶萌宠独立配置
    func hasStatusBarCustomOverride(for host: ComposerHostProfile) -> Bool {
        dropletPreferences.hasStatusBarOverride(for: host)
    }

    /// 窗口内交互（右键菜单）写入目标作用域：已独立写宿主，未独立写全局
    func interactiveStatusBarScope(for host: ComposerHostProfile) -> HostPreferenceScope {
        hasStatusBarCustomOverride(for: host) ? .host(host) : .globalDefault
    }

    /// 获取指定宿主当前生效的开放式自定义宠物（仅当宠物启用且目录中存在时返回）
    public func activeCustomPet(for host: ComposerHostProfile) -> CustomPetDefinition? {
        activeCustomPet(from: resolvedStatusBarPreferences(for: host))
    }

    /// 获取设置页指定作用域下展示的开放式自定义宠物
    public func activeCustomPet(for scope: HostPreferenceScope) -> CustomPetDefinition? {
        activeCustomPet(from: resolvedStatusBarPreferences(for: scope))
    }

    private func activeCustomPet(from hostPrefs: StatusBarHostPreferences) -> CustomPetDefinition? {
        guard hostPrefs.statusBarPetCompanion.isEnabled,
              let selectedId = hostPrefs.selectedCustomPetId else {
            return nil
        }
        return customPets.first(where: { $0.id == selectedId })
    }

    /// 为指定宿主启用状态条与屋顶萌宠独立配置（以当前全局默认为克隆起点）
    func enableStatusBarCustomOverride(for host: ComposerHostProfile) {
        guard !hasStatusBarCustomOverride(for: host) else { return }
        dropletPreferences.enableStatusBarOverride(for: host)
        preferencesStore.save(dropletPreferences)
    }

    /// 清除指定宿主的独立配置并恢复跟随全局默认
    func clearStatusBarCustomOverride(for host: ComposerHostProfile) {
        guard hasStatusBarCustomOverride(for: host) else { return }
        let prevVisible = resolvedStatusBarPreferences(for: host).showComposerStatusBar
        dropletPreferences.clearStatusBarOverride(for: host)
        let nextVisible = resolvedStatusBarPreferences(for: host).showComposerStatusBar
        if host == .antigravity && !nextVisible {
            dismissAllStatusBarDrawers()
        }
        preferencesStore.save(dropletPreferences)
        applyStatusBarSideEffects(
            syncPool: prevVisible != nextVisible,
            refreshBackdrop: true,
            refreshTelemetryIfStarted: nextVisible
        )
    }

    /// 按作用域切换状态条明暗反色策略（自动 / 强制暗底白字 / 强制亮底黑字）
    func setStatusBarContrastMode(_ mode: DropletContrastMode, for scope: HostPreferenceScope) {
        if scope == .globalDefault {
            setContrastMode(mode)
            return
        }
        guard resolvedStatusBarPreferences(for: scope).contrastMode != mode else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false, refreshBackdrop: true) { slice in
            slice.contrastMode = mode
        }
    }

    /// 按作用域切换状态条液态玻璃通透程度
    func setStatusBarGlassIntensity(_ intensity: LiquidGlassIntensity, for scope: HostPreferenceScope) {
        if scope == .globalDefault {
            setGlassIntensity(intensity)
            return
        }
        guard resolvedStatusBarPreferences(for: scope).glassIntensity != intensity else { return }
        updateStatusBarSlice(for: scope, persist: true, syncPool: false, refreshBackdrop: false) { slice in
            slice.glassIntensity = intensity
        }
    }

    /// 目录重载时同步清理全局及全部宿主覆写中已失效的自定义宠物 ID
    func reconcileCustomPetReferencesForAllScopes() {
        let validIds = Set(customPets.map(\.id))
        guard dropletPreferences.reconcileMissingCustomPets(validIds: validIds) else { return }
        preferencesStore.save(dropletPreferences)
        syncComposerStatusBarState()
    }

    /// 在指定作用域内原地更新状态条与屋顶萌宠配置并执行必要副作用
    func updateStatusBarSlice(
        for scope: HostPreferenceScope,
        persist: Bool,
        syncPool: Bool,
        refreshBackdrop: Bool = false,
        refreshTelemetryIfStarted: Bool = false,
        _ mutate: (inout StatusBarHostPreferences) -> Void
    ) {
        dropletPreferences.updateStatusBar(for: scope, mutate)
        if persist {
            preferencesStore.save(dropletPreferences)
        }
        applyStatusBarSideEffects(
            syncPool: syncPool,
            refreshBackdrop: refreshBackdrop,
            refreshTelemetryIfStarted: refreshTelemetryIfStarted
        )
    }

    private func applyStatusBarSideEffects(
        syncPool: Bool,
        refreshBackdrop: Bool,
        refreshTelemetryIfStarted: Bool
    ) {
        if syncPool {
            syncComposerStatusBarPool(with: trackedWindow)
            syncTelemetryRunningState(forceRefreshIfStarted: refreshTelemetryIfStarted)
            notifyMenuBarIconIfNeeded()
        }
        refreshComposerStatusBarDisplayModel()
        if refreshBackdrop {
            if resolvedStatusBarPreferences(for: .antigravity).contrastMode == .auto {
                refreshHostThemeIfNeeded()
            }
            recomputeResolvedBackdrop()
            if resolvedStatusBarPreferences(for: .antigravity).contrastMode == .auto {
                scheduleBackdropLuminanceSample(force: true)
            }
        }
    }

    /// 同步计算状态条设置页预览结果（不受桌面显示状态开关门控，支持按宿主作用域预览）
    func evaluateComposerStatusBarPreviewSync(
        snapshot previewSnapshot: TelemetrySnapshot,
        availableWidth: CGFloat,
        isDark: Bool,
        scope: HostPreferenceScope = .globalDefault
    ) -> ComposerStatusBarPreviewResult {
        let resolvedPrefs = resolvedDropletPreferencesForStatusBar(scope: scope)
        if let coordinator = statusBarConfigCoordinator {
            return coordinator.evaluatePreviewSync(
                snapshot: previewSnapshot,
                preferences: resolvedPrefs,
                availableWidth: availableWidth,
                isDark: isDark
            )
        }
        let builtIn = ComposerStatusBarEvaluator.evaluate(
            snapshot: previewSnapshot,
            preferences: resolvedPrefs,
            availableWidth: availableWidth
        )
        return ComposerStatusBarPreviewResult(
            displayModel: builtIn,
            modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
            isCustomized: false,
            errorHint: nil,
            isRunningScript: false
        )
    }

    /// 异步计算状态条设置页预览结果（支持在设置页独立执行一次脚本）
    func evaluateComposerStatusBarPreviewAsync(
        snapshot previewSnapshot: TelemetrySnapshot,
        availableWidth: CGFloat,
        isDark: Bool,
        scope: HostPreferenceScope = .globalDefault
    ) async -> ComposerStatusBarPreviewResult {
        let resolvedPrefs = resolvedDropletPreferencesForStatusBar(scope: scope)
        if let coordinator = statusBarConfigCoordinator {
            return await coordinator.evaluatePreviewAsync(
                snapshot: previewSnapshot,
                preferences: resolvedPrefs,
                availableWidth: availableWidth,
                isDark: isDark
            )
        }
        return evaluateComposerStatusBarPreviewSync(
            snapshot: previewSnapshot,
            availableWidth: availableWidth,
            isDark: isDark,
            scope: scope
        )
    }
}
