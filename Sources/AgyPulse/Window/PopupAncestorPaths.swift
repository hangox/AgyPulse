/// 一轮五点命中共用已走完的祖先链。遇到滚动区时必须连同新的叶子一起排除。
/// 普通边界只截断已分类的共同部分，新叶子仍要独立判断是否为菜单。
struct PopupAncestorPaths<Node: Hashable> {
    enum Step {
        case next(Node?)
        case boundary
        case blocked
    }

    private var verified: [Node: (length: Int, allowed: Bool)] = [:]

    mutating func allows(_ start: Node, limit: Int, visit: (Node) -> Step) -> Bool {
        var prefix: [Node] = []
        var cursor = start
        for depth in 0 ..< limit {
            if let suffix = verified[cursor], suffix.length <= limit - depth {
                return finish(prefix, tail: suffix.length, allowed: suffix.allowed)
            }
            prefix.append(cursor)
            switch visit(cursor) {
            case let .next(parent):
                guard let parent else { return true }
                cursor = parent
            case .boundary:
                return finish(prefix, tail: 0, allowed: true)
            case .blocked:
                return finish(prefix, tail: 0, allowed: false)
            }
        }
        // 缺失父节点、环和深度截断均不构成可复用的证明。
        return true
    }

    private mutating func finish(_ prefix: [Node], tail: Int, allowed: Bool) -> Bool {
        for (index, node) in prefix.enumerated() {
            verified[node] = (prefix.count - index + tail, allowed)
        }
        return allowed
    }
}
