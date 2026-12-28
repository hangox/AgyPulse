import QuartzCore

/// 借用当前主线程事务，由主循环统一提交。嵌套时只恢复本层改过的选项。
@MainActor
enum OverlayLayerUpdates {
    static func withoutActions(_ changes: () -> Void) {
        let previous = CATransaction.disableActions()
        if !previous { CATransaction.setDisableActions(true) }
        defer { if !previous { CATransaction.setDisableActions(false) } }
        changes()
    }
}

/// 不改变透明面板的固定包络，只在模型图层的值变化时更新属性。
@MainActor
extension CALayer {
    func applyGeometry(position point: CGPoint, transform matrix: CATransform3D, scale: CGFloat) {
        if contentsScale != scale { contentsScale = scale }
        if position != point { position = point }
        applyTransform(matrix)
    }

    func applyTransform(_ matrix: CATransform3D) {
        if !CATransform3DEqualToTransform(transform, matrix) { transform = matrix }
    }

    func applyHidden(_ hidden: Bool) {
        if isHidden != hidden { isHidden = hidden }
    }

    func applyOpacity(_ alpha: Float) {
        if opacity != alpha { opacity = alpha }
    }

    func applyDepth(_ depth: CGFloat) {
        if zPosition != depth { zPosition = depth }
    }

    func applySprite(_ image: CGImage, size: CGSize, origin: CGPoint, scale: CGFloat, alpha: Float = 1) {
        applyHidden(false)
        if bounds.size != size { bounds = CGRect(origin: .zero, size: size) }
        applyOpacity(alpha)
        applyGeometry(position: origin, transform: CATransform3DIdentity, scale: scale)
        applyImageIfChanged(image)
    }

    func applyImageIfChanged(_ image: CGImage?) {
        if (contents as AnyObject?) !== image { contents = image }
    }
}
