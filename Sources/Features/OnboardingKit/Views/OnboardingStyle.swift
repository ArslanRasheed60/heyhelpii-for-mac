import AppKit
import HelpiiDesign
import SwiftUI

/// The look shared by the first-run screens: a side rail of steps on the left, a left-aligned page on the right, and
/// flat controls in the person's own colour.
enum OnboardingStyle {
    static let railWidth: CGFloat = 150
    static let pagePadding: CGFloat = 24
    static let panelCornerRadius: CGFloat = 14
    static let controlCornerRadius: CGFloat = 9
    static let controlHeight: CGFloat = 34

    static let railFill = Color.black.opacity(0.26)
    static let hairline = Color.white.opacity(0.09)
    static let fieldFill = Color.white.opacity(0.06)
    static let fieldStroke = Color.white.opacity(0.16)
    static let stageFill = Color.white.opacity(0.035)
    static let primaryText = TourPalette.primaryText
    static let secondaryText = TourPalette.secondaryText

    static let titleFont = Font.system(size: 21, weight: .bold, design: .rounded)
    static let bodyFont = Font.system(size: 13)
    static let eyebrowFont = Font.system(size: 11, weight: .semibold)
    static let labelFont = Font.system(size: 11.5, weight: .medium)

    /// How bright a colour is, 0 (black) to 1 (white), by the usual weighting of its red, green and blue.
    static func brightness(of color: Color) -> Double {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return 0 }
        return 0.2126 * Double(rgb.redComponent) + 0.7152 * Double(rgb.greenComponent) + 0.0722 * Double(rgb.blueComponent)
    }

    /// Black on a bright colour, white on a dark one, so a label on the person's colour always reads.
    static func ink(on color: Color) -> Color {
        brightness(of: color) > 0.62 ? Color.black.opacity(0.86) : .white
    }
}

/// One row of the side rail.
struct OnboardingRailItem: Identifiable, Equatable {
    enum Progress: Equatable { case done, current, upcoming }

    var id: Int
    var title: String
    var progress: Progress
    /// False for a step that cannot be jumped to.
    var isReachable: Bool

    init(id: Int, title: String, progress: Progress, isReachable: Bool = false) {
        self.id = id
        self.title = title
        self.progress = progress
        self.isReachable = isReachable
    }

    /// Rows for an ordered list of steps with one of them current: the ones before it are done.
    static func rows(titles: [String], currentIndex: Int, reachable: (Int) -> Bool = { _ in false }) -> [OnboardingRailItem] {
        titles.enumerated().map { index, title in
            OnboardingRailItem(
                id: index, title: title,
                progress: index < currentIndex ? .done : (index == currentIndex ? .current : .upcoming),
                isReachable: reachable(index))
        }
    }
}

/// The step list down the left of an onboarding window. `footer` sits at its bottom (the tour's "Skip tour").
struct OnboardingRail<Footer: View>: View {
    var items: [OnboardingRailItem]
    var accent: Color
    var onSelect: (OnboardingRailItem) -> Void
    @ViewBuilder var footer: Footer

    init(items: [OnboardingRailItem], accent: Color, onSelect: @escaping (OnboardingRailItem) -> Void = { _ in }, @ViewBuilder footer: () -> Footer) {
        self.items = items
        self.accent = accent
        self.onSelect = onSelect
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                OnboardingLogoTile(side: 18)
                Text("HeyHelpii").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(OnboardingStyle.primaryText)
            }
            .padding(.leading, 8)
            .padding(.bottom, 16)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in row(item) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Step \((items.firstIndex { $0.progress == .current } ?? 0) + 1) of \(items.count)")
            Spacer(minLength: 12)
            footer
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 18)
        .frame(width: OnboardingStyle.railWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(OnboardingStyle.railFill)
        .overlay(alignment: .trailing) { Rectangle().fill(OnboardingStyle.hairline).frame(width: 1) }
    }

    private func row(_ item: OnboardingRailItem) -> some View {
        Button { onSelect(item) } label: {
            HStack(spacing: 8) {
                glyph(item.progress).frame(width: 14, height: 14)
                Text(item.title)
                    .font(.system(size: 12.5, weight: item.progress == .current ? .semibold : .medium))
                    .foregroundStyle(item.progress == .upcoming ? OnboardingStyle.secondaryText : OnboardingStyle.primaryText.opacity(item.progress == .done ? 0.78 : 1))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(item.progress == .current ? 0.08 : 0)))
            .contentShape(Rectangle())
            .animation(.spring(response: 0.32, dampingFraction: 0.85), value: item.progress)
        }
        .buttonStyle(.plain)
        .disabled(!item.isReachable)
        .accessibilityLabel(Self.spokenLabel(item))
    }

    static func spokenLabel(_ item: OnboardingRailItem) -> String {
        switch item.progress {
        case .done: return "\(item.title), done"
        case .current: return "\(item.title), current step"
        case .upcoming: return item.isReachable ? item.title : "\(item.title), not reached yet"
        }
    }

    @ViewBuilder private func glyph(_ progress: OnboardingRailItem.Progress) -> some View {
        switch progress {
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(accent)
        case .current:
            ZStack {
                Circle().strokeBorder(accent, lineWidth: 1.5)
                Circle().fill(accent).frame(width: 6, height: 6)
            }
        case .upcoming:
            Circle().strokeBorder(OnboardingStyle.secondaryText.opacity(0.55), lineWidth: 1)
        }
    }
}

