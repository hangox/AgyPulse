import AgyPulseCore
import CoreGraphics

/// 西方丧尸与中国僵尸 24×16 锐利微像素精灵画风渲染扩展
extension ComposerStatusBarPetRenderer {
    private static let westernZombieFrames: [ComposerStatusBarPetPose: [[String]]] = [
        .walk: [
            [
                "........................", "..........OO............", ".........OFFOOOO........", "........OFFFOYFFO.......",
                "........OFEFFEFFO.......", "........OFFFOFFFO.......", ".........OOOOOOO........", "........OCCCCCCO........",
                ".......OCCWWWWCCOFO.....", ".......OCCWWWWCCO.......", "........OCCCCCCCO.......", "........OBBO.OBBO.......",
                ".......OBBO...OBBO......", "........................", "........................", "........................",
            ],
            [
                "........................", "..........OO............", ".........OFFOOOO........", "........OFFFOYFFO.......",
                "........OFEFFEFFO.......", "........OFFFOFFFO.......", ".........OOOOOOO........", "........OCCCCCCO........",
                ".......OCCWWWWCCOFO.....", ".......OCCWWWWCCO.......", "........OCCCCCCCO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
        .sit: [
            [
                "........................", "..........OO............", ".........OFFOOOO........", "........OFFFOYFFO.......",
                "........OFEFFEFFO.......", "........OFFFOFFFO.......", ".........OOOOOOO........", "........OCCCCCCO........",
                ".......OCCWWWWCCOFO.....", ".......OCCWWWWCCO.......", "........OCCCCCCCO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
        .sleep: [
            [
                "........................", "........................", "........................", "........................",
                "........................", "........................", "........................", ".....OOOO...............",
                "....OFFFOO...OOOOOO.....", "....OFFEOOOOCCWWWWCO....", "....OFFYOOOCCWWWWCCO....", "....OOOOOOOBBBBBBBBO....",
                "........................", "........................", "........................", "........................",
            ],
        ],
        .paw: [
            [
                "........................", "..........OO............", ".........OFFOOOO........", "........OFFFOYFFO.......",
                "........OFEFFEFFO.......", "........OFFFOFFFO.......", ".........OOOOOOO........", "........OCCCCCCOFO......",
                ".......OCCWWWWCCO.......", ".......OCCWWWWCCOFO.....", "........OCCCCCCCO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
    ]

    private static let chineseZombieFrames: [ComposerStatusBarPetPose: [[String]]] = [
        .walk: [
            [
                "..........ORRO..........", ".........OCCCCO.........", ".......OCCCCCCCCO.......", "........OFFFRFFFO.......",
                "........OFEFRFEFO.......", "........OFFFRFFFO.......", "........ORRRYFFFO.......", "........OCCRYCCCO.......",
                ".......OCCCCYCCCOFO.....", ".......OCCCCCYCCO.......", "........OYYYYYYYO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
            [
                "..........ORRO..........", ".........OCCCCO.........", ".......OCCCCCCCCO.......", "........OFFFRFFFO.......",
                "........OFEFRFEFO.......", "........OFFFRFFFO.......", "........ORRRYFFFO.......", "........OCCRYCCCO.......",
                ".......OCCCCYCCCOFO.....", ".......OCCCCCYCCO.......", "........OYYYYYYYO.......", "........OBBO..OBBO......",
                "........................", "........................", "........................", "........................",
            ],
        ],
        .sit: [
            [
                "..........ORRO..........", ".........OCCCCO.........", ".......OCCCCCCCCO.......", "........OFFFRFFFO.......",
                "........OFEFRFEFO.......", "........OFFFRFFFO.......", "........ORRRYFFFO.......", "........OCCRYCCCO.......",
                ".......OCCCCYCCCOFO.....", ".......OCCCCCYCCO.......", "........OYYYYYYYO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
        .sleep: [
            [
                "..........ORRO..........", ".........OCCCCO.........", ".......OCCCCCCCCO.......", "........OFFFRFFFO.......",
                "........OEEFRFEEO.......", "........OFFFRFFFO.......", "........ORRRYFFFO.......", "........OCCRYCCCO.......",
                ".......OCCCCYCCCO.......", ".......OCCCCCYCCO.......", "........OYYYYYYYO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
        .paw: [
            [
                "..........ORRO..........", ".........OCCCCO.........", ".......OCCCCCCCCO.......", "........OFFFRFFFO.......",
                "........OFEFRFEFO.......", "........OFFFRFFFO.......", "........ORRRYFFFO.......", "........OCCRYCCCO.OY....",
                ".......OCCCCYCCCOFOY....", ".......OCCCCCYCCO.......", "........OYYYYYYYO.......", ".........OBBOOBBO.......",
                ".........OBBOOBBO.......", "........................", "........................", "........................",
            ],
        ],
    ]

    static func drawZombiePixelPet(
        in ctx: CGContext,
        state: ComposerStatusBarPetState,
        companion: ComposerStatusBarPetCompanion,
        palette: PetEmoji3DPalette,
        isDark: Bool
    ) {
        let frameMap = companion == .westernZombie ? westernZombieFrames : chineseZombieFrames
        let lookupPose: ComposerStatusBarPetPose
        switch state.pose {
        case .sleep, .frozen:
            lookupPose = .sleep
        case .paw, .celebrate:
            lookupPose = .paw
        case .sit:
            lookupPose = .sit
        default:
            lookupPose = .walk
        }
        let frames = frameMap[lookupPose] ?? frameMap[.walk] ?? []
        guard !frames.isEmpty else { return }
        let idx = Int(max(0, state.gaitPhase * 0.65)) % frames.count
        let grid = frames[idx]

        let colors: [Character: CGColor] = [
            "O": isDark ? palette.outlineDark : palette.outlineLight,
            "F": palette.mid,
            "W": palette.bellyTop,
            "C": palette.marking,
            "B": palette.markingDark,
            "Y": PetEmoji3DPalette.cgColor(0xFACC15),
            "R": companion == .chineseZombie ? PetEmoji3DPalette.cgColor(0xEF4444) : PetEmoji3DPalette.cgColor(0xFDA4AF),
            "E": palette.irisCore,
        ]
        drawPixelGrid(in: ctx, grid: grid, colors: colors)
    }
}
