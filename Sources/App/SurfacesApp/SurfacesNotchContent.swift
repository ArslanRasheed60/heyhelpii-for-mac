import AppKit
import HelpiiDesign
import CursorLayers
import EdgeDeckKit
import ImageIO
import NotchChatUI
import NotchCore
import NotchUI
import AppCore
import PortraitsKit
import SwiftUI

// Bodies of the notch surfaces no package draws.

// MARK: Values the shell feeds (`NotchOwnInputs`)

public struct NotchLearningPrompt: Equatable, Sendable {
    public var skillID: String
    public var displayName: String
    /// The app the skill is for; its icon sits beside this app's.
    public var bundleIdentifier: String?

    public init(skillID: String, displayName: String, bundleIdentifier: String? = nil) {
        self.skillID = skillID
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
    }

    /// The skill's app icon.
    @MainActor
    public static func appIcon(bundleIdentifier: String?) -> NSImage? {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleIdentifier }), let icon = running.icon { return icon }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// This app's bundle icon at 64, the left tile of the skill and Spotify cards.
    @MainActor
    public static let ownAppIcon: NSImage = {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.size = NSSize(width: 64, height: 64)
        return icon
    }()

    public var headline: String { "I can help with \(displayName)" }
    public var detail: String { "I have a skill for \(displayName)." }
}

public struct NotchMorningCard: Equatable, Sendable {
    public struct Action: Equatable, Sendable {
        public var title: String
        public var symbol: String?
        public var help: String
        public init(title: String, symbol: String?, help: String) {
            self.title = title
            self.symbol = symbol
            self.help = help
        }
    }

    public var title: String
    public var subtitle: String
    public var headline: String?
    public var headlineLine: String?
    public var primary: Action
    public var secondary: Action
    public var hasPaperToday: Bool
    public var faces: [String]

    public init(title: String, subtitle: String, headline: String?, headlineLine: String?, primary: Action, secondary: Action, hasPaperToday: Bool, faces: [String]) {
        self.title = title
        self.subtitle = subtitle
        self.headline = headline
        self.headlineLine = headlineLine
        self.primary = primary
        self.secondary = secondary
        self.hasPaperToday = hasPaperToday
        self.faces = faces
    }
}

/// What `HelpiiNotchUpdateSurface` shows of a job. `body` for non-done kinds comes from the job's request.
public struct NotchUpdateCard: Equatable, Sendable {
    public var railKey: String
    public var kind: HelpiiNotchUpdateKind
    public var seed: String
    public var title: String
    public var body: String?
    public var statusLabel: String
    public var routineLabel: String?
    public var previewPaths: [String]
    public var buttonTitle: String?
    /// `HelpiiArcCardContent.state == .stopped`: the stamp reads "stopped" and the status line "Interrupted".
    public var isStopped = false
    /// What the job waits on. A card that is not done and has one draws the request row with its answer buttons.
    public var request: HelpiiCardFooterRequest?
    /// `HelpiiArcCardContent.title`, for the request row's wording.
    public var contentTitle: String?
    public var readyOutput: ReadyOutput?
    /// A final reply exists for this job or Helpii: "Full report" shows.
    public var hasReply = false
    public var routine: Routine?
    /// The work's note chip, taped beside the title; nil draws the white tick disc.
    public var chip: NotchHandOffChip?

    /// The routine a done run belongs to.
    public struct Routine: Equatable, Sendable {
        public var title: String
        public var cadence: String
        public var runCount: Int
        public init(title: String, cadence: String, runCount: Int) {
            self.title = title
            self.cadence = cadence
            self.runCount = runCount
        }
    }

    public init(
        railKey: String, kind: HelpiiNotchUpdateKind, seed: String, title: String, body: String?, statusLabel: String? = nil, routineLabel: String? = nil,
        previewPaths: [String] = [], buttonTitle: String? = nil
    ) {
        self.railKey = railKey
        self.kind = kind
        self.seed = seed
        self.title = title
        self.body = body
        self.statusLabel = statusLabel ?? Self.defaultStatus(kind)
        self.routineLabel = routineLabel
        self.previewPaths = previewPaths
        self.buttonTitle = buttonTitle
    }

