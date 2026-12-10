import CoreGraphics
import Foundation

/// 按角色类型解析的宠物本体离屏纹理画布规范（常规单宠 76×68，圣诞双雪橇宽编队 118×68）
public struct ComposerStatusBarPetCanvasSpec: Equatable, Sendable {
    public let size: CGSize
    public let footOrigin: CGPoint
    public let anchorPoint: CGPoint
    public let groundShadowSize: CGSize
    public let safeHalfWidth: Double
    public let isWideSleigh: Bool

    public init(
        size: CGSize,
        footOrigin: CGPoint,
        groundShadowSize: CGSize,
        safeHalfWidth: Double,
        isWideSleigh: Bool
    ) {
        self.size = size
        self.footOrigin = footOrigin
        self.anchorPoint = CGPoint(x: footOrigin.x / size.width, y: footOrigin.y / size.height)
        self.groundShadowSize = groundShadowSize
        self.safeHalfWidth = safeHalfWidth
        self.isWideSleigh = isWideSleigh
    }
}

/// 宠物本体独立离屏纹理画布规范（紧致包围盒，供 CALayer GPU 平移/镜像/旋转合成）
public enum ComposerStatusBarPetBodyCanvas {
    public static let size = CGSize(width: 76, height: 68)
    public static let footOrigin = CGPoint(x: 38, y: 52)
    public static let anchorPoint = CGPoint(x: 38.0 / 76.0, y: 52.0 / 68.0)
    public static let groundShadowSize = CGSize(width: 28, height: 8)

    /// 常规 11 只单宠标准紧致画布（76×68，零开销膨胀）
    public static let standard = ComposerStatusBarPetCanvasSpec(
        size: size,
        footOrigin: footOrigin,
        groundShadowSize: groundShadowSize,
        safeHalfWidth: 24.0,
        isWideSleigh: false
    )

    /// 圣诞双雪橇宽编队画布（118×68，footOrigin (59, 52)，groundShadow 64×8）
    public static let wideSleigh = ComposerStatusBarPetCanvasSpec(
        size: CGSize(width: 118, height: 68),
        footOrigin: CGPoint(x: 59, y: 52),
        groundShadowSize: CGSize(width: 64, height: 8),
        safeHalfWidth: 52.0,
        isWideSleigh: true
    )

    public static func spec(isSleigh: Bool) -> ComposerStatusBarPetCanvasSpec {
        isSleigh ? wideSleigh : standard
    }

    public static func spec(
        for companion: ComposerStatusBarPetCompanion,
        customPet: CustomPetDefinition? = nil
    ) -> ComposerStatusBarPetCanvasSpec {
        spec(isSleigh: customPet == nil && companion.isSleigh)
    }

    /// 计算角色水平运动与边界停靠时的安全半宽（雪橇随缩放按比例扩展，单宠保持 24pt 零回归）
    public static func horizontalSafeHalfWidth(
        companion: ComposerStatusBarPetCompanion,
        customPet: CustomPetDefinition? = nil,
        petScale: Double = 1.0
    ) -> Double {
        let canvas = spec(for: companion, customPet: customPet)
        guard canvas.isWideSleigh else { return canvas.safeHalfWidth }
        let clampedScale = max(0.75, min(2.5, petScale))
        return max(canvas.safeHalfWidth, canvas.safeHalfWidth * clampedScale)
    }
}

/// 宠物本体 CALayer GPU 仿射变换矩阵（与原 CGContext 位移/镜像/挤压/俯仰顺序严格一致）
public enum ComposerStatusBarPetBodyTransform {
    public static func affineTransform(
        for state: ComposerStatusBarPetState,
        petScale: CGFloat = 1.0
    ) -> CGAffineTransform {
        let turnScale = state.turnTimer > 0 ? max(0.35, 1.0 - state.turnTimer * 4.0) : 1.0
        let sx = state.direction * state.squashX * turnScale * petScale
        let sy = state.squashY * petScale
        let bodyTilt = state.flipAngle + state.sleighPitch + (state.pose == .dragged ? state.dragSwing * 0.16 : 0)

        var transform = CGAffineTransform.identity.scaledBy(x: sx, y: sy)
        if abs(bodyTilt) > 0.001 {
            transform = transform
                .translatedBy(x: 0, y: -10.0)
                .rotated(by: bodyTilt)
                .translatedBy(x: 0, y: 10.0)
        }
        return transform
    }
}

