import AgyPulseCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 「权限与数据」页的脱敏诊断、AI 一键提 PR 与无 AI 直达 GitHub Issue/PR 表单分节
struct SettingsDiagnosticsSectionView: View {
    let viewModel: OverlayViewModel

    @State private var observationText = ""
    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var previewJSON: String?
    @State private var isPreviewExpanded = false

    var body: some View {
        Section {
            TextField(
                L10n.tr("现象补充（可选）", en: "Observation (Optional)"),
                text: $observationText,
                prompt: Text(
                    L10n.tr(
                        "例如：官方 5h 剩 85%，状态条显示 6.3%",
                        en: "e.g. Official 5h shows 85%, bar shows 6.3%"
                    )
                )
            )
            .textFieldStyle(.roundedBorder)

            aiActionsRow
            nonAIAndExportRow

            if let previewJSON {
                DisclosureGroup(
                    L10n.tr("预览脱敏 JSON（零 Token / 零邮箱 / 零隐私）", en: "Preview Sanitized JSON"),
                    isExpanded: $isPreviewExpanded
                ) {
                    TextEditor(text: .constant(previewJSON))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(minHeight: 150, maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(L10n.tr("问题诊断、AI 修复与提 PR", en: "Diagnostics, AI Fix & Pull Request"))
        } footer: {
            Text(
                L10n.tr(
                    "自动剥离 csrfToken、账号邮箱与个人路径；有 AI 可粘贴提示词自动排查并提 PR，无 AI 也可直接在 GitHub 提交反馈或 PR。",
                    en: "Automatically strips csrfToken, email, and user paths. Use the AI prompt or submit directly on GitHub."
                )
            )
        }
    }
}

private extension SettingsDiagnosticsSectionView {
    var aiActionsRow: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button(L10n.tr("复制 AI 排障提 PR 提示词", en: "Copy AI Fix/PR Prompt")) {
                    runDiagnosticAction {
                        let artifacts = await viewModel.copyAIDiagnosticPrompt(userObservation: observationText)
                        previewJSON = artifacts.sanitizedJSON
                        statusMessage = L10n.tr(
                            "已复制 AI 排障提 PR 提示词与脱敏快照，可直接粘贴给 Antigravity / Claude Code / Codex。",
                            en: "Copied sanitized AI prompt to clipboard for Antigravity, Claude Code, or Codex."
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isWorking)

                Button(L10n.tr("去 Antigravity 排查", en: "Open in Antigravity")) {
                    runDiagnosticAction {
                        let res = await viewModel.exportAndOpenAntigravityForPR(userObservation: observationText)
                        previewJSON = res.artifacts.sanitizedJSON
                        let savedHint = res.savedURL.map { " (\($0.lastPathComponent))" } ?? ""
                        statusMessage = res.openedAntigravity
                            ? L10n.tr(
                                "已复制提示词并导出至下载目录\(savedHint)，已切换至 Antigravity，按 ⌘V 粘贴即可排查并提 PR。",
                                en: "Copied prompt & saved\(savedHint). Switched to Antigravity; paste with ⌘V."
                            )
                            : L10n.tr(
                                "已复制提示词并导出至下载目录\(savedHint)，打开任意 AI 编程工具粘贴即可。",
                                en: "Copied prompt & saved\(savedHint). Paste into your AI coding assistant."
                            )
                    }
                }
                .controlSize(.small)
                .disabled(isWorking)
            }
        } label: {
            Text(L10n.tr("使用 AI 自动定位并提 PR", en: "Fix & PR with AI"))
            Text(L10n.tr("包含原始配额双接口 JSON、仓库路径与测试规范", en: "Bundles raw quota JSON, repo pointers & test instructions"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var nonAIAndExportRow: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button(L10n.tr("直接提 GitHub Issue", en: "Open GitHub Issue")) {
                    runDiagnosticAction {
                        let artifacts = await viewModel.openGitHubIssueWithDiagnostics(userObservation: observationText)
                        previewJSON = artifacts.sanitizedJSON
                        statusMessage = L10n.tr(
                            "已复制完整脱敏 JSON 并打开 GitHub 新建 Issue 页面。",
                            en: "Copied full sanitized JSON and opened GitHub Issue page."
                        )
                    }
                }
                .controlSize(.small)
                .disabled(isWorking)

                Button(L10n.tr("直接提 PR…", en: "Open GitHub PR…")) {
                    runDiagnosticAction {
                        let artifacts = await viewModel.openGitHubPRWithDiagnostics(userObservation: observationText)
                        previewJSON = artifacts.sanitizedJSON
                        statusMessage = L10n.tr(
                            "已复制带脱敏诊断快照的 PR 正文模板，并打开 GitHub Compare/PR 页面。",
                            en: "Copied PR body template with sanitized JSON and opened GitHub Compare."
                        )
                    }
                }
                .controlSize(.small)
                .disabled(isWorking)

                Button(L10n.tr("导出脱敏 JSON…", en: "Export JSON…")) {
                    runDiagnosticAction {
                        let artifacts = await viewModel.captureQuotaDiagnosticArtifacts(userObservation: observationText)
                        previewJSON = artifacts.sanitizedJSON
                        isPreviewExpanded = true
                        presentSavePanel(artifacts: artifacts)
                    }
                }
                .controlSize(.small)
                .disabled(isWorking)
            }
        } label: {
            Text(L10n.tr("无 AI 直接反馈或提 PR", en: "No-AI Issue & PR"))
            Text(L10n.tr("在设置页直接发起 GitHub Issue / PR 或导出 JSON", en: "Submit Issue/PR directly on GitHub or export JSON"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    func runDiagnosticAction(_ work: @escaping @MainActor () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            await work()
        }
    }

    func presentSavePanel(artifacts: QuotaDiagnosticArtifacts) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = artifacts.suggestedFileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            statusMessage = L10n.tr("已取消导出。", en: "Export cancelled.")
            return
        }
        do {
            try artifacts.sanitizedJSON.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = L10n.tr("已导出脱敏诊断文件：\(url.lastPathComponent)", en: "Saved: \(url.lastPathComponent)")
        } catch {
            statusMessage = L10n.tr("导出失败：\(error.localizedDescription)", en: "Export failed: \(error.localizedDescription)")
        }
    }
}
