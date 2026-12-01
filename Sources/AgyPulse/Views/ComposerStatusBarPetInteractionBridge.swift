import AgyPulseCore
import Foundation

/// 屋顶萌宠渲染视图 ↔ 透明穿透控制器 ↔ ViewModel 之间的轻量化双向交互桥接器
@MainActor
final class ComposerStatusBarPetInteractionBridge {
    /// 当前宠物在屋顶 overlay 局部 flipped 坐标系（左上角原点）下的实时命中矩形
    var petHitRectInBar: CGRect = .zero
    /// 屋顶垂直高度基准（用于从 flipped overlay 坐标换算回 AppKit panel 左下角坐标）
    var roofHeight: CGFloat = 46
    /// 是否正在被鼠标拎起拖拽（拖拽中强制锁定窗口鼠标捕获防止断拖）
    var isDraggingPet: Bool = false

    /// 宠物热区或拖拽态变化时通知控制器实时刷新 `ignoresMouseEvents` 与 `interactiveRects`
    var onPetHitSurfaceChanged: (() -> Void)?
    /// 宠物完成一次鼠标/菜单互动后通知上层记录今日摸头与投喂次数
    var onInteractionEvent: ((ComposerStatusBarPetInteractionEvent) -> Void)?
    /// 由 `PetRoofCALayerView` 注册的实时命令执行入口
    var commandHandler: ((ComposerStatusBarPetCommand) -> Void)?

    func updateHitSurface(rectInBar: CGRect, roofHeight: CGFloat, isDragging: Bool) {
        let moved = abs(rectInBar.midX - petHitRectInBar.midX) > 1.5
            || abs(rectInBar.midY - petHitRectInBar.midY) > 1.5
            || abs(rectInBar.width - petHitRectInBar.width) > 1.0
            || abs(rectInBar.height - petHitRectInBar.height) > 1.0
        let dragChanged = isDragging != isDraggingPet
        let heightChanged = abs(self.roofHeight - roofHeight) > 0.5
        guard moved || dragChanged || heightChanged else { return }

        self.petHitRectInBar = rectInBar
        self.roofHeight = roofHeight
        self.isDraggingPet = isDragging
        onPetHitSurfaceChanged?()
    }

    func resetHitSurface() {
        guard petHitRectInBar != .zero || isDraggingPet else { return }
        petHitRectInBar = .zero
        isDraggingPet = false
        onPetHitSurfaceChanged?()
    }

    func dispatch(_ command: ComposerStatusBarPetCommand) {
        commandHandler?(command)
    }

    func emitInteraction(_ event: ComposerStatusBarPetInteractionEvent) {
        onInteractionEvent?(event)
    }
}