    public static func defaultStatus(_ kind: HelpiiNotchUpdateKind) -> String {
        switch kind {
        case .needsYou: "Needs you"
        case .failed: "Didn't finish"
        case .done: "Done"
        }
    }

    /// Words that end in -ing without being the verb.
    static let notVerbs: Set<String> = [
        "morning", "evening", "meeting", "wedding", "building", "spring", "string", "thing", "things", "ceiling", "pricing", "marketing", "shopping", "booking",
        "bookings", "listing", "listings", "clothing", "housing", "training", "funding", "hiring", "onboarding", "branding", "setting", "settings", "earnings",
        "savings", "ranking", "rankings", "landing", "parking", "holdings", "opening", "openings", "reading", "running", "spending", "billing", "shipping", "packing",
        "trending", "breaking", "upcoming", "outstanding", "pending",
    ]

    /// The done line. A title whose first word is a capitalized -ing word of at least five letters reads "Finished …".
    public static func doneTitle(jobName: String?) -> String {
        guard let name = jobName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return "Your job is done" }
        if let first = name.split(separator: " ").first, first.count >= 5, first.lowercased().hasSuffix("ing"), first.first?.isUppercase == true,
            first.dropFirst().allSatisfy(\.isLowercase), !notVerbs.contains(first.lowercased()) {
            return "Finished " + name.prefix(1).lowercased() + name.dropFirst()
        }
        return "\(name) is done"
    }

    /// A done card's body is the summary on one line, with `**` removed. Empty means none.
    public static func doneBody(summary: String?) -> String? {
        guard let summary else { return nil }
        let text = summary.split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Of the job's unique, non-empty files, the first local one that exists and is not a directory is previewed. It
    /// comes first in the result, which keeps the full count for "+N". Links are skipped; `file://` and `~` resolve
    /// first. Nothing qualifying means no preview.
    public static func previewPaths(_ paths: [String], isFile: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        let unique = paths.filter { !$0.isEmpty && seen.insert($0).inserted }
        for path in unique where !(path.hasPrefix("http://") || path.hasPrefix("https://")) {
            let resolved = resolvePreview(path)
            guard isFile(resolved) else { continue }
            return [resolved] + unique.filter { $0 != path }
        }
        return []
    }

    /// A file path as the card opens it (`file://` and `~` resolved).
    public static func resolvedPath(_ path: String) -> String { resolvePreview(path) }

    static func resolvePreview(_ path: String) -> String {
        var value = path
        if value.hasPrefix("file://"), let url = URL(string: value), url.isFileURL { value = url.path }
        if value.hasPrefix("~") { value = (value as NSString).expandingTildeInPath }
        return value
    }

    /// The height of the text block. `lineHeight` injected so a test does not need a font server.
    public static func block(hasBody: Bool, kind: HelpiiNotchUpdateKind, measuredLines: Int, titleLineHeight: CGFloat, bodyLineHeight: CGFloat) -> CGFloat {
        guard hasBody else { return 78 }
        let lines = min(kind == .done ? 3 : 4, measuredLines)
        return ceil(ceil(max(32, titleLineHeight + 3 + bodyLineHeight * CGFloat(lines))) + 9 + 34)
    }

    public static func textWidth(kind: HelpiiNotchUpdateKind, hasPreview: Bool) -> CGFloat { kind == .done && hasPreview ? 312 : 458 }

    public static func cardHeight(top: CGFloat, block: CGFloat) -> CGFloat { max(top, 30) + 4 + block + 20 }
}

// MARK: Intro skill ping

public enum IntroSkillPingDirection: Sendable, Hashable {
    case up, down
}

