import AgyPulseCore
import CoreGraphics
import Foundation

/// 全 8 种屋顶萌宠的统一配色方案（同时支撑 3D Emoji、描边卡通与 24×16 微像素）
struct PetEmoji3DPalette {
    enum TailStyle {
        case longCat
        case fluffyCat
        case stubbyCorgi
        case curlyShiba
        case huskyTail
        case goldenTail
    }

    enum EarStyle {
        case pointed
        case floppy
    }

    let companion: ComposerStatusBarPetCompanion
    let isCat: Bool
    let tailStyle: TailStyle
    let earStyle: EarStyle
    var customPattern: CustomPetPattern?
    let light: CGColor
    let mid: CGColor
    let dark: CGColor
    let backDark: CGColor
    let bellyTop: CGColor
    let bellyShade: CGColor
    let marking: CGColor
    let markingDark: CGColor
    let earInnerTop: CGColor
    let earInnerBottom: CGColor
    let irisCore: CGColor
    let irisGlow: CGColor
    let nose: CGColor
    let collar: CGColor
    let outlineLight: CGColor
    let outlineDark: CGColor
    let pixelPalette: [Character: CGColor]

    static func resolve(for companion: ComposerStatusBarPetCompanion) -> PetEmoji3DPalette {
        buildPalette(rawSpec(for: companion))
    }

    static func resolve(for customPet: CustomPetDefinition) -> PetEmoji3DPalette {
        let p = customPet.appearance.parametric
        let isCat = customPet.species != .dog
        let midHex = parseHexValue(p.furHex, fallback: 0xA855F7)
        let bellyHex = parseHexValue(p.bellyHex, fallback: 0xFAF5FF)
        let markHex = parseHexValue(p.markingHex, fallback: 0x6B21A8)
        let collarHex = parseHexValue(p.collarHex, fallback: 0x38BDF8)
        let eyeHex = parseHexValue(p.eyeHex, fallback: 0xFDE047)
        let mid = cgColor(midHex)
        let light = blendCGColor(mid, with: cgColor(0xFFFFFF), ratio: 0.34)
        let dark = blendCGColor(mid, with: cgColor(0x111827), ratio: 0.36)
        let backDark = blendCGColor(mid, with: cgColor(0x090D16), ratio: 0.48)
        let bellyTop = cgColor(bellyHex)
        let bellyShade = blendCGColor(bellyTop, with: cgColor(0x94A3B8), ratio: 0.16)
        let marking = cgColor(markHex)
        let markingDark = blendCGColor(marking, with: cgColor(0x0F172A), ratio: 0.32)
        let outlineL = blendCGColor(mid, with: cgColor(0x111827), ratio: 0.58)
        let outlineD = blendCGColor(mid, with: cgColor(0xE2E8F0), ratio: 0.28)
        let irisCore = cgColor(eyeHex)
        let cheek = cgColor(0xF68F9A)

        let pixelMap: [Character: CGColor] = [
            "O": outlineL, "F": mid, "S": marking, "W": bellyTop,
            "P": cheek, "E": irisCore, "B": cgColor(collarHex),
        ]
        return PetEmoji3DPalette(
            companion: isCat ? .orangeCat : .husky, isCat: isCat,
            tailStyle: mapTailStyle(p.tailStyle),
            earStyle: p.earStyle == .floppy ? .floppy : .pointed,
            customPattern: p.pattern,
            light: light, mid: mid, dark: dark, backDark: backDark,
            bellyTop: bellyTop, bellyShade: bellyShade,
            marking: marking, markingDark: markingDark,
            earInnerTop: cgColor(0xFCD3CE), earInnerBottom: cgColor(0xE2958E),
            irisCore: irisCore, irisGlow: blendCGColor(irisCore, with: cgColor(0xFFFFFF), ratio: 0.42),
            nose: cgColor(isCat ? 0xEC7687 : 0x331E12), collar: cgColor(collarHex),
            outlineLight: outlineL, outlineDark: outlineD,
            pixelPalette: pixelMap
        )
    }

