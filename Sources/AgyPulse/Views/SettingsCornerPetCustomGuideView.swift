import AgyPulseCore
import SwiftUI

/// 设置页「自定义皮肤与创作指南」分栏：工具条 + 可折叠内置图文教程 + 一键复制双档 AI 提示词
struct SettingsCornerPetCustomGuideView: View {
    let coordinator: CornerPetCoordinator
    let onOpenQuickImport: () -> Void

    @State private var isGuideExpanded = true
    @State private var isJSONSampleExpanded = false
    @State private var copiedKind: CopiedKind?
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var actionFeedbackMessage: String?

    enum CopiedKind: Equatable {
        case imageGen
        case agentBuild
        case jsonSample
    }

    var body: some View {
        Section {
            toolbarRow

            if let actionFeedbackMessage {
                Text(actionFeedbackMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup(isExpanded: $isGuideExpanded) {
                guideContentView
                    .padding(.top, 6)
            } label: {
                Label(
                    L10n.tr("如何生成你的专属大宠物皮肤？（内置教程）", en: "How to Create Custom Corner Pet Skins"),
                    systemImage: "sparkles.rectangle.stack"
                )
                .font(.callout.weight(.medium))
            }
        } header: {
            Text(L10n.tr("自定义皮肤与创作指南", en: "Custom Skins & Guide"))
        } footer: {
            Text(
                L10n.tr(
                    "将自定义角色放入 ~/.config/agypulse/corner-pets/<skin-id>/ 后自动热重载，无需重启或改动源码。",
                    en: "Drop custom skins into ~/.config/agypulse/corner-pets/<skin-id>/ for automatic hot-reload."
                )
            )
        }
    }
}

private extension SettingsCornerPetCustomGuideView {
    var toolbarRow: some View {
        LabeledContent {
            HStack(spacing: 6) {
                Button(L10n.tr("+ 导图建宠", en: "+ Import")) {
                    onOpenQuickImport()
                }
                Button(L10n.tr("打开目录", en: "Folder")) {
                    coordinator.openCustomSkinsDirectory()
                }
                aiPromptMenuButton
                Button(L10n.tr("导出模板", en: "Template")) {
                    handleExportTemplate()
                }
                Button(L10n.tr("重载", en: "Reload")) {
                    coordinator.reloadCustomSkins()
                    showActionFeedback(L10n.tr("已重新扫描自定义皮肤目录", en: "Reloaded custom skins directory"))
                }
            }
            .controlSize(.small)
        } label: {
            Text(L10n.tr("本地皮肤库", en: "Local Skin Library"))
            Text("~/.config/agypulse/corner-pets/")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var aiPromptMenuButton: some View {
        let isPromptCopied = copiedKind == .imageGen || copiedKind == .agentBuild
        return Menu {
            Button(L10n.tr("复制生图提示词（ChatGPT / Gemini / 即梦）", en: "Copy Image-Gen Prompt")) {
                coordinator.copyImageGenAIPrompt()
                markCopied(.imageGen)
            }
            Button(L10n.tr("复制 AI Agent 全自动指令（自动落盘）", en: "Copy AI Agent Build Prompt")) {
                coordinator.copyAgentBuildAIPrompt()
                markCopied(.agentBuild)
            }
        } label: {
            Text(isPromptCopied ? L10n.tr("已复制", en: "Copied") : L10n.tr("复制 AI 提示词", en: "AI Prompt"))
        }
    }

    var guideContentView: some View {
        VStack(alignment: .leading, spacing: 10) {
            guideStepCard(
                number: "1",
                icon: "wand.and.stars",
                title: L10n.tr("用 AI 生成透明底角色图", en: "Generate Transparent Character PNG"),
                detail: L10n.tr(
                    "顶沿主图推荐 768×512（3:2 横版）透明 PNG，正面居中、双爪搭在底部 ~92% 水平隐形窗沿；"
                        + "白色/浅色毛发请务必直接输出透明背景（避免白底去背咬掉绒毛）。",
                    en: "Use a 768x512 transparent PNG with paws along ~92% height; export native alpha for white fur."
                )
            )

            guideStepCard(
                number: "2",
                icon: "square.stack.3d.up",
                title: L10n.tr("按三档能力渐进式入库", en: "3 Progressive Customization Tiers"),
                detail: L10n.tr(
                    "• Tier 1（极简 1 图）：点「+ 导图建宠」拖入 body.png 即用，自动保留原画眼睛与互动反应。\n"
                        + "• Tier 2（顶沿 + 侧探）：再补 side-peek/body.png（512×512，右缘 x=480 贴墙），解锁原生歪头侧探。\n"
                        + "• Tier 3（旗舰骨骼）：补 rig-layers/ 与 eyes 归一化坐标，激活 120Hz 活眼追踪与打字抬爪。",
                    en: "Tier 1: 1 PNG quick skin | Tier 2: add side-peek/body.png | Tier 3: add rig-layers/ + eyes."
                )
            )

            guideStepCard(
                number: "3",
                icon: "bolt.horizontal.circle",
                title: L10n.tr("保存自动热重载，随时微调预览", en: "Save to Hot-Reload Instantly"),
                detail: L10n.tr(
                    "将目录放到 ~/.config/agypulse/corner-pets/<skin-id>/ 即可自动加载生效；"
                        + "若需详细字段说明，目录上层已自动生成 CORNER_PETS_GUIDE.md。",
                    en: "Place under ~/.config/agypulse/corner-pets/<skin-id>/ for hot reload; see CORNER_PETS_GUIDE.md."
                )
            )

            HStack(spacing: 8) {
                Button {
                    coordinator.copyImageGenAIPrompt()
                    markCopied(.imageGen)
                } label: {
                    Label(
                        copiedKind == .imageGen
                            ? L10n.tr("已复制生图提示词", en: "Copied Image Prompt")
                            : L10n.tr("复制生图提示词", en: "Copy Image Prompt"),
                        systemImage: copiedKind == .imageGen ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    coordinator.copyAgentBuildAIPrompt()
                    markCopied(.agentBuild)
                } label: {
                    Label(
                        copiedKind == .agentBuild
                            ? L10n.tr("已复制 Agent 指令", en: "Copied Agent Prompt")
                            : L10n.tr("复制 Agent 全自动指令", en: "Copy Agent Prompt"),
                        systemImage: copiedKind == .agentBuild ? "checkmark" : "terminal"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            DisclosureGroup(isExpanded: $isJSONSampleExpanded) {
                jsonSampleBox
                    .padding(.top, 4)
            } label: {
                Text(L10n.tr("查看极简 skin.json 示例", en: "View Minimal skin.json Example"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    func guideStepCard(number: String, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(SemanticTokens.accent.opacity(0.14))
                    .frame(width: 24, height: 24)
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SemanticTokens.accent)
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(number). \(title)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
        )
    }

    var jsonSampleBox: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(CornerPetCustomSkinTemplates.minimalSkinJSONSample)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )

            Button(copiedKind == .jsonSample ? L10n.tr("已复制示例", en: "Copied") : L10n.tr("复制 JSON", en: "Copy JSON")) {
                coordinator.copyMinimalSkinJSONSample()
                markCopied(.jsonSample)
            }
            .controlSize(.mini)
            .buttonStyle(.bordered)
        }
    }

    func markCopied(_ kind: CopiedKind) {
        copiedKind = kind
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            copiedKind = nil
        }
    }

    func handleExportTemplate() {
        do {
            let dir = try coordinator.exportCustomSkinTemplate()
            showActionFeedback(
                L10n.tr(
                    "已导出示例模板：\(dir.lastPathComponent)（已在访达中选中）",
                    en: "Exported template: \(dir.lastPathComponent)"
                )
            )
        } catch {
            showActionFeedback(error.localizedDescription)
        }
    }

    func showActionFeedback(_ text: String) {
        actionFeedbackMessage = text
    }
}
