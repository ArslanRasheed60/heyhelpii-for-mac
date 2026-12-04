import AppKit
import HelpiiDesign
import NotchUI
import SwiftUI

/// `HelpiiNotchTabs._composerFocusRequestID` and `hasPendingComposerFocusRequest`, mirrored by the host.
public struct NotchComposerFocusRequest: Equatable, Sendable {
    public var id: Int
    public var isPending: Bool
    public init(id: Int = 0, isPending: Bool = false) {
        self.id = id
        self.isPending = isPending
    }
}

/// One model per mounted composer.
@MainActor
public final class NotchChatComposerModel: ObservableObject {
    @Published public private(set) var draft = NotchComposerDraft()
    @Published public private(set) var capNotice = NotchCapNoticeState()
    @Published public var isFocused = false {
        didSet { if isFocused != oldValue { focusChanged() } }
    }
    @Published public var isDropTargeting = false
    @Published public var voiceState = NotchVoicePlate.VoiceState.idle
    @Published public private(set) var followUpEntry: HeyHelpiiChatHandOff?
    /// Off where the chat already sits in the window.
    @Published public var showsExpandButton = true
    @Published public var extraHeight: CGFloat = 0
    /// Mirrored from the tabs by the host; only the composer with no follow-up entry acts on a new id.
    @Published public var focusRequest = NotchComposerFocusRequest() {
        didSet {
            if focusRequest.id != oldValue.id, followUpEntry == nil, appearances > 0 { applyPendingFocusRequest() }
        }
    }

    public var shortcutName = "fn"
    public var isReadAloudOn: () -> Bool = { false }
    private weak var services: NotchChatServices?
    private let scheduler: NotchChatScheduling
    /// Writes the draft back to `HelpiiNotchTabs.composerDraftText` and `composerDraftAttachmentURLs`; only the
    /// composer with no follow-up entry does.
    public var saveDraft: (NotchComposerDraft) -> Void = { _ in }
    /// Reads `HelpiiNotchTabs.composerDraft*` back when the composer appears.
    public var loadDraft: () -> NotchComposerDraft? = { nil }
    public var hasDraftChanged: (Bool) -> Void = { _ in }
    /// The presenter's `notchChatComposerIsFocused` and the peek hold follow the field's focus.
    public var focusDidChange: (Bool) -> Void = { _ in }
    /// The notch chat session is open.
    public var isChatSessionOpen: () -> Bool = { false }
    /// On the tabs.
    public var clearPendingFocusRequest: () -> Void = {}
    /// One focus attempt by the view; the argument allows activating the app. Returns whether the field is focused.
    public var focusAttempt: (Bool) -> Bool = { _ in false }
    /// Moves the caret to the end when the whole text is selected.
    public var caretToEnd: () -> Void = {}
    public weak var textView: NSTextView?
    private var focusGeneration = 0
    /// Mounted views using this model.
    public private(set) var appearances = 0
    private let fileExists: (URL) -> Bool

