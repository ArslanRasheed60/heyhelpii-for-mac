import CoreGraphics
import Foundation

public enum DictationInsertionFailure: String, Sendable, Equatable {
    case emptyTranscript = "empty_transcript"
    case focusLost = "focus_lost"
    case eventSourceUnavailable = "event_source_unavailable"
    case pasteboardWriteFailed = "pasteboard_write_failed"
}

public enum DictationInsertionOutcome: Sendable, Equatable {
    case inserted(targetAppName: String)
    case failed(DictationInsertionFailure)
    case refusedAccessibilityPermission
    case refusedUnsafeTarget
}

/// Insertion into a captured field and blind paste.
@MainActor
public final class DictationInserter {
    public static let activationSettle: TimeInterval = 0.05
    public static let pasteboardRestoreDelay: TimeInterval = 0.6
    public static let sameFrameTolerance: CGFloat = 8

    public static let focusLostLogMessage = "insert refused: the captured field lost focus"
    public static let identityLostLogMessage = "lost track of the captured element; accepting the focused field with the same role and frame"

    private let accessibility: any DictationAccessibility
    private let workspace: any DictationWorkspace
    private let keyEvents: any DictationKeyEvents
    private let primitive: DictationPastePrimitive
    private let clock: any DictationClock
    private let log: DictationLog

    public init(
        accessibility: any DictationAccessibility,
        workspace: any DictationWorkspace,
        keyEvents: any DictationKeyEvents,
        primitive: DictationPastePrimitive,
        clock: any DictationClock,
        log: @escaping DictationLog = DictationLogging.system
    ) {
        self.accessibility = accessibility
        self.workspace = workspace
        self.keyEvents = keyEvents
        self.primitive = primitive
        self.clock = clock
        self.log = log
    }

    /// Dictation appends the trailing space: its call site passes the default-argument value true, and the only other
    /// caller passes false.
    public func insert(_ transcript: String, into context: DictationFocusContext, appendsTrailingSpace: Bool = true) -> DictationInsertionOutcome {
        guard accessibility.isProcessTrusted else { return .refusedAccessibilityPermission }
        guard !context.isSecure else { return .refusedUnsafeTarget }
        var text = transcript.trimmedForDictation
        guard !text.isEmpty else { return .failed(.emptyTranscript) }

        let app = workspace.runningApplication(pid: context.processIdentifier)
        context.element.setMessagingTimeout(DictationAXTimeout.insertion)

        let isMultiLine = text.contains("\n")
        if context.isSingleLine || (isMultiLine && DictationTextRules.isTerminalTarget(bundleIdentifier: app?.bundleIdentifier, element: context.element)) {
            text = DictationTextRules.collapseNewlines(text)
        }
        if appendsTrailingSpace, DictationTextRules.wantsTrailingSpace(after: text) {
            text += " "
        }

        if app != nil {
            workspace.activate(pid: context.processIdentifier)
        }
        context.element.setBool(true, for: DictationAXAttribute.focused)
        clock.blockingSleep(Self.activationSettle)

        guard isCaptureStillFocused(context) else {
            log(Self.focusLostLogMessage)
            return .failed(.focusLost)
        }
        guard keyEvents.makeEventSource() else { return .failed(.eventSourceUnavailable) }

        let didPaste = primitive.paste(
            text,
            toPid: context.processIdentifier,
            restoreDelay: Self.pasteboardRestoreDelay,
            landingElement: context.element
        ) { [log] verdict, milliseconds in
            log("paste verification: \(verdict.rawValue) after \(milliseconds) ms")
        }
        guard didPaste else { return .failed(.pasteboardWriteFailed) }
        return .inserted(targetAppName: app?.localizedName ?? DictationFocusCapturer.fallbackAppName)
    }

    /// No verification and no restore. Returns whether the paste went out.
    public func blindPaste(_ transcript: String, into app: DictationKeyDownApp) -> Bool {
        guard accessibility.isProcessTrusted, !keyEvents.isSecureEventInputActive() else { return false }
        var text = transcript.trimmedForDictation
        guard !text.isEmpty else { return false }
        guard let running = workspace.runningApplication(pid: app.processIdentifier), !running.isTerminated else { return false }
        guard keyEvents.makeEventSource() else { return false }

        if DictationTextRules.wantsTrailingSpace(after: text) {
            text += " "
        }
        workspace.activate(pid: app.processIdentifier)
        clock.blockingSleep(Self.activationSettle)
        guard !keyEvents.isSecureEventInputActive() else { return false }
        return primitive.paste(text, toPid: app.processIdentifier, restoreDelay: nil)
    }

    private func isCaptureStillFocused(_ context: DictationFocusContext) -> Bool {
        let captured = context.element
        if captured.boolValue(DictationAXAttribute.focused) == true { return true }

        let application = accessibility.applicationElement(pid: context.processIdentifier)
        application.setMessagingTimeout(DictationAXTimeout.standard)
        let appFocused = application.elementValue(DictationAXAttribute.focusedUIElement)
        if let appFocused, appFocused.isSameElement(as: captured) { return true }

        let systemWide = accessibility.systemWideElement
        systemWide.setMessagingTimeout(DictationAXTimeout.standard)
        if let focused = systemWide.elementValue(DictationAXAttribute.focusedUIElement), focused.isSameElement(as: captured) {
            return true
        }

        // Web content often replaces its element objects, so a field with the same role and place is the same field.
        guard let appFocused, let resolved = DictationFocusCapturer.resolveTextElement(from: appFocused) else { return false }
        guard !DictationFocusCapturer.isSecure(resolved), Self.matchesRoleAndFrame(resolved, context: context) else { return false }
        log(Self.identityLostLogMessage)
        return true
    }

    /// Origin and size within 8 pt.
    static func matchesRoleAndFrame(_ element: any DictationAXElement, context: DictationFocusContext) -> Bool {
        guard let capturedRole = context.role, let capturedFrame = context.elementFrame else { return false }
        guard element.stringValue(DictationAXAttribute.role) == capturedRole, let frame = element.frame() else { return false }
        return abs(frame.minX - capturedFrame.minX) <= sameFrameTolerance
            && abs(frame.minY - capturedFrame.minY) <= sameFrameTolerance
            && abs(frame.width - capturedFrame.width) <= sameFrameTolerance
            && abs(frame.height - capturedFrame.height) <= sameFrameTolerance
    }
}
