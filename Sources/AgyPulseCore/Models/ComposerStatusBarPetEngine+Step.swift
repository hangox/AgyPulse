import Foundation

/// 屋顶 3D 萌宠状态机步进内部实现与运动学求值扩展
extension ComposerStatusBarPetState {
    /// 基于完整实例状态（含拖拽晃动角度）计算当前骨骼运动学参数
    public func evaluateKinematics(
        metrics: ComposerStatusBarPetBodyMetrics,
        isCritical: Bool
    ) -> ComposerStatusBarPetKinematics {
        let res = Self.resolvePoseTransform(
            pose: pose, p: gaitPhase, jumpProgress: jumpProgress,
            metrics: metrics, dragSwing: dragSwing
        )
        return ComposerStatusBarPetKinematics(
            bodyY: res.bodyY, bodyPitch: res.pitch, headX: res.headX, headY: res.headY,
            frontLegA: res.legs.frontA, frontLegB: res.legs.frontB,
            backLegA: res.legs.backA, backLegB: res.legs.backB,
            earTilt: isCritical ? -0.58 : res.earTilt
        )
    }

    /// 根据当前姿态与步态相位计算骨骼运动学参数（收敛摆幅，消除剧烈晃动）
    public static func evaluateKinematics(
        pose: ComposerStatusBarPetPose,
        gaitPhase: Double,
        jumpProgress: Double,
        metrics: ComposerStatusBarPetBodyMetrics,
        isCritical: Bool
    ) -> ComposerStatusBarPetKinematics {
        let res = resolvePoseTransform(
            pose: pose, p: gaitPhase, jumpProgress: jumpProgress,
            metrics: metrics, dragSwing: 0
        )
        return ComposerStatusBarPetKinematics(
            bodyY: res.bodyY,
            bodyPitch: res.pitch,
            headX: res.headX,
            headY: res.headY,
            frontLegA: res.legs.frontA,
            frontLegB: res.legs.frontB,
            backLegA: res.legs.backA,
            backLegB: res.legs.backB,
            earTilt: isCritical ? -0.58 : res.earTilt
        )
    }

    private struct LegAngles {
        let frontA: Double
        let frontB: Double
        let backA: Double
        let backB: Double
    }

    private struct PoseTransform {
        let bodyY: Double
        let pitch: Double
        let headX: Double
        let headY: Double
        let legs: LegAngles
        let earTilt: Double
    }

    private struct PoseTransformInput {
        let pose: ComposerStatusBarPetPose
        let p: Double
        let metrics: ComposerStatusBarPetBodyMetrics
        let baseY: Double
        let dragSwing: Double
    }

    private static func resolvePoseTransform(
        pose: ComposerStatusBarPetPose,
        p: Double,
        jumpProgress: Double,
        metrics: ComposerStatusBarPetBodyMetrics,
        dragSwing: Double
    ) -> PoseTransform {
        let baseY = -metrics.legLen - metrics.bodyH * 0.46
        let defHeadX = metrics.bodyLen * 0.37
        switch pose {
        case .walk:
            let y = baseY + sin(p * 2.0) * 0.22
            let legs = LegAngles(
                frontA: sin(p) * 0.55, frontB: sin(p + .pi) * 0.55,
                backA: sin(p + .pi * 0.8) * 0.52, backB: sin(p - .pi * 0.2) * 0.52
            )
            return PoseTransform(bodyY: y, pitch: 0, headX: defHeadX, headY: y - 4.8 + sin(p * 2.0 + 0.4) * 0.14, legs: legs, earTilt: 0)
        case .run:
            let y = baseY + cos(p) * 0.35
            let legs = LegAngles(
                frontA: sin(p) * 0.94, frontB: sin(p + 0.42) * 0.88,
                backA: -sin(p) * 0.96, backB: -sin(p + 0.42) * 0.90
            )
            return PoseTransform(
                bodyY: y, pitch: sin(p) * 0.055, headX: defHeadX + 1.5,
                headY: y - 4.8 + sin(p + 0.3) * 0.20, legs: legs, earTilt: -0.22
            )
        case .jump:
            let legs = LegAngles(frontA: -0.75, frontB: -0.60, backA: 0.80, backB: 0.65)
            return PoseTransform(
                bodyY: baseY, pitch: (jumpProgress - 0.5) * -0.55, headX: defHeadX,
                headY: baseY - 4.8, legs: legs, earTilt: -0.18
            )
        case .dragged, .falling, .backflip, .eating, .celebrate, .frozen, .shooting:
            return resolveInteractivePoseTransform(
                PoseTransformInput(pose: pose, p: p, metrics: metrics, baseY: baseY, dragSwing: dragSwing)
            )
        case .sit, .stretch, .paw, .compact, .sleep:
            return resolveStationaryPoseTransform(pose: pose, p: p, metrics: metrics, baseY: baseY, defHeadX: defHeadX)
        }
    }

