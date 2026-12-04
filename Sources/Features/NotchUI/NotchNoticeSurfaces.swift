import AppKit
import HelpiiDesign
import CursorLayers
import NotchCore
import SwiftUI

/// The shared expanded notice row.
struct NotchNoticeTemplate<Action: View, Tile: View>: View {
    var top: CGFloat
    var smallLine: Text
    var largeLine: String
    var accessibility: String
    @ViewBuilder var tile: () -> Tile
    @ViewBuilder var action: () -> Action

    var body: some View {
        HStack(spacing: 11) {
            tile()
            VStack(alignment: .leading, spacing: 3) {
                smallLine
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Tokens.Colors.textSecondary)
                    .lineLimit(1)
                Text(largeLine)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Tokens.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibility)
            Spacer(minLength: 10)
            action()
        }
        .padding(.horizontal, 10)
        .padding(.top, NotchNotices.templateTopPadding(top: top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 34 pt tile: white 0.94, radius 8, stroke black 0.08 at 0.5, shadow black 0.24, radius 8, y 4.
struct NotchNoticeTile: View {
    var glyph: String
    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.white.opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.24), radius: 8, x: 0, y: 4)
            .overlay(Image(systemName: glyph).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: "#2563eb")))
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
    }
}

/// Gel action, height 30, `Text` 12 semibold, `fixedSize`, `layoutPriority(2)`.
struct NotchNoticeAction: View {
    var title: String
    var help: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).fixedSize()
        }
        .buttonStyle(NotchGelActionButtonStyle(appearance: .secondaryWhite, height: 30))
        .help(help)
        .layoutPriority(2)
    }
}

/// Track, ring and xmark disc. The ring's running animation is set by its caller.
struct NotchCloseRingLabel: View {
    var progress: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 1.8).frame(width: 24, height: 24)
            Circle().trim(from: 0, to: progress)
                .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 24, height: 24)
            NotchXmarkDisc()
        }
        .contentShape(Circle())
    }
}

struct NotchXmarkDisc: View {
    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(Tokens.Colors.textSecondary)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Color.white.opacity(0.1)))
    }
}

/// The fixed-length ring of clipboard, dictionary and microphone: `progress = 1`, then next hop `linear(N)` to 0.
struct NotchCountdownCloseButton<Value: Equatable>: View {
    var seconds: Double
    var noticeValue: Value
    var top: CGFloat
    var isClipboard = false
    var action: () -> Void
    @ViewState private var progress: CGFloat = 1

    var body: some View {
        Button(action: action) { NotchCloseRingLabel(progress: progress) }
            .buttonStyle(.plain)
            .helpiiSettingsHover(cornerRadius: 999, role: .icon)
            .help("Dismiss")
            .padding(.trailing, 10)
            .padding(.top, NotchNoticePlacement.closeTopPadding(top: top, isClipboard: isClipboard))
            .onAppear(perform: restart)
            .onChange(of: noticeValue) { restart() }
    }

    private func restart() {
        progress = 1
        DispatchQueue.main.async { withAnimation(.linear(duration: seconds)) { progress = 0 } }
    }
}

enum NotchNoticePlacement {
    /// The clipboard's 8 stands in.
    static let unreadNoNotchCloseTopPadding: CGFloat = 8

    static func closeTopPadding(top: CGFloat, isClipboard: Bool) -> CGFloat {
        NotchNotices.closeTopPadding(top: top, isClipboard: isClipboard) ?? unreadNoNotchCloseTopPadding
    }

    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top))
    }

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : HelpiiDesign.NotchAnimation.standard
    }
}

public struct NotchDictionaryLearnedSurface: View {
    public var word: String
    public var top: CGFloat
    public var actions: NotchSurfaceActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(word: String, top: CGFloat, actions: NotchSurfaceActions) {
        self.word = word
        self.top = top
        self.actions = actions
    }

    public var body: some View {
        let content = NotchNoticeContent.dictionaryLearned(word: word)
        NotchNoticeTemplate(top: top, smallLine: Text(content.smallLine), largeLine: content.largeLine, accessibility: content.accessibilityLabel) {
            NotchNoticeTile(glyph: content.glyph)
        } action: {
            NotchNoticeAction(title: content.actionTitle ?? "", help: content.actionHelp ?? "", action: actions.removeLearnedWord)
        }
        .overlay(alignment: .topTrailing) {
            NotchCountdownCloseButton(seconds: NotchNotices.dictionaryLifetime, noticeValue: word, top: top, action: actions.dismissLearnedWord)
        }
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(NotchNoticePlacement.animation(reduceMotion: reduceMotion), value: word)
    }
}

