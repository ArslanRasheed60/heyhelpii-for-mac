import Combine
import Foundation

/// What needs a person's visible yes. Starting a job does not.
public struct ApprovalRequest: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case command, externalTool, desktopAction
    }

    public let id: UUID
    public var kind: Kind
    public var title: String
    public var detail: String
    /// The exact command or arguments that run if approved. Shown as is.
    public var payload: String
    /// `conversationID.uuidString`, when a conversation asked.
    public var threadKey: String?
    public var turnID: String?

    public init(
        id: UUID = UUID(), kind: Kind, title: String, detail: String = "", payload: String, threadKey: String? = nil, turnID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.payload = payload
        self.threadKey = threadKey
        self.turnID = turnID
    }
}

public enum ApprovalDecision: String, Equatable, Sendable {
    case allowOnce
    /// Keeps this kind approved until the turn ends. Only for a request that has a `turnID`.
    case allowForTurn
    case decline
}

/// The single queue of approvals.
///
/// Rules that hold for every caller when it is off:
/// - A request waits for an answer. When a presenter is attached (`attachPresenter`), it watches `pending` and brings a
///   card up, and losing a surface does not decline. With no surface and no presenter, a request is declined at once,
///   because an approval nobody can see is not one.
/// - A cancelled task's request is declined and leaves the queue.
@MainActor
public final class ApprovalCenter: ObservableObject {
    /// Oldest first. The surface shows `pending.first`.
    @Published public private(set) var pending: [ApprovalRequest] = []
    /// Every request is allowed with no card. A cancelled task's request still isn't.
    public var allowsEverything = false

    private var continuations: [UUID: CheckedContinuation<ApprovalDecision, Never>] = [:]
    private var surfaceCount = 0
    private var hasPresenter = false
    private var allowedForTurn: Set<TurnGrant> = []

    private struct TurnGrant: Hashable {
        var kind: ApprovalRequest.Kind
        var threadKey: String?
        var turnID: String
    }

    public init() {}

    /// A surface that shows `pending` calls this while it is on screen. Surfaces feature owns the card; Work owns the Home window's.
    public func surfaceAppeared() { surfaceCount += 1 }

    public func surfaceDisappeared() {
        surfaceCount = max(0, surfaceCount - 1)
        if surfaceCount == 0, !hasPresenter { declineAll() }
    }

    public var hasSurface: Bool { surfaceCount > 0 }

    /// Someone brings a card up for whatever is in `pending`. Surfaces' notch does, from `start()`, until
    /// `detachPresenter`.
    public func attachPresenter() { hasPresenter = true }

    public func detachPresenter() {
        hasPresenter = false
        if surfaceCount == 0 { declineAll() }
    }

    public func request(_ request: ApprovalRequest) async -> ApprovalDecision {
        if allowsEverything { return Task.isCancelled ? .decline : .allowOnce }
        if let turnID = request.turnID, allowedForTurn.contains(TurnGrant(kind: request.kind, threadKey: request.threadKey, turnID: turnID)) {
            return .allowOnce
        }
        guard hasSurface || hasPresenter, !Task.isCancelled else { return .decline }
        let id = request.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                continuations[id] = continuation
                pending.append(request)
                // Cancelled between the check above and here: the handler below already ran and found nothing.
                if Task.isCancelled { resolve(id, .decline) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, .decline) }
        }
    }

    public func resolve(_ id: UUID, _ decision: ApprovalDecision) {
        guard let continuation = continuations.removeValue(forKey: id) else { return }
        let request = pending.first { $0.id == id }
        pending.removeAll { $0.id == id }
        if decision == .allowForTurn, let request, let turnID = request.turnID {
            allowedForTurn.insert(TurnGrant(kind: request.kind, threadKey: request.threadKey, turnID: turnID))
        }
        continuation.resume(returning: decision)
    }

    /// A turn ended: its grants end, and what it was still asking is declined.
    public func endTurn(threadKey: String?, turnID: String) {
        allowedForTurn = allowedForTurn.filter { !($0.threadKey == threadKey && $0.turnID == turnID) }
        for request in pending where request.threadKey == threadKey && request.turnID == turnID {
            resolve(request.id, .decline)
        }
    }

    public func cancelThread(_ threadKey: String) {
        for request in pending where request.threadKey == threadKey {
            resolve(request.id, .decline)
        }
    }

    public func declineAll() {
        for request in pending {
            resolve(request.id, .decline)
        }
    }
}
