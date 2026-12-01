import AgyPulseCore
import CoreGraphics

/// 24×16 整数微像素全身精灵画风渲染扩展（关闭插值保持 Retina 锐利颗粒感）
extension ComposerStatusBarPetRenderer {
    private static let catPixelFrames: [ComposerStatusBarPetPose: [[String]]] = [
        .walk: [
            [
                "........................", "..........OO..OO........", ".........OFOOOFO........", "........OFFFSFFFO.......",
                "........OFFEFFFFO.......", "..OO....OWWPWWWO........", ".OFO.....OOBBBO.........", ".OFO..OOOOFFFFFOO.......",
                "..OFOOFSFFSFFFFFFO......", "..OOFFFFFFFFFFFFFO......", "....OFFFFFFFFFFFO.......", ".....OWWO....OWWO.......",
                ".....O..O....O..O.......", "....OO..OO..OO..OO......", "........................", "........................",
            ],
            [
                "........................", "..........OO..OO........", ".........OFOOOFO........", "........OFFFSFFFO.......",
                "........OFFEFFFFO.......", "...OO...OWWPWWWO........", "..OFO....OOBBBO.........", "..OFO.OOOOFFFFFOO.......",
                "...OFOFSFFSFFFFFFO......", "...OOFFFFFFFFFFFFO......", "....OFFFFFFFFFFFO.......", "......OWWO..OWWO........",
                "......O..O..O..O........", ".....OO..OOOO..OO.......", "........................", "........................",
            ],
        ],
        .run: [
            [
                "........................", "...........OO..OO.......", "..........OFOOOFO.......", ".........OFFFSFFFO......",
                ".........OFFEFFFFO......", ".OOO.....OWWPWWWO.......", "OFO.OOOOOOOBBBO.........", ".OO.OFSFFSFFFFFFOO......",
                "....OFFFFFFFFFFFFFO.....", "....OOFFFFFFFFFFFO......", "...OWO..........OWO.....", "..OWO............OWO....",
                ".OO................OO...", "........................", "........................", "........................",
            ],
            [
                "........................", "..........OO..OO........", ".........OFOOOFO........", "........OFFFSFFFO.......",
                "........OFFEFFFFO.......", "..OO....OWWPWWWO........", ".OFOOOOOOOBBBO..........", "..OOFSFFSFFFFFFO........",
                "...OFFFFFFFFFFFFO.......", "....OFFFFFFFFFFO........", ".....OWO....OWO.........", "......OWO..OWO..........",
                ".......OOOOOO...........", "........................", "........................", "........................",
            ],
        ],
        .sit: [
            [
                "........................", "........OO..OO..........", ".......OFOOOFO..........", "......OFFFSFFFO.........",
                "......OFFEFFFFO.........", "......OWWPWWWO..........", ".......OOBBBO...........", "......OFFFFFFO..........",
                ".....OFFSFFFFFO.........", "....OFFFFFFFFFFO........", "...OFOFFFFFFFFFO........", "...OFOFFWWFFWWFO........",
                "...OOOWWWOOWWWOO........", ".....OOOO..OOOO.........", "........................", "........................",
            ],
        ],
        .sleep: [
            [
                "........................", "........................", "........................", "........................",
                "........................", "........OO..OO..........", ".......OFOOOFO..........", ".....OOFFFSFFFOOO.......",
                "....OFFFFFFEFFFFFO......", "...OFFSFFSFFFFFFFOO.....", "..OFFFFFFFFFFFFFFFO.....", "..OWWFFFFFFFFFFFWWOO....",
                "..OOOOOOOOOOOOOOOOOO....", "........................", "........................", "........................",
            ],
        ],
        .paw: [
            [
                "........................", ".........OO..OO.........", "........OFOOOFO.........", ".......OFFFSFFFO........",
                ".......OFFEFFFFO........", ".......OWWPWWWO.........", "..OO....OOBBBO..........", ".OFO..OOOFFFFFO.........",
                "..OFOFSFFSFFFFFO........", "...OOFFFFFFFFFFFO.......", "....OFFFFFFFFFFFOWWO....", ".....OWWO......OOOO.....",
                "....OOOO................", "........................", "........................", "........................",
            ],
        ],
    ]