public struct NotchMicrophoneTroubleSurface: View {
    public var notice: MicrophoneTroubleNotice
    public var top: CGFloat
    public var actions: NotchSurfaceActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(notice: MicrophoneTroubleNotice, top: CGFloat, actions: NotchSurfaceActions) {
        self.notice = notice
        self.top = top
        self.actions = actions
    }

    public var body: some View {
        let content = NotchNoticeContent.microphoneTrouble(notice)
        NotchNoticeTemplate(top: top, smallLine: Text(content.smallLine), largeLine: content.largeLine, accessibility: content.accessibilityLabel) {
            NotchNoticeTile(glyph: content.glyph)
        } action: {
            if let title = content.actionTitle {
                NotchNoticeAction(title: title, help: content.actionHelp ?? "", action: actions.openMicrophoneSettings)
            }
        }
        .overlay(alignment: .topTrailing) {
            NotchCountdownCloseButton(seconds: NotchNotices.microphoneLifetime, noticeValue: notice, top: top, action: actions.dismissMicrophoneNotice)
        }
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(NotchNoticePlacement.animation(reduceMotion: reduceMotion), value: notice)
    }
}

/// Centered, not the template.
public struct NotchDictationClipboardSurface: View {
    public var title: String
    public var subtitle: String
    public var top: CGFloat
    public var actions: NotchSurfaceActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(title: String, subtitle: String, top: CGFloat, actions: NotchSurfaceActions) {
        self.title = title
        self.subtitle = subtitle
        self.top = top
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .center, spacing: 3) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.Colors.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.Colors.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(subtitle)")
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 34)
        .padding(.top, NotchNotices.templateTopPadding(top: top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            NotchCountdownCloseButton(seconds: NotchNotices.clipboardLifetime, noticeValue: title, top: top, isClipboard: true, action: actions.dismissClipboardNotice)
        }
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(NotchNoticePlacement.animation(reduceMotion: reduceMotion), value: title)
    }
}

/// Template plus join. Close has no ring.
public struct NotchMeetingCountdownSurface: View {
    public var title: String
    public var startsAt: Date
    public var hasJoinAction: Bool
    public var top: CGFloat
    @ObservedObject private var notices: NotchNoticeModel
    public var actions: NotchSurfaceActions

    public init(title: String, startsAt: Date, hasJoinAction: Bool, top: CGFloat, notices: NotchNoticeModel, actions: NotchSurfaceActions) {
        self.title = title
        self.startsAt = startsAt
        self.hasJoinAction = hasJoinAction
        self.top = top
        self.notices = notices
        self.actions = actions
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            NotchNoticeTemplate(
                top: top,
                smallLine: Text(NotchNotices.meetingStatus(startsAt: startsAt, now: context.date)).monospacedDigit(),
                largeLine: title,
                accessibility: "Meeting starting soon: \(title)"
            ) {
                NotchMeetingTile()
            } action: {
                if hasJoinAction {
                    NotchMeetingJoinButton(
                        title: (notices.meetingActionKind ?? .open).title, action: actions.joinMeeting
                    ) {
                        NotchMeetingButtonIcon(kind: notices.meetingActionKind, urlString: notices.meetingURLString)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: actions.dismissMeeting) { NotchXmarkDisc() }
                .buttonStyle(.plain)
                .help("Dismiss")
                .padding(.trailing, 10)
                .padding(.top, NotchNoticePlacement.closeTopPadding(top: top, isClipboard: false))
        }
    }
}

public struct NotchHandoffSurface: View {
    public var event: NotchLiveEvent

    public init(event: NotchLiveEvent) { self.event = event }