    public init(services: NotchChatServices?, scheduler: NotchChatScheduling, followUpEntry: HeyHelpiiChatHandOff? = nil,
                fileExists: @escaping (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) {
        self.services = services
        self.scheduler = scheduler
        self.followUpEntry = followUpEntry
        self.fileExists = fileExists
    }

    /// Missing files are dropped when a saved draft comes back.
    public func restore(text: String, attachments: [URL], exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) {
        var restored = NotchComposerDraft(text: text, attachments: attachments)
        restored.filterMissingFiles(exists: exists)
        draft = restored
    }

    /// The reply or document this composer follows up.
    public func setFollowUpEntry(_ entry: HeyHelpiiChatHandOff?) {
        guard entry != followUpEntry else { return }
        if entry?.id != followUpEntry?.id { draft = NotchComposerDraft() }
        followUpEntry = entry
    }

    public var placeholder: String { NotchChatComposerMetrics.placeholder(isFollowUp: followUpEntry != nil) }
    public var isEmphasized: Bool { NotchChatComposerMetrics.isEmphasized(isFocused: isFocused, draft: draft, isDropTargeting: isDropTargeting) }

    public func setText(_ text: String) {
        draft.text = text
        draftChanged()
    }

    public func addAttachments(_ urls: [URL]) {
        if draft.add(urls) {
            let generation = capNotice.trigger()
            scheduler.schedule(after: NotchTextComposerMetrics.capNoticeDuration) { [weak self] in
                self?.capNotice.expire(generation: generation)
            }
        }
        draftChanged()
    }

    public func removeAttachment(_ url: URL) {
        draft.remove(url)
        draftChanged()
    }

    /// Only the composer with no follow-up entry writes the tabs and the presenter's draft flag.
    private func draftChanged() {
        guard followUpEntry == nil else { return }
        saveDraft(draft)
        hasDraftChanged(Self.hasDraft(draft))
    }

    /// Trimmed text or any attachment.
    public static func hasDraft(_ draft: NotchComposerDraft) -> Bool { draft.canSend }

    // MARK: Appear and disappear

    /// With no follow-up entry, an empty draft comes back from the tabs with missing files dropped, a pending focus
    /// request runs and the presenter learns whether a draft exists.
    public func viewAppeared() {
        appearances += 1
        guard appearances == 1, followUpEntry == nil else { return }
        if draft.text.isEmpty, draft.attachments.isEmpty, let saved = loadDraft() {
            restore(text: saved.text, attachments: saved.attachments, exists: fileExists)
        }
        applyPendingFocusRequest()
        hasDraftChanged(Self.hasDraft(draft))
    }

    /// Stale focus work is cancelled and a focused field lets go of the peek. The tabs keep the chat's.
    public func viewDisappeared() {
        appearances = max(0, appearances - 1)
        guard appearances == 0 else { return }
        focusGeneration += 1
        if isFocused { isFocused = false }
        draft = NotchComposerDraft()
    }

    /// The host window became known.
    public func hostWindowAttached() {
        guard followUpEntry == nil else { return }
        applyPendingFocusRequest()
    }

    // MARK: Focus

    /// Attempts after these delays, while the request is pending.
    public static let focusRequestDelays: [TimeInterval] = [0, 0.06, 0.15, 0.3, 0.5, 0.8, 1.2]
    /// Passes `index >= 3` to the attempt: the first three never activate the app.
    public static let firstActivatingAttempt = 3
    /// Once the field is focused, the caret goes to the end at these delays.
    public static let caretToEndDelays: [TimeInterval] = [0, 0.08]

    public func applyPendingFocusRequest() {
        guard focusRequest.isPending else { return }
        focusGeneration += 1
        let generation = focusGeneration
        for (index, delay) in Self.focusRequestDelays.enumerated() {
            scheduler.schedule(after: delay) { [weak self] in self?.focusRequestAttempt(index: index, generation: generation) }
        }
    }

    /// A closed chat session drops the request; a focused field or the last attempt ends it.
    private func focusRequestAttempt(index: Int, generation: Int) {
        guard generation == focusGeneration, focusRequest.isPending else { return }
        guard isChatSessionOpen() else {
            endFocusRequest()
            return
        }
        let focused = focusAttempt(index >= Self.firstActivatingAttempt)
        if focused || index == Self.focusRequestDelays.count - 1 { endFocusRequest() }
    }

    private func endFocusRequest() {
        focusRequest.isPending = false
        clearPendingFocusRequest()
    }

    /// Focusing the chat's composer opens the chat session (`composerClick`) when it isn't open.
    private func focusChanged() {
        if isFocused, followUpEntry == nil, !isChatSessionOpen() { services?.openChatSessionIfNeeded(via: .composerClick) }
        focusDidChange(isFocused)
        guard isFocused else { return }
        focusGeneration += 1
        let generation = focusGeneration
        for delay in Self.caretToEndDelays {
            scheduler.schedule(after: delay) { [weak self] in
                guard let self, self.focusGeneration == generation else { return }
                self.caretToEnd()
            }
        }
    }

    public func publishMeasuredHeight(_ measured: CGFloat) {
        let extra = NotchChatComposerMetrics.extraHeight(measured: measured)
        if NotchChatComposerMetrics.shouldPublish(extraHeight: extra, current: extraHeight) { extraHeight = extra }
    }

    public func send() {
        guard draft.canSend else { return }
        let text = draft.trimmedText
        let attachments = draft.attachments
        draft.clear()
        draftChanged()
        if let followUpEntry {
            services?.submitFollowUp(entry: followUpEntry, text: text, attachments: attachments, note: NotchChatProvisional.followUpTypedNote)
            services?.telemetry("chat_follow_up_typed", ["attachment_count": "\(attachments.count)"])
        } else {
            services?.openChatSessionIfNeeded(via: .send)
            services?.submitChat(text: text, attachments: attachments)
            services?.telemetry("chat_send", [
                "attachment_count": "\(attachments.count)",
                "has_attachments": "\(!attachments.isEmpty)",
                "has_text": "\(!text.isEmpty)",
                "read_aloud_on": "\(isReadAloudOn())",
            ])
        }
    }

    /// The chat's speaker switch was turned on or off.
    public func readAloudToggled(_ isOn: Bool) {
        services?.telemetry("read_aloud_toggled", ["is_on": "\(isOn)", "has_draft": "\(!draft.text.isEmpty)"])
    }

    public func expandToWindow() { services?.expandToWindow(from: followUpEntry != nil ? "full_reply" : "chat", key: followUpEntry?.workKey) }
}

public struct NotchHeyHelpiiComposer: View {
    @ObservedObject var model: NotchChatComposerModel
    @ViewState private var thumbnails: [String: NSImage] = [:]
    @ViewState private var isAttachHovered = false

