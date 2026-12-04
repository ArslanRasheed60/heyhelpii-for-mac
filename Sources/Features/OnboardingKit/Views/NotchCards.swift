import AppKit
import HelpiiDesign
import SwiftUI

/// The onboarding cards shown inside the notch, on its black background. The notch shell (NotchUI) owns the
/// 440 × min(202, screenH − 80) container and gives a card what is left under its own row of buttons.
public struct NotchOnboardingCardSurface: View {
    public var block: NotchOnboardingBlock
    public var permissionCard: PermissionPanelCardState?
    public var permissionIntroButtonTitle: String
    public var actions: Actions

    public struct Actions {
        public var connect: () -> Void
        public var acknowledgePermissionIntro: () -> Void
        public var primaryPermission: (PermissionKind) -> Void
        public var meet: () -> Void
        public init(connect: @escaping () -> Void = {}, acknowledgePermissionIntro: @escaping () -> Void = {}, primaryPermission: @escaping (PermissionKind) -> Void = { _ in }, meet: @escaping () -> Void = {}) {
            self.connect = connect
            self.acknowledgePermissionIntro = acknowledgePermissionIntro
            self.primaryPermission = primaryPermission
            self.meet = meet
        }
    }

    public init(block: NotchOnboardingBlock, permissionCard: PermissionPanelCardState? = nil, permissionIntroButtonTitle: String = "Let's start", actions: Actions = Actions()) {
        self.block = block
        self.permissionCard = permissionCard
        self.permissionIntroButtonTitle = permissionIntroButtonTitle
        self.actions = actions
    }

    public var body: some View {
        switch block {
        case .signedOut:
            NotchCardLayout(title: "Connect a model to get started") {
                OnboardingNotchButton(IntroCopy.addKeyTitle, action: actions.connect)
            }
        case .permissionIntro:
            NotchCardLayout(title: "HeyHelpii lives in your notch", message: "A few permissions first.") {
                OnboardingNotchButton(permissionIntroButtonTitle, action: actions.acknowledgePermissionIntro)
            }
        case .permission:
            if let card = permissionCard { PermissionActiveCard(card: card, primary: actions.primaryPermission) }
        case .meetHelpii:
            NotchCardLayout(title: "All set", message: "Turn your sound on.") {
                OnboardingNotchButton("Meet HeyHelpii", action: actions.meet)
            }
        case .ready:
            EmptyView()
        }
    }
}

/// Type, colours and spacing of the cards in the notch.
enum NotchCardStyle {
    static let titleFont = Font.system(size: 14, weight: .semibold)
    static let titleColor = Color.white
    static let messageFont = Font.system(size: 12)
    static let messageColor = Color.white.opacity(0.7)
    static let labelFont = Font.system(size: 11, weight: .semibold)
    static let labelColor = Color.white.opacity(0.6)
    /// Between the step label, the words and the row with the button.
    static let spacing: CGFloat = 8
    /// Between the title and the line under it.
    static let textSpacing: CGFloat = 4
    static let horizontalPadding: CGFloat = 18
    /// A system green that reads on black.
    static let green = TourPalette.hex(0x34C759)
}

/// One card of the notch: an optional small label, then a title and a line under it on the left, then the card's one
/// action at the bottom right.
struct NotchCardLayout<Lead: View, Action: View>: View {
    var title: String
    var message: String?
    var lead: Lead
    var action: Action

    init(title: String, message: String? = nil, @ViewBuilder lead: () -> Lead, @ViewBuilder action: () -> Action) {
        self.title = title
        self.message = message
        self.lead = lead()
        self.action = action()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchCardStyle.spacing) {
            lead
            VStack(alignment: .leading, spacing: NotchCardStyle.textSpacing) {
                Text(title).font(NotchCardStyle.titleFont).foregroundStyle(NotchCardStyle.titleColor)
                if let message {
                    Text(message).font(NotchCardStyle.messageFont).foregroundStyle(NotchCardStyle.messageColor)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                action
            }
        }
        .padding(.horizontal, NotchCardStyle.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension NotchCardLayout where Lead == EmptyView {
    init(title: String, message: String? = nil, @ViewBuilder action: () -> Action) {
        self.init(title: title, message: message, lead: { EmptyView() }, action: action)
    }
}

struct PermissionActiveCard: View {
    var card: PermissionPanelCardState
    var primary: (PermissionKind) -> Void

    var body: some View {
        NotchCardLayout(title: card.title, message: card.explanation) {
            PermissionStepProgressStrip(active: card.progressIndex, total: card.totalSteps)
        } action: {
            if card.showsSuccessTreatment {
                PermissionSuccessBadge(text: "Granted")
            } else {
                OnboardingNotchButton(
                    card.primaryActionTitle,
                    systemImage: card.status == .denied && card.kind == .screenContent ? "arrow.clockwise" : nil
                ) { primary(card.kind) }
                .disabled(!card.isPrimaryActionEnabled)
            }
        }
    }
}

/// Where the person is in the permission steps: "Step 2 of 4", then one short segment for each step.
public struct PermissionStepProgressStrip: View {
    public var active: Int
    public var total: Int
    public init(active: Int, total: Int) {
        self.active = active
        self.total = total
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text("Step \(active) of \(total)")
                .font(NotchCardStyle.labelFont)
                .foregroundStyle(NotchCardStyle.labelColor)
                .fixedSize()
            PermissionStepBar(active: active, total: total)
        }
        .animation(.easeOut(duration: 0.22), value: active)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(active) of \(total)")
    }
}

/// The segments of the strip: white for the steps up to the active one, dim for the rest.
struct PermissionStepBar: View {
    static let segmentSize = CGSize(width: 20, height: 3)
    static let spacing: CGFloat = 3

    var active: Int
    var total: Int

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(1...max(1, total), id: \.self) { index in
                RoundedRectangle(cornerRadius: Self.segmentSize.height / 2, style: .continuous)
                    .fill(.white)
                    .opacity(index <= active ? 1 : 0.25)
                    .frame(width: Self.segmentSize.width, height: Self.segmentSize.height)
            }
        }
    }
}