    public var body: some View {
        if let copy = NotchNotices.handoffCopy(for: event) {
            let isSent: Bool = { if case .handoffSent = event { true } else { false } }()
            HStack(spacing: 8) {
                Image(systemName: copy.fallbackGlyph)
                    .font(.system(size: 11, weight: .medium))
                    // The queued token was not identified, secondary text stands in.
                    .foregroundStyle(isSent ? Color(hex: "#93c5fd") : Tokens.Colors.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(copy.title).font(.system(size: 11, weight: .medium)).foregroundStyle(Tokens.Colors.textPrimary)
                    Text(copy.subtitle).font(.system(size: 10)).foregroundStyle(Tokens.Colors.textSecondary)
                }
                .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// `NotchMutedSpeakerVoiceReplySurface`: a centred stack (spacing 8) of the title and subtitle and, when there is an
/// action, `MutedSpeakerRestoreSoundButton` 6 below it. Padding 34 at the sides and `max(0, top + 10 - 6)` on top. Top
/// right: the dismiss button with the countdown ring, 10 from the edge and `top > 1 ? 2 : 8` from the top. The ring
/// stops while the pointer is over the notch.
public struct NotchMutedSpeakerVoiceReplySurface: View {
    public var title: String
    public var subtitle: String
    public var actionTitle: String
    public var top: CGFloat
    @ObservedObject private var notices: NotchNoticeModel
    public var restore: () -> Void
    public var dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String, subtitle: String, actionTitle: String, top: CGFloat, notices: NotchNoticeModel,
        restore: @escaping () -> Void, dismiss: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.top = top
        self.notices = notices
        self.restore = restore
        self.dismiss = dismiss
    }

    private var progress: CGFloat {
        guard let remaining = notices.mutedReplyRemainingSeconds else { return 1 }
        return remaining / NotchMutedReplyCountdown.lifetime
    }

    public var body: some View {
        VStack(alignment: .center, spacing: 8) {
            VStack(alignment: .center, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.Colors.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.Colors.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title). \(subtitle)")
            if !actionTitle.isEmpty {
                NotchMutedSpeakerRestoreSoundButton(title: actionTitle, action: restore)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 34)
        .padding(.top, NotchNotices.templateTopPadding(top: top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) { NotchCloseRingLabel(progress: progress) }
                .buttonStyle(.plain)
                .helpiiSettingsHover(cornerRadius: 999, role: .icon)
                .help("Dismiss")
                .padding(.trailing, 10)
                .padding(.top, NotchNotices.closeTopPadding(top: top, isClipboard: true) ?? 8)  // same 2 / 8 as the clipboard notice
                .animation(.linear(duration: NotchMutedReplyCountdown.step), value: progress)
        }
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(NotchNoticePlacement.animation(reduceMotion: reduceMotion), value: "\(title)|\(subtitle)|\(actionTitle)")
    }
}

/// `MutedSpeakerRestoreSoundButton { title, action }`: `speaker.wave.2.fill` 11.5 bold (hidden from VoiceOver) and the
/// title 12 semibold on one line, spacing 6, in the blue gel style 32 high with 16 at the sides.
struct NotchMutedSpeakerRestoreSoundButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 11.5, weight: .bold)).accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 32, horizontalPadding: 16))
        .help("Turn your sound back on")
    }
}

/// `NotchDocumentAccessSurface`: the notice row (`HStack(.center, 11)`, 10 at the sides, `max(0, top + 4)` on top,
/// top-leading in the whole space) of a 34 tile with `folder.badge.questionmark` 14 semibold in the accent, the title
/// 10.5 medium secondary over the subtitle 12.5 semibold primary, `Spacer(minLength: 10)`, then `Don't show again` and
/// `Give permission`, each fixed width at priority 2. The dismiss sits in the top-right corner 10 from the right and 2
/// from the top when the screen has a notch; without one it ends the row.
public struct NotchDocumentAccessSurface: View {
    public var title: String
    public var subtitle: String
    public var showsDontShowAgain: Bool
    public var top: CGFloat
    public var givePermission: () -> Void
    public var dontShowAgain: () -> Void
    public var dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String, subtitle: String, showsDontShowAgain: Bool, top: CGFloat,
        givePermission: @escaping () -> Void, dontShowAgain: @escaping () -> Void, dismiss: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.showsDontShowAgain = showsDontShowAgain
        self.top = top
        self.givePermission = givePermission
        self.dontShowAgain = dontShowAgain
        self.dismiss = dismiss
    }

    /// The dismiss moves to the corner on a screen with a notch.
    private var hasNotch: Bool { top > 1 }

    public var body: some View {
        HStack(alignment: .center, spacing: 11) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.24), radius: 8, x: 0, y: 4)
                .overlay(Image(systemName: "folder.badge.questionmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(hex: "#2563eb")))
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Tokens.Colors.textSecondary).lineLimit(1)
                Text(subtitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.Colors.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title). \(subtitle)")
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(0)
            Spacer(minLength: 10)
            if showsDontShowAgain {
                Button(action: dontShowAgain) { Text("Don't show again").font(.system(size: 12, weight: .semibold)).lineLimit(1) }
                    .buttonStyle(NotchGelActionButtonStyle(appearance: .secondaryWhite, height: 30))
                    .help("Don't remind me again")
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
            }
            Button(action: givePermission) { Text("Give permission").font(.system(size: 12, weight: .semibold)).lineLimit(1) }
                .buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 30))
                .help("Allow folder access in System Settings")
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
            if !hasNotch {
                dismissButton.layoutPriority(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, NotchNotices.templateTopPadding(top: top))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if hasNotch {
                dismissButton.padding(.trailing, 10).padding(.top, 2)
            }
        }
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(NotchNoticePlacement.animation(reduceMotion: reduceMotion), value: "\(subtitle)|\(showsDontShowAgain)")
    }

    /// Xmark 8.5 bold in the secondary ink on a 24 white-0.1 disc with a white-0.14 hairline; plain, help `Dismiss for
    /// now`.
    private var dismissButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Tokens.Colors.textSecondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .helpiiSettingsHover(cornerRadius: 999, role: .icon)
        .help("Dismiss for now")
    }
}