/// `IntroSkillPingWiggleValues`. Axis naming of the two offset tracks follows their order.
public struct IntroSkillPingWiggle: Sendable, Equatable {
    public var scale: CGFloat = 1
    public var rotation: CGFloat = 0
    public var x: CGFloat = 0
    public var y: CGFloat = 0
    public init() {}

    public typealias Step = (value: CGFloat, duration: Double)

    /// Fixed five keyframes for the builder: a track with fewer holds its last value for no time.
    static func padded(_ steps: [Step]) -> [Step] {
        var result = steps
        while result.count < 5 { result.append((result.last?.value ?? 0, 0.0001)) }
        return result
    }

    public static func scaleSteps(_ direction: IntroSkillPingDirection) -> [Step] {
        direction == .up
            ? [(0.86, 0.04), (1.12, 0.14), (1.04, 0.18), (1, 0.3)]
            : [(1, 0.04), (0.84, 0.12), (0.94, 0.12), (1, 0.22)]
    }

    public static func rotationSteps(_ direction: IntroSkillPingDirection) -> [Step] {
        direction == .up
            ? [(0, 0.04), (-7, 0.1), (5, 0.12), (-2, 0.1), (0, 0.26)]
            : [(0, 0.04), (7, 0.08), (-8, 0.1), (3, 0.08), (0, 0.18)]
    }

    public static func xSteps(_ direction: IntroSkillPingDirection) -> [Step] {
        direction == .up
            ? [(-7, 0.04), (-11, 0.12), (5, 0.26), (0, 0.24)]
            : [(0, 0.04), (-2, 0.1), (2, 0.14), (0, 0.2)]
    }

    public static func ySteps(_ direction: IntroSkillPingDirection) -> [Step] {
        direction == .up
            ? [(0, 0.04), (2, 0.1), (-1, 0.14), (0, 0.28)]
            : [(0, 0.04), (-2, 0.08), (2, 0.1), (0, 0.2)]
    }
}

/// The loop's content. Glow circle `18·glow + 46`, a 34 pt mark with a color shadow at 0.36, `easeOut(0.18)` on glow.
struct IntroSkillPingContent: View {
    var color: Color
    var pulse: Int
    var direction: IntroSkillPingDirection
    var glow: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.4))
                .frame(width: glow * 18 + 46, height: glow * 18 + 46)
                .blur(radius: 10)
            HelpiiIntroMark()
                .fill(color)
                .frame(width: 34, height: 34)
                .shadow(color: color.opacity(0.36), radius: 5)
        }
        .keyframeAnimator(initialValue: IntroSkillPingWiggle(), trigger: pulse) { view, values in
            view.scaleEffect(values.scale).rotationEffect(.degrees(values.rotation)).offset(x: values.x, y: values.y)
        } keyframes: { _ in
            let scale = IntroSkillPingWiggle.padded(IntroSkillPingWiggle.scaleSteps(direction))
            let rotation = IntroSkillPingWiggle.padded(IntroSkillPingWiggle.rotationSteps(direction))
            let x = IntroSkillPingWiggle.padded(IntroSkillPingWiggle.xSteps(direction))
            let y = IntroSkillPingWiggle.padded(IntroSkillPingWiggle.ySteps(direction))
            KeyframeTrack(\.scale) {
                CubicKeyframe(scale[0].value, duration: scale[0].duration)
                CubicKeyframe(scale[1].value, duration: scale[1].duration)
                CubicKeyframe(scale[2].value, duration: scale[2].duration)
                CubicKeyframe(scale[3].value, duration: scale[3].duration)
                CubicKeyframe(scale[4].value, duration: scale[4].duration)
            }
            KeyframeTrack(\.rotation) {
                CubicKeyframe(rotation[0].value, duration: rotation[0].duration)
                CubicKeyframe(rotation[1].value, duration: rotation[1].duration)
                CubicKeyframe(rotation[2].value, duration: rotation[2].duration)
                CubicKeyframe(rotation[3].value, duration: rotation[3].duration)
                CubicKeyframe(rotation[4].value, duration: rotation[4].duration)
            }
            KeyframeTrack(\.x) {
                CubicKeyframe(x[0].value, duration: x[0].duration)
                CubicKeyframe(x[1].value, duration: x[1].duration)
                CubicKeyframe(x[2].value, duration: x[2].duration)
                CubicKeyframe(x[3].value, duration: x[3].duration)
                CubicKeyframe(x[4].value, duration: x[4].duration)
            }
            KeyframeTrack(\.y) {
                CubicKeyframe(y[0].value, duration: y[0].duration)
                CubicKeyframe(y[1].value, duration: y[1].duration)
                CubicKeyframe(y[2].value, duration: y[2].duration)
                CubicKeyframe(y[3].value, duration: y[3].duration)
                CubicKeyframe(y[4].value, duration: y[4].duration)
            }
        }
        .animation(.easeOut(duration: 0.18), value: glow)
    }
}

