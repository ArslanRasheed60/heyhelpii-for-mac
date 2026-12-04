import CoreGraphics
import Foundation

/// Whether a drawing's click target may arm. Only on the last beat, on a screen that did not change.
public enum GuidedBeatTargetGate {
    public enum Decision: Sendable, Equatable {
        case arm
        case skippedStale(logLine: String)
        case skippedMoreBeatsFollow(logLine: String)
    }

    /// Log numbers are the beat index as given.
    public static func decide(beatIndex: Int, beatCount: Int, screenIsStale: Bool) -> Decision {
        if screenIsStale {
            return .skippedStale(
                logLine: "click target in beat \(beatIndex) skipped: the screen moved on beneath the drawing")
        }
        if beatIndex + 1 < beatCount {
            return .skippedMoreBeatsFollow(logLine: "click target in beat \(beatIndex) skipped: more beats follow")
        }
        return .arm
    }

    /// The host supplies the wait; a host whose line count can grow during it calls `decide` itself afterwards.
    public static func resolve(
        beatIndex: Int, beatCount: Int,
        waitForBeat: @Sendable (TimeInterval) async -> Void,
        screenIsStale: @Sendable () async -> Bool
    ) async -> Decision {
        await waitForBeat(GuidanceConstants.beatClickTargetWait)
        return decide(beatIndex: beatIndex, beatCount: beatCount, screenIsStale: await screenIsStale())
    }
}

/// Frames are global AppKit points. The label plays no part; only the role, the size and where the model's box sits.
public enum GuidedSnapRules {
    public static let deadline: TimeInterval = 0.3
    public static let messagingTimeout: Float = 0.25
    public static let minimumSide: CGFloat = 8
    public static let maximumScreenShare: CGFloat = 0.25
    public static let areaRatio: ClosedRange<CGFloat> = 0.1...8
    public static let centreSlack: CGFloat = 12

    public static let controlRoles: Set<String> = [
        "AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXTextField",
        "AXTextArea", "AXSearchField", "AXComboBox", "AXDisclosureTriangle", "AXSlider", "AXIncrementor", "AXColorWell", "AXDockItem",
    ]
    public static let containerRoles: Set<String> = [
        "AXWindow", "AXWebArea", "AXScrollArea", "AXSplitGroup", "AXApplication", "AXLayoutArea", "AXList", "AXTable", "AXOutline",
    ]

    public static func isCandidate(role: String?, actions: [String]) -> Bool {
        guard let role else { return actions.contains("AXPress") }
        if controlRoles.contains(role) { return true }
        if containerRoles.contains(role) { return false }
        return actions.contains("AXPress")
    }

    /// Big enough, on screen, not most of it, about the size the model meant, and holding the model's centre.
    public static func accepts(frame: CGRect, modelBox: CGRect, screen: CGRect) -> Bool {
        guard frame.width >= minimumSide, frame.height >= minimumSide, frame.intersects(screen) else { return false }
        let area = frame.width * frame.height
        guard area <= maximumScreenShare * screen.width * screen.height else { return false }
        guard areaRatio.contains(area / max(1, modelBox.width * modelBox.height)) else { return false }
        return frame.insetBy(dx: -centreSlack, dy: -centreSlack).contains(CGPoint(x: modelBox.midX, y: modelBox.midY))
    }
}

public enum GuidedControlSnap {
    public struct Result: Sendable, Equatable {
        public var box: CGRect
        public var logLine: String
    }

    public static func resolve(label: String, modelBox: CGRect, control: CGRect?, lookupMilliseconds: Int) -> Result {
        func size(_ rect: CGRect) -> String { "\(Int(rect.width))x\(Int(rect.height))" }
        if let control {
            return Result(
                box: control, logLine: "target \"\(label)\": snapped to the control \(size(control)) from the model's \(size(modelBox))")
        }
        return Result(
            box: modelBox, logLine: "target \"\(label)\": kept the model's box \(size(modelBox)), no control found (\(lookupMilliseconds) ms)")
    }
}

/// The older tag channel, `[TARGET:x,y,r:label]` and `[HOVER:x,y,r:label]`. Other tags belong to their own renderers;
/// `strippingTags` removes all five kinds. drawing-engine-host
public enum GuidedTagParser {
    public struct Tag: Sendable, Equatable {
        public var isHover: Bool
        public var point: CGPoint
        public var radius: CGFloat
        public var label: String?
    }

    public static func targets(in text: String) -> [Tag] {
        guard let regex = try? NSRegularExpression(pattern: #"\[(TARGET|HOVER):([^\]]*)\]"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            parse(kind: ns.substring(with: match.range(at: 1)), body: ns.substring(with: match.range(at: 2)))
        }
    }

    private static func parse(kind: String, body: String) -> Tag? {
        let parts = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == 2 || numbers.count == 3, let x = numbers[0], let y = numbers[1] else { return nil }
        var radius = GuidanceConstants.legacyDefaultRadius
        if numbers.count == 3 {
            guard let given = numbers[2] else { return nil }
            radius = CGFloat(given)
        }
        let label = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        return Tag(
            isHover: kind == "HOVER", point: CGPoint(x: x, y: y), radius: radius, label: label.isEmpty ? nil : label)
    }

    public static func strippingTags(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"\[(?:POINT|HIGHLIGHT|SHAPE|TARGET|HOVER):[^\]]*\]"#, with: "", options: .regularExpression)
    }
}