    private static func resolveInteractivePoseTransform(_ input: PoseTransformInput) -> PoseTransform {
        let defHeadX = input.metrics.bodyLen * 0.37
        let baseY = input.baseY
        let p = input.p
        switch input.pose {
        case .dragged:
            let swing = input.dragSwing * 0.55 + sin(p) * 0.32
            let legs = LegAngles(frontA: swing, frontB: -swing * 0.8, backA: swing * 0.9, backB: -swing * 0.7)
            return PoseTransform(bodyY: baseY + 2.2, pitch: 0.16, headX: defHeadX - 1.0, headY: baseY - 2.6, legs: legs, earTilt: -0.32)
        case .falling:
            let legs = LegAngles(frontA: -0.55, frontB: -0.35, backA: 0.65, backB: 0.45)
            return PoseTransform(bodyY: baseY, pitch: 0.20, headX: defHeadX, headY: baseY - 4.2, legs: legs, earTilt: -0.28)
        case .backflip:
            let legs = LegAngles(frontA: -0.75, frontB: -0.65, backA: 0.85, backB: 0.75)
            return PoseTransform(bodyY: baseY - 1.0, pitch: -0.25, headX: defHeadX - 1.5, headY: baseY - 5.2, legs: legs, earTilt: -0.20)
        case .eating:
            let peck = sin(p) * 1.4
            let y = -input.metrics.legLen * 0.82 - 3.2
            let legs = LegAngles(frontA: 0.22, frontB: -0.18, backA: 0.40, backB: 0.35)
            return PoseTransform(
                bodyY: y, pitch: 0.24, headX: input.metrics.bodyLen * 0.42,
                headY: y - 0.8 + peck, legs: legs, earTilt: 0.12
            )
        case .celebrate:
            let y = -input.metrics.legLen * 0.78 - 3.6
            let legs = LegAngles(frontA: -0.62 + sin(p) * 0.22, frontB: 0.12, backA: 0.75, backB: 0.75)
            return PoseTransform(
                bodyY: y, pitch: -0.18 + sin(p * 0.5) * 0.14, headX: input.metrics.bodyLen * 0.28,
                headY: y - 6.6, legs: legs, earTilt: -0.14
            )
        case .shooting:
            let legs = LegAngles(frontA: 0.15, frontB: -0.15, backA: 0.22, backB: -0.22)
            return PoseTransform(
                bodyY: baseY, pitch: -0.12, headX: defHeadX, headY: baseY - 5.2, legs: legs, earTilt: -0.12
            )
        default:
            let legs = LegAngles(frontA: 0, frontB: 0, backA: 0, backB: 0)
            return PoseTransform(bodyY: baseY, pitch: 0, headX: defHeadX, headY: baseY - 4.8, legs: legs, earTilt: 0)
        }
    }

    private static func resolveStationaryPoseTransform(
        pose: ComposerStatusBarPetPose,
        p: Double,
        metrics: ComposerStatusBarPetBodyMetrics,
        baseY: Double,
        defHeadX: Double
    ) -> PoseTransform {
        switch pose {
        case .sit:
            let y = -metrics.legLen * 0.78 - 3.7
            return PoseTransform(
                bodyY: y, pitch: -0.34, headX: metrics.bodyLen * 0.23, headY: y - 7.8,
                legs: LegAngles(frontA: 0.08, frontB: -0.05, backA: 0.85, backB: 0.85), earTilt: 0
            )
        case .stretch:
            let y = -metrics.legLen * 0.85 - 3.5
            return PoseTransform(
                bodyY: y, pitch: 0.38, headX: metrics.bodyLen * 0.42, headY: y + 1.6,
                legs: LegAngles(frontA: -0.95, frontB: -0.85, backA: 0.20, backB: 0.28), earTilt: 0
            )
        case .paw:
            let y = -metrics.legLen * 0.72 - 3.0
            return PoseTransform(
                bodyY: y, pitch: 0.18, headX: metrics.bodyLen * 0.36, headY: y - 3.2,
                legs: LegAngles(frontA: -0.65 + sin(p) * 0.55, frontB: -0.65 + sin(p + .pi) * 0.55, backA: 0.35, backB: 0.45), earTilt: 0
            )
        case .compact:
            let y = -metrics.legLen * 0.75 - 3.5
            return PoseTransform(
                bodyY: y, pitch: sin(p) * 0.08, headX: metrics.bodyLen * 0.26, headY: y - 5.5,
                legs: LegAngles(frontA: 0.25, frontB: -0.25, backA: 0.65, backB: 0.65), earTilt: 0
            )
        default:
            return PoseTransform(
                bodyY: baseY, pitch: 0, headX: defHeadX, headY: baseY - 4.8,
                legs: LegAngles(frontA: 0, frontB: 0, backA: 0, backB: 0), earTilt: 0
            )
        }
    }

