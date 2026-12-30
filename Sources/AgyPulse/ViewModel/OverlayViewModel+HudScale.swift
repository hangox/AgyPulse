import AgyPulseCore
import CoreGraphics

/// OverlayViewModel 的展开大浮窗整体等比缩放与外角拖拽手势控制扩展
public extension OverlayViewModel {
    /// 展开大浮窗当前整体等比缩放倍率（0.65 ... 1.35，默认 1.0）
    var hudScale: Double {
        dropletPreferences.hudScale
    }

    /// 展开大浮窗当前逻辑基准高度（360 ... 960，默认 492 pt）
    var hudHeight: Double {
        dropletPreferences.hudHeight
    }

    /// 设置大浮窗等比缩放倍率并同步更新透明包络与停靠坐标（可选是否立即写盘）
    func setHudScale(_ scale: Double, persist: Bool = true) {
        let clamped = DropletDisplayPreferences.clampHudScale(scale)
        let changed = abs(dropletPreferences.hudScale - clamped) > 0.0005
        if changed {
            dropletPreferences.hudScale = clamped
        }
        if persist {
            preferencesStore.save(dropletPreferences)
        }
        for controller in panelControllers.values {
            controller.setHudScale(clamped)
        }
    }

    /// 设置大浮窗逻辑基准高度并同步更新透明包络与停靠坐标（可选是否立即写盘）
    func setHudHeight(_ height: Double, persist: Bool = true) {
        let clamped = DropletDisplayPreferences.clampHudHeight(height)
        let changed = abs(dropletPreferences.hudHeight - clamped) > 0.5
        if changed {
            dropletPreferences.hudHeight = clamped
        }
        if persist {
            preferencesStore.save(dropletPreferences)
        }
        for controller in panelControllers.values {
            controller.setHudHeight(clamped)
        }
    }

    /// 开始拖拽展开面板外角或自由边调整尺寸
    func beginHudResize(zone: HudResizeZone? = nil) {
        panelController?.beginHudResize(zone: zone)
    }

    /// 拖拽外角过程中实时按全局鼠标位移计算新缩放倍率并零延迟重绘（暂不落盘）
    func updateHudResize(startScale: Double, screenDelta: CGPoint) {
        let next = DockAnchorCalculator.hudScaleAfterCornerDrag(
            startScale: startScale,
            screenDelta: screenDelta,
            expandDirection: panelController?.anchorPosition.preferredExpandDirection ?? expandDirection
        )
        setHudScale(next, persist: false)
    }

    /// 拖拽自由上下边缘过程中实时按全局鼠标垂直位移计算新长度并零延迟重绘（暂不落盘）
    func updateHudHeightResize(startHeight: Double, screenDeltaY: CGFloat) {
        let next = DockAnchorCalculator.hudHeightAfterEdgeDrag(
            startHeight: startHeight,
            screenDeltaY: screenDeltaY,
            hudScale: hudScale,
            expandDirection: panelController?.anchorPosition.preferredExpandDirection ?? expandDirection,
            maxAvailableScaledHeight: panelController?.maxAvailableHudScaledHeight
        )
        setHudHeight(next, persist: false)
    }

    /// 结束尺寸拖拽并保存最终偏好到持久化存储
    func endHudResize() {
        preferencesStore.save(dropletPreferences)
        panelController?.endHudResize()
    }

    /// 一键将展开大浮窗缩放倍率恢复默认 100%
    func resetHudScale() {
        setHudScale(DropletDisplayPreferences.defaultHudScale, persist: true)
    }

    /// 一键将展开大浮窗逻辑高度恢复默认 492 pt
    func resetHudHeight() {
        setHudHeight(DropletDisplayPreferences.defaultHudHeight, persist: true)
    }
}
