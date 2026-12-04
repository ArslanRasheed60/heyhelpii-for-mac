import CoreGraphics

/// Head, eye, lid and mouth outlines plus the framing rects. All in rig space unless noted.
public enum PortraitFaceGeometry {
    /// Size of the rig canvas.
    public static let canvas = CGSize(width: 320, height: 400)

    /// Crown height of the head path.
    static func headTop(_ hairstyle: HelpiiPortraitHairstyle) -> CGFloat {
        if hairstyle.pack == .arcadeAllStars || hairstyle.pack == .storybookSpirits { return 116 }
        switch hairstyle {
        case .topknot: return 82
        case .twinBuns: return 72
        case .braids: return 68
        default: return 58
        }
    }

    /// Skin outline. Ki Crew uses a fixed crown, everyone else `headTop`.
    public static func headPath(_ hairstyle: HelpiiPortraitHairstyle) -> CGPath {
        if hairstyle.pack == .kiCrew { return PortraitPathParser.path(from: KiCrewHairData.headPath) }
        let top = headTop(hairstyle)
        return PortraitPathParser.path(from: "M 53 145 C 53 110 89 \(top) 162 \(top) C 235 \(top) 273 110 273 145 C 273 216 222 249 164 249 C 99 249 53 216 53 145 Z")
    }

    /// Stroke below the chin.
    public static let lowerOutline = "M 53 145 C 53 216 99 249 164 249 C 222 249 273 216 273 145"
    /// Ki Crew nose.
    public static let kiCrewNose = "M 162 185 L 157 197 Q 158 200 164 198"
    /// Heart eye in a 78 by 100 box.
    public static let heart = "M 39 73 C 25 62 11 52 11 38 C 11 20 31 20 39 32 C 49 20 67 20 67 38 C 67 52 52 62 39 73 Z"
    /// Ki Crew eye mask in its 86 by 64 box.
    public static let kiCrewEyeMask = "M 2 9 Q 43 11 84 24 Q 83 51 72 59 Q 41 65 15 58 Q 4 46 2 9 Z"
    /// Storybook eye mask in its 44 by 54 box.
    public static let storybookEyeMask = "M 19 0 C 36 -1 44 11 44 27 C 44 43 37 54 23 54 C 8 54 0 45 0 31 C 0 13 6 1 19 0 Z"
    /// Brow around its own origin.
    public static let brow = "M -17 0 Q 0 -4 17 0"

    /// Mouth for an expression, centred on (162, 217).
    public static func mouthPath(_ expression: HelpiiPortraitExpression) -> CGPath {
        let (w, a, b) = expression.mouth
        let left = 162 - w / 2
        let right = 162 + w / 2
        return PortraitPathParser.path(from: "M \(left) 217 C \(left + 2) \(217 + a) \(right - 2) \(217 + a) \(right) 217 C \(right - 2) \(217 + b) \(left + 2) \(217 + b) \(left) 217 Z")
    }

