/// What points at the screen and what is a card.
public enum ScreenClassification {
    public static let pointingRoles: Set<MarkRole> = [
        .point, .target, .hover, .type, .ring, .frame, .underline, .check, .cross, .strike, .scroll, .label, .num,
        .connect, .trace,
    ]

    public static let notAPictureRoles: Set<MarkRole> = [
        .cheer, .source, .key, .tie, .sfx, .button, .type, .copy, .open, .handoff,
    ]

    public static let hostActionRoles: Set<MarkRole> = [
        .point, .target, .hover, .type, .copy, .open, .handoff, .button, .tourJob, .tourTuck, .tourAsks, .tourNotch,
        .tourFade,
    ]

    public static func pointsAtScreen(_ mark: PacedMark) -> Bool {
        if case .highlight = mark.shape { return true }
        return mark.role.map(pointingRoles.contains) ?? false
    }

    public static func isCardMark(_ mark: PacedMark) -> Bool {
        if mark.role == .paper || mark.role == .photo || mark.hasStage { return true }
        switch mark.shape {
        case .image:
            return mark.role != .source
        case .scene3d, .part3d, .label3d:
            return true
        default:
            return false
        }
    }

    /// `nil` with no card. The box centre has to sit within 12 units of a card's box, so tape and a title can stick out.
    public static func onCardTest(cardBoxes: [CanvasBox]) -> (@Sendable (CanvasBox) -> Bool)? {
        guard !cardBoxes.isEmpty else { return nil }
        let margin = PacingConstants.onCardMargin
        return { box in
            let center = box.center
            return cardBoxes.contains { card in
                center.x >= card.minX - margin && center.x <= card.maxX + margin
                    && center.y >= card.minY - margin && center.y <= card.maxY + margin
            }
        }
    }

    /// Which of this turn's lines point at the screen and which draw on a card. A line can be both. Lines follow the
    /// bridge's beat rule.
    public static func lineClasses(
        marks: [PacedMark], says: [ProgramSay], turnFirstMark: Int
    ) -> (pointing: [Int], cards: [Int]) {
        let cardBoxes = marks.filter(isCardMark).compactMap(\.box)
        let onCard = onCardTest(cardBoxes: cardBoxes)
        var pointing = Set<Int>()
        var cards = Set<Int>()
        for (index, mark) in marks.enumerated() where index >= turnFirstMark {
            let line = BeatRule.beat(ofMark: index, says: says)
            if isCardMark(mark) {
                cards.insert(line)
                continue
            }
            guard pointsAtScreen(mark) else { continue }
            if let box = mark.box, onCard?(box) == true {
                cards.insert(line)
            } else {
                pointing.insert(line)
            }
        }
        return (pointing.sorted(), cards.sorted())
    }

    public static func shouldReleaseLine(
        _ k: Int,
        screenChanged: Bool,
        pointedBeforeScreenChange: Bool,
        pointingLines: Set<Int>,
        cardLines: Set<Int>
    ) -> Bool {
        guard screenChanged else { return true }
        if pointingLines.contains(k) { return false }
        guard pointedBeforeScreenChange else { return true }
        return cardLines.contains(k)
    }
}

extension PacedMark {
    public var pointsAtScreen: Bool { ScreenClassification.pointsAtScreen(self) }
    public var isCardMark: Bool { ScreenClassification.isCardMark(self) }
}
