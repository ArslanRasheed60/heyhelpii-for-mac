import CoreGraphics
import CursorMotionKit
import Foundation

/// Raw values of the prompt profiles guided follow-ups use.
public struct GuidedPromptProfile: RawRepresentable, Sendable, Equatable, Hashable {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let followUp = GuidedPromptProfile(rawValue: "guided_follow_up")
    public static let followUpHandoff = GuidedPromptProfile(rawValue: "guided_follow_up_handoff")
}

/// The one armed target. All geometry is global AppKit points (`NSEvent.mouseLocation` space).
public struct GuidedClickTarget: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var screenLocation: CGPoint
    public var displayFrame: CGRect
    public var radius: CGFloat
    public var elementLabel: String?
    public var spokenInstruction: String?
    public var promptProfile: GuidedPromptProfile
    public var followUpRound: Int
    public var activatedAt: Date
    /// No increment exists in the code read.
    public var missedClickCount: Int
    public var isHoverTarget: Bool
    public var elementFrame: CGRect?

    public init(
        id: UUID, screenLocation: CGPoint, displayFrame: CGRect, radius: CGFloat, elementLabel: String?,
        spokenInstruction: String?, promptProfile: GuidedPromptProfile, followUpRound: Int, activatedAt: Date,
        missedClickCount: Int = GuidedClickTarget.defaultInitialMissedClickCount, isHoverTarget: Bool,
        elementFrame: CGRect?
    ) {
        self.id = id
        self.screenLocation = screenLocation
        self.displayFrame = displayFrame
        self.radius = radius
        self.elementLabel = elementLabel
        self.spokenInstruction = spokenInstruction
        self.promptProfile = promptProfile
        self.followUpRound = followUpRound
        self.activatedAt = activatedAt
        self.missedClickCount = missedClickCount
        self.isHoverTarget = isHoverTarget
        self.elementFrame = elementFrame
    }

    public static let defaultInitialMissedClickCount = 0

    public func isOnTargetDisplay(_ point: CGPoint) -> Bool {
        displayFrame.insetBy(dx: -radius, dy: -radius).contains(point)
    }

    public func hitTest(_ point: CGPoint) -> Bool {
        if let elementFrame {
            let outset = GuidanceConstants.elementFrameHitOutset
            return elementFrame.insetBy(dx: -outset, dy: -outset).contains(point)
        }
        return hypot(point.x - screenLocation.x, point.y - screenLocation.y) <= radius
    }

    public var logLabel: String { elementLabel ?? GuidanceConstants.logLabelFallback }
    public var promptLabel: String { elementLabel ?? GuidanceConstants.promptLabelFallback }

    /// What `CursorOverlayMachine.guidedTargetChanged` takes.
    public var flight: GuidedTargetFlight { GuidedTargetFlight(id: id, globalPoint: screenLocation) }
}

public struct GuidedCoordinateMapping: Sendable, Equatable {
    public var imageSize: CGSize
    public var displayFrame: CGRect

    public init(imageSize: CGSize, displayFrame: CGRect) {
        self.imageSize = imageSize
        self.displayFrame = displayFrame
    }

    private var safeWidth: CGFloat { max(1, imageSize.width) }
    private var safeHeight: CGFloat { max(1, imageSize.height) }

    /// The input is clamped to the image, then scaled per axis, with y flipped.
    public func point(_ model: CGPoint) -> CGPoint {
        let x = max(0, min(model.x, safeWidth))
        let y = max(0, min(model.y, safeHeight))
        return CGPoint(
            x: x * (displayFrame.width / safeWidth) + displayFrame.minX,
            y: displayFrame.height - y * (displayFrame.height / safeHeight) + displayFrame.minY)
    }

    /// Both corners mapped, normalized, with each side at least 1.
    public func rect(_ model: CGRect) -> CGRect {
        let a = point(CGPoint(x: model.minX, y: model.minY))
        let b = point(CGPoint(x: model.maxX, y: model.maxY))
        return CGRect(
            x: min(a.x, b.x), y: min(a.y, b.y), width: max(1, abs(a.x - b.x)), height: max(1, abs(a.y - b.y)))
    }

