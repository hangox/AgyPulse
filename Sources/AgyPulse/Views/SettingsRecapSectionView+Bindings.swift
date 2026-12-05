import AgyPulseCore
import SwiftUI

/// SettingsRecapSectionView 的表单双向绑定、文案与时长匹配扩展
extension SettingsRecapSectionView {
    func sectionFooterText(for prefs: SessionRecapPreferences) -> String {
        guard prefs.isEnabled else {
            return L10n.tr(
                "关闭后，切会话仅在头顶展示 1.8s 紧凑单行切换微胶囊。",
                en: "When disabled, switching sessions only shows a 1.8s single-line switch pill."
            )
        }
        switch prefs.engineMode {
        case .antigravityCLI:
            return L10n.tr(
                "默认持续展示至发出第一条新消息后自动收起；通过独立会话目录调用 agy，不污染历史列表，未缓存时 0ms 先出本地问/答卡片。",
                en: "Stays visible until your first new message; runs agy in an isolated directory without polluting history, "
                    + "and shows a local Q/A card at 0ms when uncached."
            )
        case .codexCLI:
            return L10n.tr(
                "默认持续展示至发出第一条新消息后自动收起；通过无痕模式（--ephemeral）及最低思考档调用 codex，仅消耗 Codex 额度不占 Antigravity 配额，未缓存时 0ms 先出本地问/答卡片。",
                en: "Stays visible until your first new message; runs codex in ephemeral mode with low effort using your Codex quota "
                    + "instead of Antigravity quota, showing a local Q/A card at 0ms when uncached."
            )
        case .openAICompatible:
            return L10n.tr(
                "默认持续展示至发出第一条新消息后自动收起；"
                    + "支持云端接口或 Ollama / LM Studio / MLX 等本地模型"
                    + "（如 gemma3:4b、qwen2.5:3b），本地服务可留空 API Key。",
                en: "Stays visible until your first new message; works with cloud endpoints or "
                    + "local servers such as Ollama / LM Studio / MLX (e.g. gemma3:4b, qwen2.5:3b) without an API Key."
                    + "(e.g. gemma3:4b, qwen2.5:3b) without an API Key."
            )
        case .localOnly:
            return L10n.tr(
                "默认持续展示至发出第一条新消息后自动收起；纯离线提取最近提问与最后动作落点，0ms 秒出且零额外消耗。",
                en: "Stays visible until your first new message; extracts the latest prompt and last action offline "
                    + "at 0ms with zero extra cost."
            )
        }
    }

    var enabledBinding: Binding<Bool> {
        Binding(get: { viewModel.recapPreferences.isEnabled }, set: { viewModel.setRecapEnabled($0) })
    }

    var holdOptionBinding: Binding<SessionRecapHoldOption> {
        Binding(
            get: { SessionRecapHoldOption.from(preferences: viewModel.recapPreferences) },
            set: { viewModel.setRecapHoldOption($0) }
        )
    }

    var engineModeBinding: Binding<SessionRecapEngineMode> {
        Binding(get: { viewModel.recapPreferences.engineMode }, set: { viewModel.setRecapEngineMode($0) })
    }

    var agyPathBinding: Binding<String> {
        Binding(get: { viewModel.recapPreferences.agyCLIPath }, set: { viewModel.setRecapAgyCLIPath($0) })
    }

    var agyModelPickerBinding: Binding<String> {
        Binding(
            get: {
                let trimmed = viewModel.recapPreferences.agyModel.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? SessionRecapPreferences.defaultAgyModel : trimmed
            },
            set: { viewModel.setRecapAgyModel($0) }
        )
    }

    var agyAutoFallbackBinding: Binding<Bool> {
        Binding(
            get: { viewModel.recapPreferences.agyAutoFallbackEnabled },
            set: { viewModel.setRecapAgyAutoFallbackEnabled($0) }
        )
    }

    var codexPathBinding: Binding<String> {
        Binding(get: { viewModel.recapPreferences.codexCLIPath }, set: { viewModel.setRecapCodexCLIPath($0) })
    }

    var codexModelPickerBinding: Binding<String> {
        Binding(
            get: {
                let options = viewModel.resolvedRecapCodexModelOptions
                return SessionRecapCodexSupport.resolveExecutionModel(
                    preferredModelId: viewModel.recapPreferences.codexModel,
                    availableModels: options
                )
            },
            set: { viewModel.setRecapCodexModel($0) }
        )
    }

    var openAIBaseURLBinding: Binding<String> {
        Binding(get: { viewModel.recapPreferences.openAIBaseURL }, set: { viewModel.setRecapOpenAIBaseURL($0) })
    }

    var openAIModelBinding: Binding<String> {
        Binding(get: { viewModel.recapPreferences.openAIModel }, set: { viewModel.setRecapOpenAIModel($0) })
    }

    var openAIAPIKeyBinding: Binding<String> {
        Binding(get: { viewModel.recapOpenAIAPIKey }, set: { viewModel.setRecapOpenAIAPIKey($0) })
    }

    var pregenerateBinding: Binding<Bool> {
        Binding(get: { viewModel.recapPreferences.pregenerateOnIdle }, set: { viewModel.setRecapPregenerateOnIdle($0) })
    }
}
