import CoreGraphics

// Outfits of the Ki Crew and Arcade packs, including their polygons and the monk robe beads.
enum PackOutfitData {
    /// Torso plus the outfit's own pieces. Empty for the base outfits, which the body builder draws itself.
    static func pieces(_ outfit: HelpiiPortraitOutfit) -> [PortraitPiece] {
        if let storybook = StorybookHairData.outfit(outfit) { return storybook }
        guard outfit.rawIndex >= HelpiiPortraitOutfit.gi.rawIndex else { return [] }
        return torso(outfit) + details(outfit)
    }

    private static func torso(_ outfit: HelpiiPortraitOutfit) -> [PortraitPiece] {
        switch outfit {
        case .royalDress:
            return [
                .init(.path("M 138 244 Q 164 259 188 244 C 197 278 221 309 231 334 Q 168 371 99 334 C 111 310 127 276 138 244 Z"), .outfit),
            ]
        case .mascotSuit:
            return [
                .init(.ellipse(120, 238, 89, 109), .outfit),
            ]
        default:
            return [
                .init(.path("M 138 243 Q 165 254 188 243 Q 202 286 210 333 Q 214 346 190 343 L 170 341 L 164 323 L 157 343 L 128 343 Q 117 341 119 331 Q 127 276 138 243 Z"), .outfit),
            ]
        }
    }

    private static func details(_ outfit: HelpiiPortraitOutfit) -> [PortraitPiece] {
        switch outfit {
        case .gi:
            return [
                .init(.polygon([139, 245, 160, 270, 187, 244, 199, 263, 158, 301, 127, 267]), .accent),
                .init(.polygon([142, 245, 165, 269, 185, 248, 177, 274, 151, 289, 128, 263]), .outfit),
                .init(.roundedRect(122, 293, 82, 16, 4)),
                .init(.polygon([178, 306, 193, 307, 206, 334, 192, 332])),
                .init(.ellipse(174, 270, 16, 16), .accent),
            ]
        case .battleArmor:
            return [
                .init(.roundedRect(130, 246, 67, 65, 12), .accent),
                .init(.roundedRect(137, 251, 17, 33, 5), .outfit),
                .init(.roundedRect(174, 251, 17, 33, 5), .outfit),
                .init(.roundedRect(141, 285, 46, 21, 5), .outfit),
                .init(.polyline([143, 292, 186, 292]), .none),
                .init(.polyline([143, 300, 184, 300]), .none),
                .init(.roundedRect(122, 311, 82, 15, 4)),
            ]
        case .trainingSuit:
            return [
                .init(.polygon([136, 246, 146, 246, 153, 339, 135, 339]), .accent),
                .init(.polygon([179, 246, 189, 246, 196, 339, 179, 339]), .accent),
                .init(.roundedRect(149, 252, 28, 14, 6)),
                .init(.polyline([164, 267, 164, 320]), .none),
                .init(.ellipse(168, 278, 12, 12), .accent),
            ]
        case .flightSuit:
            return [
                .init(.roundedRect(133, 241, 62, 21, 9), .accent),
                .init(.roundedRect(143, 269, 43, 34, 6)),
                .init(.roundedRect(150, 276, 28, 10, 3), .accent),
                .init(.polyline([152, 293, 158, 293]), .none),
                .init(.polyline([169, 293, 176, 293]), .none),
                .init(.roundedRect(121, 312, 84, 13, 4), .accent),
                .init(.roundedRect(163, 309, 18, 18, 4)),
            ]
        case .adventurer:
            return [
                .init(.polygon([138, 246, 157, 263, 149, 302, 125, 299]), .accent),
                .init(.polygon([186, 246, 169, 263, 177, 302, 202, 299]), .accent),
                .init(.roundedRect(124, 310, 80, 15, 4)),
                .init(.roundedRect(153, 308, 23, 19, 4), .accent),
                .init(.polygon([139, 246, 190, 246, 168, 273])),
                .init(.polygon([170, 268, 186, 276, 178, 298, 166, 278])),
            ]
        case .knightArmor:
            return [
                .init(.polygon([135, 249, 190, 249, 198, 295, 163, 312, 128, 295]), .accent),
                .init(.polygon([151, 265, 176, 265, 178, 284, 164, 297, 149, 284]), .outfit),
                .init(.roundedRect(121, 313, 85, 14, 5)),
                .init(.polygon([127, 323, 151, 325, 149, 343, 124, 339]), .accent),
                .init(.polygon([179, 324, 201, 322, 205, 338, 178, 341]), .accent),
            ]
        case .royalDress:
            return [
                .init(.polygon([139, 245, 161, 260, 186, 245, 179, 280, 150, 280]), .accent),
                .init(.roundedRect(134, 282, 63, 14, 5)),
                .init(.ellipse(156, 279, 18, 20), .accent),
                .init(.polygon([151, 298, 178, 298, 201, 345, 124, 344]), .accent),
                .init(.polyline([139, 311, 126, 336]), .none),
                .init(.polyline([189, 311, 202, 336]), .none),
            ]
        case .spaceSuit:
            return [
                .init(.roundedRect(131, 240, 66, 25, 10)),
                .init(.roundedRect(136, 269, 58, 44, 10), .accent),
                .init(.roundedRect(144, 276, 42, 20, 5)),
                .init(.ellipse(146, 301, 8, 8), .outfit),
                .init(.ellipse(161, 301, 8, 8), .outfit),
                .init(.ellipse(176, 301, 8, 8), .outfit),
                .init(.roundedRect(123, 316, 83, 12, 5)),
            ]
        case .mascotSuit:
            return [
                .init(.ellipse(137, 268, 56, 64), .accent),
                .init(.polygon([135, 244, 164, 256, 190, 245, 165, 273])),
                .init(.ellipse(157, 288, 14, 17), .outfit),
                .init(.ellipse(145, 282, 7, 8), .outfit),
                .init(.ellipse(170, 282, 7, 8), .outfit),
            ]
        case .monkRobe:
            // Six beads along an arc, peaking between the third and fourth.
            let beads = (0..<6).map { index -> PortraitPiece in
                let position = CGFloat(index)
                return .init(.ellipse(position * 9 + 136, 260 - 2 * abs(position - 2.5), 8, 9))
            }
            return [
                .init(.polygon([141, 244, 187, 246, 205, 326, 172, 345, 124, 335, 141, 296]), .accent),
                .init(.polygon([140, 244, 163, 266, 136, 315, 122, 316]), .outfit),
                .init(.roundedRect(124, 292, 77, 13, 4)),
                .init(.polygon([156, 305, 166, 305, 169, 338, 156, 334])),
            ] + beads
        default:
            return []
        }
    }
}
