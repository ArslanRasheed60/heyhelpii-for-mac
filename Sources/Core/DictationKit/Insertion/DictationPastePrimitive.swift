import Foundation

public enum DictationPasteLanding: String, Sendable, Equatable {
    case landed
    case notObserved = "not_observed"
    case unverifiable
}

/// Paste by process, with snapshot, markers, restore and landing verification.
@MainActor
public final class DictationPastePrimitive {
    public nonisolated static let landingPollDelays: [TimeInterval] = [0.15, 0.15, 0.3, 0.6, 1.2]
    public nonisolated static let landingNeedleLength = 24
    public nonisolated static let valueLengthLimit = 200_000
    public nonisolated static let fallbackVKey: UInt16 = 9
    public nonisolated static let commandFlag: UInt64 = 0x100000

    private struct PendingRestore {
        var snapshot: DictationPasteboardSnapshot
        var changeCount: Int
    }

    private let pasteboard: any DictationPasteboard
    private let keyEvents: any DictationKeyEvents
    private let fieldReader: any DictationFieldReading
    private let clock: any DictationClock
    private let sourceIdentifier: String
    private var pendingRestore: PendingRestore?

    public init(
        pasteboard: any DictationPasteboard,
        keyEvents: any DictationKeyEvents,
        fieldReader: any DictationFieldReading,
        clock: any DictationClock,
        sourceIdentifier: String
    ) {
        self.pasteboard = pasteboard
        self.keyEvents = keyEvents
        self.fieldReader = fieldReader
        self.clock = clock
        self.sourceIdentifier = sourceIdentifier
    }

    /// Returns false when the pasteboard write failed. A nil delay means no restore and no verification, which is blind
    /// paste. The landing callback gets the verdict and the elapsed milliseconds.
    @discardableResult
    public func paste(
        _ text: String,
        toPid pid: Int32,
        restoreDelay: TimeInterval?,
        landingElement: (any DictationAXElement)? = nil,
        onLanding: ((DictationPasteLanding, Int) -> Void)? = nil
    ) -> Bool {
        let started = clock.now
        let baseline = restoreDelay == nil ? nil : landingElement.flatMap {
            DictationFieldValue.read($0, limit: Self.valueLengthLimit)
        }
        let keyCode = keyEvents.pasteKeyCode()

        let snapshot: DictationPasteboardSnapshot
        if let pendingRestore, pendingRestore.changeCount == pasteboard.changeCount {
            // An earlier paste has not restored yet, so this pasteboard holds its text, not the user's.
            snapshot = pendingRestore.snapshot
        } else {
            snapshot = pasteboard.snapshot()
        }

        guard pasteboard.writeText(text, source: sourceIdentifier, withMarkers: true) else {
            pasteboard.restore(snapshot)
            pendingRestore = nil
            return false
        }
        let changeCount = pasteboard.changeCount
        pendingRestore = restoreDelay == nil ? nil : PendingRestore(snapshot: snapshot, changeCount: changeCount)

        keyEvents.postKey(keyCode, flags: Self.commandFlag, isDown: true, toPid: pid)
        keyEvents.postKey(keyCode, flags: Self.commandFlag, isDown: false, toPid: pid)

        guard let restoreDelay else { return true }

        if let landingElement, let baseline {
            verifyLanding(
                text: text,
                element: landingElement,
                baseline: baseline,
                restoreDelay: restoreDelay,
                started: started,
                snapshot: snapshot,
                changeCount: changeCount,
                onLanding: onLanding
            )
        } else {
            onLanding?(.unverifiable, 0)
            clock.schedule(after: restoreDelay) { [weak self] in
                self?.restore(snapshot, ifChangeCountIs: changeCount)
            }
        }
        return true
    }

    /// Restores at once if a restore is pending and nothing replaced the paste.
    public func restorePendingNow() {
        guard let pendingRestore else { return }
        restore(pendingRestore.snapshot, ifChangeCountIs: pendingRestore.changeCount)
    }

    /// Copies with the source type and no transient or concealed marker.
    public func copyWithoutMarkers(_ text: String) -> Bool {
        pasteboard.writeText(text, source: sourceIdentifier, withMarkers: false)
    }

    public nonisolated static func occurrences(of needle: String, in text: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchStart = text.startIndex
        while let found = text.range(of: needle, range: searchStart..<text.endIndex) {
            count += 1
            searchStart = found.upperBound
        }
        return count
    }

    private func verifyLanding(
        text: String,
        element: any DictationAXElement,
        baseline: String,
        restoreDelay: TimeInterval,
        started: Date,
        snapshot: DictationPasteboardSnapshot,
        changeCount: Int,
        onLanding: ((DictationPasteLanding, Int) -> Void)?
    ) {
        let needle = String(text.trimmedForDictation.suffix(Self.landingNeedleLength))

        func finish(_ verdict: DictationPasteLanding) {
            let report = { [weak self] in
                guard let self else { return }
                self.restore(snapshot, ifChangeCountIs: changeCount)
                onLanding?(verdict, self.clock.now.milliseconds(since: started))
            }
            // A paste that landed has been consumed, so only the other verdicts wait out the delay.
            let remaining = restoreDelay - clock.now.timeIntervalSince(started)
            if verdict != .landed, remaining > 0 {
                clock.schedule(after: remaining, report)
            } else {
                report()
            }
        }

        guard !needle.isEmpty else {
            finish(.unverifiable)
            return
        }
        let baselineCount = Self.occurrences(of: needle, in: baseline)

        func poll(_ index: Int) {
            guard index < Self.landingPollDelays.count else {
                finish(.notObserved)
                return
            }
            clock.schedule(after: Self.landingPollDelays[index]) { [weak self] in
                guard let self else { return }
                self.fieldReader.readValue(of: element, limit: Self.valueLengthLimit) { value in
                    guard let value else {
                        finish(.unverifiable)
                        return
                    }
                    if Self.occurrences(of: needle, in: value) > baselineCount {
                        finish(.landed)
                    } else {
                        poll(index + 1)
                    }
                }
            }
        }
        poll(0)
    }

    /// Unforced, then the pending slot clears if it still describes this paste.
    private func restore(_ snapshot: DictationPasteboardSnapshot, ifChangeCountIs changeCount: Int) {
        if pasteboard.changeCount == changeCount {
            pasteboard.restore(snapshot)
        }
        if pendingRestore?.changeCount == changeCount {
            pendingRestore = nil
        }
    }
}
