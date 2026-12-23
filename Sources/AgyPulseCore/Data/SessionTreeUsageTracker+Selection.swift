import Foundation

extension SessionTreeUsageTracker {
    typealias ChildStatus = (id: String, status: ConversationSummaryRunStatus)

    /// 超过子树预算时优先保留运行中及最近会话。固定同分顺序，防止字典重建导致反复换出热缓存。
    static func orderedChildren(_ children: [ChildStatus]) -> [ChildStatus] {
        children.sorted { lhs, rhs in
            let left = !lhs.status.killed && lhs.status.status == "CASCADE_RUN_STATUS_RUNNING"
            let right = !rhs.status.killed && rhs.status.status == "CASCADE_RUN_STATUS_RUNNING"
            if left != right { return left }
            if lhs.status.lastModifiedSec != rhs.status.lastModifiedSec {
                return lhs.status.lastModifiedSec > rhs.status.lastModifiedSec
            }
            return lhs.id < rhs.id
        }
    }
}