/// 宠物本体量化姿态缓存键（剔除坐标/朝向/挤压/翻转等 GPU 变换字段，专用于帧缓存去重）
public struct ComposerStatusBarPetBodyPoseKey: Hashable, Sendable {
    public let pose: ComposerStatusBarPetPose
    public let isBlinking: Bool
    public let isHappy: Bool
    public let celebrationTierRaw: Int
    public let gaitBucket: Int
    public let talismanFlutterBucket: Int
    public let talismanDetachBucket: Int
    public let lostBandage: Bool
    public let hairSwingBucket: Int
    public let ballXBucket: Int
    public let ballYBucket: Int
    public let ballSpinBucket: Int
    public let ballScaleBucket: Int
    public let fingerSpinActive: Bool
    public let shotPrepCrouch: Bool
    public let shotFollowThrough: Bool
    public let shotBallReleased: Bool
    public let shotPitchBucket: Int
    public let lanternAngleBucket: Int
    public let aobaiPullModeRaw: Int
    public let isSleighLowFlying: Bool
    public let isSleighBraking: Bool

    public static func make(from state: ComposerStatusBarPetState) -> Self {
        let twoPi = Double.pi * 2.0
        let normalizedGait = state.gaitPhase.truncatingRemainder(dividingBy: twoPi)
        let positiveGait = normalizedGait < 0 ? normalizedGait + twoPi : normalizedGait
        let gaitSteps = state.pose == .sleep ? 16.0 : 24.0
        let gaitBucket = Int((positiveGait / twoPi * gaitSteps).rounded()) % Int(gaitSteps)
        let tierRaw = state.pose == .celebrate ? (state.celebrationTier == .heavy ? 2 : 1) : 0

        let isZombie = state.gaitProfile == .zombieShuffle || state.gaitProfile == .jiangshiHop
        let isBasketball = state.gaitProfile == .dribbleBounce
        let isSleigh = state.gaitProfile == .sleighGlide || state.activeCompanion.isSleigh
        let normalizedBallSpin = state.basketballSpinAngle.truncatingRemainder(dividingBy: twoPi)
        let positiveBallSpin = normalizedBallSpin < 0 ? normalizedBallSpin + twoPi : normalizedBallSpin
        let shot = isBasketball ? state.activeShot : nil
        let aobaiRaw = state.activeCompanion == .aobaiSleigh
            ? (state.aobaiPullMode == .warrior ? 2 : 1)
            : 0

        return Self(
            pose: state.pose,
            isBlinking: state.isBlinking,
            isHappy: state.happyTimer > 0,
            celebrationTierRaw: tierRaw,
            gaitBucket: gaitBucket,
            talismanFlutterBucket: isZombie ? Int((state.talismanFlutterAngle / 0.06).rounded()) : 0,
            talismanDetachBucket: isZombie ? Int((state.talismanDetachedOffsetY / 0.5).rounded()) : 0,
            lostBandage: isZombie ? (state.lostBandageTimer > 0) : false,
            hairSwingBucket: isBasketball ? Int((state.partHairSwingAngle / 0.05).rounded()) : 0,
            ballXBucket: isBasketball ? Int((state.basketballXOffset / 0.5).rounded()) : 0,
            ballYBucket: isBasketball ? Int((state.basketballY / 0.5).rounded()) : 0,
            ballSpinBucket: isBasketball ? (Int((positiveBallSpin / twoPi * 16.0).rounded()) % 16) : 0,
            ballScaleBucket: isBasketball ? Int((state.basketballScale / 0.04).rounded()) : 0,
            fingerSpinActive: isBasketball ? (state.fingerSpinTimer > 0) : false,
            shotPrepCrouch: shot.map { $0.elapsed < 0.28 } ?? false,
            shotFollowThrough: shot?.isFollowThroughPose ?? false,
            shotBallReleased: shot.map { $0.elapsed >= 0.42 } ?? false,
            shotPitchBucket: shot.map { Int(($0.shotPitch / 0.05).rounded()) } ?? 0,
            lanternAngleBucket: isSleigh ? Int((state.sleighLanternAngle / 0.07).rounded()) : 0,
            aobaiPullModeRaw: aobaiRaw,
            isSleighLowFlying: isSleigh ? state.isSleighLowFlying : false,
            isSleighBraking: isSleigh ? (state.pose == .compact) : false
        )
    }
}