    mutating func stepBlinkAndTimers(dt: Double) {
        blinkTimer -= dt
        if blinkTimer <= 0 {
            if !isBlinking {
                isBlinking = true
                blinkTimer = 0.13
            } else {
                isBlinking = false
                blinkTimer = 3.2
            }
        }
        if happyTimer > 0 { happyTimer = max(0, happyTimer - dt) }
        if turnTimer > 0 { turnTimer = max(0, turnTimer - dt) }
    }

    mutating func applyReduceMotionStep(minX: Double, maxX: Double, activity: LiveActivityState) {
        let inset = isWideSleighCanvas ? 4.0 : 18.0
        x = max(minX, maxX - inset)
        y = 0
        sleighHoverOffset = 0
        sleighPitch = 0
        isSleighLowFlying = false
        direction = -1
        speedCurrent = 0
        pose = activity == .tool ? .paw : .sit
        isJumpingGap = false
    }

    mutating func stepIdle(dt: Double, sleepDelaySec: Double? = nil) {
        let sleepThreshold = sleepDelaySec.map { min(120.0, max(5.0, $0)) } ?? Self.idleToSleepThresholdSec
        speedCurrent += (0 - speedCurrent) * min(1.0, dt * 8.0)
        y = 0
        idleTimer += dt
        if idleTimer < sleepThreshold {
            pose = .sit
            gaitPhase += dt * 3.0
        } else if idleTimer < sleepThreshold + Self.stretchDurationSec || stretchTimer > 0 {
            if stretchTimer <= 0 { stretchTimer = Self.stretchDurationSec }
            stretchTimer = max(0, stretchTimer - dt)
            pose = .stretch
            gaitPhase += dt * 2.0
        } else {
            pose = .sleep
            gaitPhase += dt * 1.8
            floaterSpawnTimer -= dt
            if floaterSpawnTimer <= 0 {
                floaterSpawnTimer = 1.35
                floaters.append(
                    ComposerStatusBarPetFloater(
                        kind: .zzz, x: x + direction * 8.0, y: 16, vx: 4, vy: 11, life: 1.5, maxLife: 1.5
                    )
                )
            }
        }
    }

    mutating func stepTool(dt: Double) {
        idleTimer = 0
        stretchTimer = 0
        speedCurrent = 0
        y = 0
        pose = .paw
        gaitPhase += dt * 13.5
        pawTimer -= dt
        if pawTimer <= 0 {
            pawTimer = 0.28
            ripples.append(
                ComposerStatusBarPetRipple(x: x + direction * 10.0, radius: 2, maxRadius: 16, life: 0.45, maxLife: 0.45)
            )
        }
    }

    mutating func stepCompacting(dt: Double) {
        if isSleighProfileActive {
            stepSleighCompacting(dt: dt)
            return
        }
        idleTimer = 0
        stretchTimer = 0
        speedCurrent = 0
        pose = .compact
        gaitPhase += dt * 7.5
        let pulse = abs(sin(gaitPhase))
        y = pulse * 1.5
        squashX = 1.0 + (1.0 - pulse) * 0.06
        squashY = 1.0 - (1.0 - pulse) * 0.06
    }

