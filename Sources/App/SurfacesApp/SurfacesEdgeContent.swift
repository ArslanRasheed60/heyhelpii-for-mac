import AppKit
import HelpiiSound
import CursorMotionKit
import EdgeDeckKit
import Foundation
import JobsKit
import AppCore
import QuickLookThumbnailing
import SettingsKit
import SwiftUI

/// `EdgeCardProviding` over JobsKit values read through closures, so the shell needs no deck knowledge. EdgeDeckKit's `init(job:task:)` holds the mapping.
@MainActor
public final class SurfacesJobCards: EdgeCardProviding {
    public var job: (String) -> HelpiiJob?
    public var task: (String) -> JobTaskSnapshot?
    public var helpiiName: (String) -> String?
    public var prepare: (DeckItem) async -> Void = { _ in }
    public var renderNotes: (CGFloat) async -> Void = { _ in }
    public var isPinning: (String) -> Bool = { _ in false }

    public init(job: @escaping (String) -> HelpiiJob?, task: @escaping (String) -> JobTaskSnapshot?, helpiiName: @escaping (String) -> String? = { _ in nil }) {
        self.job = job
        self.task = task
        self.helpiiName = helpiiName
    }

    public func cardContent(for item: DeckItem) -> HelpiiArcCardContent {
        switch item.subject {
        case .job(let id, _):
            guard let job = job(id) else { return HelpiiArcCardContent(railKey: item.railID, title: item.title, state: .working) }
            return HelpiiArcCardContent(job: job, task: task(id), isPinning: isPinning(id))
        case .helpii(let slug):
            return HelpiiArcCardContent(railKey: item.railID, title: helpiiName(slug) ?? item.title, state: .working)
        @unknown default:
            return HelpiiArcCardContent(railKey: item.railID, title: item.title, state: .working)
        }
    }

    public func prewarm(item: DeckItem) async { await prepare(item) }
    public func renderNoteImages(scale: CGFloat) async { await renderNotes(scale) }
}

/// QuickLook at 180 × 124 @2, type mask 4, and workspace icons. One request per path; results kept.
@MainActor
public final class SurfacesFileThumbnails: ArcFileThumbnailLoading {
    private var thumbnails: [String: NSImage] = [:]
    private var waiting: [String: [@MainActor (NSImage?) -> Void]] = [:]
    /// Replaces QuickLook in a test. Real by default; building this makes no request.
    var generate: (String, @escaping @Sendable (NSImage?) -> Void) -> Void = { path, done in
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path), size: ArcFileThumbnailSpec.requestSize, scale: ArcFileThumbnailSpec.scale,
            representationTypes: QLThumbnailGenerator.Request.RepresentationTypes(rawValue: UInt(ArcFileThumbnailSpec.typeMask)))
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in done(representation?.nsImage) }
    }
    var iconLookup: (String) -> NSImage? = { path in
        FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
    }

    public init() {}

    public func icon(forPath path: String) -> NSImage? { iconLookup(path) }

    public func cached(path: String) -> NSImage? { thumbnails[path] }

    public func loadThumbnail(path: String, completion: @escaping @MainActor (NSImage?) -> Void) {
        if let image = thumbnails[path] {
            completion(image)
            return
        }
        waiting[path, default: []].append(completion)
        guard waiting[path]?.count == 1 else { return }
        generate(path) { [weak self] image in
            let sendable = UncheckedImage(image: image)
            Task { @MainActor in self?.finish(path: path, image: sendable.image) }
        }
    }

    private func finish(path: String, image: NSImage?) {
        if let image { thumbnails[path] = image }
        waiting.removeValue(forKey: path)?.forEach { $0(image) }
    }

    private struct UncheckedImage: @unchecked Sendable { let image: NSImage? }
}

/// Card actions other features carry out and no interface names. The shell connects them.
@MainActor
public struct EdgeDeckLateActions {
    public var startOffered: (String) -> Void = { _ in }
    public var holdKeysLabel: () -> String = { "" }
    public var beginTextEntry: (String) -> Void = { _ in }
    /// A request button another feature carries out. True when it did; otherwise `requestOutcome` decides.
    public var performRequest: (_ request: HelpiiCardFooterRequest, _ jobID: String, _ title: String) -> Bool = { _, _, _ in false }
    /// The next voice press belongs to this job (`footer_voice_follow_up`).
    public var armJobFollowUp: (String) -> Void = { _ in }
    /// A Helpii card's extra-usage answer, by its rail key and the button's title.
    public var answerHelpiiExtraUsage: (_ railKey: String, _ title: String) -> Void = { _, _ in }

    public init() {}
}