    private static let dogPixelFrames: [ComposerStatusBarPetPose: [[String]]] = [
        .walk: [
            [
                "........................", ".........OO...OO........", "........OFOO.OFO........", "........OFFFFFFO........",
                ".......OFFEFFFFO........", ".......OWWPWWWWOO.......", ".......OOBBBBBOO........", "...OO.OOOFFFFFFFO.......",
                "..OWOOFSSFFFFFFFO.......", "...OOFFFFFFFFWWFO.......", "....OFFFFFFFFWWFO.......", ".....OWWO...OWWO........",
                ".....OOOO...OOOO........", "........................", "........................", "........................",
            ],
            [
                "........................", ".........OO...OO........", "........OFOO.OFO........", "........OFFFFFFO........",
                ".......OFFEFFFFO........", ".......OWWPWWWWOO.......", ".......OOBBBBBOO........", "...OO.OOOFFFFFFFO.......",
                "..OWOOFSSFFFFFFFO.......", "...OOFFFFFFFFWWFO.......", "....OFFFFFFFFWWFO.......", "......OWWO.OWWO.........",
                "......OOOO.OOOO.........", "........................", "........................", "........................",
            ],
        ],
        .run: [
            [
                "........................", "..........OO...OO.......", ".........OFOO.OFO.......", ".........OFFFFFFO.......",
                "........OFFEFFFFO.......", "........OWWPWWWWOO......", "........OOBBBBBOO.......", "..OO..OOOFFFFFFFO.......",
                ".OWOOOFSSFFFFFFFO.......", "..OOOFFFFFFFFWWFO.......", "...OWO........OWWO......", "..OOO..........OOO......",
                "........................", "........................", "........................", "........................",
            ],
            [
                "........................", ".........OO...OO........", "........OFOO.OFO........", "........OFFFFFFO........",
                ".......OFFEFFFFO........", ".......OWWPWWWWOO.......", ".......OOBBBBBOO........", "...OO.OOOFFFFFFFO.......",
                "..OWOOFSSFFFFFFFO.......", "...OOFFFFFFFFWWFO.......", ".....OWWO..OWWO.........", ".....OOOO..OOOO.........",
                "........................", "........................", "........................", "........................",
            ],
        ],
        .sit: [
            [
                "........................", "........OO...OO.........", ".......OFOO.OFO.........", ".......OFFFFFFO.........",
                "......OFFEFFFFO.........", "......OWWPWWWWOO........", "......OOBBBBBOO.........", ".....OFFFFFFFFO.........",
                "....OFFSFFFFFFO.........", "...OWOFFFFFFWWFO........", "...OOOFFFFFFWWFO........", ".....OWWOOOOOWWO........",
                ".....OOOO...OOOO........", "........................", "........................", "........................",
            ],
        ],
        .sleep: [
            [
                "........................", "........................", "........................", "........................",
                "........................", ".......OO...OO..........", "......OFOO.OFO..........", ".....OFFFFFFFOOO........",
                "....OFFEFFFFFFFFO.......", "...OFSSFFFFFFFWWFO......", "..OWFFFFFFFFFFFFWOO.....", "..OOOOOOOOOOOOOOOOO.....",
                "........................", "........................", "........................", "........................",
            ],
        ],
        .paw: [
            [
                "........................", ".........OO...OO........", "........OFOO.OFO........", "........OFFFFFFO........",
                ".......OFFEFFFFO........", ".......OWWPWWWWOO.......", ".......OOBBBBBOO........", "...OO.OOOFFFFFFFO.......",
                "..OWOOFSSFFFFFFFO.......", "...OOFFFFFFFFWWFO.......", "....OFFFFFFFFFOWWO......", ".....OWWO.....OOOO......",
                "....OOOO................", "........................", "........................", "........................",
            ],
        ],
    ]

    static func drawPixelPet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        palette: PetEmoji3DPalette,
        isDark: Bool
    ) {
        let frameMap = palette.isCat ? catPixelFrames : dogPixelFrames
        let key: ComposerStatusBarPetPose = frameMap[state.pose] != nil ? state.pose : .walk
        guard let frames = frameMap[key], !frames.isEmpty else { return }
        let idx = Int(max(0, state.gaitPhase * 0.65)) % frames.count
        let grid = frames[idx]

        var colors = palette.pixelPalette
        colors["O"] = isDark ? palette.outlineDark : palette.outlineLight

        let pxSize = 1.25
        let startX = -12.0 * pxSize
        let startY = -14.2 * pxSize

        ctx.saveGState()
        ctx.interpolationQuality = .none
        for (r, row) in grid.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "." { continue }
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