    mutating func stepLocomotion(
        dt: Double,
        minX: Double,
        maxX: Double,
        input: ComposerStatusBarPetStepInput
    ) {
        if gaitProfile != .quadruped {
            stepBipedalLocomotion(dt: dt, minX: minX, maxX: maxX, input: input)
            return
        }
        idleTimer = 0
        stretchTimer = 0

        let isRun = input.activityState == .streaming
        let tpsNorm = min(1.0, max(0.0, (input.streamTps - 12.0) / 108.0))
        let speedScale = min(1.8, max(0.5, input.customPet?.behavior.speedMultiplier ?? 1.0))
        let baseSpeed = isRun ? (68.0 + tpsNorm * 104.0) : (input.isCriticalContext ? 46.0 : 34.0)
        let targetSpeed = baseSpeed * speedScale

        if !isRun && pauseTimer > 0 {
            pauseTimer -= dt
            pose = .sit
            y = 0
            speedCurrent = 0
            gaitPhase += dt * 3.0
            return
        }

        let distToWall = direction > 0 ? (maxX - x) : (x - minX)
        let desiredVel = distToWall < 16.0 ? max(12.0, targetSpeed * (distToWall / 16.0)) : targetSpeed
        speedCurrent += (desiredVel - speedCurrent) * min(1.0, dt * 9.0)
        let nextX = x + direction * speedCurrent * dt

        if let gap = input.splitGap, tryTriggerGapJump(nextX: nextX, gap: gap, minX: minX, maxX: maxX, isRun: isRun) {
            return
        }
        applyHorizontalAdvance(nextX: nextX, minX: minX, maxX: maxX)

        pose = isRun ? .run : .walk
        gaitPhase += dt * (isRun ? (11.5 + tpsNorm * 9.5) : 7.2)
        y = isRun ? max(0.0, sin(gaitPhase) * 0.55) : 0.0
        stepLocomotionExtras(dt: dt, isRun: isRun, distToWall: distToWall, isCritical: input.isCriticalContext)
    }

    mutating func applyHorizontalAdvance(nextX: Double, minX: Double, maxX: Double) {
        if nextX >= maxX {
            x = maxX
            direction = -1
            turnTimer = 0.14
            squashX = 0.90
            squashY = 1.08
            if isSleighProfileActive { sleighLanternVelocity += 2.6 }
        } else if nextX <= minX {
            x = minX
            direction = 1
            turnTimer = 0.14
            squashX = 0.90
            squashY = 1.08
            if isSleighProfileActive { sleighLanternVelocity -= 2.6 }
        } else {
            x = nextX
        }
    }

    mutating func tryTriggerGapJump(
        nextX: Double,
        gap: ComposerStatusBarSplitGap,
        minX: Double,
        maxX: Double,
        isRun: Bool
    ) -> Bool {
        let left = Double(gap.gapMinXInBar)
        let right = Double(gap.gapMaxXInBar)
        let clearance = resolveGapClearance(barWidth: lastBarWidthForShot)
        let approachingLeft = direction > 0 && x <= left && nextX >= left - clearance.triggerLead
        let approachingRight = direction < 0 && x >= right && nextX <= right + clearance.triggerLead
        guard approachingLeft || approachingRight else { return false }

        isJumpingGap = true
        jumpStartX = x
        jumpTargetX = direction > 0 ? min(maxX, right + clearance.landMargin) : max(minX, left - clearance.landMargin)
        jumpProgress = 0
        configureGapJumpArc(isRun: isRun)
        squashX = 0.86
        squashY = 1.15
        spawnLandingDust(at: x)
        return true
    }

    mutating func stepLocomotionExtras(dt: Double, isRun: Bool, distToWall: Double, isCritical: Bool) {
        if !isRun && distToWall > 40.0 {
            pauseCooldown -= dt
            if pauseCooldown <= 0 {
                pauseCooldown = 6.2
                pauseTimer = 1.15
                floaters.append(
                    ComposerStatusBarPetFloater(kind: .dots, x: x + direction * 4.0, y: 23, vx: 0, vy: 8, life: 1.05, maxLife: 1.05)
                )
            }
        }
        if isCritical {
            floaterSpawnTimer -= dt
            if floaterSpawnTimer <= 0 {
                floaterSpawnTimer = 1.25
                let sweat = ComposerStatusBarPetFloater(
                    kind: .sweat, x: x + direction * 8.0, y: 22, vx: direction * 4.0, vy: -8, life: 0.7, maxLife: 0.7
                )
                floaters.append(sweat)
            }
        }
        if isRun {
            footprintTimer -= dt
            if footprintTimer <= 0 {
                footprintTimer = 0.11
                footprints.append(ComposerStatusBarPetFootprint(x: x - direction * 7.0, life: 0.45, maxLife: 0.45))
            }
        }
    }
}
