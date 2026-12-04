import Foundation

/// One run of a repeating job.
public struct RoutineRunContext: Sendable, Equatable {
    public var name: String
    public var runNumber: Int
    public var previousNotePath: String?

    public init(name: String, runNumber: Int, previousNotePath: String? = nil) {
        self.name = name
        self.runNumber = runNumber
        self.previousNotePath = previousNotePath
    }
}

public enum RoutinePrompt {
    public static func runNote(_ run: RoutineRunContext) -> String {
        var lines = ["[Routine \"\(run.name)\" run #\(run.runNumber)]"]
        if run.runNumber <= 1 {
            lines.append("This is the first run. Do everything the task asks.")
        } else {
            lines.append("This is a later run. Report only what is new since the last one. If nothing changed, say so in one line and mark the answer quiet.")
        }
        lines.append("If this run retried after a failure, never repeat an external action that already succeeded.")
        lines.append("Do not emit a <ROUTINE> block. The app has already registered this routine.")
        if let path = run.previousNotePath { lines.append("The page the last run left is at \(path).") }
        return lines.joined(separator: "\n")
    }
}
