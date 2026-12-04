import CoreGraphics

// Storybook Spirits hair and outfits.
enum StorybookHairData {
    static func back(_ hairstyle: HelpiiPortraitHairstyle, framing: HelpiiPortraitFraming) -> [PortraitPiece] {
        switch hairstyle {
        case .seedHood:
            return [
                .init(.ellipse(32, 54, 256, 206)),
                .init(.path("M 148 65 C 99 67 92 36 111 16 Q 154 11 162 51 Q 183 8 221 18 Q 233 63 166 69 Z")),
            ]
        case .ribbonBob:
            return [
                .init(.ellipse(35, 47, 250, 207)),
                .init(.ellipse(43, 159, 49, 91)),
                .init(.ellipse(232, 157, 47, 93)),
            ]
        case .sleepyEars:
            return [
                .init(.ellipse(43, 16, 65, 130)),
                .init(.ellipse(225, 36, 66, 109)),
                .init(.ellipse(31, 72, 258, 188)),
                .init(.ellipse(61, 40, 29, 62), .accent),
                .init(.ellipse(241, 55, 29, 52), .accent),
            ]
        case .meadowHat:
            return [
                .init(.ellipse(42, 67, 237, 187)),
                .init(.ellipse(82, 23, 157, 99)),
                .init(.ellipse(14, 79, 291, 51)),
            ]
        case .catKerchief:
            return [
                .init(.path("M 34 153 Q 27 58 39 24 Q 81 32 107 67 Q 165 45 222 68 Q 250 32 280 29 Q 295 96 284 177 Q 163 307 35 191 Z")),
                .init(.ellipse(51, 47, 27, 47), .hairHighlight),
                .init(.ellipse(250, 49, 23, 45), .hairHighlight),
            ]
        case .windPart:
            return [
                .init(.ellipse(35, 44, 247, 209)),
                .init(.path("M 248 142 Q 269 207 294 215 Q 265 250 231 240 Z")),
            ]
        case .candleTuft:
            return [
                .init(.path("M 32 177 C 23 105 97 113 108 58 Q 121 62 117 90 C 161 68 142 32 183 12 C 178 50 229 49 234 89 Q 247 81 261 64 C 255 116 310 141 282 194 Q 153 321 32 177 Z")),
            ]
        case .berryBraids:
            return [
                .init(.ellipse(39, 50, 241, 192)),
                .init(.ellipse(42, 164, 52, 78)),
                .init(.ellipse(232, 164, 48, 78)),
                .init(.ellipse(48, 218, 36, 17), .accent),
                .init(.ellipse(239, 218, 33, 17), .accent),
            ]
        case .acornCap:
            return [
                .init(.ellipse(38, 64, 246, 189)),
                .init(.roundedRect(151, 10, 20, 42, 9)),
                .init(.ellipse(32, 36, 255, 101)),
            ]
        case .moonMantle:
            let y: CGFloat = framing == .fullBody ? 274 : 242
            return [
                .init(.path("M 25 \(y) C 40 85 86 17 170 19 C 250 39 275 152 297 \(y) Q 156 \(y - 22) 25 \(y) Z")),
            ]
        default:
            return []
        }
    }

