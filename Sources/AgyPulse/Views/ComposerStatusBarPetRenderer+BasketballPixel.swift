import AgyPulseCore
import CoreGraphics

/// 中分篮球鸡（Hoop Chick）24×16 锐利微像素精灵画风渲染扩展（含独立像素小篮球跟随）
extension ComposerStatusBarPetRenderer {
    static let basketballChickPixelFrames: [ComposerStatusBarPetPose: [[String]]] = [
        .walk: [
            [
                "........................", "........HHHH.HHHH.......", ".......HHHHHHHHHHH......", ".......OFFFOFFFFFO......",
                ".......OFRFFOFFFRFM.....", ".......OFFFFFFFFFO......", "........OOOOOOOOO.......", ".......OBFFFFFFFBO......",
                ".......OBBWFBFWBBO......", ".......OBBBBBBBBBO......", "........OBBBBBBBBO......", "........OBBBOOBBBO......",
                "........OMMO..OMMO......", "........................", "........................", "........................",
            ],
            [
                "........................", "........HHHH.HHHH.......", ".......HHHHHHHHHHH......", ".......OFFFOFFFFFO......",
                ".......OFRFFOFFFRFM.....", ".......OFFFFFFFFFO......", "........OOOOOOOOO.......", ".......OBFFFFFFFBO......",
                ".......OBBWFBFWBBO......", ".......OBBBBBBBBBO......", "........OBBBBBBBBO......", ".........OBBOOBBO.......",
                ".........OMMOOMMO.......", "........................", "........................", "........................",
            ],
        ],
        .sit: [
            [
                "........................", "........HHHH.HHHH.......", ".......HHHHHHHHHHH......", ".......OFFFOFFFFFO......",
                ".......OFRFFOFFFRFM.....", ".......OFFFFFFFFFO......", "........OOOOOOOOO.......", ".......OBFFFFFFFBO......",
                ".......OBBWFBFWBBO......", ".......OBBBBBBBBBO......", "........OBBBBBBBBO......", ".........OBBOOBBO.......",
                ".........OMMOOMMO.......", "........................", "........................", "........................",
            ],
        ],
        .sleep: [
            [
                "........................", "........................", "........................", "........HHHH.HHHH.......",
                ".......HHHHHHHHHHH......", ".......OEEFOFEEEFO......", ".......OFRFFFFFFRFM.....", "........OOOOOOOOO.......",
                ".......OBFFFFFFFBO......", ".......OBBWFBFWBBO......", ".......OBBBBBBBBBO......", "........OBBBBBBBBO......",
                "........OMMO..OMMO......", "........................", "........................", "........................",
            ],
        ],
        .paw: [
            [
                "........................", "........HHHH.HHHH.......", ".......HHHHHHHHHHH......", ".......OFFFOFFFFFO......",
                ".......OFRFFOFFFRFM.....", ".......OFFFFFFFFFO......", "........OOOOOOOOO.......", ".......OBFFFFFFFBOFF....",
                ".......OBBWFBFWBBO......", ".......OBBBBBBBBBO......", "........OBBBBBBBBO......", ".........OBBOOBBO.......",
                ".........OMMOOMMO.......", "........................", "........................", "........................",
            ],
        ],
    ]

    static func drawBasketballPixelPet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        palette: PetEmoji3DPalette,
        isDark: Bool
    ) {
        let key: ComposerStatusBarPetPose
        switch state.pose {
        case .sleep: key = .sleep
        case .paw, .celebrate: key = .paw
        case .shooting: key = state.activeShot?.isFollowThroughPose == true ? .paw : .walk
        case .sit: key = .sit
        default: key = .walk
        }
        let frames = basketballChickPixelFrames[key] ?? basketballChickPixelFrames[.walk] ?? []
        guard !frames.isEmpty else { return }
        let idx = Int(max(0, state.gaitPhase * 0.65)) % frames.count
        let grid = frames[idx]

        let colors: [Character: CGColor] = [
            "O": isDark ? palette.outlineDark : palette.outlineLight,
            "H": palette.bellyTop,
            "F": palette.mid,
            "M": palette.nose,
            "R": PetEmoji3DPalette.cgColor(0xFB7185),
            "B": palette.marking,
            "W": PetEmoji3DPalette.cgColor(0xFFFFFF),
            "E": palette.irisCore,
        ]
        drawPixelGrid(in: ctx, grid: grid, colors: colors)
        if (state.activeShot?.elapsed ?? 0) < 0.42 {
            drawPixelBasketball(in: ctx, state: state, isDark: isDark)
        }
    }

    private static func drawPixelBasketball(in ctx: CGContext, state: ComposerStatusBarPetState, isDark: Bool) {
        let bx = (state.basketballXOffset - 2.0).rounded()
        let by = (-state.basketballY - 5.0).rounded()
        let border = isDark ? PetEmoji3DPalette.cgColor(0xCBD5E1) : PetEmoji3DPalette.cgColor(0x1E293B)
        let orange = PetEmoji3DPalette.cgColor(0xEA580C)
        let seam = PetEmoji3DPalette.cgColor(0x431407)

        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.setFillColor(border)
        ctx.fill(CGRect(x: bx, y: by, width: 5, height: 5))
        ctx.setFillColor(orange)
        ctx.fill(CGRect(x: bx + 1, y: by + 1, width: 3, height: 3))
        ctx.setFillColor(seam)
        ctx.fill(CGRect(x: bx + 2, y: by + 1, width: 1, height: 3))
        ctx.restoreGState()
    }
}
