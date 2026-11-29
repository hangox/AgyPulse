import Foundation

/// 顶栏模型胶囊的双段动态展示数据（普通单模型 / 编排规划态 / 编排执行跨模型态）
public struct HeaderModelBadgeDisplay: Equatable, Sendable {
    /// 是否处于综合编排模式
    public let isOrchestrator: Bool
    /// 主文本（单模型名、编排规划态全名或执行双段左侧的 `Orch · <主模型>`）
    public let primaryText: String
    /// 当编排处于执行阶段且执行模型不同于主规划模型时，为右侧高亮的紧凑执行模型名；否则为 nil
    public let activeExecutionModel: String?
    /// 当前编排运行阶段（非编排为 nil）
    public let activePhase: OrchestratorPhase?

    public init(
        isOrchestrator: Bool,
        primaryText: String,
        activeExecutionModel: String? = nil,
        activePhase: OrchestratorPhase? = nil
    ) {
        self.isOrchestrator = isOrchestrator
        self.primaryText = primaryText
        self.activeExecutionModel = activeExecutionModel
        self.activePhase = activePhase
    }
}

/// 速率趋势图右上角编排双色图例条目
public struct TrendModelLegendItem: Equatable, Sendable, Identifiable {
    public var id: String { "\(phase.rawValue):\(label)" }
    public let phase: OrchestratorPhase
    public let label: String

    public init(phase: OrchestratorPhase, label: String) {
        self.phase = phase
        self.label = label
    }
}

/// 综合编排模式下的单步模型防碰撞短标签、顶栏双段胶囊、阶段交接文案与趋势图图例格式化扩展
public extension TelemetryCopyFormatter {
    /// 提取并紧凑化模型括号内的思考档位（如 `(XHigh)` -> `XH`、`(High)` -> `H`、`(Med)` -> `M`、`(Low)` -> `L`）
    static func compactReasoningTier(from rawLabel: String) -> String? {
        guard let openIdx = rawLabel.firstIndex(of: "("),
              let closeIdx = rawLabel[openIdx...].firstIndex(of: ")"),
              openIdx < closeIdx else {
            return nil
        }
        let inner = rawLabel[rawLabel.index(after: openIdx)..<closeIdx]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inner.isEmpty else { return nil }
        switch inner.lowercased() {
        case "xhigh", "extra high", "extra-high":
            return "XH"
        case "high":
            return "H"
        case "med", "medium":
            return "M"
        case "low":
            return "L"
        default:
            return inner
        }
    }

    /// 智能防碰撞单步模型短标签：同基础模型无多档位混用时返回简名（如 `2.5 Pro`）；存在多档位碰撞时追加紧凑档位（如 `2.5 Pro·XH` / `2.5 Pro·H`）
    static func stepModelTag(_ rawLabel: String, in allModelsUsed: [String]) -> String {
        let base = shortModelTag(rawLabel)
        guard !base.isEmpty else { return rawLabel }

        let normalizedSelf = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        var distinctFullLabelsForBase = Set<String>()
        if !normalizedSelf.isEmpty {
            distinctFullLabelsForBase.insert(normalizedSelf)
        }
        for model in allModelsUsed {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, shortModelTag(trimmed) == base else { continue }
            distinctFullLabelsForBase.insert(trimmed)
        }

        guard distinctFullLabelsForBase.count > 1,
              let tier = compactReasoningTier(from: rawLabel) else {
            return base
        }
        return "\(base)·\(tier)"
    }

    /// 解析顶栏模型胶囊展示数据：编排进入执行阶段且底层模型切换时，返回双段 `Orch · <主模型>` → `<执行模型>`
    static func headerModelBadge(
        stats: ConversationStatsSnapshot,
        fallbackModelLabel: String? = nil
    ) -> HeaderModelBadgeDisplay {
        let fallbackDisplay = resolvedDisplayModel(
            stats: stats,
            fallbackModelLabel: fallbackModelLabel
        )
        guard let orchestrator = stats.orchestrator else {
            return HeaderModelBadgeDisplay(
                isOrchestrator: false,
                primaryText: fallbackDisplay
            )
        }

        if orchestrator.phase == .executing,
           let primary = validModelLabel(orchestrator.primaryModelLabel),
           let current = validModelLabel(orchestrator.currentStepModelLabel),
           primary != current {
            let primaryTag = stepModelTag(primary, in: stats.modelsUsed)
            let execTag = stepModelTag(current, in: stats.modelsUsed)
            if !primaryTag.isEmpty, !execTag.isEmpty, primaryTag != execTag {
                return HeaderModelBadgeDisplay(
                    isOrchestrator: true,
                    primaryText: "Orch · \(primaryTag)",
                    activeExecutionModel: execTag,
                    activePhase: .executing
                )
            }
        }

        return HeaderModelBadgeDisplay(
            isOrchestrator: true,
            primaryText: fallbackDisplay,
            activeExecutionModel: nil,
            activePhase: orchestrator.phase
        )
    }

    /// 构造时间轴阶段交接微分割线文案（如 `交接执行 · 2.5 Flash` / `返回规划 · 2.5 Pro`）
    static func phaseTransitionLabel(
        to phase: OrchestratorPhase,
        modelLabel: String,
        in allModelsUsed: [String]
    ) -> String {
        let tag = stepModelTag(modelLabel, in: allModelsUsed)
        let actionText = phase == .executing
            ? L10n.tr("交接执行", en: "Hand off")
            : L10n.tr("返回规划", en: "Back to Plan")
        guard !tag.isEmpty, tag != "-", tag != "Unknown" else {
            return actionText
        }
        return "\(actionText) · \(tag)"
    }

    /// 构造单步模型胶囊与悬停详情完整提示文案（如 `Gemini 2.5 Flash (High) · 执行阶段`）
    static func stepModelTooltip(for step: StepMetrics) -> String {
        let base = validModelLabel(step.modelLabel) ?? step.modelLabel
        let stepLabel = L10n.tr("步骤", en: "Step")
        guard let phase = step.orchestratorPhase else {
            return "\(stepLabel) #\(step.idx) · \(base)"
        }
        let phaseText = phase == .executing
            ? L10n.tr("执行阶段", en: "Execution")
            : L10n.tr("规划阶段", en: "Planning")
        return "\(stepLabel) #\(step.idx) · \(base) · \(phaseText)"
    }

    /// 从最近趋势步骤提取规划/执行双色图例（按 `[规划, 执行]` 顺序返回，优先展示各阶段最新使用的模型短名）
    static func trendOrchestratorLegend(
        from trendSteps: [StepMetrics],
        allModelsUsed: [String]
    ) -> [TrendModelLegendItem] {
        var latestPlanModel: String?
        var latestExecModel: String?
        for step in trendSteps {
            guard let phase = step.orchestratorPhase,
                  let valid = validModelLabel(step.modelLabel) else {
                continue
            }
            switch phase {
            case .planning:
                latestPlanModel = valid
            case .executing:
                latestExecModel = valid
            }
        }

        var items: [TrendModelLegendItem] = []
        if let latestPlanModel {
            items.append(
                TrendModelLegendItem(
                    phase: .planning,
                    label: stepModelTag(latestPlanModel, in: allModelsUsed)
                )
            )
        }
        if let latestExecModel {
            items.append(
                TrendModelLegendItem(
                    phase: .executing,
                    label: stepModelTag(latestExecModel, in: allModelsUsed)
                )
            )
        }
        return items
    }
}