// MARK: Skill pinned

/// Avatar size 20, white 0.9 disc with a black 0.3 shadow. The disc with the count stands in only when `face` gives
/// nothing.
struct NotchSkillPinnedContent: View {
    let count: Int
    var face: (Int) -> AnyView? = { _ in nil }
    static let avatarSize: CGFloat = 20

    var body: some View {
        HStack(spacing: -6) {
            ForEach(0..<min(max(count, 1), 3), id: \.self) { index in
                ZStack {
                    Circle().fill(Color.white.opacity(0.9)).shadow(color: .black.opacity(0.3), radius: 2)
                    if let view = face(index) { view } else if index == 0 {
                        Text("\(count)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
                    }
                }
                .frame(width: Self.avatarSize, height: Self.avatarSize)
            }
        }
        .padding(.horizontal, 8)
        .accessibilityLabel("\(count) skills active")
    }
}





// MARK: Peek Home greeting

public enum SurfacesHomeGreeting {
    public static func partOfDay(hour: Int) -> String { hour < 12 ? "Morning" : (hour < 17 ? "Afternoon" : "Evening") }

    /// The name in the greeting: the first word of the person's display name as it is; else, from an e-mail address,
    /// the part before the `@` up to its first `.`, `_` or `-`, with its first letter in capitals; else none.
    public static func firstName(displayName: String?, email: String?) -> String? {
        if let first = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first, !first.isEmpty {
            return String(first)
        }
        guard let local = email?.split(separator: "@", omittingEmptySubsequences: false).first, !local.isEmpty else { return nil }
        let token = local.split(whereSeparator: { ".-_".contains($0) }).first.map(String.init) ?? String(local)
        guard !token.isEmpty else { return nil }
        return token.prefix(1).uppercased() + token.dropFirst()
    }

    public static func title(hour: Int, firstName: String?) -> String {
        let word = partOfDay(hour: hour)
        guard let firstName, !firstName.isEmpty else { return word + "." }
        return "\(word), \(firstName)."
    }

    public static func status(working: Int, needsYou: Int) -> [String] {
        var parts: [String] = []
        if working == 1 { parts.append("1 job working") } else if working > 1 { parts.append("\(working) jobs working") }
        if needsYou == 1 { parts.append("1 needs you") } else if needsYou > 1 { parts.append("\(needsYou) need you") }
        return parts
    }

    public static func subtitle(working: Int, needsYou: Int, holdKeys: String) -> String {
        let parts = status(working: working, needsYou: needsYou)
        return parts.isEmpty ? "Hold \(holdKeys) and tell me what to do" : parts.joined(separator: " · ")
    }
}

/// The peek's Home body: the greeting in a 58 high band at the top.
struct SurfacesPeekHomeView: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .center, spacing: 0) {
            VStack(alignment: .center, spacing: 4) {
                Text(title).font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(Color.white.opacity(0.95))
                Text(subtitle).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
