import AgyPulseCore
import Darwin
import Foundation

/// 管理 ~/.config/agypulse/statusline.json 热重载监听与外部 command 脚本单飞行节流调度
@MainActor
final class ComposerStatusBarConfigCoordinator {
    struct ModeSummary: Equatable {
        let title: String
        let isCustomized: Bool
        let errorHint: String?
    }

    struct EvaluationRequest {
        let snapshot: TelemetrySnapshot
        let preferences: DropletDisplayPreferences
        let availableWidth: CGFloat
        let isDark: Bool
        let isActiveOnScreen: Bool
        let metricsPolicy: any HostMetricsPolicy
    }

    struct ScriptExecutionParams {
        let command: String
        let config: ComposerStatusBarConfig
        let fingerprint: String
        let request: EvaluationRequest
    }

    var onNeedsDisplayRefresh: (() -> Void)?
    private(set) var configRevision: Int = 0

    private let homeDir: URL
    let configDirURL: URL
    private let configFileURL: URL
    let scriptRunner = ComposerStatusBarScriptRunner()

    private var dirWatchSource: DispatchSourceFileSystemObject?
    private var debounceReloadTask: Task<Void, Never>?

    var cachedConfig: ComposerStatusBarConfig?
    var cachedConfigError: String?
    private var lastObservedConfigExists = false
    private var cachedFileSignature: String?

    private var lastScriptFingerprint: String?
    var lastScriptResult: ComposerStatusBarDisplayModel?
    private var lastScriptError: String?
    private var consecutiveScriptFailures = 0
    private var lastScriptLaunchNs: UInt64 = 0

    private var activeScriptTask: Task<Void, Never>?
    private var throttleWakeTask: Task<Void, Never>?
    private var pendingScriptParams: ScriptExecutionParams?

    init(homeDir: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDir = homeDir
        self.configDirURL = ComposerStatusBarConfigPaths.defaultDirectoryURL(homeDir: homeDir)
        self.configFileURL = ComposerStatusBarConfigPaths.configFileURL(homeDir: homeDir)
    }

    var activeModeSummary: ModeSummary {
        if let cachedConfigError {
            return ModeSummary(
                title: L10n.tr("配置错误（已回退）", en: "Config Error (Fallback)"),
                isCustomized: true, errorHint: cachedConfigError
            )
        }
        guard let config = cachedConfig, config.isEffectivelyEnabled else {
            return ModeSummary(
                title: L10n.tr("内置默认", en: "Built-in Default"),
                isCustomized: false, errorHint: nil
            )
        }
        if config.trimmedCommand != nil {
            if let lastScriptError {
                return ModeSummary(
                    title: L10n.tr("脚本异常（已回退）", en: "Script Error (Fallback)"),
                    isCustomized: true, errorHint: lastScriptError
                )
            }
            return ModeSummary(
                title: L10n.tr("脚本模式", en: "Script Mode"),
                isCustomized: true, errorHint: nil
            )
        }
        return ModeSummary(
            title: L10n.tr("JSON 自定义", en: "Custom JSON"),
            isCustomized: true, errorHint: nil
        )
    }

    func start() {
        ensureDirectoryWatcherIfExists()
        reloadFromDisk(notifyIfChanged: false)
    }

    func stop() {
        stopDirectoryWatcher()
        debounceReloadTask?.cancel()
        debounceReloadTask = nil
        activeScriptTask?.cancel()
        activeScriptTask = nil
        throttleWakeTask?.cancel()
        throttleWakeTask = nil
        pendingScriptParams = nil
    }

    func pollConfigExistenceIfNeeded() {
        let exists = FileManager.default.fileExists(atPath: configFileURL.path)
        let currentSig = computeObservedSignature(configExists: exists)
        if exists != lastObservedConfigExists || currentSig != cachedFileSignature {
            ensureDirectoryWatcherIfExists()
            reloadFromDisk(notifyIfChanged: true)
        } else if exists && dirWatchSource == nil {
            ensureDirectoryWatcherIfExists()
        }
    }

    func reloadNow() {
        ensureDirectoryWatcherIfExists()
        reloadFromDisk(notifyIfChanged: true)
    }

