import CoreGraphics

/// A plain colour value so that the palette stays free of drawing frameworks.
public struct PortraitColor: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
    public var isGenericRGB: Bool

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1, isGenericRGB: Bool = false) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        self.isGenericRGB = isGenericRGB
    }

    /// `0xRRGGBB` to sRGB.
    public init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    public var cgColor: CGColor {
        if isGenericRGB {
            return CGColor(red: red, green: green, blue: blue, alpha: alpha)
        }
        return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// `c + (target - c) * t` per channel, opaque.
    func mixed(toward target: Double, by t: Double, generic: Bool = false) -> PortraitColor {
        PortraitColor(
            red: red + (target - red) * t,
            green: green + (target - green) * t,
            blue: blue + (target - blue) * t,
            alpha: 1,
            isGenericRGB: generic
        )
    }
}

public enum PortraitPalette {
    public static let ink = PortraitColor(red: 0.055, green: 0.07, blue: 0.09)
    public static let storybookInk = PortraitColor(hex: 0x42332F)
    public static let classicEye = PortraitColor(red: 1, green: 1, blue: 1, alpha: 0.95)
    public static let sclera = PortraitColor(red: 0.99, green: 0.99, blue: 0.98)
    public static let cheek = PortraitColor(hex: 0xE7828F)
    public static let cloudCheek = PortraitColor(hex: 0xDF8C9C)
    public static let heart = PortraitColor(hex: 0xE26487)
    public static let headShadow = PortraitColor(red: 0.16, green: 0.18, blue: 0.23)

    public static func skin(_ tone: HelpiiPortraitSkinTone) -> PortraitColor {
        switch tone {
        case .porcelain: return PortraitColor(hex: 0xF7DFD1)
        case .peach: return PortraitColor(hex: 0xFFC9AD)
        case .sand: return PortraitColor(hex: 0xF5C79B)
        case .warmTan: return PortraitColor(hex: 0xEAB18F)
        case .caramel: return PortraitColor(hex: 0xB97651)
        case .cocoa: return PortraitColor(hex: 0x8A5342)
        case .umber: return PortraitColor(hex: 0x75472F)
        case .deep: return PortraitColor(hex: 0x694137)
        }
    }