extension OnboardingRail where Footer == EmptyView {
    init(items: [OnboardingRailItem], accent: Color, onSelect: @escaping (OnboardingRailItem) -> Void = { _ in }) {
        self.init(items: items, accent: accent, onSelect: onSelect) { EmptyView() }
    }
}

/// The window: rail, then the page, on the app's panel background, clipped to the panel's corners.
struct OnboardingShell<Rail: View, Page: View>: View {
    var usesTransparentPanes: Bool
    @ViewBuilder var rail: Rail
    @ViewBuilder var page: Page

    var body: some View {
        HStack(spacing: 0) {
            rail
            page
        }
        .clipShape(RoundedRectangle(cornerRadius: OnboardingStyle.panelCornerRadius, style: .continuous))
        .background(HelpiiPanelBackground(usesTransparentPanes: usesTransparentPanes))
    }
}

/// Small label, title and message at the top of a page, left-aligned. The message is one short line at most; anything
/// longer goes in `info`, behind an info button at the end of the message (or of the title, when there is no message).
struct OnboardingPageHeader: View {
    var eyebrow: String?
    var title: String
    var message: String
    var info: String?
    var titleOpacity: Double = 1
    var messageOpacity: Double = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let eyebrow {
                Text(eyebrow).font(OnboardingStyle.eyebrowFont).foregroundStyle(OnboardingStyle.secondaryText)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(OnboardingStyle.titleFont)
                    .foregroundStyle(OnboardingStyle.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if message.isEmpty, let info { OnboardingInfoButton(info, topic: title) }
            }
            .opacity(titleOpacity)
            if !message.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(message)
                        .font(OnboardingStyle.bodyFont)
                        .foregroundStyle(OnboardingStyle.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let info { OnboardingInfoButton(info, topic: title) }
                }
                .opacity(messageOpacity)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small ⓘ for the details a page leaves out: hovering shows them as a tooltip, clicking opens them in a popover.
/// Drawn in the onboarding's own greys, so it sits quietly on the dark panel.
struct OnboardingInfoButton: View {
    var text: String
    /// What the details are about, for VoiceOver: "More about Choose your model".
    var topic: String
    @ViewState private var hovered = false

    init(_ text: String, topic: String = "") {
        self.text = text
        self.topic = topic
    }

    static func spokenLabel(topic: String) -> String { topic.isEmpty ? "More info" : "More about \(topic)" }

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(hovered ? OnboardingStyle.primaryText : OnboardingStyle.secondaryText)
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .helpiiInfoPopover(text)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Self.spokenLabel(topic: topic))
            .accessibilityHint(text)
    }
}

/// The framed area of a page where the thing being tried happens. Its content is centred.
struct OnboardingStage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(OnboardingStyle.stageFill))
            .overlay(shape.strokeBorder(OnboardingStyle.hairline, lineWidth: 1))
    }
}

private struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The one filled button of a page, in the person's colour.
struct OnboardingPrimaryButton: View {
    var title: String
    var systemImage: String?
    var accent: Color
    var isLoading: Bool
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovered = false

    init(_ title: String, systemImage: String? = "arrow.right", accent: Color, isLoading: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.isLoading = isLoading
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OnboardingStyle.controlCornerRadius, style: .continuous)
        let ink = OnboardingStyle.ink(on: accent)
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading { ProgressView().controlSize(.small).tint(ink) }
                Text(title).font(.system(size: 13, weight: .semibold))
                if let systemImage, !isLoading { Image(systemName: systemImage).font(.system(size: 10.5, weight: .bold)) }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 16)
            .frame(height: OnboardingStyle.controlHeight)
            .background(shape.fill(accent))
            .overlay(shape.fill(.white.opacity(hovered && isEnabled ? 0.1 : 0)))
            .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
            .opacity(isEnabled ? 1 : 0.38)
            .contentShape(shape)
        }
        .buttonStyle(OnboardingPressStyle())
        .onHover { hovered = $0 }
    }
}

/// A quiet text button: Back, Skip, "Use my Mac's voice for now".
struct OnboardingGhostButton: View {
    var title: String
    var systemImage: String?
    var action: () -> Void
    @ViewState private var hovered = false

