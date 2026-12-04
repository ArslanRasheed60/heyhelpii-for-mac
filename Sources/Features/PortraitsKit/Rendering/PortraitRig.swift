import CoreGraphics
import QuartzCore

/// The Core Animation face and body of every portrait. Canvas is 320 by 400 with y down.
@MainActor
public final class HelpiiPortraitRig {
    public let root = CALayer()
    public let body = CALayer()
    public let bodyForeground = CALayer()
    public let head = CALayer()
    public let hairBack = CALayer()
    public let hairFront = CALayer()
    public let faceSkin = CAShapeLayer()
    public let hairDetailMask = CAShapeLayer()
    public let mouth = CAShapeLayer()
    public let arms: [CALayer] = [CALayer(), CALayer()]
    public let wrists: [CALayer] = [CALayer(), CALayer()]

    public internal(set) var eyes: [CALayer] = []
    public internal(set) var pupils: [CALayer] = []
    public internal(set) var closedLids: [CAShapeLayer] = []
    public internal(set) var hearts: [CAShapeLayer] = []
    public internal(set) var brows: [CAShapeLayer] = []
    public internal(set) var cheeks: [CAShapeLayer] = []

    public internal(set) var expression: HelpiiPortraitExpression = .curious
    public internal(set) var gaze: CGPoint = .zero
    public private(set) var framing: HelpiiPortraitFraming
    public private(set) var appearance: HelpiiPortraitAppearance
    public private(set) var avatarBackgroundVisible: Bool
    private var lastLayoutSize: CGSize?

    public var pack: HelpiiPortraitPack { appearance.pack }
    public var isCloud: Bool { appearance.isCloud }

    public init(appearance: HelpiiPortraitAppearance, framing: HelpiiPortraitFraming) {
        self.appearance = appearance
        self.framing = framing.normalized
        avatarBackgroundVisible = framing == .faceOnly

        let bounds = CGRect(origin: .zero, size: PortraitFaceGeometry.canvas)
        root.bounds = bounds
        body.name = "body"
        bodyForeground.name = "arms"
        head.name = "head"
        faceSkin.name = "faceSkin"
        hairBack.name = "backHair"
        hairFront.name = "frontHair"
        body.frame = bounds
        bodyForeground.frame = bounds
        head.bounds = bounds
        head.anchorPoint = CGPoint(x: 0.5, y: 0.48)
        head.position = CGPoint(x: 160, y: 192)
        head.shadowColor = PortraitPalette.headShadow.cgColor
        head.shadowRadius = 7
        head.shadowOffset = CGSize(width: 0, height: 4)
        root.addSublayer(hairBack)
        root.addSublayer(body)
        root.addSublayer(head)
        root.addSublayer(bodyForeground)
        rebuild()
    }

    /// Rebuilds the tree when the look changed. Returns whether it did.
    @discardableResult
    public func setAppearance(_ newValue: HelpiiPortraitAppearance) -> Bool {
        guard newValue != appearance else { return false }
        appearance = newValue
        lastLayoutSize = nil
        rebuild()
        return true
    }

    public func setAvatarBackgroundVisible(_ visible: Bool) {
        guard visible != avatarBackgroundVisible else { return }
        avatarBackgroundVisible = visible
        PortraitAnimator.withoutActions(applyDetailVisibility)
    }

    /// Places the root for a view size. A framing change refreshes detail visibility.
    public func layout(in size: CGSize, framing newFraming: HelpiiPortraitFraming) {
        let normalized = newFraming.normalized
        if lastLayoutSize == size, framing == normalized { return }
        lastLayoutSize = size
        let placement = PortraitFaceGeometry.rootPlacement(viewSize: size, framing: normalized, pack: pack)
        PortraitAnimator.withoutActions {
            if normalized != framing {
                framing = normalized
                // Only these back shapes depend on framing once built.
                if [.waves, .bladeTail, .storm].contains(appearance.hairstyle) {
                    hairBack.sublayers?.forEach { $0.removeFromSuperlayer() }
                    addPieces(PortraitHairPieces.back(appearance.hairstyle, framing: normalized), to: hairBack)
                }
            }
            applyDetailVisibility()
            root.position = placement.position
            root.transform = CATransform3DMakeScale(placement.scale, placement.scale, 1)
        }
    }

    /// Clears and redraws every part, then restores expression and gaze without animating.
    func rebuild() {
        PortraitAnimator.withoutActions {
            PortraitAnimator.removeAllAnimations(in: root)
            for layer in [body, bodyForeground, head, hairBack, hairFront] + arms + wrists {
                layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            }
            eyes.removeAll()
            pupils.removeAll()
            closedLids.removeAll()
            hearts.removeAll()
            brows.removeAll()
            cheeks.removeAll()
            if !isCloud { buildBody() }
            buildHead()
            head.shadowPath = pack == .classicClouds ? faceSkin.path : nil
            applyDetailVisibility()
            apply(expression, animated: false)
            setGaze(gaze, animated: false)
        }
    }

    /// Which layers show for the current framing.
    func applyDetailVisibility() {
        let isOutfit = framing == .outfitDetail
        let isHair = framing == .hairDetail
        let isSkin = framing == .skinDetail
        let isEyes = framing == .eyesDetail

        let classicAvatar = pack == .classicClouds && framing == .faceOnly && avatarBackgroundVisible
        head.shadowOpacity = classicAvatar ? 0.2 : 0

        let showsBody = !isCloud && (framing == .fullBody || isOutfit)
        body.isHidden = !showsBody
        bodyForeground.isHidden = !showsBody
        head.isHidden = isOutfit && !isCloud
        hairBack.isHidden = isOutfit || isSkin || isEyes

        for layer in head.sublayers ?? [] {
            if isCloud, isHair || isSkin || isOutfit {
                layer.isHidden = layer !== faceSkin && layer.name != "cloudPaint"
            } else if isHair {
                layer.isHidden = layer !== hairFront
            } else if isSkin {
                layer.isHidden = layer !== faceSkin
            } else if isEyes {
                layer.isHidden = !eyes.contains { $0 === layer }
            } else {
                layer.isHidden = false
            }
        }

        if pack == .classicClouds {
            faceSkin.strokeColor = nil
        } else {
            faceSkin.strokeColor = isSkin || isCloud ? PortraitPalette.ink.cgColor : nil
        }
        hairBack.mask = isHair ? hairDetailMask : nil

        for layer in body.sublayers ?? [] where layer.name == "leg" {
            layer.isHidden = isOutfit
        }
        for wrist in wrists {
            for layer in wrist.sublayers ?? [] where layer.name == "hand" {
                layer.isHidden = isOutfit
            }
        }
    }

    /// Adds a filled shape. Every piece shares these stroke settings.
    @discardableResult
    func addShape(_ path: CGPath?, fill: PortraitColor?, to parent: CALayer, stroked: Bool) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.contentsScale = parent.contentsScale
        layer.path = path
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroked ? PortraitPalette.ink.cgColor : nil
        layer.lineWidth = 3.2
        layer.lineCap = .round
        layer.lineJoin = .round
        parent.addSublayer(layer)
        return layer
    }

    /// Resolves each piece's fill slot and adds it.
    func addPieces(_ pieces: [PortraitPiece], to parent: CALayer) {
        for piece in pieces {
            addShape(piece.shape.cgPath, fill: piece.fill.map(appearance.paint(for:)), to: parent, stroked: piece.stroked)
        }
    }
}
