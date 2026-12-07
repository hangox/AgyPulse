import AgyPulseCore
import AppKit
import Foundation

/// 导出诊断并拉起 Antigravity 的结果描述
public struct AntigravityDiagnosticLaunchResult: Equatable, Sendable {
    public let artifacts: QuotaDiagnosticArtifacts
    public let savedURL: URL?
    public let openedAntigravity: Bool
}

/// `OverlayViewModel` 的脱敏配额诊断采集、剪贴板导出与 GitHub Issue/PR 直达扩展
extension OverlayViewModel {
    /// 实时采集当前运行态脱敏配额现场并构建 AI/人工双路径诊断产物
    public func captureQuotaDiagnosticArtifacts(userObservation: String = "") async -> QuotaDiagnosticArtifacts {
        let rawPayload = await telemetryService.quotaClient.captureSanitizedDiagnostics()
        let activeModel = TelemetryCopyFormatter.resolvedDisplayModel(
            stats: snapshot.stats,
            fallbackModelLabel: snapshot.preselectedModelLabel,
            emptyPlaceholder: "-"
        )
        let statusBarText = formatRenderedStatusBarSegments(composerStatusBarState.displayModel.segments)
        let context = QuotaDiagnosticContext(
            appVersion: AgyPulseCoreInfo.currentVersion.fullDisplayText,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            activeModel: activeModel,
            showQuotaDecimals: dropletPreferences.showQuotaDecimals,
            statusBarRenderedText: statusBarText,
            userObservation: userObservation,
            rawPayload: rawPayload
        )
        return QuotaDiagnosticReportBuilder.build(context: context)
    }

    /// 方案 A：一键复制脱敏 AI 排障提 PR 提示词（可直接粘贴至 Antigravity / Claude Code / Codex）
    @discardableResult
    public func copyAIDiagnosticPrompt(userObservation: String = "") async -> QuotaDiagnosticArtifacts {
        let artifacts = await captureQuotaDiagnosticArtifacts(userObservation: userObservation)
        writeTextToGeneralPasteboard(artifacts.aiPRPromptMarkdown)
        return artifacts
    }

    /// 方案 A 联动：将脱敏 AI 提示词保存至下载目录、写入剪贴板并激活 Antigravity 宿主窗口（不改动既有会话）
    @discardableResult
    public func exportAndOpenAntigravityForPR(
        userObservation: String = ""
    ) async -> AntigravityDiagnosticLaunchResult {
        let artifacts = await captureQuotaDiagnosticArtifacts(userObservation: userObservation)
        writeTextToGeneralPasteboard(artifacts.aiPRPromptMarkdown)
        let savedURL = saveDiagnosticMarkdownToDownloads(artifacts: artifacts)
        let opened = activateAntigravityHostApplication()
        return AntigravityDiagnosticLaunchResult(
            artifacts: artifacts,
            savedURL: savedURL,
            openedAntigravity: opened
        )
    }

    /// 方案 B-1：无 AI 场景一键复制完整脱敏 JSON 并打开预填的 GitHub Issue 页面
    @discardableResult
    public func openGitHubIssueWithDiagnostics(userObservation: String = "") async -> QuotaDiagnosticArtifacts {
        let artifacts = await captureQuotaDiagnosticArtifacts(userObservation: userObservation)
        writeTextToGeneralPasteboard(artifacts.sanitizedJSON)
        NSWorkspace.shared.open(artifacts.githubIssueURL)
        return artifacts
    }

    /// 方案 B-2：无 AI 场景自动复制含脱敏快照的 PR 正文模板并打开 GitHub Compare/PR 创建页
    @discardableResult
    public func openGitHubPRWithDiagnostics(userObservation: String = "") async -> QuotaDiagnosticArtifacts {
        let artifacts = await captureQuotaDiagnosticArtifacts(userObservation: userObservation)
        writeTextToGeneralPasteboard(artifacts.githubPRBodyMarkdown)
        NSWorkspace.shared.open(artifacts.githubComparePRURL)
        return artifacts
    }
}

private extension OverlayViewModel {
    func formatRenderedStatusBarSegments(_ segments: [ComposerStatusBarSegment]) -> String {
        guard !segments.isEmpty else { return "-" }
        return segments.map { segment in
            var parts: [String] = []
            if !segment.label.isEmpty { parts.append(segment.label) }
            if !segment.value.isEmpty { parts.append(segment.value) }
            if let detail = segment.detail, !detail.isEmpty { parts.append(detail) }
            return parts.joined(separator: " ")
        }.joined(separator: " | ")
    }

    func writeTextToGeneralPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func saveDiagnosticMarkdownToDownloads(artifacts: QuotaDiagnosticArtifacts) -> URL? {
        guard let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            return nil
        }
        let baseName = artifacts.suggestedFileName.replacingOccurrences(of: ".json", with: "-ai-pr.md")
        let targetURL = downloadsDir.appendingPathComponent(baseName, isDirectory: false)
        do {
            try artifacts.aiPRPromptMarkdown.write(to: targetURL, atomically: true, encoding: .utf8)
            return targetURL
        } catch {
            return nil
        }
    }

    func activateAntigravityHostApplication() -> Bool {
        if let running = NSWorkspace.shared.runningApplications.first(
            where: { $0.bundleIdentifier == AntigravityWindowTracker.targetBundleIdentifier && !$0.isTerminated }
        ) {
            return running.activate(options: [.activateAllWindows])
        }
        if let appURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: AntigravityWindowTracker.targetBundleIdentifier
        ) {
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            return true
        }
        return false
    }
}