    init(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(hovered ? OnboardingStyle.primaryText : OnboardingStyle.secondaryText)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// A small outlined button beside a field: Save, Replace, Try again.
struct OnboardingSecondaryButton: View {
    var title: String
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OnboardingStyle.controlCornerRadius, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(OnboardingStyle.primaryText)
                .padding(.horizontal, 12)
                .frame(height: OnboardingStyle.controlHeight)
                .background(shape.fill(.white.opacity(0.1)))
                .overlay(shape.strokeBorder(OnboardingStyle.fieldStroke, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(shape)
        }
        .buttonStyle(OnboardingPressStyle())
    }
}

/// The line the person is asked to say, as a card in their colour.
struct OnboardingSayCard: View {
    var text: String
    var accent: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 10) {
            Image(systemName: "mic.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(OnboardingStyle.ink(on: accent))
                .frame(width: 26, height: 26)
                .background(Circle().fill(accent))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Say this").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(OnboardingStyle.secondaryText)
                Text(text)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(OnboardingStyle.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(shape.fill(accent.opacity(0.14)))
        .overlay(shape.strokeBorder(accent.opacity(0.55), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Say: \(text)")
    }
}

/// The dark rounded box text is typed into.
struct OnboardingFieldBox: ViewModifier {
    var isFocused = false
    var accent: Color = .white

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: OnboardingStyle.controlCornerRadius, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(OnboardingStyle.primaryText)
            .padding(.horizontal, 12)
            .frame(height: OnboardingStyle.controlHeight)
            .background(shape.fill(OnboardingStyle.fieldFill))
            .overlay(shape.strokeBorder(isFocused ? accent.opacity(0.8) : OnboardingStyle.fieldStroke, lineWidth: 1))
    }
}

extension View {
    func onboardingFieldBox(isFocused: Bool = false, accent: Color = .white) -> some View {
        modifier(OnboardingFieldBox(isFocused: isFocused, accent: accent))
    }
}

/// One of a few choices shown side by side: a provider, with a few words on what it offers. The detail is one line.
struct OnboardingChoiceCard: View {
    var title: String
    var detail: String
    var isSelected: Bool
    var accent: Color
    /// A word or two in a small capsule beside the title, such as "Free tier". Nil for none.
    var tag: String? = nil
    var action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    Circle().strokeBorder(isSelected ? accent : OnboardingStyle.secondaryText.opacity(0.6), lineWidth: 1.5)
                    if isSelected { Circle().fill(accent).frame(width: 7, height: 7) }
                }
                .frame(width: 15, height: 15)
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OnboardingStyle.primaryText).lineLimit(1)
                        if let tag { OnboardingTag(text: tag, accent: accent) }
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(OnboardingStyle.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            // Fills the height its row gives it, so a card beside one with a longer line is as tall.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(shape.fill(isSelected ? accent.opacity(0.14) : (hovered ? Color.white.opacity(0.07) : OnboardingStyle.fieldFill)))
            .overlay(shape.strokeBorder(isSelected ? accent.opacity(0.7) : OnboardingStyle.fieldStroke, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(Self.spokenTitle(title: title, tag: tag))
        .accessibilityValue(isSelected ? "selected" : "")
        .accessibilityHint(detail)
    }

    /// The card's name for VoiceOver, with its tag after it.
    static func spokenTitle(title: String, tag: String?) -> String { tag.map { "\(title), \($0)" } ?? title }
}

/// A small capsule with a word or two in it, beside a card's title.
struct OnboardingTag: View {
    var text: String
    var accent: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(accent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(accent.opacity(0.16)))
    }
}

/// A pop-up list drawn as a field: the chosen entry, or a hint when none is chosen.
struct OnboardingMenuField: View {
    struct Option: Identifiable, Equatable {
        var id: String
        var label: String
    }

    var options: [Option]
    var selectedID: String?
    var placeholder: String
    var onSelect: (String) -> Void

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button { onSelect(option.id) } label: {
                    if option.id == selectedID { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(options.first { $0.id == selectedID }?.label ?? placeholder)
                    .font(.system(size: 13, weight: selectedID == nil ? .regular : .medium))
                    .foregroundStyle(selectedID == nil ? OnboardingStyle.secondaryText : OnboardingStyle.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(OnboardingStyle.secondaryText)
            }
            .onboardingFieldBox()
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(options.isEmpty)
    }
}

/// The button of a card in the notch, which is black: white, with dark words.
struct OnboardingNotchButton: View {
    var title: String
    var systemImage: String?
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovered = false

    init(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .bold)) }
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(Color.black.opacity(0.88))
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(shape.fill(.white.opacity(hovered && isEnabled ? 1 : 0.92)))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(shape)
        }
        .buttonStyle(OnboardingPressStyle())
        .onHover { hovered = $0 }
    }
}
