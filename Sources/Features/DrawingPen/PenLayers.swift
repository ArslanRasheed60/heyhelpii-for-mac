import CoreGraphics
import CursorMotionKit
import Foundation
import QuartzCore

/// How the lesson clock drives the pen container.
public enum PenLessonClockState: Sendable, Hashable {
    case running(origin: Double)
    case paused(heldTime: Double)
}

/// The container and triangle layers. Every change here has implicit actions off, so the pen never fades.
public final class PenLayers {
    /// Goes in the canvas root layer above ink and below captions.
    public let container = CALayer()
    public let triangle = CAShapeLayer()

    /// What went on and off the triangle, for tests: a layer outside any window does not reliably report its animations.
    enum AnimationChange {
        case added(key: String, animation: CAKeyframeAnimation)
        case removed(key: String)
        case removedAll
    }

    var onAnimationChange: ((AnimationChange) -> Void)?

    public init() {
        withoutActions {
            container.isGeometryFlipped = true
            container.anchorPoint = .zero
            container.addSublayer(triangle)
            triangle.isHidden = true
        }
    }

    public func setDisplayFrame(_ frame: CGRect) {
        withoutActions {
            container.bounds = CGRect(origin: .zero, size: frame.size)
            container.position = .zero
        }
    }

    private var drawnAppearance: CursorAppearance?

    /// The path is built once on the first tint. A later tint only changes fill and shadow colour.
    public func applyLook(tint: OverlayCursorColorChoice) {
        withoutActions {
            if triangle.path == nil || drawnAppearance != CursorAppearanceStore.current {
                drawnAppearance = CursorAppearanceStore.current
                let path = CursorTriangleGeometry.path(
                    in: CursorTriangleGeometry.standInBounds, rotationDegrees: CursorConstants.restingRotationDegrees)
                triangle.path = path
                triangle.shadowPath = path
                triangle.shadowOffset = .zero
                triangle.shadowOpacity = PenConstants.shadowOpacity
                triangle.shadowRadius = PenConstants.shadowRadius
            }
            let color = tint.sRGB
            let cgColor = CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
            triangle.fillColor = cgColor
            triangle.shadowColor = cgColor
        }
    }

    func place(at position: CGPoint, hidden: Bool) {
        withoutActions {
            removeAllAnimations()
            triangle.position = position
            triangle.isHidden = hidden
        }
    }

    func unhide() {
        withoutActions { triangle.isHidden = false }
    }

    /// Stops all motion and hides the pen, at rest, at `position` if given.
    func hide(at position: CGPoint?) {
        withoutActions {
            removeAllAnimations()
            triangle.transform = CATransform3DIdentity
            if let position { triangle.position = position }
            triangle.isHidden = true
        }
    }

    /// Adding under the same key replaces the running animation; a new trajectory starts from the sampled position and
    /// velocity, so motion stays continuous.
    func play(_ trajectory: PenTrajectory) {
        let keyTimes = trajectory.keyTimes.map { NSNumber(value: $0) }

        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = trajectory.positions.map { NSValue(point: $0) }
        Self.configure(position, trajectory: trajectory, keyTimes: keyTimes)

        withoutActions {
            triangle.position = trajectory.positions[trajectory.positions.count - 1]
            triangle.transform = CATransform3DIdentity
            add(position, forKey: PenConstants.positionAnimationKey)
            if trajectory.hasTurn {
                let transform = CAKeyframeAnimation(keyPath: "transform")
                transform.values = trajectory.turns.map { NSValue(caTransform3D: Self.transform(for: $0)) }
                Self.configure(transform, trajectory: trajectory, keyTimes: keyTimes)
                add(transform, forKey: PenConstants.turnAnimationKey)
            } else {
                triangle.removeAnimation(forKey: PenConstants.turnAnimationKey)
                onAnimationChange?(.removed(key: PenConstants.turnAnimationKey))
            }
        }
    }

    /// Makes animation `beginTime = clock.now` line up and pause with the lesson.
    public func follow(clock state: PenLessonClockState) {
        withoutActions {
            switch state {
            case .running(let origin):
                container.speed = 1
                container.timeOffset = 0
                container.beginTime = origin
            case .paused(let heldTime):
                container.speed = 0
                container.beginTime = 0
                container.timeOffset = heldTime
            }
        }
    }

    static func transform(for turn: PenTurn) -> CATransform3D {
        CATransform3DScale(
            CATransform3DMakeRotation(CGFloat(turn.angleDegrees * .pi / 180), 0, 0, 1), turn.scale, turn.scale, 1)
    }

    private static func configure(
        _ animation: CAKeyframeAnimation, trajectory: PenTrajectory, keyTimes: [NSNumber]
    ) {
        animation.keyTimes = keyTimes
        animation.calculationMode = .linear
        animation.beginTime = trajectory.startTime
        animation.duration = trajectory.duration
        animation.isRemovedOnCompletion = true
    }

    private func add(_ animation: CAKeyframeAnimation, forKey key: String) {
        triangle.add(animation, forKey: key)
        onAnimationChange?(.added(key: key, animation: animation))
    }

    private func removeAllAnimations() {
        triangle.removeAllAnimations()
        onAnimationChange?(.removedAll)
    }

    private func withoutActions(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
