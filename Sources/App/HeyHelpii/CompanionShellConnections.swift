import HelpiiSound
import CompanionApp
import SurfacesApp
import WorkApp
import Foundation
import GuidanceKit
import JobsKit
import NotchCore
import ShortcutsKit
import TakeoverKit

/// `MacStepHost` over Work's jobs. The card and notch line come from the job's own `pendingComputerUseRequest`; the voice relay goes through the Companion.
@MainActor
final class ShellMacStepHost: MacStepHost {
    private let work: WorkFeature
    private weak var companion: CompanionFeature?
    var accessibilityGranted: () -> Bool = { false }

    init(work: WorkFeature, companion: CompanionFeature) {
        self.work = work
        self.companion = companion
    }

    func isDriveAvailable(jobID: UUID) -> Bool { accessibilityGranted() && (companion?.takeOver.isIdle ?? false) }

    func isJobRunning(jobID: UUID) -> Bool { work.jobs.tasks[MacStepJobIdentity.jobID(uuid: jobID)]?.lifecycle.isTerminal == false }

    func surfaceRequest(_ request: MacStepRequest, notchLine: String, voiceRelayUpdate: String, voiceRelayInstruction: String) {
        work.jobs.tasks[MacStepJobIdentity.jobID(uuid: request.jobID)]?.pendingComputerUseRequest = request.cardText
        companion?.relayMacStepAsk(jobName: request.jobName ?? MacStepCopy.defaultJobName, update: voiceRelayUpdate, instruction: voiceRelayInstruction)
    }
}

/// `escape.deck`: arrow keys in the tap reach the edge deck.
@MainActor
final class ShellDeckArrowKeys: DeckArrowKeyHandling {
    private weak var surfaces: SurfacesFeature?
    init(surfaces: SurfacesFeature) { self.surfaces = surfaces }
    func handleArrowKey(direction: Int) -> Bool { surfaces?.edge.handleArrowKey(step: direction) ?? false }
}

extension AppShell {
    /// Connections that belong to the Companion feature. Called once from `connect()`.
    func connectCompanionExtras() -> [AnyObject] {
        let host = ShellMacStepHost(work: work, companion: companion)
        host.accessibilityGranted = { [weak self] in self?.accessibilityGranted() ?? false }
        companion.connectMacStepHost(host)
        let deck = ShellDeckArrowKeys(surfaces: surfaces)
        companion.connectDeck(deck)
        // The job has its card and the edge tab isn't tucked.
        companion.shellHooks.isJobVisiblyDelivered = { [weak surfaces] jobID in
            guard let model = surfaces?.edge.engine.model, !model.isTabTucked else { return false }
            return model.items.contains { if case .job(let id, _) = $0.subject { id == jobID } else { false } }
        }
        companion.shellHooks.isNotchDocumentTabSelected = { [weak surfaces] in surfaces?.notch.shell.presenter.tabs.selected == .document }
        companion.lessonAnswerEnded = { [weak work] recorder, lines in
            Task { await work?.lessons.answerEnded(recorder: recorder, spokenLines: lines) }
        }
        return [host, deck]
    }

    /// Flights go to the display each overlay covers. Called after the overlays exist, and on display changes.
    func connectGuidedFlights() {
        companion.flightRouter.setDisplays(surfaces.cursor.controllers.map { (frame: $0.machine.display.frame, receiver: $0.machine as any GuidedFlightReceiving) })
    }
}
