import Foundation

/// The visible approval: a notch card with `Go ahead` and `Not now`, a chime, and a 45 second timeout that counts as
/// a decline. The same card can ask other questions too: the caller gives the note, the yes button's name, an optional
/// "always" button, the picture and the wait; a wait that runs out calls `onTimeout`.
@MainActor
public final class ConsentCard {
    private let notch: DriveNotchState
    private let chimes: any TakeOverChimePlaying
    private let clock: any TakeoverClock

    public private(set) var consentID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var onExpire: (@MainActor () -> Void)?

    public init(notch: DriveNotchState, chimes: any TakeOverChimePlaying, clock: any TakeoverClock) {
        self.notch = notch
        self.chimes = chimes
        self.clock = clock
    }

    public var isShowing: Bool { consentID != nil }

    public func show(
        goal: String, line: String?, accent: DriveColor,
        onYes: @escaping @MainActor () -> Void,
        onNo: @escaping @MainActor () -> Void,
        onTimeout: @escaping @MainActor () -> Void
    ) {
        show(
            goal: goal, line: line, note: TakeOverCopy.consentHandsOff, acceptTitle: TakeOverCopy.consentYes, alwaysTitle: nil, glyph: .drive, accent: accent,
            timeout: TakeOverConstants.consentTimeout, onYes: onYes, onAlways: nil, onNo: onNo, onTimeout: onTimeout)
    }

    public func show(
        goal: String, line: String?, note: String, acceptTitle: String, alwaysTitle: String?, glyph: DriveConsentGlyph, accent: DriveColor,
        timeout: TimeInterval,
        onYes: @escaping @MainActor () -> Void,
        onAlways: (@MainActor () -> Void)?,
        onNo: @escaping @MainActor () -> Void,
        onTimeout: @escaping @MainActor () -> Void
    ) {
        dismiss(animated: false)
        let id = UUID()
        consentID = id
        notch.showConsent(
            DriveNotchState.Consent(
                id: id, goal: goal.trimmedForTakeOver, line: ConsentGoalText.cleanedLine(line), note: note, acceptTitle: acceptTitle,
                alwaysTitle: onAlways == nil ? nil : alwaysTitle, glyph: glyph),
            accent: accent,
            accept: { [weak self] in
                self?.dismiss(animated: true)
                onYes()
            },
            decline: { [weak self] in
                self?.dismiss(animated: true)
                onNo()
            },
            always: onAlways.map { always in
                { [weak self] in
                    self?.dismiss(animated: true)
                    always()
                }
            })
        onExpire = onTimeout
        chimes.play(.agentNeedsYou, volume: TakeOverConstants.consentChimeVolume)
        timeoutTask = Task { [weak self, clock] in
            do {
                try await clock.sleep(seconds: timeout)
            } catch {
                return
            }
            guard let self, self.consentID == id else { return }
            self.dismiss(animated: true)
            onTimeout()
        }
    }

    /// Ends the wait now, as if the time had run out: the card goes and the asker hears "no answer". Nothing when no card is up.
    public func expire() {
        guard isShowing, let onExpire else { return }
        dismiss(animated: true)
        onExpire()
    }

    public func dismiss(animated: Bool) {
        timeoutTask?.cancel()
        timeoutTask = nil
        onExpire = nil
        if let id = consentID {
            notch.dismissConsent(id: id, animated: animated)
        }
        consentID = nil
    }
}