/// 前后世界特效紧致包围盒计算（无活跃特效时返回 nil，使对应 CALayer 隐藏释放显存）
public enum ComposerStatusBarPetEffectsBounds {
    public static func backEffectsRect(
        state: ComposerStatusBarPetState,
        roofY: CGFloat,
        containerSize: CGSize,
        petScale: CGFloat = 1.0
    ) -> CGRect? {
        guard containerSize.width > 1, containerSize.height > 1 else { return nil }
        var unionRect = CGRect.null
        let ps = max(0.5, petScale)

        for ripple in state.ripples {
            let ry = max(1.2, ripple.radius * 0.22)
            let rect = CGRect(
                x: ripple.x - ripple.radius - 2.0,
                y: Double(roofY) + 1.0 - ry - 2.0,
                width: ripple.radius * 2.0 + 4.0,
                height: ry * 2.0 + 4.0
            )
            unionRect = unionRect.union(rect)
        }

        for fp in state.footprints {
            let rect = CGRect(x: fp.x - 4.0, y: Double(roofY) - 1.0, width: 8.0, height: 5.0)
            unionRect = unionRect.union(rect)
        }

        for dust in state.landingDust {
            let r = dust.radius + 1.0
            let rect = CGRect(
                x: dust.x - r,
                y: Double(roofY) - dust.y - r,
                width: r * 2.0,
                height: r * 2.0
            )
            unionRect = unionRect.union(rect)
        }

        if let shot = state.activeShot, shot.hoopAppearProgress > 0.01 {
            let rect = CGRect(
                x: shot.hoopX - 20.0 * Double(ps),
                y: Double(roofY) - 44.0 * Double(ps),
                width: 40.0 * Double(ps),
                height: 48.0 * Double(ps)
            )
            unionRect = unionRect.union(rect)
        }

        if let treat = state.activeTreat {
            let rect = CGRect(x: treat.x - 16.0, y: Double(roofY) - treat.y - 18.0, width: 32.0, height: 26.0)
            unionRect = unionRect.union(rect)
        }

        return clampToContainer(unionRect, containerSize: containerSize)
    }

    public static func frontEffectsRect(
        state: ComposerStatusBarPetState,
        roofY: CGFloat,
        containerSize: CGSize,
        petScale: CGFloat = 1.0
    ) -> CGRect? {
        guard containerSize.width > 1, containerSize.height > 1 else { return nil }
        var unionRect = CGRect.null
        let ps = max(0.5, petScale)

        if let shot = state.activeShot, shot.elapsed >= 0.42 {
            let ballRect = CGRect(
                x: shot.ballWorldX - 12.0 * Double(ps),
                y: Double(roofY) - shot.ballWorldY * Double(ps) - 16.0 * Double(ps),
                width: 24.0 * Double(ps),
                height: 24.0 * Double(ps)
            )
            unionRect = unionRect.union(ballRect)
            for pt in shot.trailPoints {
                let trailRect = CGRect(
                    x: Double(pt.x) - 4.0 * Double(ps),
                    y: Double(roofY) - Double(pt.y) * Double(ps) - 7.6 * Double(ps),
                    width: 8.0 * Double(ps),
                    height: 8.0 * Double(ps)
                )
                unionRect = unionRect.union(trailRect)
            }
        }

        for pt in state.celebrationParticles {
            let pad = max(8.0, pt.size + 4.5)
            let rect = CGRect(x: pt.x - pad, y: Double(roofY) - pt.y - pad, width: pad * 2.0, height: pad * 2.0)
            unionRect = unionRect.union(rect)
        }

        for floater in state.floaters {
            let rect = CGRect(x: floater.x - 20.0, y: Double(roofY) - floater.y - 20.0, width: 44.0, height: 28.0)
            unionRect = unionRect.union(rect)
        }

        if let bubble = state.speechBubble, !bubble.text.isEmpty {
            let maxBubbleW = max(100.0 * ps, containerSize.width - 16.0)
            let estW = min(max(100.0 * ps, CGFloat(bubble.text.count) * 13.0 * ps + 44.0 * ps), maxBubbleW)
            let minX: CGFloat = 8.0
            let maxX = max(minX, containerSize.width - estW - 8.0)
            let bx = min(maxX, max(minX, CGFloat(state.x) - estW * 0.5))
            let bottomY = max(28.0 * ps, roofY - CGFloat(state.y) * ps - 18.0 * ps)
            let bubbleRect = CGRect(x: bx - 14.0, y: 0, width: estW + 28.0, height: bottomY + 12.0)
            unionRect = unionRect.union(bubbleRect)
        }

        return clampToContainer(unionRect, containerSize: containerSize)
    }

    private static func clampToContainer(_ rect: CGRect, containerSize: CGSize) -> CGRect? {
        guard !rect.isNull, !rect.isEmpty else { return nil }
        let container = CGRect(origin: .zero, size: containerSize)
        let clipped = rect.integral.intersection(container)
        guard !clipped.isNull, clipped.width >= 1.0, clipped.height >= 1.0 else { return nil }
        return clipped.integral
    }
}