    private static func mapTailStyle(_ style: CustomPetTailStyle) -> TailStyle {
        switch style {
        case .longCat: return .longCat
        case .fluffyCat: return .fluffyCat
        case .stubbyCorgi: return .stubbyCorgi
        case .curlyShiba: return .curlyShiba
        case .huskyTail: return .huskyTail
        case .goldenTail: return .goldenTail
        }
    }
}

extension PetEmoji3DPalette {
    private struct RawSpec {
        let companion: ComposerStatusBarPetCompanion
        let isCat: Bool
        let tail: TailStyle
        let ear: EarStyle
        let light: UInt32
        let mid: UInt32
        let dark: UInt32
        let backDark: UInt32
        let bellyTop: UInt32
        let bellyShade: UInt32
        let marking: UInt32
        let markingDark: UInt32
        let earTop: UInt32
        let earBot: UInt32
        let irisCore: UInt32
        let irisGlow: UInt32
        let nose: UInt32
        let collar: UInt32
        let outlineL: UInt32
        let outlineD: UInt32
        let cheek: UInt32
    }

    static func parseHexValue(_ raw: String, fallback: UInt32) -> UInt32 {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let parsed = UInt32(cleaned, radix: 16) else {
            return fallback
        }
        return parsed
    }

    static func blendCGColor(_ lhs: CGColor, with rhs: CGColor, ratio: CGFloat) -> CGColor {
        let lc = lhs.components ?? [0.5, 0.5, 0.5, 1.0]
        let rc = rhs.components ?? [1.0, 1.0, 1.0, 1.0]
        let t = min(1, max(0, ratio))
        let r = (lc[0]) * (1 - t) + (rc[0]) * t
        let g = (lc.count > 1 ? lc[1] : lc[0]) * (1 - t) + (rc.count > 1 ? rc[1] : rc[0]) * t
        let b = (lc.count > 2 ? lc[2] : lc[0]) * (1 - t) + (rc.count > 2 ? rc[2] : rc[0]) * t
        return CGColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    private static func buildPalette(_ r: RawSpec) -> PetEmoji3DPalette {
        let pixelMap: [Character: CGColor] = [
            "O": cgColor(r.outlineL),
            "F": cgColor(r.mid),
            "S": cgColor(r.marking),
            "W": cgColor(r.bellyTop),
            "P": cgColor(r.cheek),
            "E": cgColor(r.irisCore),
            "B": cgColor(r.collar),
        ]
        return PetEmoji3DPalette(
            companion: r.companion, isCat: r.isCat, tailStyle: r.tail, earStyle: r.ear,
            light: cgColor(r.light), mid: cgColor(r.mid), dark: cgColor(r.dark), backDark: cgColor(r.backDark),
            bellyTop: cgColor(r.bellyTop), bellyShade: cgColor(r.bellyShade),
            marking: cgColor(r.marking), markingDark: cgColor(r.markingDark),
            earInnerTop: cgColor(r.earTop), earInnerBottom: cgColor(r.earBot),
            irisCore: cgColor(r.irisCore), irisGlow: cgColor(r.irisGlow),
            nose: cgColor(r.nose), collar: cgColor(r.collar),
            outlineLight: cgColor(r.outlineL), outlineDark: cgColor(r.outlineD),
            pixelPalette: pixelMap
        )
    }

    private static func rawSpec(for companion: ComposerStatusBarPetCompanion) -> RawSpec {
        switch companion {
        case .off, .orangeCat:
            return RawSpec(
                companion: .orangeCat, isCat: true, tail: .longCat, ear: .pointed,
                light: 0xFFD79E, mid: 0xF49B42, dark: 0xBC5F18, backDark: 0xA95314,
                bellyTop: 0xFFFBF3, bellyShade: 0xEFE2CE, marking: 0xC66218, markingDark: 0x9E4B10,
                earTop: 0xFCD3CE, earBot: 0xE79995, irisCore: 0x2D1B0E, irisGlow: 0xD9822B,
                nose: 0xEC7687, collar: 0x0B7AF0, outlineL: 0x5A381D, outlineD: 0x734D2E, cheek: 0xF68F9A
            )
        case .ragdollCat:
            return RawSpec(
                companion: .ragdollCat, isCat: true, tail: .fluffyCat, ear: .pointed,
                light: 0xFFFFFF, mid: 0xF2ECE3, dark: 0xCFC3B3, backDark: 0xB8AA98,
                bellyTop: 0xFFFFFF, bellyShade: 0xE6DDD0, marking: 0x7A6555, markingDark: 0x493A30,
                earTop: 0xE8D3C9, earBot: 0xB8988E, irisCore: 0x1C56A8, irisGlow: 0x7CC4FA,
                nose: 0xEE8796, collar: 0x4DA3FF, outlineL: 0x5D4B3E, outlineD: 0x826E60, cheek: 0xF5A1AE
            )
        case .blackCat:
            return RawSpec(
                companion: .blackCat, isCat: true, tail: .longCat, ear: .pointed,
                light: 0x3D4456, mid: 0x212630, dark: 0x11141B, backDark: 0x0B0D12,
                bellyTop: 0x2A303E, bellyShade: 0x171B24, marking: 0x4E576E, markingDark: 0x1A1E26,
                earTop: 0x4B4453, earBot: 0x322C38, irisCore: 0xD97706, irisGlow: 0xFCD34D,
                nose: 0xF48FA0, collar: 0x4DA3FF, outlineL: 0x0F1218, outlineD: 0x525D73, cheek: 0xF48FA0
            )
        case .calicoCat:
            return RawSpec(
                companion: .calicoCat, isCat: true, tail: .longCat, ear: .pointed,
                light: 0xFFFFFF, mid: 0xFAF6EF, dark: 0xDDD4C8, backDark: 0xC6BBB0,
                bellyTop: 0xFFFFFF, bellyShade: 0xEAE2D6, marking: 0xEE9842, markingDark: 0x5B3B24,
                earTop: 0xFCD7D0, earBot: 0xE29A95, irisCore: 0x2F1E10, irisGlow: 0xCA7B2C,
                nose: 0xF07B8C, collar: 0x10B981, outlineL: 0x553924, outlineD: 0x785840, cheek: 0xF68F9A
            )
        case .corgi, .shiba, .husky, .goldenRetriever:
            return dogRawSpec(for: companion)
        case .westernZombie, .chineseZombie:
            return zombieRawSpec(for: companion)
        case .basketballChick:
            return basketballChickRawSpec()
        }
    }

    private static func basketballChickRawSpec() -> RawSpec {
        RawSpec(
            companion: .basketballChick, isCat: false, tail: .longCat, ear: .pointed,
            light: 0xFFFBEB, mid: 0xFEF3C7, dark: 0xFDE68A, backDark: 0xF59E0B,
            bellyTop: 0xCBD5E1, bellyShade: 0x94A3B8, marking: 0x1E293B, markingDark: 0x0F172A,
            earTop: 0xFDA4AF, earBot: 0xFB7185, irisCore: 0x1E293B, irisGlow: 0xF97316,
            nose: 0xF59E0B, collar: 0xEA580C, outlineL: 0x1E293B, outlineD: 0x94A3B8, cheek: 0xFB7185
        )
    }

    private static func zombieRawSpec(for companion: ComposerStatusBarPetCompanion) -> RawSpec {
        if companion == .westernZombie {
            return RawSpec(
                companion: .westernZombie, isCat: false, tail: .longCat, ear: .pointed,
                light: 0xB8E6C8, mid: 0x8EC5A2, dark: 0x5D9271, backDark: 0x457357,
                bellyTop: 0xE2E8F0, bellyShade: 0xCBD5E1, marking: 0x475569, markingDark: 0x334155,
                earTop: 0xFCA5A5, earBot: 0xF87171, irisCore: 0x1E293B, irisGlow: 0xFEF08A,
                nose: 0xFDA4AF, collar: 0xF59E0B, outlineL: 0x2F4F3E, outlineD: 0x80BA96, cheek: 0xFCA5A5
            )
        }
        return RawSpec(
            companion: .chineseZombie, isCat: false, tail: .longCat, ear: .pointed,
            light: 0xF1F5F9, mid: 0xDDE6ED, dark: 0x94A3B8, backDark: 0x64748B,
            bellyTop: 0xFEF08A, bellyShade: 0xFACC15, marking: 0x1E2B48, markingDark: 0x111827,
            earTop: 0xFCA5A5, earBot: 0xEF4444, irisCore: 0x1E293B, irisGlow: 0xF87171,
            nose: 0xDC2626, collar: 0xEF4444, outlineL: 0x1E293B, outlineD: 0x94A3B8, cheek: 0xFDA4AF
        )
    }

    private static func dogRawSpec(for companion: ComposerStatusBarPetCompanion) -> RawSpec {
        switch companion {
        case .corgi:
            return RawSpec(
                companion: .corgi, isCat: false, tail: .stubbyCorgi, ear: .pointed,
                light: 0xFFD08C, mid: 0xED923E, dark: 0xB85E19, backDark: 0x9F4D11,
                bellyTop: 0xFFFDF9, bellyShade: 0xEAE0D2, marking: 0xFFFDF9, markingDark: 0xE6D9C6,
                earTop: 0xFCD3CE, earBot: 0xE2958E, irisCore: 0x24160B, irisGlow: 0x8A5329,
                nose: 0x382214, collar: 0x10B981, outlineL: 0x5D391C, outlineD: 0x7D5331, cheek: 0xF68F9A
            )
        case .shiba:
            return RawSpec(
                companion: .shiba, isCat: false, tail: .curlyShiba, ear: .pointed,
                light: 0xFBC278, mid: 0xDF8231, dark: 0xA65214, backDark: 0x8F430E,
                bellyTop: 0xFFF8EC, bellyShade: 0xE8D8C3, marking: 0xFFF8EC, markingDark: 0xDFCEB6,
                earTop: 0xF9D6BF, earBot: 0xD99E82, irisCore: 0x23150B, irisGlow: 0x885128,
                nose: 0x331E12, collar: 0xD99B26, outlineL: 0x58351A, outlineD: 0x785030, cheek: 0xF68F9A
            )
        case .husky:
            return RawSpec(
                companion: .husky, isCat: false, tail: .huskyTail, ear: .pointed,
                light: 0x758094, mid: 0x4A5366, dark: 0x282E3B, backDark: 0x1D222D,
                bellyTop: 0xFFFFFF, bellyShade: 0xE4EAF2, marking: 0x2A303D, markingDark: 0x1B2029,
                earTop: 0xE5D4CE, earBot: 0xA38C88, irisCore: 0x0284C7, irisGlow: 0x7DD3FC,
                nose: 0x272D38, collar: 0x4DA3FF, outlineL: 0x252B37, outlineD: 0x626F87, cheek: 0xF598AA
            )
        default:
            return RawSpec(
                companion: .goldenRetriever, isCat: false, tail: .goldenTail, ear: .floppy,
                light: 0xFFE3AD, mid: 0xEEB65D, dark: 0xC68734, backDark: 0xAA6F24,
                bellyTop: 0xFFF8E6, bellyShade: 0xEFE0C2, marking: 0xD99842, markingDark: 0xB37628,
                earTop: 0xE2A552, earBot: 0xBD7E2D, irisCore: 0x2E1A0C, irisGlow: 0x9E6028,
                nose: 0x382114, collar: 0x0B7AF0, outlineL: 0x5E3E1C, outlineD: 0x845B30, cheek: 0xF6909D
            )
        }
    }

    static func cgColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: alpha)
    }
}