/// `calendar` 16 semibold in the accent, on the notice tile.
struct NotchMeetingTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.white.opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.24), radius: 8, x: 0, y: 4)
            .overlay {
                Image(systemName: "calendar").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color(hex: "#2563eb"))
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
    }
}

/// `MeetingJoinButton { title, action, icon }`: the icon (hidden from VoiceOver) and the title 12 semibold on one line,
/// spacing 6, in the blue gel 34 high, 16 at the sides, at least 94 wide; help is the title.
struct NotchMeetingJoinButton<Icon: View>: View {
    var title: String
    var action: () -> Void
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon().accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
        }
        .buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 34, horizontalPadding: 16, minimumWidth: 94))
        .help(title)
        .layoutPriority(2)
    }
}

/// For directions the red map pin; else the meeting site's own icon at 16, with `video.fill` until it arrives;
/// otherwise `video.fill` 11.5 bold.
struct NotchMeetingButtonIcon: View {
    var kind: NotchMeetingActionKind?
    var urlString: String?

    private var videoGlyph: some View { Image(systemName: "video.fill").font(.system(size: 11.5, weight: .bold)) }

    var body: some View {
        if kind == .directions {
            // No meeting link and a place, the red pin (`MapMarkerGlyph`). Checked before the site icon.
            NotchMapMarkerGlyph()
        } else if let urlString, HelpiiSiteIconStore.host(ofURLString: urlString) != nil {
            HomeSpaceLinkFavicon(urlString: urlString, size: 16) { videoGlyph }
        } else {
            videoGlyph
        }
    }
}

/// The logo pair of the skill and Spotify cards: this app's icon on the left nudged 10 left, the app the person was
/// using on the right nudged 10 right. Each sits on a 34 tile: white 0.94, radius 8, black 0.08 hairline, black 0.24
/// shadow at y 4. Hidden from VoiceOver.
struct NotchSuggestionLogoPair: View {
    var appIcon: NSImage?
    var sourceIcon: NSImage?
    /// The right tile without an icon: `questionmark.app` 16 semibold secondary; the Spotify tip's is `music.note` 16 bold green.
    var fallback: AnyView = AnyView(Image(systemName: "questionmark.app").font(.system(size: 16, weight: .semibold)).foregroundStyle(Tokens.Colors.textSecondary))

