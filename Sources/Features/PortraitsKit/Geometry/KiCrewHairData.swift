import CoreGraphics

// Ki Crew hair.
enum KiCrewHairData {
    static func back(_ hairstyle: HelpiiPortraitHairstyle, framing: HelpiiPortraitFraming) -> [PortraitPiece] {
        let fullBody = framing == .fullBody
        switch hairstyle {
        case .flame:
            return [
                .init(.path("M 43 191 Q 27 176 30 151 L 13 158 Q 24 132 37 122 Q 20 119 9 111 Q 35 102 47 87 L 22 84 Q 45 68 68 65 L 43 45 Q 79 48 101 52 Q 82 29 80 18 Q 118 31 133 42 Q 141 23 141 9 Q 170 22 183 39 Q 202 32 218 14 Q 221 38 215 48 Q 246 44 269 32 Q 266 57 248 69 Q 280 66 303 75 Q 287 88 275 93 L 308 111 Q 289 119 280 129 L 303 151 Q 283 150 273 161 L 279 193 L 260 184 L 254 207 L 60 209 Z")),
            ]
        case .comet:
            return [
                .init(.path("M 46 198 Q 26 176 32 141 L 16 149 Q 22 118 44 94 Q 26 99 14 95 C 39 78 54 49 96 46 Q 74 34 65 18 C 102 33 126 29 143 42 Q 127 20 130 9 C 163 28 190 23 207 48 Q 210 30 204 15 C 235 31 246 60 235 80 C 263 68 288 85 292 109 Q 275 98 263 104 Q 287 124 291 146 L 272 135 Q 280 166 266 191 L 259 213 L 60 212 Z")),
            ]
        case .partedSpikes:
            return [
                .init(.path("M 46 200 Q 29 181 34 154 L 23 166 C 20 132 34 111 44 99 Q 28 107 19 103 C 40 81 69 58 103 54 Q 83 47 74 34 C 116 41 142 28 166 49 Q 191 26 230 43 Q 213 47 208 54 C 250 51 277 78 279 117 Q 288 143 278 169 L 270 158 Q 271 192 252 217 L 64 218 Z")),
            ]
        case .bladeTail:
            let y: CGFloat = fullBody ? 310 : 225
            return [
                .init(.path("M 222 65 C 239 23 277 20 287 41 C 270 74 290 111 294 151 C 299 181 288 \(y - 18) 271 \(y) Q 278 \(y - 28) 270 \(y - 44) Q 262 \(y - 20) 247 \(y - 12) C 259 192 227 143 242 97 Q 245 74 222 65 Z")),
                .init(.path("M 47 208 C 24 152 44 68 107 57 C 155 38 208 46 245 80 C 279 110 282 171 258 216 L 63 217 Z")),
                .init(.ellipse(230, 65, 27, 17), .accent),
            ]
        case .crest:
            return [
                .init(.path("M 45 196 L 31 183 L 37 159 L 15 171 Q 26 146 42 133 L 16 139 Q 28 119 44 107 L 13 110 Q 34 90 57 85 L 26 70 Q 60 69 83 66 Q 60 54 51 37 Q 88 47 110 48 L 92 24 Q 120 36 142 40 L 137 13 Q 158 28 174 43 Q 191 37 204 20 L 208 45 L 244 31 Q 241 48 233 58 Q 262 54 280 49 Q 269 69 254 81 L 301 82 Q 287 103 271 112 L 298 122 L 276 142 L 293 164 L 272 163 L 276 198 L 258 184 L 250 217 L 64 219 Z")),
            ]
        case .crescent:
            let y: CGFloat = fullBody ? 245 : 223
            return [
                .init(.path("M 41 173 C 19 95 63 42 131 42 C 204 24 264 55 279 121 C 285 157 277 210 260 \(y) Q 263 \(y - 25) 247 \(y - 38) Q 228 \(y - 12) 218 \(y - 6) L 77 \(y - 5) Q 42 \(y + 3) 41 173 Z")),
            ]
        case .storm:
            let y: CGFloat = fullBody ? 264 : 224
            return [
                .init(.path("M 42 170 L 21 181 Q 26 157 37 143 L 12 145 Q 23 123 38 115 L 12 106 Q 38 96 55 80 L 29 72 Q 60 65 79 63 L 62 34 Q 89 43 114 51 L 112 20 Q 139 33 151 44 L 167 12 Q 182 32 185 47 Q 212 36 231 20 Q 234 42 227 56 L 269 42 Q 266 66 250 82 L 294 73 Q 285 97 269 109 L 307 118 L 278 136 L 296 154 L 275 159 L 284 183 L 267 174 Q 272 206 276 \(y) L 257 \(y - 17) L 252 \(y - 3) Q 238 224 226 213 L 96 214 Q 82 224 70 \(y - 3) L 65 \(y - 17) L 45 \(y) Q 51 202 42 170 Z")),
            ]
        case .monkKnot:
            return [
                .init(.path("M 138 80 C 118 59 129 27 157 21 C 185 14 208 29 205 51 C 204 67 191 78 182 83 Z")),
                .init(.path("M 46 190 C 28 126 51 76 108 66 C 155 55 208 59 244 85 Q 281 115 273 171 L 256 204 L 61 211 Z")),
                .init(.ellipse(138, 67, 49, 13), .accent),
            ]
        case .windTails:
            let y: CGFloat = fullBody ? 259 : 224
            return [
                .init(.path("M 70 104 C 42 72 15 94 16 125 C 17 149 31 170 25 190 Q 21 213 10 \(y) C 40 \(y - 7) 57 \(y - 29) 49 \(y - 53) C 40 166 40 136 70 116 Z")),
                .init(.path("M 250 104 C 278 72 305 94 304 125 C 303 149 289 170 295 190 Q 299 213 310 \(y) C 280 \(y - 7) 263 \(y - 29) 271 \(y - 53) C 280 166 280 136 250 116 Z")),
                .init(.path("M 44 185 C 26 115 64 57 117 58 Q 148 49 162 62 C 210 41 277 90 277 157 L 262 211 L 59 211 Z")),
                .init(.ellipse(47, 100, 23, 14), .accent),
                .init(.ellipse(250, 100, 23, 14), .accent),
            ]
        case .haloBob:
            return [
                .init(.path("M 40 176 C 19 102 68 47 130 48 Q 169 47 192 25 Q 194 46 179 55 C 231 44 279 88 281 145 Q 286 199 260 226 Q 253 235 236 231 L 75 235 Q 43 227 40 176 Z")),
            ]
        default:
            return []
        }
    }

