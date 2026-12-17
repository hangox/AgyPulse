/// 与 Figma 交互规格（画板 04 & 05）严格对齐的动效与手势常量
public enum AgyMotion {
    // MARK: - 弹簧与缓动参数（对应 SwiftUI .spring(duration:bounce:) / .easeOut / .easeInOut）

    /// MiniDot ⇄ 标准胶囊横向伸缩动画时长（秒）
    public static let dotToPillDuration: Double = 0.28
    /// MiniDot ⇄ 标准胶囊物理弹簧弹性系数
    public static let dotToPillBounce: Double = 0.22

    /// 鼠标悬停弹出预览卡动画时长（秒）
    public static let hoverShowDuration: Double = 0.22
    /// 鼠标悬停弹出预览卡弹簧弹性系数
    public static let hoverShowBounce: Double = 0.18
    /// 鼠标移出后预览卡快速收敛时长（秒）
    public static let hoverHideDuration: Double = 0.16

    /// 同容器从预览卡/胶囊撑开完整详情 HUD 的动画时长（秒）
    public static let expandHudDuration: Double = 0.30
    /// 完整详情 HUD 的低抖动弹簧弹性系数
    public static let expandHudBounce: Double = 0.14
    /// 详情 HUD 收起吸回胶囊的缓动时长（秒）
    public static let collapseHudDuration: Double = 0.20

    // MARK: - 鼠标悬停、拖拽、防误触与边界吸附阈值

