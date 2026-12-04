import DrawingMarks
import DrawingPacing
import Foundation
@testable import DrawingProgram

let canvas = CanvasConfig(width: 1280, height: 800)

func run(_ code: String, host: CanvasHost = CanvasHost(), limits: ProgramLimits = ProgramLimits()) -> DrawingProgram.Result {
    DrawingProgram.run(code, environment: JSProgramEvaluator.Environment(config: canvas, host: host, limits: limits))
}

/// Runs `code`, then returns the value of a JSON expression over what it left behind, as the program would see it.
func value(_ code: String, _ expression: String) -> MarkValue? {
    let holder = run(code + "\nnoted(JSON.stringify(\(expression)))\n")
    guard holder.error == nil, let text = holder.directives.last?.value.asString else {
        Issue.record("program failed: \(holder.error ?? "no value")")
        return nil
    }
    return try? ProgramWire.parse(text)
}

func marks(_ result: DrawingProgram.Result, kind: MarkKind) -> [Mark] { result.marks.filter { $0.kind == kind } }

func streamOptions() -> StreamOptions { StreamOptions(w: 1280, h: 800, width: 1280) }

func releases(_ effects: [DrawingSessionEffect]) -> [MarkRelease] {
    effects.compactMap { if case .release(let release) = $0 { return release } else { return nil } }
}

import Testing
