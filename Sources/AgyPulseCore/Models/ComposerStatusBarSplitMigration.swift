import CoreGraphics
import Foundation

/// 单个分段在「完整单条 ⇄ 紧致双翼」连续迁徙过程中的角色分类
public enum ComposerStatusBarMigrationItemRole: Equatable, Sendable {
    case left
    case dropped
    case migrating
    case trailing
}

/// 严格保持原始段落先后顺序的单个迁移项描述符
public struct ComposerStatusBarMigrationItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let segment: ComposerStatusBarSegment
    public let role: ComposerStatusBarMigrationItemRole
    public let isOriginalTrailing: Bool

    public init(
        id: String,
        segment: ComposerStatusBarSegment,
        role: ComposerStatusBarMigrationItemRole,
        isOriginalTrailing: Bool
    ) {
        self.id = id
        self.segment = segment
        self.role = role
        self.isOriginalTrailing = isOriginalTrailing
    }
}

/// 单行迁移几何求解所需的布局维度规格
public struct ComposerStatusBarMigrationLayoutSpec: Equatable, Sendable {
    public let dotWidth: CGFloat
    public let barWidth: CGFloat
    public let gapMaxX: CGFloat
    public let horizontalPadding: CGFloat
    public let itemSpacing: CGFloat
    public let showDividers: Bool

    public init(
        dotWidth: CGFloat,
        barWidth: CGFloat,
        gapMaxX: CGFloat,
        horizontalPadding: CGFloat,
        itemSpacing: CGFloat,
        showDividers: Bool
    ) {
        self.dotWidth = dotWidth
        self.barWidth = barWidth
        self.gapMaxX = gapMaxX
        self.horizontalPadding = horizontalPadding
        self.itemSpacing = itemSpacing
        self.showDividers = showDividers
    }

    public init(
        style: ComposerStatusBarStyleSpec,
        showDot: Bool,
        barWidth: CGFloat,
        gapMaxX: CGFloat
    ) {
        self.init(
            dotWidth: showDot ? (6.0 * style.uiScale) : 0.0,
            barWidth: barWidth,
            gapMaxX: gapMaxX,
            horizontalPadding: style.horizontalPadding,
            itemSpacing: style.itemSpacing,
            showDividers: style.showDividers
        )
    }
}

/// 任意动画进度下的逐项横坐标、分割线坐标与透明度求解结果（Layout 定位与 SwiftUI 透明度共享同一真源）
public struct ComposerStatusBarMigrationRowGeometry: Equatable, Sendable {
    public let dotX: CGFloat
    public let itemX: [CGFloat]
    public let dividerX: [CGFloat]
    public let itemOpacities: [Double]
    public let dividerOpacities: [Double]

    public init(
        dotX: CGFloat,
        itemX: [CGFloat],
        dividerX: [CGFloat],
        itemOpacities: [Double],
        dividerOpacities: [Double]
    ) {
        self.dotX = dotX
        self.itemX = itemX
        self.dividerX = dividerX
        self.itemOpacities = itemOpacities
        self.dividerOpacities = dividerOpacities
    }
}

/// 单行内部段落从「完整单条」到「紧致双翼」的连续迁移分组模型（零双份文本瞬移）
public struct ComposerStatusBarRowMigrationPlan: Equatable, Sendable, Identifiable {
    public let id: String
    /// 严格按原始展示顺序排列的全量分段与角色（彻底杜绝淘汰段插队错位）
    public let orderedItems: [ComposerStatusBarMigrationItem]
    /// 始终锚定在左翼的分段
    public let leftSegments: [ComposerStatusBarSegment]
    /// 仅窄屏裂开时临时隐去、合体时在原位淡回的低优分段
    public let droppedSegments: [ComposerStatusBarSegment]
    /// 从单条左侧跨液桥平滑右迁至右翼的分段（如 周 | 缓存 | 压缩）
    public let migratingSegments: [ComposerStatusBarSegment]
    /// 始终锚定在右翼末端的分段（如 602 t/s）
    public let trailingSegments: [ComposerStatusBarSegment]

    public init(
        id: String,
        orderedItems: [ComposerStatusBarMigrationItem] = [],
        leftSegments: [ComposerStatusBarSegment],
        droppedSegments: [ComposerStatusBarSegment],
        migratingSegments: [ComposerStatusBarSegment],
        trailingSegments: [ComposerStatusBarSegment]
    ) {
        self.id = id
        self.orderedItems = orderedItems
        self.leftSegments = leftSegments
        self.droppedSegments = droppedSegments
        self.migratingSegments = migratingSegments
        self.trailingSegments = trailingSegments
    }
}

