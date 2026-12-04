import CoreGraphics
import QuartzCore

extension HelpiiPortraitRig {
    /// Legs, arms and outfit. Built for every non-cloud rig even though this build never frames it.
    func buildBody() {
        let limbPaint = pack == .puffPals ? appearance.skinPaint : appearance.outfitPaint
        addCapsule(center: CGPoint(x: 149, y: 354), size: CGSize(width: 28, height: 58), rotation: -0.035, fill: limbPaint, to: body).name = "leg"
        addCapsule(center: CGPoint(x: 184, y: 337), size: CGSize(width: 26, height: 38), rotation: -0.09, fill: limbPaint, to: body).name = "leg"

        let handsMatchAccent: Set<HelpiiPortraitOutfit> = [.battleArmor, .knightArmor, .spaceSuit]
        for (index, arm) in arms.enumerated() {
            let right = index == 1
            let shoulderX: CGFloat = right ? 191 : 141
            arm.bounds = root.bounds
            arm.anchorPoint = CGPoint(x: shoulderX / 320, y: 0.6375)
            arm.position = CGPoint(x: shoulderX, y: 255)
            bodyForeground.addSublayer(arm)

            let wrist = wrists[index]
            let wristX: CGFloat = right ? 214 : 118
            wrist.name = "wrist"
            wrist.bounds = root.bounds
            wrist.anchorPoint = CGPoint(x: wristX / 320, y: 0.79)
            wrist.position = CGPoint(x: wristX, y: 316)
            arm.addSublayer(wrist)

            let handFill = handsMatchAccent.contains(appearance.outfitStyle) ? appearance.accentPaint : appearance.skinPaint
            addCapsule(
                center: CGPoint(x: right ? 216 : 116, y: 323),
                size: CGSize(width: 21, height: 30),
                rotation: right ? -0.2 : 0.2,
                fill: handFill,
                to: wrist
            ).name = "hand"

            var sleeve = PortraitPathParser.path(from: BaseOutfitData.sleevePath)
            if !right {
                var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 332, ty: 0)
                sleeve = sleeve.copy(using: &mirror) ?? sleeve
            }
            addShape(sleeve, fill: appearance.outfitPaint, to: arm, stroked: true)
        }
        buildOutfit()
    }

    /// Capsule whose cap radius is half the short side, rotated then moved into place.
    @discardableResult
    private func addCapsule(center: CGPoint, size: CGSize, rotation: CGFloat, fill: PortraitColor, to parent: CALayer) -> CAShapeLayer {
        let radius = min(size.width, size.height) / 2
        let base = CGPath(
            roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
        var transform = CGAffineTransform(rotationAngle: rotation)
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
        return addShape(base.copy(using: &transform), fill: fill, to: parent, stroked: true)
    }

    /// Pack outfits come as pieces; the five base outfits have their own paint slots.
    private func buildOutfit() {
        let pack = PortraitHairPieces.outfit(appearance.outfitStyle)
        guard pack.isEmpty else {
            addPieces(pack, to: body)
            return
        }
        for piece in BaseOutfitData.pieces(appearance.outfitStyle) {
            let fill: PortraitColor?
            switch piece.paint {
            case .outfit: fill = appearance.outfitPaint
            case .accent: fill = appearance.accentPaint
            case .body: fill = appearance.bodyColor
            case .none: fill = nil
            }
            addShape(piece.shape.cgPath, fill: fill, to: body, stroked: piece.stroked)
        }
    }

    /// Head parts for every pack. Clouds branch off after the shared hair layer setup.
    func buildHead() {
        hairBack.bounds = root.bounds
        hairBack.anchorPoint = head.anchorPoint
        hairBack.position = head.position
        hairFront.frame = root.bounds
        guard !isCloud else {
            buildCloud()
            return
        }

        addPieces(PortraitHairPieces.back(appearance.hairstyle, framing: framing), to: hairBack)

        faceSkin.path = PortraitFaceGeometry.headPath(appearance.hairstyle)
        faceSkin.fillColor = appearance.skinPaint.cgColor
        faceSkin.lineWidth = 3.2
        faceSkin.lineJoin = .round
        head.addSublayer(faceSkin)

        let maskPath = CGMutablePath()
        maskPath.addRect(root.bounds)
        if let skin = faceSkin.path { maskPath.addPath(skin) }
        hairDetailMask.path = maskPath
        hairDetailMask.fillRule = .evenOdd

        addShape(PortraitPathParser.path(from: PortraitFaceGeometry.lowerOutline), fill: nil, to: head, stroked: true)

        let storybook = pack == .storybookSpirits
        for x in [74, 225] as [CGFloat] {
            let rect = storybook
                ? CGRect(x: x == 74 ? 82 : 209, y: 191, width: 36, height: 20)
                : CGRect(x: x, y: 200, width: 28, height: 12)
            let cheek = CAShapeLayer()
            cheek.path = CGPath(ellipseIn: rect, transform: nil)
            cheek.fillColor = PortraitPalette.cheek.cgColor
            cheek.opacity = 0
            head.addSublayer(cheek)
            cheeks.append(cheek)
        }

        if pack == .kiCrew {
            addShape(PortraitPathParser.path(from: PortraitFaceGeometry.kiCrewNose), fill: nil, to: head, stroked: true)
        } else if appearance.hairstyle == .foxHood || appearance.hairstyle == .bearHood {
            addShape(
                CGPath(ellipseIn: CGRect(x: 125, y: 194, width: 76, height: 41), transform: nil),
                fill: appearance.backgroundPaint,
                to: head,
                stroked: false
            )
        }

        buildHumanEye(center: CGPoint(x: 108, y: 164))
        buildHumanEye(center: CGPoint(x: 217, y: 164))

        let mouthColor = (storybook ? PortraitPalette.storybookInk : PortraitPalette.ink).cgColor
        mouth.fillColor = mouthColor
        mouth.strokeColor = mouthColor
        mouth.lineWidth = 2.3
        mouth.lineJoin = .round
        mouth.transform = CATransform3DMakeTranslation(0, appearance.hairstyle == .robot ? -12 : 0, 0)
        head.addSublayer(mouth)

        head.addSublayer(hairFront)
        addPieces(PortraitHairPieces.front(appearance.hairstyle), to: hairFront)
    }

    /// Clouds. Classic clouds have mesh paint and no mouth, Cloud Club a gradient, cheeks and a mouth.
    private func buildCloud() {
        if pack == .classicClouds {
            buildClassicCloud()
            return
        }
        let path = PortraitPathParser.path(from: CloudSilhouettes.cloudClubPath(appearance.hairstyle))
        let paint = CAGradientLayer()
        paint.name = "cloudPaint"
        paint.frame = root.bounds
        paint.colors = PortraitPalette.cloudClubGradientStops.map {
            PortraitPalette.cloudClubTint(appearance.hairColor, toward: $0).cgColor
        }
        paint.locations = [0, 0.5, 1]
        paint.startPoint = CGPoint(x: 0.35, y: 0.13)
        paint.endPoint = CGPoint(x: 0.65, y: 0.66)
        let mask = CAShapeLayer()
        mask.path = path
        paint.mask = mask
        head.addSublayer(paint)

        faceSkin.path = path
        faceSkin.fillColor = nil
        faceSkin.strokeColor = PortraitPalette.ink.cgColor
        faceSkin.lineWidth = 3.2
        faceSkin.lineJoin = .round
        head.addSublayer(faceSkin)

        for x in [74, 225] as [CGFloat] {
            let cheek = CAShapeLayer()
            cheek.path = CGPath(ellipseIn: CGRect(x: x, y: 204, width: 28, height: 12), transform: nil)
            cheek.fillColor = PortraitPalette.cloudCheek.cgColor
            head.addSublayer(cheek)
            cheeks.append(cheek)
        }

        buildCaretEye(center: CGPoint(x: 108, y: 164))
        buildCaretEye(center: CGPoint(x: 217, y: 164))

        let feature = PortraitPalette.cloudClubFeature(appearance.hairColor).cgColor
        mouth.fillColor = feature
        mouth.strokeColor = feature
        mouth.lineWidth = 2.3
        mouth.lineJoin = .round
        mouth.transform = CATransform3DMakeTranslation(0, -12, 0)
        head.addSublayer(mouth)
    }

    private func buildClassicCloud() {
        let silhouette = CloudSilhouettes.classicPath(for: appearance)
        let frame = CloudSilhouettes.classicRect
        let paint = CALayer()
        paint.name = "cloudPaint"
        paint.frame = frame
        paint.backgroundColor = appearance.bodyColor.cgColor
        paint.contents = ClassicMeshImage.image(for: appearance)
        let mask = CAShapeLayer()
        var toLocal = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        mask.path = silhouette.copy(using: &toLocal)
        paint.mask = mask
        head.addSublayer(paint)

        faceSkin.path = silhouette
        faceSkin.fillColor = nil
        faceSkin.strokeColor = nil
        faceSkin.lineWidth = 3.2
        faceSkin.lineJoin = .round
        head.addSublayer(faceSkin)

        let resting = appearance.classicCloudTraits.restingGazeDirection
        for index in 0..<2 {
            buildCaretEye(center: PortraitFaceGeometry.classicEyeCenter(eye: index, restingGaze: resting))
        }
    }

    /// Cloud eye: a group holding an open caret, with a closed lid beside it.
    private func buildCaretEye(center: CGPoint) {
        let color = (pack == .classicClouds
            ? PortraitPalette.classicEye
            : PortraitPalette.cloudClubFeature(appearance.hairColor)).cgColor

        let group = CALayer()
        group.name = "eye"
        group.bounds = CGRect(x: 0, y: 0, width: 72, height: 86)
        group.position = center

        let caret = CAShapeLayer()
        caret.frame = group.bounds
        caret.path = PortraitFaceGeometry.openCaret(expression, eye: eyes.count)
        caret.fillColor = nil
        caret.strokeColor = color
        caret.lineWidth = 22.4
        caret.lineJoin = .round
        caret.lineCap = .round
        group.addSublayer(caret)
        head.addSublayer(group)
        eyes.append(group)
        pupils.append(caret)

        let lid = CAShapeLayer()
        lid.path = cloudLidPath(center: center, expression: expression)
        lid.fillColor = nil
        lid.strokeColor = color
        lid.lineWidth = 22.4
        lid.lineJoin = .round
        lid.lineCap = .round
        lid.opacity = 0
        head.addSublayer(lid)
        closedLids.append(lid)
    }

    func cloudLidPath(center: CGPoint, expression: HelpiiPortraitExpression) -> CGPath {
        if pack == .classicClouds {
            return PortraitFaceGeometry.caretPath(center: center, height: PortraitFaceGeometry.classicLidHeight(expression))
        }
        return PortraitFaceGeometry.caretPath(
            center: CGPoint(x: center.x, y: 164),
            height: PortraitFaceGeometry.cloudClubLidHeight(expression)
        )
    }

    /// Non-cloud eye: clipped sclera, iris, pupil, highlight and heart, with lid and brow beside it.
    private func buildHumanEye(center: CGPoint) {
        let kiCrew = pack == .kiCrew
        let arcade = pack == .arcadeAllStars
        let storybook = pack == .storybookSpirits
        let size = PortraitFaceGeometry.eyeSize(pack)
        let box = CGRect(origin: .zero, size: size)

        let container = CALayer()
        container.name = "eye"
        container.bounds = box
        container.position = center

        let maskPath: CGPath
        if storybook {
            maskPath = PortraitPathParser.path(from: PortraitFaceGeometry.storybookEyeMask)
        } else if kiCrew {
            let base = PortraitPathParser.path(from: PortraitFaceGeometry.kiCrewEyeMask)
            var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0)
            maskPath = center.x > 162 ? (base.copy(using: &mirror) ?? base) : base
        } else if appearance.hairstyle == .robot {
            maskPath = CGPath(roundedRect: box, cornerWidth: 22, cornerHeight: 22, transform: nil)
        } else {
            maskPath = CGPath(ellipseIn: box, transform: nil)
        }

        let clip = CALayer()
        clip.frame = box
        let maskLayer = CAShapeLayer()
        maskLayer.path = maskPath
        clip.mask = maskLayer
        addShape(maskPath, fill: storybook ? PortraitPalette.storybookInk : PortraitPalette.sclera, to: clip, stroked: false)

        let group = CALayer()
        group.frame = box

        let irisRect: CGRect
        let pupilRect: CGRect
        let highlightRect: CGRect
        if storybook {
            irisRect = CGRect(x: 3, y: 6, width: 38, height: 47)
            pupilRect = CGRect(x: 2, y: -3, width: 36, height: 49)
            highlightRect = CGRect(x: 25, y: 11, width: 6, height: 8)
        } else if kiCrew {
            irisRect = CGRect(x: 25, y: 9, width: 38, height: 54)
            pupilRect = CGRect(x: 35, y: 11, width: 22, height: 46)
            highlightRect = CGRect(x: 46, y: 17, width: 8, height: 12)
        } else {
            irisRect = CGRect(x: 6, y: 1, width: size.width - 12, height: size.height - 6)
            pupilRect = CGRect(x: 16, y: 4, width: size.width - 25, height: size.height - 16)
            highlightRect = arcade
                ? CGRect(x: 44, y: 16, width: 18, height: 22)
                : CGRect(x: 49, y: 18, width: 20, height: 24)
        }
        addShape(CGPath(ellipseIn: irisRect, transform: nil), fill: appearance.eyePaint, to: group, stroked: false)
        addShape(
            CGPath(ellipseIn: pupilRect, transform: nil),
            fill: storybook ? PortraitPalette.storybookInk : PortraitPalette.ink,
            to: group,
            stroked: false
        )
        addShape(CGPath(ellipseIn: highlightRect, transform: nil), fill: PortraitColor(red: 1, green: 1, blue: 1), to: group, stroked: false)

        let heart = CAShapeLayer()
        let basePath = PortraitPathParser.path(from: PortraitFaceGeometry.heart)
        var heartTransform = kiCrew
            ? CGAffineTransform(scaleX: 0.65, y: 0.55).concatenating(CGAffineTransform(translationX: 17, y: 13))
            : CGAffineTransform(scaleX: size.width / 78, y: size.height / 100)
        heart.path = basePath.copy(using: &heartTransform)
        heart.fillColor = PortraitPalette.heart.cgColor
        heart.opacity = 0

        clip.addSublayer(group)
        clip.addSublayer(heart)
        hearts.append(heart)
        container.addSublayer(clip)
        if !storybook {
            addShape(maskPath, fill: nil, to: container, stroked: true)
        }
        head.addSublayer(container)
        eyes.append(container)
        pupils.append(group)

        let lid = CAShapeLayer()
        lid.path = PortraitFaceGeometry.humanLid(x: center.x, storybook: storybook, expression: .curious)
        lid.fillColor = nil
        lid.strokeColor = PortraitPalette.ink.cgColor
        lid.lineWidth = 3.2
        lid.lineCap = .round
        lid.opacity = 0
        head.addSublayer(lid)
        closedLids.append(lid)

        let brow = CAShapeLayer()
        brow.path = PortraitPathParser.path(from: PortraitFaceGeometry.brow)
        brow.position = CGPoint(x: center.x, y: center.y - size.height / 2 - 2)
        brow.fillColor = nil
        brow.strokeColor = PortraitPalette.ink.cgColor
        brow.lineWidth = 3.4
        brow.lineCap = .round
        brow.opacity = 0
        head.addSublayer(brow)
        brows.append(brow)
    }
}
