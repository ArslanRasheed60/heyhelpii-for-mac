import AppKit

/// The window setup of each panel in this package, as data so the exact values can be checked without opening one.
/// All three are `[.borderless, .nonactivatingPanel]`, non-opaque, clear, shadowless, stay on deactivate, not released
/// on close.
public struct LessonPanelStyle: Equatable, Sendable {
    public var level: Int
    public var collectionBehaviorRawValue: UInt
    public var ignoresMouseEvents: Bool
    public var becomesKeyOnlyIfNeeded: Bool
    public var animationBehaviorRawValue: Int?
    public var sharingTypeRawValue: UInt?

    public static let styleMaskRawValue: UInt = 0x80  // [.borderless (0), .nonactivatingPanel (0x80)]

    public static let viewer = LessonPanelStyle(
        level: 4,
        collectionBehaviorRawValue: 0x1 | 0x10 | 0x100,
        ignoresMouseEvents: false,
        becomesKeyOnlyIfNeeded: false,
        animationBehaviorRawValue: 2,
        sharingTypeRawValue: nil
    )

    public static let saveOffer = LessonPanelStyle(
        level: 1000,
        collectionBehaviorRawValue: 0x1 | 0x10 | 0x100 | 0x40,
        ignoresMouseEvents: false,
        becomesKeyOnlyIfNeeded: true,
        animationBehaviorRawValue: nil,
        sharingTypeRawValue: nil
    )

    public static let print = LessonPanelStyle(
        level: 999,
        collectionBehaviorRawValue: 0x1 | 0x10 | 0x100,
        ignoresMouseEvents: true,
        becomesKeyOnlyIfNeeded: false,
        animationBehaviorRawValue: nil,
        sharingTypeRawValue: 1
    )

    @MainActor
    public func apply(to panel: NSPanel) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: level)
        panel.collectionBehavior = NSWindow.CollectionBehavior(rawValue: collectionBehaviorRawValue)
        panel.ignoresMouseEvents = ignoresMouseEvents
        panel.becomesKeyOnlyIfNeeded = becomesKeyOnlyIfNeeded
        if let animationBehaviorRawValue, let behavior = NSWindow.AnimationBehavior(rawValue: animationBehaviorRawValue) {
            panel.animationBehavior = behavior
        }
        if let sharingTypeRawValue, let sharing = NSWindow.SharingType(rawValue: sharingTypeRawValue) {
            panel.sharingType = sharing
        }
    }
}

final class LessonKeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// NSScreen behind `LessonScreenProviding`.
@MainActor
public final class SystemLessonScreens: LessonScreenProviding {
    public nonisolated init() {}

    public var screens: [LessonScreen] { NSScreen.screens.map(Self.screen(from:)) }
    public var mouseLocation: CGPoint { NSEvent.mouseLocation }
    public var mainScreen: LessonScreen? { NSScreen.main.map(Self.screen(from:)) }

    static func screen(from screen: NSScreen) -> LessonScreen {
        LessonScreen(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            backingScale: screen.backingScaleFactor,
            safeAreaTop: screen.safeAreaInsets.top
        )
    }
}
