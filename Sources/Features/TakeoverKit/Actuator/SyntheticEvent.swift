import CoreGraphics
import Foundation

/// The modifier bits of `CGEventFlags`, without importing event posting into pure code.
public struct SyntheticModifierFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let shift = SyntheticModifierFlags(rawValue: 0x20000)
    public static let control = SyntheticModifierFlags(rawValue: 0x40000)
    public static let option = SyntheticModifierFlags(rawValue: 0x80000)
    public static let command = SyntheticModifierFlags(rawValue: 0x100000)
    public static let function = SyntheticModifierFlags(rawValue: 0x800000)
}

/// `CGEventType` values used by the actuator.
public enum SyntheticMouseEventType: Int32, Sendable, Hashable {
    case leftDown = 1
    case leftUp = 2
    case rightDown = 3
    case rightUp = 4
    case moved = 5
    case leftDragged = 6
    case otherDown = 25
    case otherUp = 26
}

public enum SyntheticMouseButton: Int32, Sendable, Hashable {
    case left = 0
    case right = 1
    case other = 2

    public var downType: SyntheticMouseEventType {
        switch self {
        case .left: .leftDown
        case .right: .rightDown
        case .other: .otherDown
        }
    }

    public var upType: SyntheticMouseEventType {
        switch self {
        case .left: .leftUp
        case .right: .rightUp
        case .other: .otherUp
        }
    }
}

/// One event the actuator wants posted. Locations are CoreGraphics global points (origin top left of the primary
/// display). A value here says nothing about how it is posted, so the actuator can be exercised without touching
/// the system.
public enum SyntheticEvent: Sendable, Hashable {
    case mouse(type: SyntheticMouseEventType, at: CGPoint, button: SyntheticMouseButton, clickState: Int64?, flags: SyntheticModifierFlags?)
    case flagsChanged(keyCode: UInt16, isDown: Bool, flags: SyntheticModifierFlags)
    case key(keyCode: UInt16, isDown: Bool, flags: SyntheticModifierFlags, unicode: [UInt16]?)
    /// One tick of a line-unit, single-axis scroll wheel event.
    case scrollLine(wheelDelta: Int32)
}

/// Posts actuator events. `CGEventSyntheticPoster` is the real one.
@MainActor
public protocol SyntheticEventPosting: AnyObject {
    func post(_ event: SyntheticEvent)
}

/// The pointer in CoreGraphics global coordinates.
@MainActor
public protocol PointerLocating: AnyObject {
    var pointerLocation: CGPoint { get }
}
