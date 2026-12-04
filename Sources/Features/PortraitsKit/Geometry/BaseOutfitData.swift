import CoreGraphics

/// A paint slot used only by the base outfits, which also draw in skin-independent body colour.
enum BaseOutfitPaint: Sendable {
    case outfit, accent, body, none
}

struct BaseOutfitPiece: Sendable {
    var shape: PortraitShape
    var paint: BaseOutfitPaint
    var stroked: Bool

    init(_ shape: PortraitShape, _ paint: BaseOutfitPaint, stroked: Bool = true) {
        self.shape = shape
        self.paint = paint
        self.stroked = stroked
    }
}

/// The five base outfits, in code order.
enum BaseOutfitData {
    /// Shared torso with an outfit-specific hem.
    static func torsoPath(_ outfit: HelpiiPortraitOutfit) -> String {
        let prefix = "M 140 243 Q 162 247 184 243 Q 188 242 190 250 "
        let suffix = " Q 135 242 140 243 Z"
        switch outfit {
        case .dress:
            return prefix + "C 202 276 220 312 228 331 C 234 340 232 343 220 346 C 188 356 144 356 111 346 C 101 343 99 340 104 331 C 116 306 127 271 134 250" + suffix
        case .hoodie:
            return prefix + "C 198 275 207 308 208 325 C 210 337 207 342 196 342 Q 165 345 134 342 C 123 342 120 337 122 326 C 123 309 129 276 134 250" + suffix
        default:
            return prefix + "C 196 274 203 307 207 329 C 209 335 207 336 201 338 C 181 345 148 345 129 338 C 124 336 122 335 123 329 C 126 307 130 273 134 250" + suffix
        }
    }

    static func pieces(_ outfit: HelpiiPortraitOutfit) -> [BaseOutfitPiece] {
        var pieces = [BaseOutfitPiece(.path(torsoPath(outfit)), .outfit)]
        switch outfit {
        case .classic:
            pieces += [
                BaseOutfitPiece(.roundedRect(130, 237, 67, 25, 12), .outfit, stroked: false),
                BaseOutfitPiece(.path("M 148 261 C 135 260 131 258 131 251 C 130 244 134 238 142 238 Q 164 236 184 238 C 193 238 196 241 196 250 C 197 258 190 260 179 261"), .none),
                BaseOutfitPiece(.roundedRect(147, 282, 32, 23, 7), .accent),
                BaseOutfitPiece(.ellipse(158, 289, 9, 9), .body, stroked: false),
            ]
        case .hoodie:
            pieces += [
                BaseOutfitPiece(.roundedRect(126, 236, 75, 32, 16), .accent),
                BaseOutfitPiece(.path("M 148 262 L 150 285 M 177 262 L 175 285"), .none),
                BaseOutfitPiece(.roundedPolygon([142, 301, 185, 301, 193, 324, 134, 324], radius: 5), .accent),
            ]
        case .dress:
            pieces += [
                BaseOutfitPiece(.roundedPolygon([128, 281, 202, 281, 208, 295, 123, 295], radius: 3), .accent),
                BaseOutfitPiece(.ellipse(158, 281, 13, 14), .body),
            ]
        case .overalls:
            pieces += [
                BaseOutfitPiece(.roundedRect(137, 249, 12, 46, 4), .accent),
                BaseOutfitPiece(.roundedRect(178, 249, 12, 46, 4), .accent),
                BaseOutfitPiece(.roundedRect(137, 275, 54, 41, 7), .accent),
                BaseOutfitPiece(.ellipse(141, 279, 7, 7), .body, stroked: false),
                BaseOutfitPiece(.ellipse(180, 279, 7, 7), .body, stroked: false),
                BaseOutfitPiece(.roundedRect(153, 296, 23, 13, 3), .outfit),
            ]
        case .jacket:
            for right in [false, true] {
                pieces += [
                    BaseOutfitPiece(.roundedPolygon([right ? 184 : 140, 247, right ? 198 : 127, 270, 164, 291], radius: 3), .accent),
                    BaseOutfitPiece(.roundedRect(right ? 178 : 134, 302, 18, 14, 3), .accent),
                ]
            }
            pieces.append(BaseOutfitPiece(.path("M 164 290 L 164 338"), .none))
        default:
            break
        }
        return pieces
    }

    /// Right sleeve; the left arm mirrors it about x = 166.
    static let sleevePath = "M 188 248 C 192 247 195 249 198 254 C 208 270 220 293 227 310 C 230 316 228 317 224 319 L 212 324 C 208 326 205 325 204 320 C 199 302 192 279 187 260 C 185 254 184 249 188 248 Z"
}
