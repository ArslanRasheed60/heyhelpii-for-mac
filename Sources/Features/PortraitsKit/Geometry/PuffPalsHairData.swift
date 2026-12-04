import CoreGraphics

// Puff Pals hair.
enum PuffPalsHairData {
    static func back(_ hairstyle: HelpiiPortraitHairstyle, framing: HelpiiPortraitFraming) -> [PortraitPiece] {
        switch hairstyle {
        case .bob:
            return [
                .init(.path("M 39 144 C 38 79 80 35 127 35 C 155 33 169 43 182 58 C 225 54 263 76 269 121 C 274 154 288 168 288 186 C 288 230 250 248 220 244 C 174 251 114 260 72 255 C 50 255 35 241 37 224 C 17 212 10 199 20 179 C 33 165 36 163 39 144 Z")),
            ]
        case .topknot:
            return [
                .init(.ellipse(134, 5, 88, 86)),
                .init(.path("M 43 144 C 40 96 85 66 151 66 C 227 63 282 98 282 145 C 282 165 275 186 264 199 C 245 161 222 134 164 132 C 108 132 79 162 60 199 C 48 185 43 165 43 144 Z")),
                .init(.ellipse(154, 71, 53, 13), .accent),
            ]
        case .pixie:
            return [
                .init(.path("M 45 209 C 32 182 31 154 45 126 C 67 70 116 43 182 52 C 234 49 280 90 278 151 C 275 178 269 199 259 214 C 186 231 109 231 45 209 Z")),
            ]
        case .twinBuns:
            return [
                .init(.ellipse(10, 46, 77, 80)),
                .init(.ellipse(233, 46, 77, 80)),
                .init(.ellipse(10, 183, 77, 76)),
                .init(.ellipse(233, 182, 77, 76)),
                .init(.ellipse(43, 58, 236, 190)),
                .init(.ellipse(67, 90, 15, 30), .accent),
                .init(.ellipse(238, 90, 15, 30), .accent),
            ]
        case .waves:
            // Framing picks the short back shape.
            if framing == .faceOnly || framing == .hairDetail {
                return [
                    .init(.path("M 41 144 C 32 56 95 25 163 35 C 235 25 283 75 277 143 C 271 177 293 189 289 212 C 287 228 277 229 284 244 C 270 255 254 243 250 227 C 246 207 257 189 257 166 L 70 166 C 67 190 83 208 69 225 C 62 240 49 245 34 237 C 43 222 24 211 31 193 C 35 174 44 166 41 144 Z")),
                ]
            }
            return [
                .init(.path("M 41 144 C 32 56 95 25 163 35 C 235 25 283 75 277 143 C 270 195 309 217 287 250 C 263 277 300 295 271 315 C 244 340 226 314 209 330 L 112 325 C 89 337 76 311 51 325 C 22 317 47 288 28 270 C 9 246 46 224 30 204 C 17 182 44 169 41 144 Z")),
            ]
        case .curls:
            return [
                .init(.blob(cx: 160, cy: 132, rx: 133, ry: 110, bump: 6, lobes: 11)),
            ]
        case .ponytail:
            return [
                .init(.path("M 241 89 C 286 56 316 98 293 143 C 276 178 299 219 307 237 C 279 249 270 273 244 248 C 223 225 236 188 245 160 C 257 132 216 122 241 89 Z")),
                .init(.ellipse(45, 53, 233, 188)),
                .init(.ellipse(243, 86, 25, 21), .accent),
            ]
        case .undercut:
            return [
                .init(.path("M 43 200 L 41 120 C 42 66 81 39 137 47 L 211 29 L 201 43 L 244 34 L 233 54 C 271 58 285 94 274 147 L 267 207 Z")),
            ]
        case .braids:
            var pieces: [PortraitPiece] = [.init(.ellipse(42, 55, 237, 192))]
            for x in [48.0, 246.0] as [CGFloat] {
                for i in 0..<5 {
                    pieces.append(.init(.ellipse(x + (i.isMultiple(of: 2) ? -3 : 3), CGFloat(i) * 24 + 180, 36, 39)))
                }
                pieces.append(.init(.ellipse(x + 1, 292, 27, 14), .accent))
                pieces.append(.init(.path("M \(x + 3) 306 L \(x + 27) 306 L \(x + 28) 332 Q \(x + 13) 339 \(x + 2) 329 Z")))
            }
            return pieces
        case .puff:
            return [
                .init(.blob(cx: 160, cy: 128, rx: 139, ry: 112, bump: 5, lobes: 16)),
            ]
        default:
            return []
        }
    }