    private func tile(_ content: some View) -> some View {
        ZStack { Color.clear; content }
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.24), radius: 8, x: 0, y: 4)
    }

    var body: some View {
        ZStack {
            tile(Group {
                if let appIcon { Image(nsImage: appIcon).resizable().scaledToFit() }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .offset(x: -10, y: 0)
            tile(Group {
                if let sourceIcon {
                    Image(nsImage: sourceIcon).resizable().scaledToFit()
                } else {
                    fallback
                }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .offset(x: 10, y: 0)
        }
        .accessibilityHidden(true)
    }
}

/// `NotchSidecarLearningSuggestionSurface`: the row with 16 at the sides, 4 on top and 6 lower, leading in the whole
/// width, read as "I can help with <App>. I have a skill for <App>."; `easeOut(0.1)` under reduce motion. The row: the
/// logo pair, "I can help with <App>" 12.5 semibold primary on one line over the skill sentence 10.5 medium
/// secondary in up to two lines scaling to 0.85, `Spacer(minLength: 10)`, and Activate skill. No close button.
public struct NotchSidecarLearningSuggestionSurface: View {
    public var displayName: String
    public var appIcon: NSImage?
    public var skillAppIcon: NSImage?
    public var activate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(displayName: String, appIcon: NSImage?, skillAppIcon: NSImage?, activate: @escaping () -> Void) {
        self.displayName = displayName
        self.appIcon = appIcon
        self.skillAppIcon = skillAppIcon
        self.activate = activate
    }

    private var detail: String { "I have a skill for \(displayName)." }

    public var body: some View {
        HStack(spacing: 20) {
            NotchSuggestionLogoPair(appIcon: appIcon, sourceIcon: skillAppIcon)
                .frame(width: 58, height: 38)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 3) {
                Text("I can help with \(displayName)").font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Tokens.Colors.textPrimary).lineLimit(1)
                Text(detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Tokens.Colors.textSecondary)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 10)
            Button(action: activate) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
                    Text("Activate skill").font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }
            .buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 28, horizontalPadding: 12, minimumWidth: 86))
            .help("Activate skill")
            .layoutPriority(2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .offset(x: 0, y: 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("I can help with \(displayName). \(detail)")
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(reduceMotion ? .easeOut(duration: 0.1) : NotchNoticePlacement.animation(reduceMotion: false), value: displayName)
    }
}

/// `NotchSpotifyVoiceTipSurface`: the row, 16 at the sides, 4 on top, 6 lower, leading in the whole width, read as
/// "title. subtitle", `easeOut(0.1)` under reduce motion. Row: the pair 58 by 38 at priority 1; "I can play songs on
/// Spotify" 12.5 semibold primary over the "Try …" line 10.5 medium secondary, one line each, scaling to 0.85;
/// `Spacer(minLength: 10)`; Got it.
public struct NotchSpotifyVoiceTipSurface: View {
    public static let title = "I can play songs on Spotify"
    public static let subtitle = "Try \"Play Good Morning by Kanye West\""
    public var appIcon: NSImage?
    public var spotifyIcon: NSImage?
    public var dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(appIcon: NSImage?, spotifyIcon: NSImage?, dismiss: @escaping () -> Void) {
        self.appIcon = appIcon
        self.spotifyIcon = spotifyIcon
        self.dismiss = dismiss
    }

    public var body: some View {
        HStack(spacing: 20) {
            NotchSuggestionLogoPair(
                appIcon: appIcon, sourceIcon: spotifyIcon,
                fallback: AnyView(Image(systemName: "music.note").font(.system(size: 16, weight: .bold)).foregroundStyle(Color(red: 0.11, green: 0.73, blue: 0.33))))
                .frame(width: 58, height: 38)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.Colors.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(Self.subtitle).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Tokens.Colors.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 10)
            Button(action: dismiss) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
                    Text("Got it").font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }
            .buttonStyle(NotchGelActionButtonStyle(appearance: .primaryBlue, height: 28, horizontalPadding: 12, minimumWidth: 86))
            .help("Got it")
            .layoutPriority(2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .offset(x: 0, y: 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Self.title). \(Self.subtitle)")
        .transition(NotchNoticePlacement.transition(reduceMotion: reduceMotion))
        .animation(reduceMotion ? .easeOut(duration: 0.1) : NotchNoticePlacement.animation(reduceMotion: false), value: true)
    }
}


/// `MapMarkerShape.path(in:)`: a pin. From the tip at the bottom centre, an arc of radius half the width around a
/// centre that radius below the top, from 120° to 60° counterclockwise in SwiftUI's terms (over the top), then closed.
struct NotchMapMarkerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.minY + radius), radius: radius, startAngle: .degrees(120), endAngle: .degrees(60), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// `MapMarkerGlyph`: the pin in red (0.92, 0.26, 0.21) with a white dot of 4.5, 2 above centre, 12 × 16.
struct NotchMapMarkerGlyph: View {
    var body: some View {
        ZStack {
            NotchMapMarkerShape().fill(Color(red: 0.92, green: 0.26, blue: 0.21))
            Circle().fill(Color.white).frame(width: 4.5, height: 4.5).offset(y: -2)
        }
        .frame(width: 12, height: 16)
        .accessibilityHidden(true)
    }
}
