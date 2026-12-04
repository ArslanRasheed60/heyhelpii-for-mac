import AppKit
import HelpiiDesign
import Foundation
import SwiftUI

public struct WorkPanelSpec: Equatable, Sendable {
    public enum Placement: Equatable, Sendable { case centeredUnderPointer }
    public var id: String
    public var size: CGSize
    public var level: Int
    public var ignoresMouse: Bool
    public var hasShadow: Bool
    public var excludedFromCapture: Bool
    public var becomesKey: Bool
    public var placement: Placement

    public static let skills = WorkPanelSpec(id: "skills", size: CGSize(width: 880, height: 700), level: 0, ignoresMouse: false, hasShadow: true, excludedFromCapture: false, becomesKey: true, placement: .centeredUnderPointer)
    /// 500×540 at first; `resizeCreate` sets 500×475 or 460×300.
    public static let createSkill = WorkPanelSpec(id: "createSkill", size: CGSize(width: 500, height: 540), level: 0, ignoresMouse: false, hasShadow: true, excludedFromCapture: false, becomesKey: true, placement: .centeredUnderPointer)
    public static let portraitEditor = WorkPanelSpec(id: "portraitEditor", size: CGSize(width: 420, height: 560), level: 0, ignoresMouse: false, hasShadow: true, excludedFromCapture: false, becomesKey: true, placement: .centeredUnderPointer)
}

/// Everything that makes a window. Tests record calls here; nothing appears.
@MainActor
public protocol WorkPanelPresenting: AnyObject {
    func present(_ spec: WorkPanelSpec, content: AnyView)
    func close(id: String)
    func isPresented(id: String) -> Bool
}

/// Compiled; run only in the consolidated pass.
@MainActor
public final class LiveWorkPanels: WorkPanelPresenting {
    private final class Panel: NSPanel {
        var keyable = true
        override var canBecomeKey: Bool { keyable }
        override var canBecomeMain: Bool { keyable }
    }

    private var panels: [String: NSPanel] = [:]

    public init() {}

    public func present(_ spec: WorkPanelSpec, content: AnyView) {
        let panel = panels[spec.id] ?? make(spec)
        panels[spec.id] = panel
        if panel.frame.size != spec.size { panel.setContentSize(spec.size) }
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: spec.size)
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        place(panel, spec)
        if spec.becomesKey {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        panel.orderFrontRegardless()
    }

    private func make(_ spec: WorkPanelSpec) -> NSPanel {
        let panel = Panel(contentRect: NSRect(origin: .zero, size: spec.size), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.keyable = spec.becomesKey
        panel.isFloatingPanel = spec.level != 0
        panel.level = NSWindow.Level(rawValue: spec.level)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = spec.hasShadow
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.isMovableByWindowBackground = !spec.ignoresMouse
        panel.ignoresMouseEvents = spec.ignoresMouse
        if spec.excludedFromCapture { panel.sharingType = .none }
        return panel
    }

    private func place(_ panel: NSPanel, _ spec: WorkPanelSpec) {
        let pointer = NSEvent.mouseLocation
        switch spec.placement {
        case .centeredUnderPointer:
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - spec.size.width / 2, y: screen.frame.midY - spec.size.height / 2))
        }
    }

    public func close(id: String) { panels[id]?.orderOut(nil) }
    public func isPresented(id: String) -> Bool { panels[id]?.isVisible ?? false }
}
