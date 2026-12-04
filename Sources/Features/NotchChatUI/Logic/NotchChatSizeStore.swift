import CoreGraphics
import Foundation
import NotchCore

public struct NotchChatResizeEdges: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let left = Self(rawValue: 1)
    public static let right = Self(rawValue: 2)
    public static let bottom = Self(rawValue: 4)

    public var cursorPositionRawValue: Int {
        switch self {
        case [.left, .bottom]: 6
        case [.right, .bottom]: 12
        case .left: 2
        case .right: 8
        default: 4
        }
    }
}

public enum NotchChatResizeDrag {
    public static func size(edges: NotchChatResizeEdges, startMouse: CGPoint, mouse: CGPoint, startSize: CGSize) -> CGSize {
        let dx = mouse.x - startMouse.x
        let dy = startMouse.y - mouse.y
        var size = startSize
        if edges.contains(.right) { size.width = startSize.width + 2 * dx }
        if edges.contains(.left) { size.width = startSize.width - 2 * dx }
        if edges.contains(.bottom) { size.height = startSize.height + dy }
        return size
    }
}

/// Clamps come from `NotchChatSizing` in NotchCore.
@MainActor
public final class NotchChatSizeStore: ObservableObject {
    public static let defaultsKey = "helpii.notch.chatSize.v1"

    @Published public private(set) var widthDelta: CGFloat = 0
    @Published public private(set) var heightDelta: CGFloat = 0
    @Published public var isResizing = false

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.dictionary(forKey: Self.defaultsKey) {
            widthDelta = Self.number(stored["width"])
            heightDelta = Self.number(stored["height"])
        }
    }

    private static func number(_ value: Any?) -> CGFloat {
        (value as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
    }

    public var width: CGFloat { NotchChatSizing.currentWidth(widthDelta: widthDelta) }

    public func height(screenHeight: CGFloat?, top: CGFloat) -> CGFloat {
        NotchChatSizing.currentHeight(heightDelta: heightDelta, screenHeight: screenHeight, top: top)
    }

    public func apply(width: CGFloat, height: CGFloat, screenHeight: CGFloat?, top: CGFloat) {
        let newWidthDelta = NotchChatSizing.clampedWidth(width) - NotchChatSizing.defaultWidth
        let newHeightDelta = NotchChatSizing.clampedHeight(height, screenHeight: screenHeight, top: top) - NotchChatSizing.defaultHeight
        guard newWidthDelta != widthDelta || newHeightDelta != heightDelta else { return }
        widthDelta = newWidthDelta
        heightDelta = newHeightDelta
        persist()
    }

    /// Double-click on a grip.
    public func reset() {
        widthDelta = 0
        heightDelta = 0
        persist()
    }

    private func persist() {
        if widthDelta == 0 && heightDelta == 0 {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(["width": Double(widthDelta), "height": Double(heightDelta)], forKey: Self.defaultsKey)
        }
    }
}
