import AppKit
import HelpiiDesign
import SwiftUI

/// State behind the takeover and response follow-up composer. No AppKit window work here, so it can be tested.
@MainActor
public final class NotchTextComposerModel: ObservableObject {
    @Published public private(set) var draft = NotchComposerDraft()
    @Published public private(set) var capNotice = NotchCapNoticeState()
    @Published public var isFocused = false { didSet { refreshSuspension() } }
    @Published public var isFileDropTargeting = false
    @Published public private(set) var lines = 1

    public let context: NotchTextComposerContext
    public var isAgentFollowUp: Bool
    public var agentFollowUpTarget: String
    public var tutorialLocked: Bool
    public var accent: Color

    private weak var host: NotchTextComposerHost?
    private let scheduler: NotchChatScheduling

    public init(context: NotchTextComposerContext, host: NotchTextComposerHost?, scheduler: NotchChatScheduling,
                isAgentFollowUp: Bool = false, firstActiveJobName: String? = nil,
                tutorialLocked: Bool = false, accent: Color = Color(red: 0.2, green: 0.502, blue: 1)) {
        self.context = context
        self.host = host
        self.scheduler = scheduler
        self.isAgentFollowUp = context == .notchTakeover && isAgentFollowUp
        agentFollowUpTarget = NotchTextComposerMetrics.agentFollowUpTarget(firstActiveJobName: firstActiveJobName)
        self.tutorialLocked = tutorialLocked
        self.accent = accent
    }

    public var placeholder: String { NotchTextComposerMetrics.placeholder(context: context, isAgentFollowUp: isAgentFollowUp) }
    public var attachVisible: Bool { NotchTextComposerMetrics.attachVisible(tutorialLocked: tutorialLocked) }

    public func setText(_ text: String) {
        draft.text = text
        refreshSuspension()
    }

    public func updateLines(_ count: Int) {
        guard count != lines else { return }
        lines = count
        host?.setExtraLineCount(NotchTextComposerMetrics.extraLines(count), context: context)
    }

    public func addAttachments(_ urls: [URL]) {
        if draft.add(urls) {
            let generation = capNotice.trigger()
            scheduler.schedule(after: NotchTextComposerMetrics.capNoticeDuration) { [weak self] in
                self?.capNotice.expire(generation: generation)
            }
        }
        attachmentsChanged()
    }

    public func removeAttachment(_ url: URL) {
        draft.remove(url)
        attachmentsChanged()
    }

    private func attachmentsChanged() {
        host?.setAttachmentCount(draft.attachments.count, context: context)
        refreshSuspension()
    }

    public func send() {
        guard draft.canSend else { return }
        if context == .notchTakeover && isAgentFollowUp { host?.markAwaitingExplicitAgentFollowUp() }
        host?.submitText(draft.trimmedText, attachments: draft.attachments, context: context)
        draft.clear()
        attachmentsChanged()
        host?.composerDidSubmit(context: context)
    }

    public func escape() {
        host?.dismissComposer(reason: context == .textResponseFollowUp ? "text_response_close_button" : "text_input_field_escape", context: context)
    }

    public func disappear() {
        isFocused = false
        host?.setExtraLineCount(0, context: context)
        host?.setAttachmentCount(0, context: context)
        if context == .textResponseFollowUp { host?.setComposerSuspended(false) }
    }

    public func setComposerSuspendedDuringPicker(_ suspended: Bool) {
        if context == .textResponseFollowUp { host?.setComposerSuspended(suspended || suspends) }
    }

    private var suspends: Bool { NotchResponseComposerRule.suspendsAutoDismiss(isFocused: isFocused, draft: draft) }

    private func refreshSuspension() {
        if context == .textResponseFollowUp { host?.setComposerSuspended(suspends) }
    }
}

public struct NotchTextInputSurface: View {
    @ObservedObject var model: NotchTextComposerModel
    var availableWidth: CGFloat?

    @ViewState private var measuredWidth: CGFloat = 0
    @ViewState private var thumbnails: [String: NSImage] = [:]
    @FocusState private var fieldFocused: Bool

    public init(model: NotchTextComposerModel, availableWidth: CGFloat? = nil) {
        self.model = model
        self.availableWidth = availableWidth
    }