public extension ComposerStatusBarSplitPlanner {
    /// 对齐原始行与裂开规划，划分出稳居左翼、临时淡出、跨桥右迁、右端锚定四组分段并严格保留原始顺序
    static func planRowMigrations(
        displayModel: ComposerStatusBarDisplayModel,
        splitPlan: ComposerStatusBarSplitPlan
    ) -> [ComposerStatusBarRowMigrationPlan] {
        var result: [ComposerStatusBarRowMigrationPlan] = []
        for (index, origRow) in displayModel.rows.enumerated() {
            let splitRow = index < splitPlan.rows.count
                ? splitPlan.rows[index]
                : ComposerStatusBarSplitRow(id: origRow.id, leftSegments: [], rightSegments: [])

            let leftByID = Dictionary(splitRow.leftSegments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let rightByID = Dictionary(splitRow.rightSegments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let origTrailingIDs = Set(origRow.trailing.map(\.id))

            let orderedItems = buildOrderedMigrationItems(
                origRow: origRow,
                leftByID: leftByID,
                rightByID: rightByID
            )
            let dropped = orderedItems.compactMap { $0.role == .dropped ? $0.segment : nil }

            var migrating: [ComposerStatusBarSegment] = []
            var trailing: [ComposerStatusBarSegment] = []
            for seg in splitRow.rightSegments {
                if origTrailingIDs.contains(seg.id) && !origRow.trailing.isEmpty {
                    trailing.append(seg)
                } else {
                    migrating.append(seg)
                }
            }

            result.append(
                ComposerStatusBarRowMigrationPlan(
                    id: origRow.id,
                    orderedItems: orderedItems,
                    leftSegments: splitRow.leftSegments,
                    droppedSegments: dropped,
                    migratingSegments: migrating,
                    trailingSegments: trailing
                )
            )
        }
        return result
    }

    /// 精确求解单行内全部原始分段、圆点与分割线在任意进度 progress 下的横坐标及透明度
    static func solveRowMigrationGeometry(
        orderedItems: [ComposerStatusBarMigrationItem],
        itemWidths: [CGFloat],
        spec: ComposerStatusBarMigrationLayoutSpec,
        progress: CGFloat
    ) -> ComposerStatusBarMigrationRowGeometry {
        let count = orderedItems.count
        guard count > 0, itemWidths.count == count else {
            return ComposerStatusBarMigrationRowGeometry(
                dotX: spec.horizontalPadding,
                itemX: [],
                dividerX: [],
                itemOpacities: [],
                dividerOpacities: []
            )
        }
        return runMigrationGeometrySolver(
            orderedItems: orderedItems,
            itemWidths: itemWidths,
            spec: spec,
            progress: progress
        )
    }

    /// 供 SwiftUI 视图树同步绑定透明度（基于估算段宽复用同一帧求解器，零重复逻辑）
    static func resolveMigrationOpacities(
        orderedItems: [ComposerStatusBarMigrationItem],
        style: ComposerStatusBarStyleSpec,
        spec: ComposerStatusBarMigrationLayoutSpec,
        progress: CGFloat
    ) -> (itemOpacities: [Double], dividerOpacities: [Double]) {
        let widths = orderedItems.map { estimateSegmentWidth($0.segment, style: style) }
        let geometry = solveRowMigrationGeometry(
            orderedItems: orderedItems,
            itemWidths: widths,
            spec: spec,
            progress: progress
        )
        return (geometry.itemOpacities, geometry.dividerOpacities)
    }

    /// 计算跨桥迁移分段组在任意动画进度 progress (0.0...1.08) 下的实时 X 起点（前置缓出避开 t=0.44 熔断剪裁）
    static func interpolatedMigratingX(
        startX: CGFloat,
        endX: CGFloat,
        progress: CGFloat,
        rightWingMinX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat {
        _ = rightWingMinX
        if progress <= 0.001 {
            return startX
        }
        if progress >= 0.999 && progress <= 1.001 {
            return endX
        }
        let clampedBase = min(1.0, max(0.0, progress) / 0.78)
        let eased = 1.0 - pow(1.0 - clampedBase, 2.0)
        let overshoot = progress > 1.0 ? (progress - 1.0) * 14.0 : 0.0
        let rawX = startX + (endX - startX) * eased + overshoot
        let upperLimit = max(maxX, endX)
        return min(upperLimit, max(min(startX, endX), rawX))
    }
}