    /// Caret around a centre: legs at `center.x ± 24`, the point `height` away.
    public static func caretPath(center: CGPoint, height: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x - 24, y: center.y + height / 2))
        path.addLine(to: CGPoint(x: center.x, y: center.y - height / 2))
        path.addLine(to: CGPoint(x: center.x + 24, y: center.y + height / 2))
        return path
    }

    /// Open caret inside the 72 by 86 eye group.
    public static func openCaret(_ expression: HelpiiPortraitExpression, eye index: Int) -> CGPath {
        caretPath(center: CGPoint(x: 36, y: 43), height: expression.caretHeight(eye: index))
    }

    /// Classic closed lid height: laughing arcs one way, sleepy and sad the other.
    public static func classicLidHeight(_ expression: HelpiiPortraitExpression) -> CGFloat {
        switch expression {
        case .laughing: return 16
        case .sleepy, .sad: return -16
        default: return 0
        }
    }

    /// Cloud Club closed lid height.
    public static func cloudClubLidHeight(_ expression: HelpiiPortraitExpression) -> CGFloat {
        switch expression {
        case .laughing: return 16
        case .sleepy: return -16
        default: return 0
        }
    }

    /// Lid of the other packs: storybook eyes are narrower, laughing arcs upward.
    public static func humanLid(x: CGFloat, storybook: Bool, expression: HelpiiPortraitExpression) -> CGPath {
        let halfWidth: CGFloat = storybook ? 18 : 30
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x - halfWidth, y: 167))
        path.addQuadCurve(to: CGPoint(x: x + halfWidth, y: 167), control: CGPoint(x: x, y: expression == .laughing ? 142 : 181))
        return path
    }

    /// Classic eye centre, shifted by the resting gaze of the traits.
    public static func classicEyeCenter(eye index: Int, restingGaze: Double) -> CGPoint {
        let side: CGFloat = index == 0 ? -45.6 : 45.6
        return CGPoint(x: 160 + side + CGFloat(restingGaze) * 16 * 1.6, y: CloudSilhouettes.classicRect.midY + 6.4)
    }

    /// Eye box of the non-cloud packs.
    static func eyeSize(_ pack: HelpiiPortraitPack) -> CGSize {
        switch pack {
        case .kiCrew: return CGSize(width: 86, height: 64)
        case .storybookSpirits: return CGSize(width: 44, height: 54)
        case .arcadeAllStars: return CGSize(width: 82, height: 92)
        default: return CGSize(width: 90, height: 112)
        }
    }

    /// Visible rig rect for a framing.
    public static func visibleRect(framing: HelpiiPortraitFraming, pack: HelpiiPortraitPack) -> CGRect {
        let normalized = framing.normalized
        if !pack.isCloud {
            switch normalized {
            case .hairDetail: return CGRect(x: 0, y: -4, width: 320, height: 348)
            case .skinDetail: return CGRect(x: 42, y: 48, width: 244, height: 210)
            case .eyesDetail: return CGRect(x: 54, y: 102, width: 218, height: 124)
            default: return CGRect(x: 0, y: -20, width: 320, height: 320)
            }
        }
        if pack == .classicClouds, normalized == .faceOnly {
            return CGRect(x: -32, y: -28, width: 384, height: 384)
        }
        if normalized == .eyesDetail {
            return CGRect(x: 54, y: 110, width: 218, height: 106)
        }
        return CGRect(x: 0, y: 4, width: 320, height: 320)
    }

    /// Point in view coordinates back to rig space. Empty or non-finite input maps to the design centre.
    public static func rigPoint(
        forViewPoint point: CGPoint,
        viewSize: CGSize,
        framing: HelpiiPortraitFraming,
        pack: HelpiiPortraitPack
    ) -> CGPoint {
        guard viewSize.width > 0, viewSize.height > 0, point.x.isFinite, point.y.isFinite else {
            return CGPoint(x: 162, y: 164)
        }
        let rect = visibleRect(framing: framing, pack: pack)
        let scale = min(viewSize.width / rect.width, viewSize.height / rect.height)
        return CGPoint(
            x: rect.minX + (point.x - (viewSize.width - rect.width * scale) / 2) / scale,
            y: rect.minY + (point.y - (viewSize.height - rect.height * scale) / 2) / scale
        )
    }

    /// Normalized gaze for a rig point, clamped to unit length.
    public static func gaze(forRigPoint point: CGPoint) -> CGPoint {
        let x = (point.x - 162) / 140
        let y = (point.y - 164) / 145
        let length = max(hypot(x, y), 1)
        return CGPoint(x: x / length, y: y / length)
    }

    /// Scale and root position for a view size.
    public static func rootPlacement(
        viewSize: CGSize,
        framing: HelpiiPortraitFraming,
        pack: HelpiiPortraitPack
    ) -> (position: CGPoint, scale: CGFloat) {
        let rect = visibleRect(framing: framing, pack: pack)
        let scale = max(0.01, min(viewSize.width / rect.width, viewSize.height / rect.height))
        return (
            CGPoint(x: viewSize.width / 2 + (160 - rect.midX) * scale, y: viewSize.height / 2 + (200 - rect.midY) * scale),
            scale
        )
    }

    /// Hand shape in its 34 by 26 design box, scaled into `rect`.
    public static func ledgeHandPath(in rect: CGRect) -> CGPath {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 34, y: rect.minY + rect.height * y / 26)
        }
        let path = CGMutablePath()
        path.move(to: point(2, 13))
        path.addCurve(to: point(12, 4), control1: point(2, 7), control2: point(6, 4))
        path.addCurve(to: point(17, 5.5), control1: point(14, 4), control2: point(15, 5.5))
        path.addCurve(to: point(23, 4), control1: point(19, 5.5), control2: point(20, 4))
        path.addCurve(to: point(32, 14), control1: point(29, 4), control2: point(32, 8))
        path.addCurve(to: point(17, 23), control1: point(32, 20), control2: point(27, 23))
        path.addCurve(to: point(2, 13), control1: point(7, 23), control2: point(2, 20))
        path.closeSubpath()
        return path
    }
}