    func evaluate(
        snapshot: TelemetrySnapshot,
        preferences: DropletDisplayPreferences,
        availableWidth: CGFloat,
        isDark: Bool,
        isActiveOnScreen: Bool,
        metricsPolicy: any HostMetricsPolicy = AntigravityMetricsPolicy.shared
    ) -> ComposerStatusBarDisplayModel {
        let builtIn = ComposerStatusBarEvaluator.evaluate(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth,
            metricsPolicy: metricsPolicy
        )
        if let err = cachedConfigError {
            return withFallbackError(base: builtIn, message: err)
        }
        guard let config = cachedConfig, config.isEffectivelyEnabled else {
            return builtIn
        }
        guard let command = config.trimmedCommand else {
            return ComposerStatusBarDeclarativeRenderer.render(
                config: config,
                snapshot: snapshot,
                preferences: preferences,
                availableWidth: availableWidth,
                metricsPolicy: metricsPolicy
            )
        }
        let req = EvaluationRequest(
            snapshot: snapshot,
            preferences: preferences,
            availableWidth: availableWidth,
            isDark: isDark,
            isActiveOnScreen: isActiveOnScreen,
            metricsPolicy: metricsPolicy
        )
        return evaluateCommandMode(command: command, config: config, builtIn: builtIn, request: req)
    }
}

private extension ComposerStatusBarConfigCoordinator {
    func evaluateCommandMode(
        command: String,
        config: ComposerStatusBarConfig,
        builtIn: ComposerStatusBarDisplayModel,
        request: EvaluationRequest
    ) -> ComposerStatusBarDisplayModel {
        let fingerprint = buildScriptFingerprint(request: request)
        if request.isActiveOnScreen && fingerprint != lastScriptFingerprint {
            let params = ScriptExecutionParams(
                command: command,
                config: config,
                fingerprint: fingerprint,
                request: request
            )
            scheduleScriptExecution(params)
        }
        if let err = lastScriptError {
            return withFallbackError(base: builtIn, message: err)
        }
        let uiScale = CGFloat(DropletDisplayPreferences.clampStatusBarScale(request.preferences.statusBarScale))
        return lastScriptResult?.withScaledStyle(uiScale) ?? builtIn
    }

    func buildScriptFingerprint(request: EvaluationRequest) -> String {
        let snapshot = request.snapshot
        let showDecimals = request.preferences.showQuotaDecimals
        let quotaKey = snapshot.quotas
            .map { "\($0.id):\(TelemetryCopyFormatter.formatQuotaPercent($0.remainingPct, showDecimals: showDecimals))" }
            .joined(separator: ",")
        let cacheFreshness = request.metricsPolicy.evaluateCacheFreshness(
            stats: snapshot.stats, profile: snapshot.cacheTTLProfile, now: Date()
        )
        let bucketWidth = Int((request.availableWidth / 8.0).rounded()) * 8
        return [
            snapshot.conversationId,
            snapshot.stats.stepsFingerprint,
            snapshot.stats.liveActivity.state.rawValue,
            cacheFreshness?.isLikelyExpired == true ? "stale" : "fresh",
            snapshot.preselectedModelLabel ?? "",
            quotaKey,
            showDecimals ? "q1" : "q0",
            L10n.resolvedLanguage.rawValue,
            "\(bucketWidth)",
            request.isDark ? "dark" : "light",
            cachedFileSignature ?? "",
        ].joined(separator: "|")
    }

