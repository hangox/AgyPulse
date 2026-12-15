import AgyPulseCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 「权限与数据」页的原生 `.ips` 崩溃日志脱敏诊断、摘要复制、导出 JSON 与 GitHub Issue 上报分节
struct SettingsCrashDiagnosticsSectionView: View {
    var crashCoordinator: CrashReportCoordinator = .shared

    @State private var statusMessage: String?
    @State private var previewJSON: String?
    @State private var isPreviewExpanded = false

    var body: some View {
        Section {
            statusHeaderRow

            if let latest = crashCoordinator.latestCrash {
                latestCrashOverviewRow(latest)
                actionsRow(latest)
            }

            if let previewJSON {
                DisclosureGroup(
                    L10n.tr(
                        "预览脱敏崩溃 JSON（零路径 / 零邮箱 / 零个人隐私）",
                        en: "Preview Sanitized Crash JSON"
                    ),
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
            Text(L10n.tr("崩溃诊断与日志导出", en: "Crash Diagnostics & Export"))
        } footer: {
            Text(
                L10n.tr(
                    "仅扫描 macOS 系统 DiagnosticReports 内的原生 `.ips` 文件，仅提取异常类型与脱敏函数栈，自动剔除用户路径与隐私信息。",
                    en: "Scans native `.ips` files in macOS DiagnosticReports, keeping only exception info and sanitized stack frames."
                )
            )
        }
        .task {
            await crashCoordinator.refreshRecentCrashes()
        }
    }
}

private extension SettingsCrashDiagnosticsSectionView {
    var statusHeaderRow: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if crashCoordinator.isScanning {
                    ProgressView()
                        .controlSize(.small)
                }
                Button(L10n.tr("刷新检查", en: "Refresh")) {
                    Task {
                        await crashCoordinator.refreshRecentCrashes()
                    }
                }
                .controlSize(.small)
                .disabled(crashCoordinator.isScanning)
            }
        } label: {
            let count = crashCoordinator.recentCrashes.count
            Text(L10n.tr("最近 14 天崩溃记录", en: "Crashes in Last 14 Days"))
            Text(
                count == 0
                    ? L10n.tr("未检测到 AgyPulse 崩溃报告", en: "No AgyPulse crash reports detected")
                    : L10n.tr(
                        "共检测到 \(count) 条原生 `.ips` 崩溃报告",
                        en: "Detected \(count) native `.ips` crash report(s)"
                    )
            )
                .font(.caption)
                .foregroundStyle(count == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
    }

    func latestCrashOverviewRow(_ summary: SanitizedCrashSummary) -> some View {
        let versionLabel = summary.build.isEmpty
            ? summary.appVersion
            : "\(summary.appVersion) (\(summary.build))"
        let topFrame = summary.topAppFrame ?? "-"

        return LabeledContent {
            Text(summary.fingerprint)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        } label: {
            Text("\(summary.exceptionType) / \(summary.exceptionSignal)")
                .font(.subheadline.weight(.medium))
            Text(
                L10n.tr(
                    "版本 \(versionLabel) · \(summary.timestamp) · 顶层帧：\(topFrame)",
                    en: "Version \(versionLabel) · \(summary.timestamp) · Top frame: \(topFrame)"
                )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    func actionsRow(_ summary: SanitizedCrashSummary) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button(L10n.tr("复制脱敏崩溃摘要", en: "Copy Sanitized Summary")) {
                    let artifacts = crashCoordinator.copyCrashSummary(summary)
                    previewJSON = artifacts.sanitizedJSON
                    statusMessage = L10n.tr(
                        "已复制脱敏崩溃摘要（Fingerprint: \(summary.fingerprint)）到剪贴板。",
                        en: "Copied sanitized crash summary (Fingerprint: \(summary.fingerprint)) to clipboard."
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(L10n.tr("提交崩溃 Issue", en: "Submit Crash Issue")) {
                    let artifacts = crashCoordinator.openGitHubIssue(for: summary)
                    previewJSON = artifacts.sanitizedJSON
                    statusMessage = L10n.tr(
                        "已复制脱敏崩溃摘要并打开 GitHub 新建 Issue 页面。",
                        en: "Copied sanitized crash summary and opened GitHub Issue page."
                    )
                }
                .controlSize(.small)

                Button(L10n.tr("导出脱敏 JSON…", en: "Export JSON…")) {
                    let artifacts = crashCoordinator.buildDiagnosticArtifacts(for: summary)
                    previewJSON = artifacts.sanitizedJSON
                    isPreviewExpanded = true
                    presentSavePanel(artifacts: artifacts)
                }
                .controlSize(.small)
            }
        } label: {
            Text(L10n.tr("最近一次崩溃操作", en: "Latest Crash Actions"))
            Text(
                L10n.tr(
                    "可预览或导出完整脱敏 JSON，或直接附带栈摘要前往 GitHub 反馈",
                    en: "Preview/export full sanitized JSON or file a pre-filled GitHub Issue"
                )
            )
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    func presentSavePanel(artifacts: CrashDiagnosticArtifacts) {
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
            statusMessage = L10n.tr("已导出脱敏崩溃文件：\(url.lastPathComponent)", en: "Saved: \(url.lastPathComponent)")
        } catch {
            statusMessage = L10n.tr("导出失败：\(error.localizedDescription)", en: "Export failed: \(error.localizedDescription)")
        }
    }
}
