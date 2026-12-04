import CoreGraphics
import Foundation

/// The motion of the legacy cloud face.
public enum HomeSpaceCloudFaceMotion {
    // Transforms.
    public static let swayDegrees = 1.2
    public static let breathIn = 1.008
    public static let breathOut = 0.994
    public static let bobFraction = 0.04

    /// A working face sways.
    public static func rotationDegrees(mood: AgentCloudFaceMood, frozen: Bool, isSwayPhaseForward: Bool) -> Double {
        guard mood == .running, !frozen else { return 0 }
        return isSwayPhaseForward ? swayDegrees : -swayDegrees
    }

    /// A happy face breathes.
    public static func scale(mood: AgentCloudFaceMood, frozen: Bool, isBreathPhaseIn: Bool) -> Double {
        guard mood == .happy, !frozen else { return 1 }
        return isBreathPhaseIn ? breathIn : breathOut
    }

    public static func bobOffset(faceSize: Double, isBobbing: Bool) -> Double {
        isBobbing ? -faceSize * bobFraction : 0
    }

    public static func saturation(mood: AgentCloudFaceMood) -> Double {
        switch mood {
        case .running, .happy: 1
        case .sad: 0.35
        case .sleepy: 0.6
        }
    }

    public static func opacity(mood: AgentCloudFaceMood) -> Double {
        switch mood {
        case .sleepy: 0.8
        case .sad: 0.72
        case .running, .happy: 1
        }
    }

    // Ambient loops: seconds of one ease-in-out leg, repeating and reversing.
    public static let bobSeconds = 1.5
    public static let swaySeconds = 1.7
    public static let breathSeconds = 1.9
    public static let sleepPulseSeconds = 1.8
    public static let settleSeconds = 0.3

    public static func bobs(mood: AgentCloudFaceMood, frozen: Bool) -> Bool { mood == .running && !frozen }
    public static func breathes(mood: AgentCloudFaceMood, frozen: Bool) -> Bool { mood == .happy && !frozen }
    public static func sleepPulses(mood: AgentCloudFaceMood, frozen: Bool) -> Bool { mood == .sleepy && !frozen }

    public static func idleWait(mood: AgentCloudFaceMood) -> ClosedRange<Double> {
        mood == .running ? 1.6...3.2 : 2.8...6.0
    }

    public enum IdleAction: Equatable, Sendable { case changeExpression, shiftRestingGaze, glance, doubleBlink }

    /// A roll in 0...1 picks the action: the first band is wider for a working face.
    public static func idleAction(roll: Double, mood: AgentCloudFaceMood) -> IdleAction {
        let first = mood == .running ? 0.34 : 0.24
        if roll < first { return .changeExpression }
        if roll < first + 0.32 { return .shiftRestingGaze }
        if roll < first + 0.32 + 0.22 { return .glance }
        return .doubleBlink
    }

    public static func expressions(mood: AgentCloudFaceMood) -> [CloudFaceExpression] {
        switch mood {
        case .running: [.neutral, .focused, .quizzical, .surprised]
        case .happy: [.neutral, .happy, .quizzical, .happySoft]
        case .sad, .sleepy: [.neutral]
        }
    }

    public static let expressionBlinkSeconds = 0.13
    public static let expressionGazeSeconds = 0.4
    public static let restingShiftSeconds = 0.16
    public static let glanceOutSeconds = 0.2
    public static let glanceHold = 0.6...0.95
    public static let glanceBackSeconds = 0.28
    public static let glanceRestSeconds = 0.4
    public static let blinkClosedSeconds = 0.13
    public static let blinkOpenSeconds = 0.2
    public static let doubleBlinkCount = 2

    public static let restingBaseFraction = 0.05
    public static let restingJitterX = -0.045...0.045
    public static let restingJitterY = -0.03...0.03
    public static let glanceReachX = 0.045...0.062
    public static let glanceReachY = -0.036...0.036

    /// As a fraction of the face size: where the eyes rest next.
    public static func restingGaze(direction: Double, jitterX: Double, jitterY: Double) -> CGSize {
        CGSize(width: direction * restingBaseFraction + jitterX, height: jitterY)
    }

    /// As a fraction of the face size.
    public static func glance(towardTrailing: Bool, reachX: Double, reachY: Double) -> CGSize {
        CGSize(width: (towardTrailing ? 1 : -1) * reachX, height: reachY)
    }

    /// The character rig takes a gaze in the unit disc. The largest glance, 0.062 of the face, is the rig's full
    /// deflection.
    public static func rigGaze(offsetFraction: CGSize) -> CGPoint {
        let x = offsetFraction.width / glanceReachX.upperBound, y = offsetFraction.height / glanceReachX.upperBound
        let length = max(hypot(x, y), 1)
        return CGPoint(x: x / length, y: y / length)
    }

    public static func pointerGaze(offsetFromCentre offset: CGSize, faceSize: Double) -> CGPoint {
        guard faceSize > 0 else { return .zero }
        let half = faceSize / 2
        let x = offset.width / half, y = (offset.height + faceSize * 0.13) / half
        let length = max(hypot(x, y), 1)
        return CGPoint(x: x / length, y: y / length)
    }
}
