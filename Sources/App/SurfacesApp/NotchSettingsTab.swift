import AppKit
import Combine
import SwiftUI

@MainActor
final class NotchSettingsKeyHold: ObservableObject {
    private(set) var isKey = false
    private var hostWindow: AnyObject?
    private var observers: [AnyCancellable] = []
    private let onChange: (Bool) -> Void

    init(center: NotificationCenter = .default, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        for (name, value) in [(NSWindow.didBecomeKeyNotification, true), (NSWindow.didResignKeyNotification, false)] {
            observers.append(center.publisher(for: name).sink { [weak self] note in
                MainActor.assumeIsolated { self?.received(from: note.object as AnyObject?, isKey: value) }
            })
        }
    }

    func attach(window: AnyObject?) { hostWindow = window }

    /// Listening on made any later click on the notch, such as the tour invite's button, hold the peek open and replace
    /// the surface before the button could fire.
    func detach() {
        hostWindow = nil
        guard isKey else { return }
        isKey = false
        onChange(false)
    }

    func received(from object: AnyObject?, isKey value: Bool) {
        guard let hostWindow, object === hostWindow, isKey != value else { return }
        isKey = value
        onChange(value)
    }
}

/// Its `onDisappear` and task stay unread.
struct NotchSettingsTab: View {
    let content: AnyView
    let keyHold: NotchSettingsKeyHold

    var body: some View {
        content
            .padding(.top, 6)
            .padding(.trailing, 12)
            .environment(\.colorScheme, .dark)
            .background(NotchSettingsWindowReader { keyHold.attach(window: $0) })
            .onDisappear { keyHold.detach() }
    }
}

private struct NotchSettingsWindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view] in found(view?.window) }
    }
}
