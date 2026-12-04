/// A host action found in this turn's marks.
public struct ProgramAction: Sendable, Equatable, Codable {
    public var role: String
    public var x: Double
    public var y: Double
    public var r: Double
    public var box: [Double]?
    public var label: String?
    public var text: String?
    public var line: Int
    public var i: Int

    public init(
        role: String, x: Double, y: Double, r: Double, box: [Double]?, label: String?, text: String?, line: Int, i: Int
    ) {
        self.role = role
        self.x = x
        self.y = y
        self.r = r
        self.box = box
        self.label = label
        self.text = text
        self.line = line
        self.i = i
    }
}

/// The result of `feed`: what the complete part of the program holds so far.
public struct ProgramAnalysis: Sendable, Equatable, Codable {
    public var lines: [String]
    public var actions: [ProgramAction]
    public var marks: Int
    public var inked: Int
    public var picture: Bool
    public var firstLine: Int
    /// Appears as soon as the analysis run hits it, even before `done`.
    public var error: String?
    public var warnings: [String]
    public var pointingLines: [Int]
    public var cardLines: [Int]

    private static let minimumSketchStrokes = 3  // a free sketch of a few strokes is a picture

    public init(run: ProgramRun, firstLine: Int, turnFirstMark: Int) {
        let marks = run.output.marks
        let says = run.output.says
        lines = says.map(\.text)
        self.marks = marks.count
        self.firstLine = firstLine
        error = run.error
        warnings = Array(run.output.warnings.prefix(PacingConstants.reportedWarningLimit))
        inked = marks.lazy.filter { !$0.isHostSpot }.count

        let classes = ScreenClassification.lineClasses(marks: marks, says: says, turnFirstMark: turnFirstMark)
        pointingLines = classes.pointing
        cardLines = classes.cards

        let sketchStrokes = marks.lazy.filter { mark in
            if mark.isHostSpot || mark.pointsAtScreen { return false }
            if let role = mark.role, ScreenClassification.notAPictureRoles.contains(role) { return false }
            switch mark.shape {
            case .text, .highlight:
                return false
            default:
                return true
            }
        }.count
        picture =
            marks.contains { $0.isCardMark && !$0.isSourcePlate } || sketchStrokes >= Self.minimumSketchStrokes

        actions = []
        for (index, mark) in marks.enumerated() where index >= turnFirstMark {
            if let action = Self.action(for: mark, index: index, says: says) { actions.append(action) }
        }
    }

    private static func action(for mark: PacedMark, index: Int, says: [ProgramSay]) -> ProgramAction? {
        let line = BeatRule.beat(ofMark: index, says: says)
        let x = mark.at?.x ?? 0
        let y = mark.at?.y ?? 0
        switch mark.shape {
        case .image:
            if let query = mark.action.query, !query.isEmpty {
                return ProgramAction(
                    role: MarkRole.photo.rawValue, x: x, y: y, r: 0, box: mark.action.box, label: nil, text: query,
                    line: line, i: index)
            }
        case .text:
            if let link = mark.action.link, !link.isEmpty {
                return ProgramAction(
                    role: "link", x: x, y: y, r: 0, box: nil, label: nil, text: link, line: line, i: index)
            }
        default:
            break
        }
        guard let role = mark.role, ScreenClassification.hostActionRoles.contains(role) else { return nil }
        return ProgramAction(
            role: role.rawValue, x: x, y: y, r: mark.action.ring ?? 0, box: mark.action.box,
            label: mark.action.label.flatMap { $0.isEmpty ? nil : $0 }, text: mark.action.payload, line: line, i: index)
    }
}
