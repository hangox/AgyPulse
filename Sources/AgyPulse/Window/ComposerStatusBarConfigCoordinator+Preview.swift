import AgyPulseCore
import Foundation

/// 设置页状态条预览求值结果（携带模式徽章、错误回退信息与脚本执行状态）
struct ComposerStatusBarPreviewResult: Equatable {
    let displayModel: ComposerStatusBarDisplayModel
    let modeTitle: String
    let isCustomized: Bool
    let errorHint: String?
    let isRunningScript: Bool
}

extension ComposerStatusBarConfigCoordinator {
    /// 同步计算预览结果：不受 Antigravity 前台开关门控，供设置舞台首帧立即渲染
    func evaluatePreviewSync(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        isDark: Bool
    ) -> ComposerStatusBarPreviewResult {
        _ = isDark
        let builtIn = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth
        )
        if let err = cachedConfigError {
            return ComposerStatusBarPreviewResult(
                displayModel: withFallbackError(base: builtIn, message: err),
                modeTitle: L10n.tr("配置错误（已回退）", en: "Config Error (Fallback)"),
                isCustomized: true,
                errorHint: err,
                isRunningScript: false
            )
        }
        guard let config = cachedConfig, config.isEffectivelyEnabled else {
            return ComposerStatusBarPreviewResult(
                displayModel: builtIn,
                modeTitle: L10n.tr("内置默认", en: "Built-in Default"),
                isCustomized: false,
                errorHint: nil,
                isRunningScript: false
            )
        }
        guard config.trimmedCommand != nil else {
            let model = ComposerStatusBarDeclarativeRenderer.render(
                config: config,
                snapshot: snapshot,
                preferences: preferences,
                availableWidth: availableWidth
            )
            return ComposerStatusBarPreviewResult(
                displayModel: model,
                modeTitle: L10n.tr("JSON 自定义", en: "JSON Custom"),
                isCustomized: true,
                errorHint: nil,
                isRunningScript: false
            )
        }
        let uiScale = CGFloat(DropletDisplayPreferences.clampStatusBarScale(preferences.statusBarScale))
        return ComposerStatusBarPreviewResult(
            displayModel: lastScriptResult?.withScaledStyle(uiScale) ?? builtIn,
            modeTitle: L10n.tr("脚本模式", en: "Script Mode"),
            isCustomized: true,
            errorHint: nil,
            isRunningScript: true
        )
    }

    /// 异步执行预览求值：在脚本模式下按预览快照独立执行一次脚本，绝不污染桌面状态条缓存
    func evaluatePreviewAsync(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        isDark: Bool
    ) async -> ComposerStatusBarPreviewResult {
        let syncResult = evaluatePreviewSync(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth,
            isDark: isDark
        )
        guard syncResult.isRunningScript,
              let config = cachedConfig,
              config.isEffectivelyEnabled,
              let command = config.trimmedCommand else {
            return syncResult
        }

        let builtIn = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth
        )
        let inputPayload = ComposerStatusBarScriptInput.make(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth,
            isDark: isDark
        )
        guard let inputData = try? JSONEncoder().encode(inputPayload) else {
            let message = L10n.tr("预览输入编码失败", en: "Failed to encode preview input")
            return ComposerStatusBarPreviewResult(
                displayModel: withFallbackError(base: builtIn, message: message),
                modeTitle: L10n.tr("脚本异常（已回退）", en: "Script Error (Fallback)"),
                isCustomized: true,
                errorHint: message,
                isRunningScript: false
            )
        }
        return await executePreviewScript(
            command: command,
            config: config,
            inputData: inputData,
            snapshot: snapshot,
            builtIn: builtIn,
            uiScale: CGFloat(DropletDisplayPreferences.clampStatusBarScale(preferences.statusBarScale))
        )
    }

    func executePreviewScript(
        command: String,
        config: ComposerStatusBarConfig,
        inputData: Data,
        snapshot: TelemetrySnapshot,
        builtIn: ComposerStatusBarDisplayModel,
        uiScale: CGFloat = 1.0
    ) async -> ComposerStatusBarPreviewResult {
        let baseStyle = config.style?.resolvedStyleSpec() ?? .defaultStyle
        do {
            let stdout = try await scriptRunner.execute(
                command: command,
                inputJSON: inputData,
                timeoutMs: config.clampedTimeoutMs,
                configDirectory: configDirURL
            )
            guard let parsed = ComposerStatusBarScriptOutput.parseStdout(
                stdout,
                fallbackActivity: snapshot.stats.liveActivity.state,
                fallbackTooltip: builtIn.tooltipText,
                baseStyle: baseStyle
            ) else {
                throw ComposerStatusBarScriptError.invalidOutput
            }
            return ComposerStatusBarPreviewResult(
                displayModel: parsed.withScaledStyle(uiScale),
                modeTitle: L10n.tr("脚本模式", en: "Script Mode"),
                isCustomized: true,
                errorHint: nil,
                isRunningScript: false
            )
        } catch {
            let errText = Self.describeScriptError(error)
            return ComposerStatusBarPreviewResult(
                displayModel: withFallbackError(base: builtIn, message: errText),
                modeTitle: L10n.tr("脚本异常（已回退）", en: "Script Error (Fallback)"),
                isCustomized: true,
                errorHint: errText,
                isRunningScript: false
            )
        }
    }

    func withFallbackError(
        base: ComposerStatusBarDisplayModel,
        message: String
    ) -> ComposerStatusBarDisplayModel {
        let prefix = L10n.tr(
            "[状态条自定义错误，已回退默认]",
            en: "[Status bar custom error, using default]"
        )
        return ComposerStatusBarDisplayModel(
            rows: base.rows,
            style: base.style,
            tooltipText: "\(base.tooltipText)\n\(prefix) \(message)",
            activityState: base.activityState,
            source: .fallbackFromError(message)
        )
    }

    static func describeScriptError(_ error: Error) -> String {
        guard let scriptErr = error as? ComposerStatusBarScriptError else {
            return error.localizedDescription
        }
        switch scriptErr {
        case .emptyCommand:
            return L10n.tr("脚本命令为空", en: "Script command is empty")
        case .launchFailed(let msg):
            return L10n.tr("启动失败: \(msg)", en: "Launch failed: \(msg)")
        case .timedOut(let ms):
            return L10n.tr("执行超时 (\(ms)ms)", en: "Timed out (\(ms)ms)")
        case .nonZeroExit(let code, let stderr):
            return stderr.isEmpty
                ? L10n.tr("退出码 \(code)", en: "Exit code \(code)")
                : L10n.tr("退出码 \(code): \(stderr.prefix(80))", en: "Exit code \(code): \(stderr.prefix(80))")
        case .invalidOutput:
            return L10n.tr("脚本输出格式无效", en: "Invalid script output format")
        }
    }
}
