import CoreGraphics

// Arcade All-Stars hair, including the crown band and the unfilled polylines.
enum ArcadeHairData {
    static func back(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle {
        case .heroCap:
            return [
                .init(.ellipse(39, 72, 242, 166)),
                .init(.path("M 35 118 C 36 6 271 4 275 116 Z")),
            ]
        case .foxHood:
            return [
                .init(.polygon([43, 133, 24, 9, 111, 65, 217, 65, 294, 10, 277, 148, 281, 220, 246, 252, 70, 252, 38, 222])),
                .init(.polygon([40, 35, 82, 77, 49, 97]), .accent),
                .init(.polygon([280, 36, 270, 99, 238, 78]), .accent),
            ]
        case .knightHelm:
            return [
                .init(.ellipse(37, 47, 248, 213)),
                .init(.polygon([131, 55, 130, 24, 173, 8, 223, 24, 202, 52]), .accent),
                .init(.roundedRect(21, 121, 34, 80, 12)),
                .init(.roundedRect(269, 121, 34, 80, 12)),
            ]
        case .crown:
            return [
                .init(.path("M 44 143 C 21 18 292 18 279 140 Q 265 203 277 253 L 243 235 L 72 235 Q 40 271 41 255 Z")),
            ]
        case .robot:
            return [
                .init(.roundedRect(34, 45, 254, 205, 48)),
                .init(.roundedRect(13, 125, 31, 68, 10)),
                .init(.roundedRect(278, 125, 31, 68, 10)),
                .init(.roundedRect(155, 12, 14, 41, 6), .accent),
                .init(.ellipse(149, 5, 26, 22), .accent),
            ]
        case .leafCap:
            return [
                .init(.ellipse(43, 73, 233, 169)),
                .init(.path("M 36 113 C 51 32 132 29 231 41 Q 272 37 301 18 Q 305 74 264 113 Z")),
            ]
        case .pilot:
            return [
                .init(.ellipse(34, 35, 254, 230)),
                .init(.ellipse(12, 116, 54, 87)),
                .init(.ellipse(259, 116, 49, 87)),
                .init(.roundedRect(154, 37, 18, 63, 8), .accent),
            ]
        case .bearHood:
            return [
                .init(.ellipse(12, 40, 89, 93)),
                .init(.ellipse(220, 40, 89, 93)),
                .init(.ellipse(34, 64, 251, 196)),
                .init(.ellipse(32, 60, 49, 51), .accent),
                .init(.ellipse(240, 60, 49, 51), .accent),
            ]
        case .jester:
            return [
                .init(.ellipse(41, 70, 237, 171)),
                .init(.path("M 36 112 C 45 61 42 28 17 46 C 71 3 124 22 133 58 Q 146 5 186 14 L 215 58 Q 284 10 303 46 Q 272 44 280 117 Z")),
                .init(.ellipse(5, 42, 25, 26), .accent),
                .init(.ellipse(175, 7, 24, 25), .accent),
                .init(.ellipse(289, 42, 25, 26), .accent),
            ]
        case .pirate:
            return [
                .init(.ellipse(40, 61, 240, 188)),
                .init(.polygon([12, 88, 47, 23, 92, 44, 162, 13, 227, 44, 274, 22, 308, 88, 274, 125, 43, 125])),
            ]
        default:
            return []
        }
    }

    static func front(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle {
        case .heroCap:
            return [
                .init(.path("M 34 113 Q 151 90 276 113 Q 321 131 292 136 Q 160 116 38 132 Z")),
                .init(.ellipse(135, 55, 53, 43), .accent),
                .init(.polygon([153, 66, 168, 66, 175, 78, 162, 90, 149, 78]), .outfit),
            ]
        case .foxHood, .bearHood:
            return [
                .init(.path("M 37 159 C 17 40 300 39 283 159 L 255 140 Q 251 96 216 117 Q 187 146 162 135 Q 136 147 109 117 Q 74 96 65 140 Z")),
                .init(.ellipse(147, 100, 30, 20), .accent),
            ]
        case .knightHelm:
            return [
                .init(.path("M 38 142 Q 43 40 163 51 Q 282 42 284 142 L 260 156 L 256 117 Q 162 99 67 117 L 62 156 Z")),
                .init(.roundedRect(153, 52, 20, 51, 5), .accent),
                .init(.polyline([34, 148, 42, 178]), .none),
                .init(.polyline([288, 148, 280, 178]), .none),
            ]
        case .crown:
            return [
                .init(.path("M 41 147 C 29 59 89 48 177 55 C 261 46 282 94 280 145 Q 235 137 177 96 Q 108 156 74 151 L 60 116 Z")),
                .init(.polygon([108, 76, 99, 32, 132, 51, 160, 17, 190, 51, 222, 32, 214, 78]), .accent),
                .init(.ellipse(151, 47, 20, 22), .outfit),
            ]
        case .robot:
            return [
                .init(.roundedRect(47, 53, 228, 65, 25)),
                .init(.roundedRect(48, 220, 225, 29, 12)),
                .init(.roundedRect(73, 73, 34, 16, 6), .accent),
                .init(.roundedRect(215, 73, 34, 16, 6), .accent),
                .init(.polyline([129, 234, 195, 234]), .none),
                .init(.ellipse(25, 142, 10, 12), .accent),
                .init(.ellipse(285, 142, 10, 12), .accent),
            ]
        case .leafCap:
            return [
                .init(.path("M 34 119 Q 157 74 273 118 L 266 139 Q 161 111 43 141 Z")),
                .init(.polygon([219, 87, 262, 52, 257, 94, 222, 111]), .accent),
                .init(.polyline([227, 102, 252, 69]), .none),
            ]
        case .pilot:
            return [
                .init(.path("M 37 147 C 29 20 293 21 284 147 L 261 151 Q 164 62 65 151 Z")),
                .init(.roundedRect(154, 45, 18, 53, 8), .accent),
                .init(.ellipse(26, 137, 27, 44), .accent),
                .init(.ellipse(273, 137, 23, 44), .accent),
            ]
        case .jester:
            return [
                .init(.polygon([37, 118, 72, 88, 118, 81, 165, 102, 210, 79, 256, 91, 281, 118, 257, 140, 236, 122, 210, 145, 185, 123, 159, 145, 132, 123, 103, 144, 79, 121, 58, 143]), .accent),
            ]
        case .pirate:
            return [
                .init(.path("M 19 96 Q 158 68 301 96 L 278 130 Q 159 106 43 129 Z")),
                .init(.ellipse(139, 49, 43, 40), .accent),
                .init(.polygon([157, 56, 166, 56, 174, 69, 161, 82, 148, 69]), .outfit),
            ]
        default:
            return []
        }
    }
}