    /// 鼠标悬停胶囊触发展开大面板前的防误触延迟（毫秒）
    public static let hoverTriggerDelayMs: Int = 150
    /// 鼠标移出大面板或水滴后的防误退宽限期（毫秒）
    public static let hoverExitGraceMs: Int = 180
    /// 窗口跟随物理弹簧响应周期（秒）
    public static let windowFollowSpringResponse: Double = 0.34
    /// 窗口跟随物理弹簧欠阻尼系数（保留轻微水滴弹性制动）
    public static let windowFollowSpringDampingRatio: Double = 0.78
    /// 非左键引起的窗口位移防抖等待（毫秒）
    public static let windowFollowSettleDebounceMs: Int = 90
    /// 窗口边角大宠物在宿主移动/缩放结束后的稳态防抖等待（毫秒）
    public static let cornerPetHostSettleDebounceMs: Int = 240
    /// 窗口边角大宠物在左键拖窗松手后的短稳态防抖等待（毫秒）
    public static let cornerPetMouseUpSettleDebounceMs: Int = 110
    /// 弹簧位置收敛阈值（pt）
    public static let windowFollowStopPositionEpsilon: Double = 0.35
    /// 弹簧速度收敛阈值（pt/s）
    public static let windowFollowStopVelocityEpsilon: Double = 4.0
    /// 宿主窗口移动/缩放过渡时水滴先淡出的时长（秒，与状态条保持一致）
    public static let hostTransitionFadeOutSec: Double = 0.10
    /// 宿主窗口停稳后水滴滑入并淡入的时长（秒，与状态条保持一致）
    public static let hostTransitionFadeInSec: Double = 0.16
    /// 宿主窗口移动后直接从原位飞向新位的最大锚点位移阈值（pt），超出则从新宿主窗框边缘滑入
    public static let windowFollowMaxDirectDistancePt: Double = 220.0
    /// 远距离或离开原框范围时从新宿主对应停靠侧窗框滑入的水平外偏量（pt）
    public static let windowFollowEdgeSlideOffsetPt: Double = 36.0
    /// 状态条出现时从下往上浮现的垂直起跳下偏距离（pt，Cocoa Y 向上）
    public static let statusBarRevealRiseOffsetPt: Double = 10.0
    /// 状态条从下往上浮现的 120Hz 物理弹簧响应周期（秒）
    public static let statusBarRevealSpringResponse: Double = 0.24
    /// 状态条入场弹簧阻尼系数（接近临界阻尼，顺滑落位不弹跳）
    public static let statusBarRevealSpringDampingRatio: Double = 0.96
    /// 状态条常规出现的渐显时长（秒）
    public static let statusBarRevealFadeInSec: Double = 0.20
    /// 状态条从局部弹窗遮挡恢复时的渐显时长（秒）
    public static let statusBarPopupRevealFadeInSec: Double = 0.14
    /// 状态条向下沉降消失的垂直落差距离（pt，与向上浮现严格镜像）
    public static let statusBarDismissDropOffsetPt: Double = statusBarRevealRiseOffsetPt
    /// 状态条因宿主窗口移动/缩放过渡向下沉降淡出的时长（秒）
    public static let statusBarHostDismissFadeOutSec: Double = 0.12
    /// 状态条因局部弹窗避让向下沉降淡出的时长（秒，与恢复渐显 0.14s 镜像）
    public static let statusBarPopupDismissFadeOutSec: Double = 0.13
    /// 状态条因切换会话等大幅重定位时在旧位置向下沉降淡出的时长（秒）
    public static let statusBarRelocationDismissFadeOutSec: Double = 0.11
    /// 状态条重定位消失后在新位置从下往上渐变浮现的时长（秒）
    public static let statusBarRelocationRevealFadeInSec: Double = 0.16
    /// 减弱动态效果（Reduce Motion）下状态条重定位后在新位置原地淡入的时长（秒）
    public static let statusBarRelocationReduceRevealSec: Double = 0.14
    /// 触发重定位淡出再淡入的输入框底边单帧位移阈值（pt）
    public static let statusBarRelocationBottomJumpPt: Double = 36.0
    /// 触发重定位淡出再淡入的输入框水平中心单帧位移阈值（pt）
    public static let statusBarRelocationHorizontalJumpPt: Double = 48.0
    /// 同底边同中心下，输入框顶边与状态条 Y 轴单帧巨变阈值（pt）
    public static let statusBarRelocationBarTopJumpThresholdPt: Double = 96.0
    /// 左键按住拖拽时的重定位阈值倍增系数（保护分隔条 60fps 跟手，同时覆盖点击秒切大跳）
    public static let statusBarRelocationPressedMultiplier: Double = 2.0
    /// 状态条遇底部居中圆球呼吸间隙（pt，对应 tightPill 5.5pt）
    public static let statusBarSplitGapPaddingPt: Double = 5.5
    /// 状态条液桥肩部圆角半径（pt）
    public static let statusBarSplitFilletPt: Double = 6.5
    /// 状态条液桥表面张力熔断临界进度
    public static let statusBarSplitPinchThreshold: Double = 0.44
    /// 状态条遇底部居中圆球动态裂开双翼的弹簧动画时长（秒，420ms）
    public static let statusBarSplitSpringDuration: Double = 0.42
    /// 状态条裂开 Q 弹水滴弹簧弹性系数
    public static let statusBarSplitSpringBounce: Double = 0.34
    /// 状态条从双翼液桥吸合恢复完整单条的弹簧动画时长（秒）
    public static let statusBarMergeSpringDuration: Double = 0.36
    /// 状态条合体弹簧弹性系数
    public static let statusBarMergeSpringBounce: Double = 0.16
    /// 状态条一体式抽屉展开 120Hz 弹簧动画时长（秒，360ms）
    public static let statusBarDrawerExpandDuration: Double = 0.36
    /// 状态条一体式抽屉展开弹簧弹性系数
    public static let statusBarDrawerExpandBounce: Double = 0.16
    /// 状态条一体式抽屉内部线条与图表 120Hz 接力绘制时长（秒，520ms）
    public static let statusBarDrawerKineticExpandDuration: Double = 0.52
    /// 状态条一体式抽屉失焦/点击收起曲线动画时长（秒，210ms）
    public static let statusBarDrawerCollapseDuration: Double = 0.21
    /// 减弱动态效果（Reduce Motion）下抽屉原地淡入淡出时长（秒，140ms）
    public static let statusBarDrawerReduceMotionDuration: Double = 0.14
    /// 左键按住位移超过该距离（pt）即进入自由拖拽态，并屏蔽悬停与单击展开
    public static let dragThresholdPx: Double = 4.0
    /// 宿主窗口内四边最小安全留白，防止将浮条拖丢（pt）
    public static let edgePaddingPx: Double = 8.0
    /// 靠近宿主窗口边缘小于等于该距离时触发轻度磁吸对齐（pt）
    public static let snapThresholdPx: Double = 16.0
    /// 按位滚轮数字单次弹簧滚动时长（秒）
    public static let rollingDigitDuration: Double = 0.22
    /// 按位滚轮接近临界阻尼的机械微弹系数
    public static let rollingDigitBounce: Double = 0.08
}
