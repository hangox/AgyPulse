import AgyPulseCore
import AppKit
import QuartzCore

/// 主宠与客宠共用相同的本体合成路径。运球只更新子层，投篮仍由原有持球和离手动画负责。
@MainActor
final class PetBodyPresentation {
    typealias Request = ComposerStatusBarPetRenderer.RenderRequest
    private var lastKey: PetBodySpriteCacheKey?
    private(set) var ballLayer: CALayer?
    private var textureKey: BallTextureKey?

    private struct BallTextureKey: Equatable {
        let scale: CGFloat
        let colorSpace: String
        let dark: Bool
        let customPet: String
    }

    func reset() {
        ballLayer?.removeFromSuperlayer()
        ballLayer = nil
        textureKey = nil
        lastKey = nil
    }

    func apply(to body: CALayer, request: Request, cache: PetBodySpriteCache) {
        let scale = request.scale * max(0.5, request.petScale)
        let colorSpace = (request.colorSpace?.name as String?) ?? "sRGB"
        let custom = request.customPet?.contentFingerprint ?? ""
        let texture = BallTextureKey(scale: scale, colorSpace: colorSpace, dark: request.isDark, customPet: custom)
        let separate = updateBall(in: body, request: request, texture: texture)
        var state = request.state
        if separate {
            // 仅归一化缓存键，不修改物理状态。翅膀、步态、刘海和指尖转球仍独立参与本体选帧。
            state.basketballXOffset = 0
            state.basketballY = 0
            state.basketballSpinAngle = 0
            state.basketballScale = 1
        }
        let key = PetBodySpriteCacheKey(
            companion: request.companion, customPetFingerprint: custom, renderStyle: request.renderStyle,
            isDark: request.isDark, isCritical: request.isCritical, scaleQuarter: Int((scale * 4).rounded()),
            colorSpaceName: colorSpace, poseKey: .make(from: state), separateBall: separate,
            huggingGap: state.gaitProfile == .dribbleBounce && state.isJumpingGap
        )
        guard key != lastKey || body.contents == nil else { return }
        let image = cache.image(for: key) {
            var sprite = request
            sprite.drawsBallSeparately = separate
            return ComposerStatusBarPetRenderer.renderBodySprite(sprite)
        }
        body.applyImageIfChanged(image)
        lastKey = key
    }

    private func updateBall(in body: CALayer, request: Request, texture: BallTextureKey) -> Bool {
        let state = request.state
        let isChick = request.customPet == nil ? request.companion == .basketballChick :
            request.customPet?.appearance.mode == .parametric && request.customPet?.behavior.gaitProfile == .dribbleBounce
        guard isChick, state.activeShot == nil else {
            if let ballLayer, !ballLayer.isHidden { ballLayer.isHidden = true }
            return false
        }
        let layer = ballLayer ?? CALayer()
        if textureKey != texture || layer.contents == nil {
            // 单个球只保留当前屏幕和外观的一张纹理。生成失败时回退到完整精灵。
            let size = CGSize(width: 20, height: 20)
            guard let image = ballImage(request, size: size, scale: texture.scale) else {
                layer.isHidden = true
                return false
            }
            layer.bounds = CGRect(origin: .zero, size: size)
            layer.contents = image
            textureKey = texture
        }
        if layer.superlayer !== body {
            body.addSublayer(layer)
            ballLayer = layer
        }
        if layer.isHidden { layer.isHidden = false }
        let foot = ComposerStatusBarPetBodyCanvas.spec(for: request.companion, customPet: request.customPet).footOrigin
        let center = CGPoint(x: foot.x + state.basketballXOffset, y: foot.y - state.basketballY - 3.8)
        let squash = CATransform3DMakeScale(max(1, 2 - state.basketballScale), state.basketballScale, 1)
        let matrix = CATransform3DRotate(squash, state.basketballSpinAngle, 0, 0, 1)
        layer.applyGeometry(position: center, transform: matrix, scale: texture.scale)
        return true
    }

    private func ballImage(_ request: Request, size: CGSize, scale: CGFloat) -> CGImage? {
        guard let context = NativeBitmapContextFactory.makeFlippedContext(
            size: size, scale: scale, colorSpace: request.colorSpace
        ) else { return nil }
        let palette = ComposerStatusBarPetRenderer.resolvePalette(for: request)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        ComposerStatusBarPetRenderer.applyBipedalShadow(in: context, dark: request.isDark)
        ComposerStatusBarPetRenderer.drawVectorBasketball(
            in: context, spinAngle: 0, scaleY: 1, outline: request.isDark ? palette.outlineDark : palette.outlineLight
        )
        return context.makeImage()
    }
}