    private var surfaceWidth: CGFloat { NotchTextComposerMetrics.surfaceWidth(availableWidth: availableWidth, measured: measuredWidth) }
    private var inputWidth: CGFloat {
        NotchTextComposerMetrics.inputWidth(surfaceWidth: surfaceWidth, attachVisible: model.attachVisible)
    }
    private var lineHeight: CGFloat { NotchComposerLineMeasurer.lineHeight() }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.isAgentFollowUp {
                followUpPill.padding(.horizontal, 8)
            }
            surface
        }
        .modifier(NotchPasteMonitor { model.addAttachments($0) })
        .modifier(NotchAttachmentThumbnails(urls: model.draft.attachments, maxSide: NotchTextComposerMetrics.thumbnailMaxSide, thumbnails: $thumbnails))
        .background(NotchFocusProbe(retries: NotchFocusTiming.takeoverRetries, usesGentleTimer: true, clearsDragTypes: true, isFocused: { model.isFocused }, focus: { _ in fieldFocused = true }))
        .onDisappear {
            fieldFocused = false
            model.disappear()
        }
        .onChange(of: fieldFocused) { _, focused in model.isFocused = focused }
        .onChange(of: model.draft.text) { _, text in
            model.updateLines(NotchComposerLineMeasurer.lines(of: text, width: inputWidth))
        }
        .onAppear {
            guard model.context == .notchTakeover else { return }
            DispatchQueue.main.async { fieldFocused = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + NotchFocusTiming.firstAppearDelay) { fieldFocused = true }
        }
    }

    private var followUpPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 8.5, weight: .bold))
            Text(model.agentFollowUpTarget).font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(model.accent.opacity(0.9))
        .padding(.horizontal, 9)
        .frame(height: NotchTextComposerMetrics.followUpPillHeight)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .help("Following up with \(model.agentFollowUpTarget)")
    }

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: NotchTextComposerMetrics.cornerRadius)
        return VStack(alignment: .leading, spacing: 0) {
            if !model.draft.attachments.isEmpty { strip }
            inputRow
        }
        .padding(.vertical, NotchTextComposerMetrics.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255)))
        .overlay(shape.stroke(model.isAgentFollowUp ? model.accent : Color.white.opacity(0.14), lineWidth: model.isAgentFollowUp ? 1.5 : 1))
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                if model.capNotice.isVisible { capNotice }
                if model.isFileDropTargeting { dropOverlay }
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.capNotice.isVisible)
        .animation(.easeOut(duration: 0.18), value: model.isFileDropTargeting)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { measuredWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, width in
                    if abs(width - measuredWidth) > NotchTextComposerMetrics.widthProbeThreshold { measuredWidth = width }
                }
        })
        .padding(.horizontal, NotchTextComposerMetrics.outerMargin)
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.draft.attachments, id: \.self) { url in
                    NotchAttachmentChip(url: url, thumbnail: thumbnails[url.path]) { model.removeAttachment(url) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: NotchTextComposerMetrics.stripHeight, alignment: .leading)
        .padding(.horizontal, NotchTextComposerMetrics.leadingPadding)
    }

    private var inputRow: some View {
        HStack(alignment: model.lines > 1 ? .bottom : .center, spacing: NotchTextComposerMetrics.rowSpacing) {
            input
            if model.attachVisible { attachButton }
            sendButton
        }
        .padding(.leading, NotchTextComposerMetrics.leadingPadding)
        .padding(.trailing, NotchTextComposerMetrics.trailingPadding)
    }

    private var textBinding: Binding<String> {
        Binding(get: { model.draft.text }, set: { model.setText($0) })
    }

    private var input: some View {
        ScrollView(.vertical) {
            TextField("", text: textBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(NotchChatProvisional.takeoverInputForegroundOpacity))
                .tint(.white)
                .focused($fieldFocused)
                .onSubmit { model.send() }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    (NSApp?.keyWindow?.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                    return .handled
                }
                .onExitCommand { model.escape() }
                .overlay(alignment: .topLeading) {
                    if model.draft.text.isEmpty {
                        Text(model.placeholder)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.45))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                }
        }
        .scrollIndicators(.automatic)
        .defaultScrollAnchor(model.lines > 1 ? .bottom : .center)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: inputWidth, height: NotchTextComposerMetrics.inputHeight(lines: model.lines, lineHeight: lineHeight), alignment: .leading)
    }

    private var attachButton: some View {
        Button {
            model.addAttachments(NotchAttachFilePicker.pick(setSuspended: model.setComposerSuspendedDuringPicker))
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(model.draft.isFull ? 0.3 : 0.65))
                .frame(width: NotchTextComposerMetrics.actionButton, height: NotchTextComposerMetrics.actionButton)
        }
        .buttonStyle(NotchTextInputIconButtonStyle())
        .disabled(model.draft.isFull)
        .help(NotchTextComposerMetrics.attachHelp(isFull: model.draft.isFull))
    }

    private var sendButton: some View {
        let sendable = model.draft.canSend
        return Button { model.send() } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(sendable ? Color.black : Color.white.opacity(NotchChatProvisional.takeoverSendDisabledGlyphOpacity))
                .frame(width: NotchTextComposerMetrics.actionButton, height: NotchTextComposerMetrics.actionButton)
                .background(Circle().fill(Color.white.opacity(sendable ? NotchChatProvisional.sendEnabledFillOpacity : NotchChatProvisional.sendDisabledFillOpacity)))
        }
        .buttonStyle(NotchTextInputIconButtonStyle())
        .disabled(!sendable)
        .help("Send")
        .animation(.easeOut(duration: 0.16), value: sendable)
    }

    private var capNotice: some View {
        HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9, weight: .bold))
            Text("Up to \(NotchTextComposerMetrics.maxAttachmentCount) files").font(.system(size: 10.5, weight: .semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.black.opacity(0.75)))
        .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
        .padding(.top, 5)
        .allowsHitTesting(false)
    }

    private var dropOverlay: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.badge.plus").font(.system(size: 16, weight: .semibold))
            Text("Drop to attach").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(Color.white.opacity(0.92))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