    public init(model: NotchChatComposerModel) { self.model = model }

    private var textBinding: Binding<String> { Binding(get: { model.draft.text }, set: { model.setText($0) }) }
    private var focusBinding: Binding<Bool> { Binding(get: { model.isFocused }, set: { model.isFocused = $0 }) }
    private var inputFont: NSFont { .systemFont(ofSize: 13) }
    private var centering: CGFloat { NotchChatComposerMetrics.verticalCentering(lineHeight: NotchComposerLineMeasurer.lineHeight(font: inputFont)) }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            voicePlate
            capsule
            // Builds `NotchExpandToWindowButton` beside the composer. Its placement and size in the row are
            // approximate.
            if model.showsExpandButton {
                NotchChatExpandButton(diameter: NotchChatExpandButton.diameter) { model.expandToWindow() }
                    .frame(minHeight: NotchChatComposerMetrics.capsuleMinHeight)
            }
        }
        .frame(minHeight: NotchChatComposerMetrics.capsuleMinHeight)
        .padding(.top, 10)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { model.publishMeasuredHeight(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, height in model.publishMeasuredHeight(height) }
        })
        .overlay(alignment: .top) {
            if model.capNotice.isVisible { capNotice }
        }
        .modifier(NotchPasteMonitor { model.addAttachments($0) })
        .modifier(NotchAttachmentThumbnails(urls: model.draft.attachments, maxSide: NotchTextComposerMetrics.thumbnailMaxSide, thumbnails: $thumbnails))
        // Focus is no longer forced on every appear: only a pending request or a click on the field focuses it.
        .onAppear {
            let model = model
            model.focusAttempt = { [weak model] activates in NotchComposerFocus.attempt(textView: model?.textView, allowsActivation: activates) }
            model.caretToEnd = { [weak model] in
                guard let model, model.isFocused else { return }
                NotchComposerFocus.caretToEnd(model.textView)
            }
            model.viewAppeared()
        }
        .onDisappear { model.viewDisappeared() }
    }

    private var capNotice: some View {
        Text("Up to \(NotchTextComposerMetrics.maxAttachmentCount) files")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.85))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(Color.black.opacity(0.75)))
    }

    private var voicePlate: some View {
        Button { model.expandToWindow() } label: {
            HelpiiVoicePlateLabel(voiceState: model.voiceState, title: NotchVoicePlate.title(model.voiceState, shortcut: model.shortcutName))
                .padding(.horizontal, 14)
                .frame(minHeight: NotchChatComposerMetrics.capsuleMinHeight)
                .background(Capsule().fill(Color.white.opacity(0.92)))
        }
        .buttonStyle(.plain)
        .help(NotchVoicePlate.help(shortcut: model.shortcutName, hasEntry: model.followUpEntry != nil))
        .accessibilityLabel(NotchVoicePlate.accessibilityLabel(hasEntry: model.followUpEntry != nil))
        .accessibilityHint(NotchVoicePlate.accessibilityHint(shortcut: model.shortcutName))
    }

    private var capsule: some View {
        let shape = RoundedRectangle(cornerRadius: 21)
        return VStack(alignment: .leading, spacing: 6) {
            if !model.draft.attachments.isEmpty { strip }
            HStack(alignment: .bottom, spacing: 8) {
                attachButton
                field
                // The Read aloud switch, 30 pt, between the field and Send. Its tooltip opens upward, since the chat's
                // text row sits at the bottom of the notch.
                NotchLibraryModeSwitchView(tooltipEdge: .top, buttonDiameter: NotchChatComposerMetrics.readAloudDiameter) { model.readAloudToggled($0) }
                if model.draft.canSend { sendButton.transition(.offset(x: 30).combined(with: .opacity)) }
            }
            .frame(minHeight: NotchChatComposerMetrics.rowMinHeight)
            .animation(.easeOut(duration: 0.16), value: model.draft.canSend)
        }
        .padding(.vertical, 6)
        .padding(.trailing, 6)
        .padding(.leading, 6)
        .frame(minHeight: NotchChatComposerMetrics.capsuleMinHeight)
        .background(shape.fill(Color(white: NotchChatComposerMetrics.fillWhite(isEmphasized: model.isEmphasized))))
        .overlay(shape.stroke(model.isEmphasized ? Color.white.opacity(0.22) : Color.clear, lineWidth: 1))
        .contentShape(shape)
        // Tap anywhere focuses. Here the field is also made first responder, without activating the app, as that
        // state's binding would.
        .simultaneousGesture(TapGesture().onEnded {
            model.isFocused = true
            _ = model.focusAttempt(false)
        })
    }

    private var field: some View {
        ZStack(alignment: .topLeading) {
            HelpiiGrowingTextView(
                text: textBinding,
                isFocused: focusBinding,
                font: inputFont,
                textColor: NSColor.white.withAlphaComponent(0.92),
                maximumLines: NotchTextComposerMetrics.maxVisibleLines,
                onSubmit: { model.send() },
                onWindowChange: { [weak model] view, window in
                    model?.textView = view
                    if window != nil { model?.hostWindowAttached() }
                }
            )
            .opacity(model.isDropTargeting ? 0.2 : 1)
            if model.isDropTargeting {
                Text("Drop to attach").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.8))
            } else if model.draft.text.isEmpty {
                Text(model.placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
        .padding(.vertical, centering)
    }

    private var attachButton: some View {
        let full = model.draft.isFull
        return Button {
            model.addAttachments(NotchAttachFilePicker.pick())
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(full ? 0.3 : (isAttachHovered ? 0.95 : 0.7)))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(isAttachHovered ? 0.14 : 0.08)))
        }
        .buttonStyle(.plain)
        .disabled(full)
        .onHover { isAttachHovered = $0 }
        .help(NotchTextComposerMetrics.attachHelp(isFull: full))
    }

    private var sendButton: some View {
        Button { model.send() } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(NotchChatProvisional.sendEnabledFillOpacity)))
        }
        .buttonStyle(.plain)
        .help("Send")
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.draft.attachments, id: \.self) { url in
                    NotchAttachmentChip(url: url, thumbnail: thumbnails[url.path]) { model.removeAttachment(url) }
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 4)
        }
        .frame(height: NotchChatComposerMetrics.stripHeight)
    }
}