    func scheduleScriptExecution(_ params: ScriptExecutionParams) {
        pendingScriptParams = params
        if activeScriptTask != nil { return }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let minGapNs = UInt64(params.config.clampedMinIntervalMs) * 1_000_000
        let elapsedNs = nowNs >= lastScriptLaunchNs ? (nowNs - lastScriptLaunchNs) : minGapNs
        if elapsedNs < minGapNs {
            if throttleWakeTask == nil {
                let waitNs = minGapNs - elapsedNs
                throttleWakeTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: waitNs)
                    guard !Task.isCancelled, let self else { return }
                    self.throttleWakeTask = nil
                    if let queued = self.pendingScriptParams {
                        self.scheduleScriptExecution(queued)
                    }
                }
            }
            return
        }

        throttleWakeTask?.cancel()
        throttleWakeTask = nil
        guard let next = pendingScriptParams else { return }
        pendingScriptParams = nil
        launchScriptTask(next)
    }

    func launchScriptTask(_ params: ScriptExecutionParams) {
        lastScriptLaunchNs = DispatchTime.now().uptimeNanoseconds
        lastScriptFingerprint = params.fingerprint

        let req = params.request
        let inputPayload = ComposerStatusBarScriptInput.make(
            snapshot: req.snapshot,
            preferences: req.preferences,
            availableWidth: req.availableWidth,
            isDark: req.isDark
        )
        guard let inputData = try? JSONEncoder().encode(inputPayload) else { return }

        let fallbackTooltip = ComposerStatusBarEvaluator.evaluate(
            snapshot: req.snapshot,
            preferences: req.preferences,
            availableWidth: req.availableWidth,
            metricsPolicy: req.metricsPolicy
        ).tooltipText

        activeScriptTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.handleScriptTaskFinished() }
            await self.runAndApplyScript(params: params, inputData: inputData, fallbackTooltip: fallbackTooltip)
        }
    }

    func handleScriptTaskFinished() {
        activeScriptTask = nil
        if let queued = pendingScriptParams, queued.fingerprint != lastScriptFingerprint {
            scheduleScriptExecution(queued)
        }
    }

    func runAndApplyScript(
        params: ScriptExecutionParams,
        inputData: Data,
        fallbackTooltip: String
    ) async {
        let baseStyle = params.config.style?.resolvedStyleSpec() ?? .defaultStyle
        do {
            let stdout = try await scriptRunner.execute(
                command: params.command,
                inputJSON: inputData,
                timeoutMs: params.config.clampedTimeoutMs,
                configDirectory: configDirURL
            )
            guard let parsed = ComposerStatusBarScriptOutput.parseStdout(
                stdout,
                fallbackActivity: params.request.snapshot.stats.liveActivity.state,
                fallbackTooltip: fallbackTooltip,
                baseStyle: baseStyle
            ) else {
                throw ComposerStatusBarScriptError.invalidOutput
            }
            consecutiveScriptFailures = 0
            lastScriptError = nil
            lastScriptResult = parsed
        } catch {
            consecutiveScriptFailures += 1
            lastScriptError = Self.describeScriptError(error)
            if consecutiveScriptFailures >= 2 { lastScriptResult = nil }
        }
        onNeedsDisplayRefresh?()
    }

    func reloadFromDisk(notifyIfChanged: Bool) {
        let exists = FileManager.default.fileExists(atPath: configFileURL.path)
        let signature = computeObservedSignature(configExists: exists)
        guard exists != lastObservedConfigExists || signature != cachedFileSignature else { return }

        lastObservedConfigExists = exists
        cachedFileSignature = signature
        resetScriptRuntimeCache()
        configRevision &+= 1

        if !exists {
            cachedConfig = nil
            cachedConfigError = nil
        } else {
            do {
                let data = try Data(contentsOf: configFileURL)
                cachedConfig = try ComposerStatusBarConfig.decode(from: data)
                cachedConfigError = nil
            } catch {
                cachedConfig = nil
                cachedConfigError = L10n.tr(
                    "JSON 解析失败: \(error.localizedDescription)",
                    en: "JSON parse failed: \(error.localizedDescription)"
                )
            }
        }
        if notifyIfChanged { onNeedsDisplayRefresh?() }
    }

    func resetScriptRuntimeCache() {
        lastScriptFingerprint = nil
        lastScriptResult = nil
        lastScriptError = nil
        consecutiveScriptFailures = 0
    }

    func computeObservedSignature(configExists: Bool) -> String {
        guard configExists else { return "none" }
        var parts = [fileModStamp(for: configFileURL)]
        if let scriptURL = cachedConfig?.resolvedCommandScriptURL(configDir: configDirURL) {
            parts.append(fileModStamp(for: scriptURL))
        }
        return parts.joined(separator: "|")
    }

    func fileModStamp(for url: URL) -> String {
        guard let meta = FastFileStat.read(path: url.path) else {
            return "missing"
        }
        return "\(meta.mtimeSec):\(meta.fileSize)"
    }

    func ensureDirectoryWatcherIfExists() {
        let dirExists = FileManager.default.fileExists(atPath: configDirURL.path)
        if !dirExists { stopDirectoryWatcher(); return }
        guard dirWatchSource == nil else { return }

        let fd = Darwin.open(configDirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduleDebouncedDirectoryReload()
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        dirWatchSource = source
        source.resume()
    }

    func stopDirectoryWatcher() {
        dirWatchSource?.cancel()
        dirWatchSource = nil
    }

    func scheduleDebouncedDirectoryReload() {
        debounceReloadTask?.cancel()
        debounceReloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reloadFromDisk(notifyIfChanged: true)
        }
    }
}
