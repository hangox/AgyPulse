import Foundation
import os

/// 线程安全的模型 ID 与可读显示名称目录（内置静态映射 + GetUserStatus 动态补充）
public final class ModelCatalog: Sendable {
    /// 全局共享模型目录实例
    public static let shared = ModelCatalog()

    /// 默认空初始字典：运行时由 Language Server GetUserStatus 动态注入当前可用模型映射，未命中时回退 "Model #<id>"
    public static let builtinLabels: [Int: String] = [:]

    private let lock: OSAllocatedUnfairLock<[Int: String]>

    public init(initialLabels: [Int: String] = ModelCatalog.builtinLabels) {
        self.lock = OSAllocatedUnfairLock(initialState: initialLabels)
    }

    /// 规范化模型标签缩写：将 (Medium) 替换为 (Med) 并裁剪首尾空白
    public static func shortenLabel(_ rawLabel: String) -> String {
        rawLabel
            .replacingOccurrences(of: "(Medium)", with: "(Med)")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 将 MODEL_PLACEHOLDER_M(\d+) 枚举名转换为数值 modelId（1000 + N）
    public static func parsePlaceholderModelId(_ rawEnum: String) -> Int? {
        let trimmed = rawEnum.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "MODEL_PLACEHOLDER_M"
        guard trimmed.hasPrefix(prefix) else { return nil }
        let digits = trimmed.dropFirst(prefix.count)
        guard !digits.isEmpty, digits.allSatisfy(\.isWholeNumber), let num = Int(digits) else {
            return nil
        }
        return 1000 + num
    }

    /// 判断目录中是否已收录指定 modelId 的可读名称
    public func hasKnownLabel(for modelId: Int) -> Bool {
        lock.withLock { map in
            map[modelId] != nil
        }
    }

    /// 查询给定 modelId 的可读名称；若未收录则回退为 "Model #<id>"
    public func label(for modelId: Int) -> String {
        lock.withLock { map in
            map[modelId] ?? "Model #\(modelId)"
        }
    }

    /// 注册或覆盖单个模型标签
    public func register(modelId: Int, label: String) {
        let shortened = Self.shortenLabel(label)
        guard !shortened.isEmpty else { return }
        lock.withLock { map in
            map[modelId] = shortened
        }
    }

    /// 从 Language Server GetUserStatus 响应 JSON 中提取并合并客户端模型目录
    @discardableResult
    public func mergeUserStatusJSON(_ jsonData: Data) -> Int {
        guard let decoded = try? JSONDecoder().decode(UserStatusEnvelope.self, from: jsonData) else {
            return 0
        }
        let configs = decoded.userStatus?.cascadeModelConfigData?.clientModelConfigs ?? []
        var updates: [(Int, String)] = []
        for item in configs {
            guard let rawModel = item.modelOrAlias?.model,
                  let modelId = Self.parsePlaceholderModelId(rawModel),
                  let rawLabel = item.label else {
                continue
            }
            let shortened = Self.shortenLabel(rawLabel)
            if !shortened.isEmpty {
                updates.append((modelId, shortened))
            }
        }
        guard !updates.isEmpty else { return 0 }
        let finalUpdates = updates
        lock.withLock { map in
            for (modelId, shortened) in finalUpdates {
                map[modelId] = shortened
            }
        }
        return finalUpdates.count
    }
}

// MARK: - GetUserStatus 最小化 JSON 解码结构

private struct UserStatusEnvelope: Decodable {
    let userStatus: UserStatusBody?
}

private struct UserStatusBody: Decodable {
    let cascadeModelConfigData: CascadeModelConfigData?
}

private struct CascadeModelConfigData: Decodable {
    let clientModelConfigs: [ClientModelConfigItem]?
}

private struct ClientModelConfigItem: Decodable {
    let label: String?
    let modelOrAlias: ModelOrAliasItem?
}

private struct ModelOrAliasItem: Decodable {
    let model: String?
}