@MainActor
extension EdgeDeckHost {
    /// A title decides the button, in `HelpiiCardFooterRequest.buttons` order.
    func applyLateActions(_ actions: inout ArcCardActions, item: DeckItem, jobID: String?, late: EdgeDeckLateActions, features: FeatureRegistry, sound: any SurfaceSoundPlaying) {
        actions.startNow = {
            if let jobID {
                sound.play(.agentLaunch, volume: 0.5)
                late.startOffered(jobID)
                features.work?.markSeen(jobID: jobID)
            }
        }
        actions.openDoneLink = { link in
            if let url = URL(string: link) { NSWorkspace.shared.open(url) }
            if let jobID { features.work?.markSeen(jobID: jobID) }
        }
        actions.openNext = { next in
            let url = next.open.lowercased().hasPrefix("http") ? URL(string: next.open) : URL(fileURLWithPath: next.open)
            if let url { NSWorkspace.shared.open(url) }
            if let jobID { features.work?.markSeen(jobID: jobID) }
        }
        let openNext = actions.openNext
        let copy = actions.copyDraft
        let fullReport = actions.fullReport
        let startNow = actions.startNow
        let cardContent = cardContent(for: item)
        actions.nextStep = { step in
            switch step.kind {
            case .nextLink, .nextFile:
                if let next = cardContent.answer?.next { openNext(next) }
            case .copy:
                if let draft = cardContent.answer?.draft { copy(draft.text) }
            case .typeAnswer:
                late.beginTextEntry(item.key)
            case .openOutput:
                fullReport()
            case .runNow:
                startNow()
            }
        }
        actions.requestButton = { request, title in
            guard let jobID else {
                if case .extraUsage = request { late.answerHelpiiExtraUsage(item.key, title) }
                return
            }
            if title == ArcCopy.showMe, case .ready = request {
                features.work?.showMe(jobID: jobID)
                return
            }
            features.work?.markSeen(jobID: jobID)
            if late.performRequest(request, jobID, title) { return }
            switch Self.requestOutcome(request, title: title) {
            case .followUp(let text):
                sound.play(.textSend, volume: 0.2)
                features.work?.followUp(jobID: jobID, text: text)
            case .openHome:
                features.work?.openHomeWindow(key: item.key)
            case .none:
                break
            }
        }
        actions.holdKeysLabel = late.holdKeysLabel()
        if let jobID {
            let voiceFollowUp = actions.voiceFollowUp
            actions.voiceFollowUp = { began in
                if began { late.armJobFollowUp(jobID) }
                voiceFollowUp(began)
            }
        }
    }

    enum RequestOutcome: Equatable {
        case followUp(String)
        case openHome
        case none
    }

    /// The footer's outcome label for a request.
    static func requestOutcome(_ request: HelpiiCardFooterRequest, title: String) -> RequestOutcome {
        switch request {
        case .failed, .stopped:
            return title == request.buttons.first?.title ? .followUp(JobCopy.retryVisibleAsk) : .openHome
        case .computerUse, .userStep:
            return title == request.buttons.first?.title ? .followUp(title) : .openHome
        case .ready:
            return .openHome
        case .extraUsage:
            return .none  // The shell answers the paused turn (`performRequest`).
        }
    }
}

extension EdgeDeckCoordinator {
    /// At task creation. From the cursor overlay, to the top center while the dock runs; the color is the cursor's.
    public func playLaunchFlightForNewJob(screens: [LaunchFlight.Screen], main: LaunchFlight.Screen?, mouse: CGPoint, cursor: CGPoint?, colorHex: String) {
        guard let path = LaunchFlight.endpoints(mouse: mouse, cursor: cursor, dockIsRunning: controller.isRunning, screens: screens, main: main) else { return }
        playLaunchFlight(start: path.start, end: path.end, screenFrame: path.screen.frame, color: NSColor(hexString: colorHex).cgColor)
    }

    /// `engine.model.isTourShowcase`: the drawn tour's notch showcase holds the fan open with no job change.
    public func setTourShowcase(_ on: Bool) {
        engine.model.isTourShowcase = on
        controller.evaluate()
    }
}

public extension SurfacesFeature {
    /// An answer button on the notch update card's request row: the same path as the deck card's: mark the job seen, let the
    /// shell's handler take it (a step on the Mac, Retry, I'm done), else the fallback by the button's meaning.
    func performUpdateRequest(railKey: String, request: HelpiiCardFooterRequest, title: String) {
        guard railKey.hasPrefix("job:") else {
            if case .extraUsage = request {
                edge.lateActions.answerHelpiiExtraUsage(railKey, title)
                return
            }
            environment.features.work?.openHomeWindow(key: railKey)
            return
        }
        let jobID = String(railKey.dropFirst(4))
        environment.features.work?.markSeen(jobID: jobID)
        if edge.lateActions.performRequest(request, jobID, title) { return }
        switch EdgeDeckHost.requestOutcome(request, title: title) {
        case .followUp(let text):
            platform.sound.play(.textSend, volume: 0.2)
            environment.features.work?.followUp(jobID: jobID, text: text)
        case .openHome:
            environment.features.work?.openHomeWindow(key: railKey)
        case .none:
            break
        }
    }
}