/// Stands where the card's button was once its permission is granted, at the button's size, so the card keeps its shape.
struct PermissionSuccessBadge: View {
    var text: String
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityHidden(true)
            Text(text).font(.system(size: 12.5, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(shape.fill(NotchCardStyle.green.opacity(0.24)))
        .overlay(shape.strokeBorder(NotchCardStyle.green.opacity(0.65), lineWidth: 1))
    }
}

/// The notch's offer to start the tour, and its reminder that a tour is waiting to be picked up.
public struct NotchTutorialInviteSurface: View {
    public enum Mode: Sendable { case invite, resume }
    public var mode: Mode
    public var showsContinueCTA: Bool
    public var action: () -> Void

    public init(mode: Mode, showsContinueCTA: Bool = true, action: @escaping () -> Void) {
        self.mode = mode
        self.showsContinueCTA = showsContinueCTA
        self.action = action
    }

    /// The notch's size while this shows. `top` is the screen's top inset; under it come 10 points, the content
    /// (108 with a button, 44 without) and 16 more.
    public static func size(mode: Mode, showsContinue: Bool, closedWidth: CGFloat, top: CGFloat) -> CGSize {
        let content: CGFloat = mode == .invite || showsContinue ? 108 : 44
        return CGSize(width: max(480, closedWidth + 240), height: top + 10 + content + 16)
    }

    public var title: String { mode == .invite ? "Take a quick tour" : "Tour in progress" }
    /// The invite has a title only.
    public var subtitle: String? { mode == .invite ? nil : "Pick up where you left off." }
    public var buttonTitle: String { mode == .invite ? "Show me" : "Continue" }
    private var showsButton: Bool { mode == .invite || showsContinueCTA }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: NotchCardStyle.textSpacing) {
                Text(title).font(NotchCardStyle.titleFont).foregroundStyle(NotchCardStyle.titleColor)
                if let subtitle {
                    Text(subtitle).font(NotchCardStyle.messageFont).foregroundStyle(NotchCardStyle.messageColor)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize()
            if showsButton {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    OnboardingNotchButton(buttonTitle, systemImage: mode == .invite ? "play.fill" : nil, action: action)
                        .help(mode == .invite ? "Start the quick tour" : "")
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

public struct PermissionGuideStripView: View {
    public var kind: PermissionKind
    public var appName: String
    public var appIcon: NSImage
    public var appURL: URL
    public var onDragStarted: () -> Void
    public var onDragCompleted: () -> Void
    @ViewState private var pulse = false
    @ViewState private var hovered = false

    public init(kind: PermissionKind, appName: String = "HeyHelpii", appIcon: NSImage, appURL: URL, onDragStarted: @escaping () -> Void = {}, onDragCompleted: @escaping () -> Void = {}) {
        self.kind = kind
        self.appName = appName
        self.appIcon = appIcon
        self.appURL = appURL
        self.onDragStarted = onDragStarted
        self.onDragCompleted = onDragCompleted
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(pulse ? 0.22 : 0.12)))
                    .animation(.easeInOut(duration: 1.1).repeatForever(), value: pulse)
                Text(kind.coachLine).font(.system(size: 12.5))
            }
            ZStack {
                HStack(spacing: 8) {
                    Image(nsImage: appIcon).resizable().frame(width: 24, height: 24).clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(appName).font(.system(size: 13))
                    Spacer()
                }
                .padding(.horizontal, 11)
                PermissionGuideDragSource(appURL: appURL, icon: appIcon, onStarted: onDragStarted, onCompleted: onDragCompleted)
            }
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(hovered ? 0.16 : 0.1)))
            .animation(.easeOut(duration: 0.16), value: hovered)
            .onHover { hovered = $0 }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.75)))
        .foregroundStyle(.white)
        .onAppear { pulse = true }
    }
}

/// File drag of the app bundle.
struct PermissionGuideDragSource: NSViewRepresentable {
    var appURL: URL
    var icon: NSImage
    var onStarted: () -> Void
    var onCompleted: () -> Void

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        update(view)
        return view
    }

    func updateNSView(_ view: DragView, context: Context) { update(view) }

    private func update(_ view: DragView) {
        view.appURL = appURL
        view.icon = icon
        view.onStarted = onStarted
        view.onCompleted = onCompleted
    }

    final class DragView: NSView, NSDraggingSource {
        var appURL: URL?
        var icon: NSImage?
        var onStarted: () -> Void = {}
        var onCompleted: () -> Void = {}

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

        override func mouseDragged(with event: NSEvent) {
            guard let appURL else { return }
            let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
            let size = CGSize(width: 24, height: 24)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(CGRect(origin: CGPoint(x: point.x - 12, y: point.y - 12), size: size), contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
            onStarted()
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if operation != [] { onCompleted() }
        }
    }
}