/// Over the composer's own field.
@MainActor
enum NotchComposerFocus {
    /// The window is key and the field is its first responder.
    static func isFocused(_ view: NSTextView?) -> Bool {
        guard let view, let window = view.window, window.isKeyWindow else { return false }
        return window.firstResponder === view && view.isEditable
    }

    /// Make the window key; only a late attempt activates the app and orders the window front.
    static func attempt(textView: NSTextView?, allowsActivation: Bool) -> Bool {
        guard let view = textView, let window = view.window else { return false }
        if isFocused(view) { return true }
        if !window.isKeyWindow {
            window.makeKey()
            if !window.isKeyWindow, allowsActivation, NSApp?.isActive == false {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
            guard window.isKeyWindow else { return false }
        }
        window.makeFirstResponder(view)
        return isFocused(view)
    }

    /// A fully selected text gets the caret at its end, scrolled visible.
    static func caretToEnd(_ view: NSTextView?) {
        guard let view, view.window?.firstResponder === view, view.isEditable else { return }
        let length = (view.string as NSString).length
        guard length > 0, view.selectedRange() == NSRange(location: 0, length: length) else { return }
        view.setSelectedRange(NSRange(location: length, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }
}

struct HelpiiVoicePlateLabel: View {
    let voiceState: NotchVoicePlate.VoiceState
    let title: String

    enum Indicator: Equatable {
        case bars(isEnergetic: Bool)
        case dots
        case mic
    }

    /// Bars when listening or speaking (energetic when speaking), dots when thinking, the mic otherwise.
    static func indicator(for state: NotchVoicePlate.VoiceState) -> Indicator {
        switch state {
        case .listening: .bars(isEnergetic: false)
        case .speaking: .bars(isEnergetic: true)
        case .thinking: .dots
        case .idle: .mic
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Group {
                switch Self.indicator(for: voiceState) {
                case .bars(let isEnergetic): PillPhaseBarsView(barColor: Color.black.opacity(0.65), isEnergetic: isEnergetic)
                case .dots: PillPhaseDotsView(dotColor: Color.black.opacity(0.65))
                case .mic: Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold))
                }
            }
            .foregroundStyle(Color.black.opacity(0.65))
            .frame(minWidth: 14)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(Color.black.opacity(0.85))
                .shadow(color: .white.opacity(0.8), radius: 1, y: 1.5)
        }
        .animation(.easeOut(duration: 0.18), value: voiceState)
        .accessibilityElement(children: .combine)
    }
}

/// `NotchExpandToWindowButton`, drawn here so the chat package needs no window package:
/// `arrow.up.left.and.arrow.down.right` 11 semibold, white 0.75 (0.95 on hover), `easeOut 0.15`, help "Open in a
/// window". Hover fill and scale were not captured.
struct NotchChatExpandButton: View {
    static let diameter: CGFloat = 28
    var diameter: CGFloat
    var action: () -> Void
    @ViewState private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isHovered ? 0.95 : 0.75))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color.white.opacity(isHovered ? 0.18 : 0.1)))
                .scaleEffect(isHovered ? 1.06 : 1)
                .animation(.easeOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .help("Open in a window")
        .accessibilityLabel("Open in a window")
        .onHover { isHovered = $0 }
    }
}
