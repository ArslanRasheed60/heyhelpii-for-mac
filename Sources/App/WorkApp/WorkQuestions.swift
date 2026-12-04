import HelpiiDesign
import HelpiiModel
import Combine
import Foundation
import SwiftUI

/// One open `ask_user`: the words the model wrote and the answers it offered.
public struct WorkQuestion: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let threadKey: String
    public let jobID: String?
    public let title: String
    public let question: String
    public let choices: [String]
}

/// Holds `ask_user` questions while their turns wait: the question shows in the chat as the job's message, the person's
/// next message to that chat is the answer, and after 30 minutes, or when the turn is stopped, no answer came
/// and the model is told to assume.
@MainActor
public final class WorkQuestionCenter: ObservableObject {
    /// 30 minutes.
    public static let waitSeconds: TimeInterval = 1_800
    /// The tool's result when no answer came.
    public static let noAnswer = "No answer came from the user. Go with the most sensible assumption, state which one you picked, and keep going."

    @Published public private(set) var pending: [WorkQuestion] = []
    public var waitSeconds = WorkQuestionCenter.waitSeconds
    private var continuations: [UUID: CheckedContinuation<String?, Never>] = [:]

    public init() {}

    public func question(jobID: String) -> WorkQuestion? { pending.first { $0.jobID == jobID } }
    public func question(threadKey: String) -> WorkQuestion? { pending.first { $0.threadKey == threadKey } }

    /// Waits for the person. Nil means no answer came.
    public func ask(threadKey: String, jobID: String?, title: String, question: String, choices: [String]) async -> String? {
        let item = WorkQuestion(id: UUID(), threadKey: threadKey, jobID: jobID, title: title, question: question, choices: choices)
        let seconds = waitSeconds
        let timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finish(item.id, answer: nil)
        }
        defer { timeout.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.append(item)
                continuations[item.id] = continuation
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.finish(item.id, answer: nil) }
        }
    }

    public func answer(_ id: UUID, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        finish(id, answer: trimmed)
    }

    public func dismiss(_ id: UUID) { finish(id, answer: nil) }

    public func cancel(threadKey: String) {
        for item in pending where item.threadKey == threadKey { finish(item.id, answer: nil) }
    }

    private func finish(_ id: UUID, answer: String?) {
        pending.removeAll { $0.id == id }
        continuations.removeValue(forKey: id)?.resume(returning: answer)
    }
}

extension WorkFeature {
    /// `ask_user`, in a job or Helpii turn. Up to six `choices` are read when the model gives them.
    func askUser(_ input: JSONValue, threadKey: String?) async -> ToolRunResult {
        let question = input["question"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let threadKey, !question.isEmpty else {
            return ToolRunResult(content: ToolResults.status("error", message: "ask_user needs one question."), isError: true)
        }
        let job = jobs.jobID(forThread: threadKey)
        let title = jobs.request(threadKey: threadKey)?.title ?? "A job"
        let choices = Array((input["choices"]?.arrayValue ?? []).compactMap(\.stringValue).prefix(6))
        jobs.showQuestion(threadKey: threadKey, question: question, choices: choices)
        if let job {
            jobs.tasks[job]?.latestActivityText = question
        }
        platform.chimes.playJob(.needsYou)
        showNotice?(question, 10)
        home.refresh()
        let answer = await jobs.questions.ask(threadKey: threadKey, jobID: job, title: title, question: question, choices: choices)
        if let job {
            jobs.tasks[job]?.latestActivityText = JobCopyWorking.line
        }
        home.refresh()
        return ToolRunResult(content: .string(answer ?? WorkQuestionCenter.noAnswer))
    }
}
