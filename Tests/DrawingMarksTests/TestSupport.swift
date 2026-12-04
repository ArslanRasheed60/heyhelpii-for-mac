import CoreGraphics
import Foundation
@testable import DrawingMarks

func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

func nearPoint(_ p: CGPoint?, _ x: Double, _ y: Double, _ tolerance: Double = 1e-9) -> Bool {
    guard let p else { return false }
    return near(Double(p.x), x, tolerance) && near(Double(p.y), y, tolerance)
}

func nearBox(_ b: Box?, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ tolerance: Double = 1e-9) -> Bool {
    guard let b else { return false }
    return near(b.x, x, tolerance) && near(b.y, y, tolerance) && near(b.w, w, tolerance) && near(b.h, h, tolerance)
}

func nearList(_ list: [CGPoint]?, _ expected: [[Double]], _ tolerance: Double = 1e-9) -> Bool {
    guard let list, list.count == expected.count else { return false }
    return zip(list, expected).allSatisfy { nearPoint($0.0, $0.1[0], $0.1[1], tolerance) }
}

func pts(_ pairs: [[Double]]) -> [CGPoint] { pairs.map { CGPoint(x: $0[0], y: $0[1]) } }

/// The stub's metrics with a different line box, for what depends on it.
struct LineBoxMeasure: TextMeasuring {
    var heightPerSize: Double

    func width(of text: String, family: String, size: Double, weight: Int) -> Double {
        EstimatedTextMeasure().width(of: text, family: family, size: size, weight: weight)
    }

    func box(of d: TextDescription) -> Box {
        var b = EstimatedTextMeasure().box(of: d)
        b.h = d.size * heightPerSize * Double(Swift.max(1, d.lines.count))
        return b
    }
}

func makeCanvas(unit: Double = 1, ink: String? = "#3380FF", host: CanvasHost = CanvasHost()) -> MarkCanvas {
    MarkCanvas(config: CanvasConfig(width: 1280, height: 800, unitPoints: unit, ink: ink), host: host)
}

/// A program as the runtime would feed it: each statement's text and the marks it made.
struct ScriptedProgram {
    var canvas: MarkCanvas
    var code = ""
    var statements: [ProgramText.Statement] = []

    init(canvas: MarkCanvas) { self.canvas = canvas }

    mutating func run(_ text: String, _ body: (inout MarkCanvas) throws -> Void = { _ in }) rethrows {
        let start = code.utf16.count
        code += text
        let first = canvas.marks.count
        try body(&canvas)
        statements.append(ProgramText.Statement(start: start, end: code.utf16.count, firstMark: first, endMark: canvas.marks.count))
        code += "\n"
    }

    /// The board after drawing the whole program on the engine's own schedule.
    func drawnWhole() -> DrawingBoard {
        var board = DrawingBoard(config: canvas.config, host: canvas.host)
        board.program = ProgramText(code: code, statements: statements)
        board.says = canvas.says
        board.loadWhole(canvas.marks)
        _ = board.drawWhole()
        return board
    }
}

/// The board after drawing a program's marks with no statements to name them.
func drawn(_ canvas: MarkCanvas) -> DrawingBoard {
    var board = DrawingBoard(config: canvas.config, host: canvas.host)
    board.says = canvas.says
    board.loadWhole(canvas.marks)
    _ = board.drawWhole()
    return board
}

func inkNodes(_ nodes: [PaintNode]) -> [InkNode] {
    nodes.compactMap { if case .ink(let n) = $0.content { return n } else { return nil } }
}

func textNode(_ nodes: [PaintNode]) -> TextNode? { nodes.compactMap(\.textNode).first }