    static func front(_ hairstyle: HelpiiPortraitHairstyle) -> [PortraitPiece] {
        switch hairstyle {
        case .flame:
            return [
                .init(.path("M 160 68 C 122 78 100 113 96 146 Q 85 134 82 125 Q 73 160 62 167 L 56 135 Q 37 176 42 191 L 29 173 C 32 117 74 78 160 68 Z"), .hairShadow, stroked: false),
                .init(.path("M 202 80 C 243 90 270 125 277 172 L 253 135 L 251 162 C 244 124 225 100 202 80 Z"), .hairShadow, stroked: false),
                .init(.path("M 65 93 C 84 61 121 51 153 54 C 111 62 98 72 85 92 L 101 85 Q 79 107 67 117 Q 71 101 77 93 Z"), .hairHighlight, stroked: false),
                .init(.path("M 157 73 Q 168 45 169 34 Q 186 50 184 65 Q 173 78 164 93 Q 166 80 157 73 Z"), .hairHighlight, stroked: false),
            ]
        case .comet:
            return [
                .init(.path("M 197 78 C 130 59 84 96 62 167 C 99 155 117 121 145 106 C 107 125 86 143 76 148 C 112 78 169 67 197 78 Z"), .hairShadow, stroked: false),
                .init(.path("M 209 85 C 250 79 274 121 276 175 L 255 130 L 249 143 C 244 111 228 95 209 85 Z"), .hairShadow, stroked: false),
                .init(.path("M 55 100 C 79 62 134 44 181 62 C 132 54 94 79 79 101 Q 93 91 105 90 Q 74 108 58 132 Q 62 113 69 100 Z"), .hairHighlight, stroked: false),
                .init(.path("M 202 63 Q 207 49 205 36 Q 224 54 218 72 Z"), .hairHighlight, stroked: false),
            ]
        case .partedSpikes:
            return [
                .init(.path("M 162 67 C 124 69 89 106 62 176 Q 88 161 105 125 C 112 111 129 82 162 67 Z"), .hairShadow, stroked: false),
                .init(.path("M 166 67 C 215 69 245 112 255 174 C 230 143 229 120 206 99 Q 188 79 166 67 Z"), .hairShadow, stroked: false),
                .init(.path("M 53 112 C 62 78 108 57 145 62 C 110 68 84 87 73 109 L 88 100 Q 72 121 59 135 L 64 112 Z"), .hairHighlight, stroked: false),
                .init(.path("M 183 60 C 222 57 259 88 262 120 Q 235 80 204 76 Z"), .hairHighlight, stroked: false),
            ]
        case .bladeTail:
            return [
                .init(.path("M 193 75 C 139 85 94 123 63 165 Q 93 151 122 116 C 139 100 166 84 193 75 Z"), .hairShadow, stroked: false),
                .init(.path("M 200 82 C 245 90 262 130 273 172 L 248 125 L 250 142 Q 208 117 200 82 Z"), .hairShadow, stroked: false),
                .init(.path("M 60 119 C 78 77 126 59 166 64 C 127 72 100 90 87 109 L 99 104 Q 74 126 64 143 L 70 119 Z"), .hairHighlight, stroked: false),
            ]
        case .crest:
            return [
                .init(.path("M 218 65 C 137 74 77 122 60 170 L 63 137 Q 46 163 44 178 L 30 181 C 53 108 127 65 218 65 Z"), .hairShadow, stroked: false),
                .init(.path("M 221 72 C 265 89 280 134 274 181 L 252 130 L 250 160 C 246 110 236 91 221 72 Z"), .hairShadow, stroked: false),
                .init(.path("M 59 106 C 92 69 153 51 190 58 C 145 65 120 78 97 96 L 121 87 Q 91 110 65 125 L 79 108 Z"), .hairHighlight, stroked: false),
                .init(.path("M 169 100 Q 197 81 209 77 Q 196 108 177 118 L 186 104 Z"), .hairHighlight, stroked: false),
            ]
        case .crescent:
            return [
                .init(.path("M 198 69 C 156 80 105 126 63 178 Q 94 157 132 117 C 151 94 174 76 198 69 Z"), .hairShadow, stroked: false),
                .init(.path("M 207 89 Q 263 117 272 188 L 257 168 Q 244 122 207 89 Z"), .hairShadow, stroked: false),
                .init(.path("M 62 116 C 73 74 125 47 163 54 C 123 67 98 85 85 110 L 98 103 Q 75 126 65 143 L 71 118 Z"), .hairHighlight, stroked: false),
            ]
        case .storm:
            return [
                .init(.path("M 148 64 C 97 85 78 120 67 170 L 62 138 L 45 180 Q 44 159 43 143 C 63 98 101 71 148 64 Z"), .hairShadow, stroked: false),
                .init(.path("M 183 66 C 235 91 262 134 277 179 L 261 141 L 256 170 C 248 128 220 84 183 66 Z"), .hairShadow, stroked: false),
                .init(.path("M 75 90 Q 111 53 153 56 Q 120 70 108 83 L 123 78 Q 104 97 86 107 L 94 90 Z"), .hairHighlight, stroked: false),
                .init(.path("M 175 66 L 191 46 Q 190 69 204 84 L 195 82 L 210 101 Q 182 89 175 66 Z"), .hairHighlight, stroked: false),
            ]
        case .monkKnot:
            return [
                .init(.path("M 146 82 C 105 91 72 116 47 164 Q 49 121 79 103 Q 111 84 146 82 Z"), .hairShadow, stroked: false),
                .init(.path("M 178 86 C 232 88 266 116 273 166 C 251 125 218 104 178 86 Z"), .hairShadow, stroked: false),
                .init(.path("M 71 111 Q 97 80 133 77 Q 110 87 100 105 Z M 174 77 Q 215 72 243 104 Q 204 84 183 89 Z"), .hairHighlight, stroked: false),
            ]
        case .windTails:
            return [
                .init(.path("M 147 81 C 104 92 78 122 66 165 L 64 135 L 46 175 Q 52 116 99 92 Z"), .hairShadow, stroked: false),
                .init(.path("M 180 80 C 233 91 262 125 274 176 L 250 137 L 249 160 C 238 124 211 99 180 80 Z"), .hairShadow, stroked: false),
                .init(.path("M 68 118 Q 96 71 137 70 Q 106 85 98 104 L 108 102 L 77 129 L 82 115 Z M 181 69 Q 220 72 243 112 Q 209 90 192 89 Z"), .hairHighlight, stroked: false),
            ]
        case .haloBob:
            return [
                .init(.path("M 180 81 C 132 93 85 137 65 173 Q 91 159 132 115 Q 157 94 180 81 Z"), .hairShadow, stroked: false),
                .init(.path("M 188 89 Q 259 108 272 180 L 251 148 Q 215 113 188 89 Z"), .hairShadow, stroked: false),
                .init(.path("M 66 120 C 83 79 125 61 161 64 Q 117 79 95 109 L 107 103 Q 81 128 66 143 L 76 119 Z"), .hairHighlight, stroked: false),
            ]
        default:
            return []
        }
    }

    static let headPath = "M 53 145 C 53 110 89 80 162 80 C 235 80 273 110 273 145 C 273 216 222 249 164 249 C 99 249 53 216 53 145 Z"
}
