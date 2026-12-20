import QuartzCore

/// 不改变透明面板的固定包络，只在模型图层的值变化时更新属性。
@MainActor
extension CALayer {
    func applyGeometry(position point: CGPoint, transform matrix: CATransform3D, scale: CGFloat) {
        if contentsScale != scale { contentsScale = scale }
        if position != point { position = point }
        if !CATransform3DEqualToTransform(transform, matrix) { transform = matrix }
    }

    func applyImageIfChanged(_ image: CGImage?) {
        if (contents as AnyObject?) !== image { contents = image }
    }
}
