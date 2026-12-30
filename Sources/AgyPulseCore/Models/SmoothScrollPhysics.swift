import Foundation

/// 离散鼠标滚轮平滑插值物理模型（指数阻尼收敛，帧率无关，零后台常驻）
public struct SmoothScrollPhysics: Equatable, Sendable {
    public let stepPerLine: Double
    public let responseRate: Double
    public let snapThreshold: Double

    public private(set) var currentY: Double = 0
    public private(set) var targetY: Double = 0
    public private(set) var isActive: Bool = false

    public init(
        stepPerLine: Double = 38.0,
        responseRate: Double = 16.0,
        snapThreshold: Double = 0.35
    ) {
        self.stepPerLine = stepPerLine
        self.responseRate = responseRate
        self.snapThreshold = snapThreshold
    }

    /// 累加一次离散滚轮增量；若需要启动或延续动画返回 true，否则返回 false
    public mutating func applyWheelDelta(
        _ scrollingDeltaY: Double,
        isFlipped: Bool,
        currentOriginY: Double,
        minY: Double,
        maxY: Double
    ) -> Bool {
        let clampedMin = min(minY, maxY)
        let clampedMax = max(minY, maxY)
        guard clampedMax - clampedMin > snapThreshold, abs(scrollingDeltaY) > 0.0001 else {
            isActive = false
            return false
        }

        // flipped 坐标系向下滚动需增大 origin.y；非 flipped 坐标系向下滚动需减小 origin.y
        let signedDelta = (isFlipped ? -scrollingDeltaY : scrollingDeltaY) * stepPerLine

        if !isActive || abs(currentOriginY - currentY) > 2.0 {
            currentY = currentOriginY
            targetY = currentOriginY
        }

        // 反向滚轮立即以当前真实位置为起点折返，避免旧惯性拖尾
        if (targetY - currentY) * signedDelta < 0 {
            targetY = currentY + signedDelta
        } else {
            targetY += signedDelta
        }

        targetY = min(max(targetY, clampedMin), clampedMax)

        if abs(targetY - currentY) <= snapThreshold {
            currentY = targetY
            isActive = false
            return false
        }

        isActive = true
        return true
    }

    /// 推进一帧平滑插值，返回新的 origin.y 以及是否已收敛完成
    public mutating func step(dt: TimeInterval, minY: Double, maxY: Double) -> (y: Double, finished: Bool) {
        let clampedMin = min(minY, maxY)
        let clampedMax = max(minY, maxY)
        targetY = min(max(targetY, clampedMin), clampedMax)

        let safeDt = min(max(dt, 1.0 / 240.0), 1.0 / 20.0)
        let alpha = 1.0 - exp(-responseRate * safeDt)
        currentY += (targetY - currentY) * alpha

        if abs(targetY - currentY) <= snapThreshold {
            currentY = targetY
            isActive = false
            return (currentY, true)
        }
        return (currentY, false)
    }

    public mutating func stop() {
        isActive = false
    }
}
