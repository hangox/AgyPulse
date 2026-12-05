import AgyPulseCore
import CoreGraphics

/// 自定义点阵宠物渲染支持（保留供磁盘自定义点阵配置向后兼容加载）
extension ComposerStatusBarPetRenderer {
    static func drawCustomPixelMatrix(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        spec: CustomPetPixelMatrixSpec,
        isDark _: Bool
    ) {
        guard spec.isValid, !spec.frames.isEmpty else { return }
        let idx = Int(max(0, state.gaitPhase * 0.65)) % spec.frames.count
        let grid = spec.frames[idx]
        var colorMap: [Character: CGColor] = [:]
        for (key, hexStr) in spec.palette {
            guard let ch = key.first else { continue }
            let hex = PetEmoji3DPalette.parseHexValue(hexStr, fallback: 0x94A3B8)
            colorMap[ch] = PetEmoji3DPalette.cgColor(hex)
        }
        drawPixelGrid(in: ctx, grid: grid, colors: colorMap)
    }

    static func drawPixelGrid(in ctx: CGContext, grid: [String], colors: [Character: CGColor]) {
        let rows = max(1, grid.count)
        let cols = max(1, grid.first?.count ?? 24)
        let pxSize = min(30.0 / Double(cols), 20.0 / Double(rows))
        let startX = -Double(cols) * 0.5 * pxSize
        let startY = -Double(rows) * 0.89 * pxSize

        ctx.saveGState()
        ctx.interpolationQuality = .none
        for (r, row) in grid.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "." || ch == " " { continue }
                guard let fill = colors[ch] else { continue }
                ctx.setFillColor(fill)
                ctx.fill(CGRect(
                    x: (startX + Double(c) * pxSize).rounded(),
                    y: (startY + Double(r) * pxSize).rounded(),
                    width: ceil(pxSize),
                    height: ceil(pxSize)
                ))
            }
        }
        ctx.restoreGState()
    }
}