    static func front(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle {
        case .bob:
            return tiePair(x: 182, y: 58, leftEnd: 148, rightEnd: 147, top: 35)
        case .topknot:
            return tiePair(x: 161, y: 82, leftEnd: 133, rightEnd: 135, top: 66) + [
                .init(.path("M 174 24 C 204 22 210 61 183 61 C 161 62 160 41 178 39 C 191 38 193 51 184 52"), .none),
            ]
        case .pixie:
            return [
                .init(.path("M 28 133 C 56 76 109 42 181 50 C 186 37 179 23 177 19 C 194 24 203 36 206 47 C 215 42 229 42 240 45 C 230 50 225 55 223 61 C 263 63 283 99 278 151 C 271 132 257 113 238 102 C 214 111 192 125 177 142 C 177 126 174 117 174 112 C 137 129 97 164 85 213 Q 81 232 79 249 C 61 231 52 203 53 180 C 43 186 36 192 31 203 C 34 177 41 151 50 137 C 39 143 33 146 21 150 Q 22 142 28 133 Z")),
            ]
        case .twinBuns:
            return tiePair(x: 160, y: 72, leftEnd: 130, rightEnd: 132, top: 54)
        case .waves:
            return [
                .init(.path("M 42 153 C 31 70 95 25 163 35 C 230 30 276 67 278 147 C 248 144 215 112 194 77 C 171 122 124 110 108 142 C 93 173 73 171 73 210 C 40 190 59 173 42 153 Z")),
            ]
        case .curls:
            return [
                .init(.path("M 39 131 C 39 68 80 23 154 24 C 222 23 278 61 280 130 L 244 110 Q 225 132 202 118 Q 182 139 163 119 Q 143 136 125 120 Q 104 137 87 113 Q 70 129 53 111 L 39 131 Z"), .hair, stroked: false),
                .init(.ellipse(39, 100, 33, 71), .hair, stroked: false),
                .init(.ellipse(249, 100, 32, 68), .hair, stroked: false),
                .init(.path("M 53 111 Q 70 129 87 113 Q 104 137 125 120 Q 143 136 163 119 Q 182 139 202 118 Q 225 132 244 110"), .none),
            ]
        case .ponytail:
            return [
                .init(.path("M 46 149 C 40 88 80 48 150 51 C 224 45 274 73 279 145 C 252 139 226 99 220 82 C 197 128 153 128 125 148 L 138 115 C 113 138 86 145 46 149 Z")),
            ]
        case .undercut:
            return [
                .init(.path("M 53 122 C 50 70 85 45 137 47 L 211 29 L 201 43 L 244 34 L 233 54 C 276 58 286 96 274 147 L 251 115 L 257 158 C 214 146 174 112 157 78 C 132 110 92 113 53 122 Z")),
                .init(.ellipse(44, 128, 14, 40), .outfit, stroked: false),
            ]
        case .braids:
            return tiePair(x: 162, y: 68, leftEnd: 125, rightEnd: 125, top: 54)
        case .puff:
            return [
                .init(.path("M 54 113 C 53 55 94 35 159 35 C 221 30 267 63 267 113 Q 249 125 237 105 Q 214 125 198 101 Q 177 120 161 100 Q 140 121 123 102 Q 99 126 84 108 Q 68 127 54 113 Z"), .hair, stroked: false),
                .init(.path("M 267 113 Q 249 125 237 105 Q 214 125 198 101 Q 177 120 161 100 Q 140 121 123 102 Q 99 126 84 108 Q 68 127 54 113"), .none),
            ]
        default:
            return []
        }
    }

    /// Two stroked fringe locks meeting at (x, y).
    private static func tiePair(x: CGFloat, y: CGFloat, leftEnd: CGFloat, rightEnd: CGFloat, top: CGFloat) -> [PortraitPiece] {
        [
            .init(.path("M 43 144 C 39 83 82 \(top) \(x - 48) \(top) C \(x - 27) \(top) \(x - 12) \(top + (y - top) * 0.3) \(x) \(y) C \(x - 20) \(y + 35) 94 \(leftEnd - 3) 53 \(leftEnd) L 43 144 Z")),
            .init(.path("M \(x) \(y) C 228 \(top + 12) 266 82 273 \(rightEnd) C 241 \(rightEnd - 10) \(x + 20) \(y + 34) \(x) \(y) Z")),
        ]
    }
}