    static func front(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle {
        case .seedHood:
            return [
                .init(.path(fringe)),
                .init(.leaf(x: 137, y: 63), .accent),
            ]
        case .ribbonBob:
            return [
                .init(.path(fringe)),
                .init(.path("M 215 65 C 175 83 164 51 177 38 Q 209 29 219 56 C 243 25 280 22 268 48 Q 270 85 222 72 Z"), .accent),
                .init(.ellipse(211, 53, 21, 23), .outfit),
            ]
        case .sleepyEars:
            return [
                .init(.path(fringe)),
                .init(.ellipse(124, 78, 20, 13), .hairHighlight),
                .init(.ellipse(158, 71, 22, 14), .hairHighlight),
                .init(.ellipse(194, 80, 20, 13), .hairHighlight),
            ]
        case .meadowHat:
            return [
                .init(.path(fringe)),
                .init(.roundedRect(70, 67, 181, 22, 10), .accent),
                .init(.ellipse(14, 84, 291, 36)),
                .init(.leaf(x: 225, y: 53), .outfit),
            ]
        case .catKerchief:
            return [
                .init(.path(fringe)),
                .init(.path("M 34 99 Q 152 28 282 99 L 277 119 Q 158 67 40 119 Z"), .accent),
                .init(.ellipse(254, 90, 24, 23), .outfit),
            ]
        case .windPart:
            return [
                .init(.path(fringe)),
                .init(.path("M 63 104 Q 105 40 184 62 Q 122 67 63 104 Z"), .hairHighlight, stroked: false),
            ]
        case .candleTuft:
            return [
                .init(.path(fringe)),
                .init(.leaf(x: 153, y: 48), .accent),
            ]
        case .berryBraids:
            return [
                .init(.path(fringe)),
                .init(.ellipse(48, 119, 17, 18), .accent),
                .init(.ellipse(61, 108, 17, 18), .accent),
                .init(.leaf(x: 57, y: 81), .outfit),
            ]
        case .acornCap:
            return [
                .init(.path(fringe)),
                .init(.roundedRect(29, 87, 260, 34, 16), .hairShadow),
                .init(.polyline([65, 57, 83, 80]), .none),
                .init(.polyline([102, 43, 122, 77]), .none),
                .init(.polyline([145, 39, 163, 76]), .none),
                .init(.polyline([187, 43, 205, 78]), .none),
                .init(.polyline([226, 57, 242, 81]), .none),
            ]
        case .moonMantle:
            return [
                .init(.path(fringe)),
                .init(.ellipse(153, 51, 30, 31), .accent),
                .init(.ellipse(166, 46, 25, 27)),
            ]
        default:
            return []
        }
    }

    private static let fringe = "M 38 145 C 15 31 289 32 280 140 L 257 143 Q 245 112 204 104 Q 192 126 172 128 L 174 105 Q 153 127 121 132 L 125 109 Q 81 122 64 147 Z"

    /// Torso shared by every storybook outfit followed by the outfit's own pieces. Nil for other outfits.
    static func outfit(_ outfit: HelpiiPortraitOutfit) -> [PortraitPiece]? {
        let torso: [PortraitPiece] = [
                .init(.path("M 137 243 Q 164 255 189 243 Q 204 297 218 334 Q 165 357 111 334 Q 125 283 137 243 Z"), .outfit),
        ]
        switch outfit {
        case .forestPoncho:
            return torso + [
                .init(.path("M 137 245 Q 111 267 103 300 Q 123 300 165 323 Q 205 312 224 301 Q 211 265 189 245 Z"), .outfit),
                .init(.roundedRect(135, 249, 56, 17, 8), .accent),
                .init(.leaf(x: 152, y: 272), .accent),
            ]
        case .courierDress:
            return torso + [
                .init(.roundedRect(135, 248, 57, 14, 6), .accent),
                .init(.path("M 139 256 L 147 254 L 197 309 L 189 315 Z")),
                .init(.roundedRect(175, 298, 37, 36, 9), .accent),
                .init(.polyline([178, 309, 208, 309]), .none),
            ]
        case .gardenApron:
            return torso + [
                .init(.roundedRect(137, 253, 11, 44, 4), .accent),
                .init(.roundedRect(181, 253, 11, 44, 4), .accent),
                .init(.roundedRect(130, 276, 70, 63, 13), .accent),
                .init(.roundedRect(148, 302, 34, 24, 7), .outfit),
            ]
        case .travelCoat:
            return torso + [
                .init(.roundedRect(133, 245, 63, 19, 8), .accent),
                .init(.roundedRect(174, 256, 16, 41, 5), .accent),
                .init(.polyline([164, 266, 164, 341]), .none),
                .init(.ellipse(169, 279, 6, 6)),
                .init(.ellipse(169, 299, 6, 6)),
                .init(.polyline([128, 313, 149, 313]), .none),
                .init(.polyline([182, 313, 201, 313]), .none),
            ]
        case .lanternRobe:
            return torso + [
                .init(.polyline([143, 253, 184, 286, 150, 335]), .none),
                .init(.roundedRect(124, 288, 79, 14, 5)),
                .init(.roundedRect(153, 284, 21, 22, 8), .accent),
                .init(.leaf(x: 173, y: 315), .accent),
            ]
        default:
            return nil
        }
    }
}
