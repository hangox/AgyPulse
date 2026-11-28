import Foundation

/// Antigravity Plan-Execute 双相编排模式的当前运行阶段
public enum OrchestratorPhase: String, Codable, Equatable, Sendable {
    case planning
    case executing
}

/// Antigravity 新版双相综合编排模型快照信息
public struct OrchestratorSessionInfo: Codable, Equatable, Sendable {
    public var phase: OrchestratorPhase
    public var primaryModelLabel: String
    public var currentStepModelLabel: String

    public init(
        phase: OrchestratorPhase,
        primaryModelLabel: String,
        currentStepModelLabel: String
    ) {
        self.phase = phase
        self.primaryModelLabel = primaryModelLabel
        self.currentStepModelLabel = currentStepModelLabel
    }
}