    /// `rect`, or nil when either side comes out under 6 points: the target then falls back to its point.
    public func boxRect(_ model: CGRect) -> CGRect? {
        let a = point(CGPoint(x: model.minX, y: model.minY))
        let b = point(CGPoint(x: model.maxX, y: model.maxY))
        let width = abs(a.x - b.x), height = abs(a.y - b.y)
        guard width >= GuidanceConstants.minimumBoxSide, height >= GuidanceConstants.minimumBoxSide else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: width, height: height)
    }

    /// The inverse of `point`: a global AppKit point back to model (screenshot pixel) units, y down.
    public func modelPoint(_ screen: CGPoint) -> CGPoint {
        CGPoint(
            x: (screen.x - displayFrame.minX) * (safeWidth / max(1, displayFrame.width)),
            y: (displayFrame.height - (screen.y - displayFrame.minY)) * (safeHeight / max(1, displayFrame.height)))
    }

    /// The inverse of `rect`.
    public func modelRect(_ screen: CGRect) -> CGRect {
        let a = modelPoint(CGPoint(x: screen.minX, y: screen.minY))
        let b = modelPoint(CGPoint(x: screen.maxX, y: screen.maxY))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// `r × max(display/image per axis)`, clamped to 28…180.
    public func radius(_ model: CGFloat) -> CGFloat {
        let scale = max(displayFrame.width / safeWidth, displayFrame.height / safeHeight)
        return max(GuidanceConstants.minimumRadius, min(model * scale, GuidanceConstants.maximumRadius))
    }
}

/// What a model channel asks to arm, in model coordinates.
public struct GuidedTargetRequest: Sendable, Equatable {
    public var modelPoint: CGPoint
    public var modelRadius: CGFloat
    public var modelBox: CGRect?
    public var label: String?
    public var spokenInstruction: String?
    public var isHover: Bool
    public var followUpRound: Int
    public var promptProfile: GuidedPromptProfile
    public var mapping: GuidedCoordinateMapping
    public var source: GuidedTargetSource

    public init(
        modelPoint: CGPoint, modelRadius: CGFloat, modelBox: CGRect? = nil, label: String?,
        spokenInstruction: String? = nil, isHover: Bool, followUpRound: Int,
        promptProfile: GuidedPromptProfile = .followUp, mapping: GuidedCoordinateMapping, source: GuidedTargetSource
    ) {
        self.modelPoint = modelPoint
        self.modelRadius = modelRadius
        self.modelBox = modelBox
        self.label = label
        self.spokenInstruction = spokenInstruction
        self.isHover = isHover
        self.followUpRound = followUpRound
        self.promptProfile = promptProfile
        self.mapping = mapping
        self.source = source
    }

    /// Builds the armed target.
    public func makeTarget(id: UUID, now: Date) -> GuidedClickTarget {
        let frame = mapping.displayFrame
        var location = mapping.point(modelPoint)
        var radius = mapping.radius(modelRadius)
        var elementFrame: CGRect?
        if let modelBox, let box = mapping.boxRect(modelBox) {
            elementFrame = box
            location = CGPoint(x: box.midX, y: box.midY)
            radius = max(GuidanceConstants.minimumRadius, hypot(box.width, box.height) / 2)
        }
        location.x = max(frame.minX, min(location.x, frame.maxX))
        location.y = max(frame.minY, min(location.y, frame.maxY))
        return GuidedClickTarget(
            id: id, screenLocation: location, displayFrame: frame, radius: radius, elementLabel: label,
            spokenInstruction: spokenInstruction, promptProfile: promptProfile, followUpRound: followUpRound,
            activatedAt: now, isHoverTarget: isHover, elementFrame: elementFrame)
    }
}

public enum GuidedTargetSource: Sendable, Equatable {
    /// `[TARGET]` and `[HOVER]` from a walkthrough turn.
    case legacyTag
    /// `target` and `hover` from a drawing (`screen_drawing`).
    case screenDrawing
}
