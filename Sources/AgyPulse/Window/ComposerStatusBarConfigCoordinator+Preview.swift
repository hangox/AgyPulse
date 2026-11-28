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
                modeTitle: "配置错误（已回退）",
                isCustomized: true,
                errorHint: err,
                isRunningScript: false
            )
        }
        guard let config = cachedConfig, config.isEffectivelyEnabled else {
            return ComposerStatusBarPreviewResult(
                displayModel: builtIn,
                modeTitle: "内置默认",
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
                modeTitle: "JSON 自定义",
                isCustomized: true,
                errorHint: nil,
                isRunningScript: false
            )
        }
        return ComposerStatusBarPreviewResult(
            displayModel: lastScriptResult ?? builtIn,
            modeTitle: "脚本模式",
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
            let message = "预览输入编码失败"
            return ComposerStatusBarPreviewResult(
                displayModel: withFallbackError(base: builtIn, message: message),
                modeTitle: "脚本异常（已回退）",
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
            builtIn: builtIn
        )
    }

    func executePreviewScript(
        command: String,
        config: ComposerStatusBarConfig,
        inputData: Data,
        snapshot: TelemetrySnapshot,
        builtIn: ComposerStatusBarDisplayModel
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
                displayModel: parsed,
                modeTitle: "脚本模式",
                isCustomized: true,
                errorHint: nil,
                isRunningScript: false
            )
        } catch {
            let errText = Self.describeScriptError(error)
            return ComposerStatusBarPreviewResult(
                displayModel: withFallbackError(base: builtIn, message: errText),
                modeTitle: "脚本异常（已回退）",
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
        ComposerStatusBarDisplayModel(
            rows: base.rows,
            style: base.style,
            tooltipText: "\(base.tooltipText)\n[状态条自定义错误，已回退默认] \(message)",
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
            return "脚本命令为空"
        case .launchFailed(let msg):
            return "启动失败: \(msg)"
        case .timedOut(let ms):
            return "执行超时 (\(ms)ms)"
        case .nonZeroExit(let code, let stderr):
            return stderr.isEmpty ? "退出码 \(code)" : "退出码 \(code): \(stderr.prefix(80))"
        case .invalidOutput:
            return "脚本输出格式无效"
        }
    }
}