    /// Dark hair column.
    public static func darkHair(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0x479BBC)
        case .coral: return PortraitColor(hex: 0xF67871)
        case .mint: return PortraitColor(hex: 0x159F79)
        case .honey: return PortraitColor(hex: 0xE5AE28)
        case .violet: return PortraitColor(hex: 0x8067B7)
        case .ember: return PortraitColor(hex: 0x983F2B)
        case .rose: return PortraitColor(hex: 0xD76092)
        case .cobalt: return PortraitColor(hex: 0x343B78)
        case .peach: return PortraitColor(hex: 0x593B43)
        case .moon: return PortraitColor(hex: 0xBBC5DB)
        }
    }

    /// Light column, used for outfits and irises.
    public static func light(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0x70CCF5)
        case .coral: return PortraitColor(hex: 0xFF9990)
        case .mint: return PortraitColor(hex: 0x68D2A9)
        case .honey: return PortraitColor(hex: 0xF6D268)
        case .violet: return PortraitColor(hex: 0xB3A0E1)
        case .ember: return PortraitColor(hex: 0xEDA064)
        case .rose: return PortraitColor(hex: 0xEEABCF)
        case .cobalt: return PortraitColor(hex: 0x8C9EEB)
        case .peach: return PortraitColor(hex: 0xF3B093)
        case .moon: return PortraitColor(hex: 0xC1DCCB)
        }
    }

    public static func accent(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue, .cobalt: return PortraitColor(hex: 0xF9CC77)
        case .coral, .rose: return PortraitColor(hex: 0xBFE7C7)
        case .mint, .moon: return PortraitColor(hex: 0xF1BCDB)
        case .honey, .ember: return PortraitColor(hex: 0x9ADBD1)
        case .violet, .peach: return PortraitColor(hex: 0xF9D58B)
        }
    }

    /// Avatar background column.
    public static func background(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0xF9D1B4)
        case .coral: return PortraitColor(hex: 0xD9CEF5)
        case .mint: return PortraitColor(hex: 0xF8EDB8)
        case .honey: return PortraitColor(hex: 0xBCE4F8)
        case .violet: return PortraitColor(hex: 0xD3EDCE)
        case .ember: return PortraitColor(hex: 0xBCE7DF)
        case .rose: return PortraitColor(hex: 0xC9DDF7)
        case .cobalt: return PortraitColor(hex: 0xF7DCB5)
        case .peach: return PortraitColor(hex: 0xF2CFDE)
        case .moon: return PortraitColor(hex: 0xDDD2F5)
        }
    }

    /// Background display names.
    public static func backgroundName(_ colorway: HelpiiPortraitColorway) -> String {
        switch colorway {
        case .blue: return "Peach"
        case .coral: return "Lilac"
        case .mint: return "Butter"
        case .honey: return "Sky"
        case .violet: return "Sage"
        case .ember: return "Seafoam"
        case .rose: return "Periwinkle"
        case .cobalt: return "Apricot"
        case .peach: return "Blush"
        case .moon: return "Lavender"
        }
    }

    /// Storybook hair column.
    public static func storybookHair(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0x426A73)
        case .coral: return PortraitColor(hex: 0xAA6252)
        case .mint: return PortraitColor(hex: 0x53684D)
        case .honey: return PortraitColor(hex: 0x9C763E)
        case .violet: return PortraitColor(hex: 0x665E78)
        case .ember: return PortraitColor(hex: 0x854B32)
        case .rose: return PortraitColor(hex: 0x9E6375)
        case .cobalt: return PortraitColor(hex: 0x343D4A)
        case .peach: return PortraitColor(hex: 0x493A35)
        case .moon: return PortraitColor(hex: 0x92998C)
        }
    }

    /// Storybook outfit column.
    public static func storybookOutfit(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0x81A7B3)
        case .coral: return PortraitColor(hex: 0xD48E7D)
        case .mint: return PortraitColor(hex: 0x91AA83)
        case .honey: return PortraitColor(hex: 0xDEBE76)
        case .violet: return PortraitColor(hex: 0xAAA0BD)
        case .ember: return PortraitColor(hex: 0xBD8866)
        case .rose: return PortraitColor(hex: 0xC899A7)
        case .cobalt: return PortraitColor(hex: 0x7887A2)
        case .peach: return PortraitColor(hex: 0xDBC0A0)
        case .moon: return PortraitColor(hex: 0xC7CEBC)
        }
    }

    /// Cloud Club base colours.
    public static func cloudClubBase(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        switch colorway {
        case .blue: return PortraitColor(hex: 0x73BCE9)
        case .coral: return PortraitColor(hex: 0xEE9A98)
        case .mint: return PortraitColor(hex: 0x71C5AC)
        case .honey: return PortraitColor(hex: 0xE7C064)
        case .violet: return PortraitColor(hex: 0xAF98DB)
        case .ember: return PortraitColor(hex: 0xDEAA7E)
        case .rose: return PortraitColor(hex: 0xDB99BD)
        case .cobalt: return PortraitColor(hex: 0x899DDD)
        case .peach: return PortraitColor(hex: 0xEFB29A)
        case .moon: return PortraitColor(hex: 0xB5C9DE)
        }
    }

    /// Cloud Club gradient stop, `mix(base → white)`. The stops are .87, .55 and .12.
    public static func cloudClubTint(_ colorway: HelpiiPortraitColorway, toward t: Double) -> PortraitColor {
        cloudClubBase(colorway).mixed(toward: 1, by: t)
    }

    public static let cloudClubGradientStops: [Double] = [0.87, 0.55, 0.12]

    /// Cloud Club mouth and eye colour, `c * .3 + .12` per channel.
    public static func cloudClubFeature(_ colorway: HelpiiPortraitColorway) -> PortraitColor {
        let base = cloudClubBase(colorway)
        return PortraitColor(red: base.red * 0.3 + 0.12, green: base.green * 0.3 + 0.12, blue: base.blue * 0.3 + 0.12)
    }

    public static func classicTrio(_ colorway: HelpiiPortraitColorway) -> (light: PortraitColor, deep: PortraitColor, mid: PortraitColor) {
        switch colorway {
        case .blue: return (PortraitColor(hex: 0xB4E8EE), PortraitColor(hex: 0x438FDA), PortraitColor(hex: 0x79C5ED))
        case .coral: return (PortraitColor(hex: 0xF8C3A4), PortraitColor(hex: 0xE86E79), PortraitColor(hex: 0xEF9A91))
        case .mint: return (PortraitColor(hex: 0xBFDE9F), PortraitColor(hex: 0x46A88C), PortraitColor(hex: 0x86C9A0))
        case .honey: return (PortraitColor(hex: 0xF8E7A9), PortraitColor(hex: 0xDCA443), PortraitColor(hex: 0xEACB70))
        case .violet: return (PortraitColor(hex: 0xDBC0E9), PortraitColor(hex: 0x8765C3), PortraitColor(hex: 0xB197DA))
        case .ember: return (PortraitColor(hex: 0xF5CE93), PortraitColor(hex: 0xD7774B), PortraitColor(hex: 0xE8A16E))
        case .rose: return (PortraitColor(hex: 0xF4C5D8), PortraitColor(hex: 0xCF6C9F), PortraitColor(hex: 0xE69EBE))
        case .cobalt: return (PortraitColor(hex: 0xB8C4EC), PortraitColor(hex: 0x556CB2), PortraitColor(hex: 0x8393CD))
        case .peach: return (PortraitColor(hex: 0xF7E1AA), PortraitColor(hex: 0xE58FAA), PortraitColor(hex: 0xF0C4B0))
        case .moon: return (PortraitColor(hex: 0xE2DDED), PortraitColor(hex: 0x95A6BC), PortraitColor(hex: 0xBFCAD6))
        }
    }
}

