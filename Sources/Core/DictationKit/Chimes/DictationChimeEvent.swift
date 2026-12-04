/// The file names go to an injected loader; no asset is copied.
public enum DictationChimeEvent: String, Sendable, CaseIterable {
    /// Session start cue, played when the microphone runs.
    case sessionStartCue
    /// Locked hands-free.
    case handsFreeLocked
    /// Stop, transcribing.
    case transcribing
    /// Escape cancel.
    case cancelled
    /// Inserted, blind pasted or accepted by the tutorial box.
    case delivered
    /// A word was learned.
    case learnedWord

    public var chimeName: String {
        switch self {
        case .sessionStartCue, .handsFreeLocked: "textOpen"
        case .transcribing, .learnedWord: "textReceive"
        case .cancelled: "textClose"
        case .delivered: "textSend"
        }
    }

    public var fileName: String {
        switch self {
        case .sessionStartCue, .handsFreeLocked: "helpii-text-open.wav"
        case .transcribing, .learnedWord: "helpii-text-receive.wav"
        case .cancelled: "helpii-text-close.wav"
        case .delivered: "helpii-text-send.wav"
        }
    }

    public var volume: Float {
        switch self {
        case .sessionStartCue, .learnedWord: 0.35
        case .handsFreeLocked: 0.22
        case .transcribing: 0.6
        case .cancelled, .delivered: 0.5
        }
    }

    public var entryPoint: String {
        switch self {
        case .sessionStartCue: "C"
        case .handsFreeLocked, .transcribing, .cancelled: "A"
        case .delivered, .learnedWord: "B"
        }
    }
}

@MainActor
public protocol DictationChimePlaying: AnyObject {
    func play(_ event: DictationChimeEvent)
    /// Flushes the pending start cue, which entry C holds until capture runs or 0.25 s passes.
    func microphoneDidStartRunning()
}