public extension HelpiiPortraitAppearance {
    /// Hair and classic body colour.
    var bodyColor: PortraitColor {
        switch pack {
        case .classicClouds: return PortraitPalette.classicTrio(hairColor).mid
        case .cloudClub: return PortraitPalette.cloudClubBase(hairColor)
        case .storybookSpirits: return PortraitPalette.storybookHair(hairColor)
        default: return PortraitPalette.darkHair(hairColor)
        }
    }

    var outfitPaint: PortraitColor {
        pack == .storybookSpirits ? PortraitPalette.storybookOutfit(outfitColor) : PortraitPalette.light(outfitColor)
    }

    var accentPaint: PortraitColor { PortraitPalette.accent(accentColor) }
    var skinPaint: PortraitColor { PortraitPalette.skin(skinTone) }
    var backgroundPaint: PortraitColor { PortraitPalette.background(backgroundColor) }

    var eyePaint: PortraitColor {
        switch pack {
        case .classicClouds: return PortraitPalette.classicEye
        case .cloudClub: return PortraitPalette.cloudClubBase(eyeColor)
        case .storybookSpirits: return PortraitPalette.storybookHair(eyeColor)
        default: return PortraitPalette.light(eyeColor)
        }
    }

    /// Piece fill resolution. Shadow mixes .23 toward black, highlight .16 toward white.
    func paint(for fill: HelpiiPortraitHairFill) -> PortraitColor {
        switch fill {
        case .hair: return bodyColor
        case .hairShadow: return bodyColor.mixed(toward: 0, by: 0.23, generic: true)
        case .hairHighlight: return bodyColor.mixed(toward: 1, by: 0.16, generic: true)
        case .outfit: return outfitPaint
        case .accent: return accentPaint
        }
    }
}
