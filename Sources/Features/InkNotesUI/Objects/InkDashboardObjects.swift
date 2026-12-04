import HelpiiDesign
import InkNotesKit
import SwiftUI


enum InkDashboardProvisional {
    /// How long a changed value takes to tick over.
    static let tickDuration = 0.6
    /// Delta colour when the change is good.
    static let deltaGoodHex: UInt32 = 0x35A85E
    /// Rows of up to three tiles.
    static func tileColumns(count: Int) -> Int { max(1, min(3, count)) }
    /// Only `Every week` for 10080 is known.
    static let intervalStops = [15, 30, 60, 120, 240, 480, 720, 1440, 10080]
}

/// `HelpiiInkDeltaTag` sorting.
public enum InkDeltaReading: Equatable, Sendable {
    case neutral, good, bad

    public init(delta: String, good: String?) {
        let lowered = delta.lowercased()
        if ["flat", "same", "no change"].contains(where: lowered.contains) {
            self = .neutral
            return
        }
        let goesDown = lowered.hasPrefix("-") || lowered.hasPrefix("\u{2212}") || lowered.hasPrefix("\u{2193}") || lowered.contains("down") || lowered.contains("lower")
        let wantsDown = good?.lowercased() == "down" || good?.lowercased() == "lower"
        self = goesDown == wantsDown ? .good : .bad
    }
}

/// `HelpiiInkTickingNumber`: old to new with `1-(1-t)^3` over the change window.
struct InkTickingNumber: View {
    @Environment(\.inkClock) private var clock
    let block: InkLiveNote.Block
    let value: String

    static func shown(value: String, previous: String?, changedAt: Double?, clock: Double) -> String {
        guard let new = InkNumber(value), let previous, let old = InkNumber(previous), let changedAt else { return value }
        let t = InkEase.progress(clock, from: changedAt, to: changedAt + InkDashboardProvisional.tickDuration)
        guard t < 1 else { return value }
        return new.formatted(old.value + (new.value - old.value) * InkNumber.changeEasing(t))
    }

    var body: some View {
        let document = block.document(at: clock)
        Text(Self.shown(value: value, previous: document.attributes["_was"], changedAt: document.attributes["_changed_at"].flatMap(Double.init), clock: clock))
    }
}

/// `HelpiiInkDeltaTag`: semibold 15, bad `#C2410C`, neutral `#6B7285`.
struct InkDeltaTag: View {
    let delta: String
    let good: String?

    var body: some View {
        let hex: UInt32 = switch InkDeltaReading(delta: delta, good: good) {
        case .neutral: 0x6B7285
        case .bad: 0xC2410C
        case .good: InkDashboardProvisional.deltaGoodHex
        }
        Text(delta).font(.system(size: 15, weight: .semibold)).foregroundColor(Color(inkHex: hex)).lineLimit(1)
    }
}

/// The hand 15 label and 19 value most dashboard rows share.
private struct InkTileHeader: View {
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block
    var value: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            InkLine(words: block.words, font: InkFont.hand(15), color: style.quiet)
            Spacer(minLength: 6)
            if let value { InkTickingNumber(block: block, value: value).font(InkFont.hand(19)).foregroundColor(style.ink) }
        }
    }
}

private struct InkTileNote: View {
    @Environment(\.inkStyle) private var style
    let text: String?

    var body: some View {
        if let text { Text(inkPlain(text)).font(InkFont.hand(14)).foregroundColor(style.quiet) }
    }
}

/// `HelpiiInkSpark`, `HelpiiInkSparkLine`: stroke 1.2, end dot, dashed goal, new points draw in.
struct InkSparkView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.document(at: clock)
        let series = InkSeries(value.attribute("values", "points", "data", "series") ?? "")
        let unit = value.attributes["unit"] ?? ""
        let last = series.numbers.last?.formatted()
        let old = (value.attributes["_prev_values"] ?? value.attributes["_prev_points"] ?? value.attributes["_prev_data"] ?? value.attributes["_prev_series"]).map { InkSeries($0).values } ?? []
        let change = value.attributes["_changed_at"].flatMap(Double.init)
        VStack(alignment: .leading, spacing: 2) {
            InkTileHeader(block: block, value: last.map { $0 + unit })
            InkSparkLine(values: series.values, goal: value.attributes["goal"].flatMap { InkNumber($0)?.value }, added: InkSeries.change(from: old, to: series.values).added, drawIn: change.map { InkEase.progress(clock, from: $0, to: $0 + 0.4) } ?? 1, color: style.ink)
                .frame(height: 34)
            if let delta = value.attributes["delta"] { InkDeltaTag(delta: delta, good: value.attributes["good"]) }
            InkTileNote(text: value.attributes["note"])
        }
        .inkLanding(block.landsAt)
    }
}

struct InkSparkLine: View {
    let values: [Double]
    var goal: Double?
    var added = 0
    var drawIn = 1.0
    var color: Color

    static func points(values: [Double], goal: Double?, in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return values.isEmpty ? [] : [CGPoint(x: size.width / 2, y: size.height / 2)] }
        let all = values + (goal.map { [$0] } ?? [])
        let low = all.min() ?? 0
        let span = max(0.0001, (all.max() ?? 1) - low)
        return values.enumerated().map { index, value in
            CGPoint(x: size.width * CGFloat(index) / CGFloat(values.count - 1), y: size.height - size.height * CGFloat((value - low) / span))
        }
    }

    var body: some View {
        Canvas { context, size in
            let inset = CGSize(width: size.width - 6, height: size.height - 6)
            context.translateBy(x: 3, y: 3)
            let points = Self.points(values: values, goal: goal, in: inset)
            guard let lastPoint = points.last else { return }
            var path = Path()
            path.addLines(points)
            let settled = points.count > 1 ? Double(max(0, points.count - 1 - added)) / Double(points.count - 1) : 1
            let end = settled + (1 - settled) * drawIn
            context.stroke(path.trimmedPath(from: 0, to: end), with: .color(color), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            if let goal {
                let all = values + [goal]
                let low = all.min() ?? 0
                let span = max(0.0001, (all.max() ?? 1) - low)
                let y = inset.height - inset.height * CGFloat((goal - low) / span)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: inset.width, y: y))
                context.stroke(line, with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))
            }
            if drawIn >= 1 {
                context.fill(Path(ellipseIn: CGRect(x: lastPoint.x - 2.5, y: lastPoint.y - 2.5, width: 5, height: 5)), with: .color(color))
            }
        }
    }
}

/// Status colours. ok `#35A85E`, watch `#F2A532`, bad `#E5484D`, off `#A9AEBA`.
extension InkStatusState {
    var lampHex: UInt32 {
        switch self {
        case .ok: 0x35A85E
        case .watch: 0xF2A532
        case .bad: 0xE5484D
        case .off: 0xA9AEBA
        }
    }
}

/// `HelpiiInkLamp`: ring 2 at 9 and 1.1 at 15, glass `#FFFDF6` 0.85, stroke 1.4, size 11.
struct InkLamp: View {
    let state: InkStatusState

    var body: some View {
        ZStack {
            Circle().stroke(Color(inkHex: state.lampHex).opacity(0.35), lineWidth: 1.1).frame(width: 15, height: 15)
            Circle().fill(Color(inkHex: state.lampHex)).frame(width: 9, height: 9)
            Circle().stroke(Color(inkHex: 0xFFFDF6, opacity: 0.85), lineWidth: 1.4).frame(width: 11, height: 11)
        }
    }
}

/// `HelpiiInkStatusBoard`: lamps with a word stamp 19 heavy rotate -2.
struct InkStatusBoard: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let group: InkGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(group.blocks) { block in
                let value = block.document(at: clock)
                let state = InkStatusState(word: value.attribute("state", "status", "value") ?? "")
                HStack(spacing: 8) {
                    InkLamp(state: state)
                    VStack(alignment: .leading, spacing: 0) {
                        InkLine(words: block.words, font: InkFont.hand(16))
                        InkTileNote(text: value.attributes["note"])
                    }
                    Spacer(minLength: 6)
                    Text(state.displayWord)
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundColor(Color(inkHex: state.lampHex))
                        .rotationEffect(.degrees(-2))
                }
                .inkLanding(block.landsAt)
            }
        }
    }
}

/// `HelpiiInkProgressView`: hatched bar.
struct InkProgressView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.document(at: clock)
        let progress = InkProgress(block: value)
        VStack(alignment: .leading, spacing: 3) {
            InkTileHeader(block: block, value: progress.display)
            GeometryReader { proxy in
                let fill = proxy.size.width * CGFloat(progress.fraction ?? 0) * CGFloat(InkEase.progress(clock, from: block.landsAt, to: block.landsAt + InkPenTiming.landWindow))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).stroke(style.ink.opacity(0.8), lineWidth: 1)
                    InkPaperStripes(spacing: 5, width: 1.2)
                        .fill(style.ink.opacity(0.8))
                        .frame(width: fill)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .frame(height: 10)
            InkTileNote(text: value.attributes["note"])
        }
        .accessibilityValue("\(Int(((progress.fraction ?? 0) * 100).rounded())) percent")
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkTallyMarks`: groups of five with a slash; +N for new.
struct InkTallyView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    /// Bundles of five, then the leftover strokes.
    static func bundles(_ count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return Array(repeating: 5, count: count / 5) + (count % 5 > 0 ? [count % 5] : [])
    }

    var body: some View {
        let value = block.document(at: clock)
        let count = value.attribute("value", "count").flatMap { InkNumber($0).map { Int($0.value) } } ?? 0
        let of = value.attributes["of"]
        let new = value.attributes["new"].flatMap { InkNumber($0).map { Int($0.value) } }
        VStack(alignment: .leading, spacing: 3) {
            InkLine(words: block.words, font: InkFont.hand(18))
            HStack(alignment: .center, spacing: 8) {
                ForEach(Array(Self.bundles(min(count, 200)).enumerated()), id: \.offset) { _, strokes in
                    InkTallyBundle(strokes: strokes, color: style.ink)
                }
                if let new, new > 0 {
                    Text("+\(new)").font(.system(size: 14, weight: .semibold)).foregroundColor(style.fresh)
                }
                if let of { Text("of " + of).font(InkFont.hand(14)).foregroundColor(style.quiet) }
            }
            InkTileNote(text: value.attributes["note"])
        }
        .inkLanding(block.landsAt)
    }
}

private struct InkTallyBundle: View {
    let strokes: Int
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            let shown = min(strokes, 4)
            for index in 0..<shown {
                let x = 2 + CGFloat(index) * 7
                path.move(to: CGPoint(x: x, y: 1))
                path.addLine(to: CGPoint(x: x + 0.6, y: size.height - 1))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.2)
            if strokes >= 5 {
                var slash = Path()
                slash.move(to: CGPoint(x: 0, y: size.height - 3))
                slash.addLine(to: CGPoint(x: size.width, y: 3))
                context.stroke(slash, with: .color(color), lineWidth: 1.7)
            }
        }
        .frame(width: strokes >= 5 ? 35 : CGFloat(strokes) * 9, height: 20)
    }
}

/// `HelpiiInkStreakBoxes`: box stroke 1.2, done circle, size 17. `N days in a row`.
struct InkStreakView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    static func caption(count: Int, unit: String?) -> String {
        if let unit, !unit.isEmpty { return "\(count) \(unit) in a row" }
        return count == 1 ? "1 day in a row" : "\(count) days in a row"
    }

    /// The run of done days at the end, skipped days and today not breaking it.
    static func trailingDone(_ days: [InkStreakDay]) -> Int {
        var count = 0
        for day in days.reversed() {
            switch day {
            case .done: count += 1
            case .skipped, .today, .upcoming: continue
            case .missed: return count
            }
        }
        return count
    }

    var body: some View {
        let value = block.document(at: clock)
        let days = InkStreakDay.parse(value.attribute("days", "marks") ?? "")
        let count = value.attributes["count"].flatMap { InkNumber($0).map { Int($0.value) } } ?? Self.trailingDone(days)
        VStack(alignment: .leading, spacing: 3) {
            InkLine(words: block.words, font: InkFont.hand(15), color: style.quiet)
            HStack(spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in box(day) }
            }
            Text(Self.caption(count: count, unit: value.attributes["unit"])).font(InkFont.hand(14)).foregroundColor(style.ink)
            InkTileNote(text: value.attributes["note"])
        }
        .inkLanding(block.landsAt)
    }

    @ViewBuilder
    private func box(_ day: InkStreakDay) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .stroke(style.ink.opacity(day == .upcoming ? 0.3 : 0.8), style: StrokeStyle(lineWidth: 1.2, dash: day == .today ? [2, 2] : []))
            switch day {
            case .done: Circle().fill(style.fresh.opacity(0.45)).padding(2.5)
            case .missed: InkCrossOut(color: Color(inkHex: 0xC2410C))
            case .skipped: Rectangle().fill(style.quiet).frame(height: 1).padding(.horizontal, 3)
            case .today, .upcoming: EmptyView()
            }
        }
        .frame(width: 17, height: 17)
    }
}

/// `HelpiiInkCountdown`: calendar page width 64, ring 0.75 stroke 2, big rounded 28/22/13.
struct InkCountdownView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkNow) private var now
    let block: InkLiveNote.Block

    var body: some View {
        let value = block.document(at: clock)
        let date = value.attribute("to", "at").flatMap { InkDates.parse($0, now: now()) }
        let remaining = date.map { InkRemaining(to: $0, now: now()) }
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text(remaining?.big ?? "?")
                    .font(InkFont.number((remaining?.big.count ?? 1) > 3 ? 22 : 28))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(remaining.map { $0.isPast ? "past due" : $0.unit } ?? "")
                    .font(InkFont.number(13, weight: .regular))
                    .lineLimit(1)
            }
            .foregroundColor(remaining?.isPast == true ? Color(inkHex: 0xC2410C) : style.ink)
            .frame(width: 64, height: 58)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.7)))
            .overlay {
                if remaining?.isClose == true {
                    HelpiiHandRingShape(seed: 3).stroke(style.fresh.opacity(0.75), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).padding(-3)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                InkLine(words: block.words, font: InkFont.hand(18))
                InkTileNote(text: value.attributes["note"])
            }
            Spacer(minLength: 0)
        }
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkPipelineView`: boxes joined by hand arrows.
struct InkPipelineView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    var body: some View {
        let stages = InkPipeline(block: block.document(at: clock)).stages
        HStack(alignment: .top, spacing: 2) {
            ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                if index > 0 {
                    InkArrowStroke().stroke(style.quiet, lineWidth: 0.9).frame(width: 16, height: 10).padding(.top, 8)
                }
                VStack(spacing: 2) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).stroke(style.ink.opacity(0.55), lineWidth: 0.9)
                        if stage.mark == .now { RoundedRectangle(cornerRadius: 4).fill(style.fresh.opacity(0.2)) }
                        if stage.mark == .done { InkTick(color: style.ink) }
                        if let value = stage.value {
                            Text(value).font(InkFont.number(11)).foregroundColor(style.ink).minimumScaleFactor(0.5).lineLimit(1)
                        }
                    }
                    .frame(width: 26, height: 22)
                    Text(inkPlain(stage.name)).font(InkFont.hand(12)).foregroundColor(style.ink).lineLimit(2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 100)
            }
            Spacer(minLength: 0)
        }
        .inkLanding(block.landsAt)
    }
}

struct InkArrowStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + 0.6))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY - 0.3), control: CGPoint(x: rect.midX, y: rect.midY - 1.2))
        path.move(to: CGPoint(x: rect.maxX - 4, y: rect.midY - 3))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY - 0.3))
        path.addLine(to: CGPoint(x: rect.maxX - 4, y: rect.midY + 2.6))
        return path
    }
}

/// `HelpiiInkRunStamp`: `RUN n`, oval stamp, `next: `, and the routine's own controls.
struct InkRunView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var isEditing = false

    static func state(_ routine: InkRoutineControl?) -> String? {
        guard let routine else { return nil }
        if routine.isRunning { return "running now" }
        if routine.isPausedAfterFailures { return "paused after 3 failed runs" }
        if routine.isPaused { return "paused" }
        return nil
    }

    var body: some View {
        let line = InkRunLine(block: block.document(at: clock))
        let routine = actions.routines().first
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("RUN " + (line.number.map(String.init) ?? ""))
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(style.fresh)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(HelpiiHandRingShape(seed: line.number ?? 1).stroke(style.fresh.opacity(0.55), style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)))
                    .rotationEffect(.degrees(-3))
                if let at = line.at { Text(at).font(InkFont.hand(14)).foregroundColor(style.quiet) }
                if let next = line.next { Text("next: " + next).font(InkFont.hand(14)).foregroundColor(style.quiet) }
                if let state = Self.state(routine) {
                    Text(state).font(InkFont.hand(14)).foregroundColor(routine?.isPausedAfterFailures == true ? Color(inkHex: 0xB4541A) : style.quiet)
                }
                Spacer(minLength: 0)
                if routine != nil {
                    Button(isEditing ? "Done editing the routine" : "Edit the routine") {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { isEditing.toggle() }
                    }
                    .buttonStyle(.plain)
                    .font(InkFont.hand(13))
                    .foregroundColor(style.fresh)
                }
            }
            InkTileNote(text: line.note)
            if isEditing, let routine { InkRoutineEditor(routine: routine) }
        }
        .inkLanding(block.landsAt)
    }
}

/// `HelpiiInkRoutineEditor`: box corner 9, fill 0.035, stroke 0.09, `HOW OFTEN` bold tracked.
struct InkRoutineEditor: View {
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let routine: InkRoutineControl

    /// 10080 minutes reads `Every week`.
    static func intervalWords(_ minutes: Int) -> String {
        switch minutes {
        case 10080: "Every week"
        case 1440: "Every day"
        case let value where value % 60 == 0: value == 60 ? "Every hour" : "Every \(value / 60) hours"
        default: "Every \(minutes) minutes"
        }
    }

    static func stopIndex(for minutes: Int) -> Int {
        let stops = InkDashboardProvisional.intervalStops
        return stops.indices.min { abs(stops[$0] - minutes) < abs(stops[$1] - minutes) } ?? 0
    }

    static func ranWords(_ count: Int) -> String { "ran \(count) \(count == 1 ? "time" : "times")" }

    var body: some View {
        let stops = InkDashboardProvisional.intervalStops
        VStack(alignment: .leading, spacing: 8) {
            Text(routine.title.isEmpty ? "Routine" : routine.title).font(InkFont.hand(16))
            Text("HOW OFTEN").font(.system(size: 9, weight: .bold)).tracking(1).foregroundColor(style.quiet)
            Slider(value: Binding(
                get: { Double(Self.stopIndex(for: routine.intervalMinutes)) },
                set: { actions.setRoutineInterval(routine.id, stops[Int($0.rounded())]) }
            ), in: 0...Double(stops.count - 1), step: 1)
            Text(Self.intervalWords(routine.intervalMinutes)).font(InkFont.hand(14))
            HStack(spacing: 8) {
                Button(routine.isPaused ? "Turn \(routine.title) back on" : "Pause \(routine.title)") {
                    actions.setRoutinePaused(routine.id, !routine.isPaused)
                }
                Button(routine.isRunning ? "Running" : "Run now") { actions.runRoutineNow(routine.id) }
                    .disabled(routine.isRunning)
                Spacer()
                Text(Self.ranWords(routine.runCount)).font(InkFont.hand(13)).foregroundColor(style.quiet)
            }
            .buttonStyle(.plain)
            .font(InkFont.hand(14))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 9).fill(style.ink.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(style.ink.opacity(0.09)))
    }
}

/// `HelpiiInkTiles`, look `ruled`, `ink` or `tape`. Tape colours `#F6C6CF`, `#FFE07D`, `#C3D0FF`, rotates -1.6, 1.1,
/// -0.8..
struct InkTilesView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let group: InkGroup

    static let tapeHex: [UInt32] = [0xF6C6CF, 0xFFE07D, 0xC3D0FF]
    static let tapeRotation: [Double] = [-1.6, 1.1, -0.8]

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: InkDashboardProvisional.tileColumns(count: group.blocks.count))
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(Array(group.blocks.enumerated()), id: \.element.id) { index, block in
                tile(block, index: index)
            }
        }
    }

    private func tile(_ block: InkLiveNote.Block, index: Int) -> some View {
        let look = block.stamp(at: clock).value.attributes["look"]
        // A block that is itself `tiles` has no object of its own to recurse into; its text and rows stand in.
        let kind = block.stamp(at: clock).value.kind
        return InkBlockBody(group: InkGroup(kind: kind == .tiles ? (block.items.isEmpty ? .paragraph : .list) : kind, blocks: [block]))
            .environment(\.inkContentWidth, 120)
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 4).fill(look == "ink" ? style.ink.opacity(0.05) : Color.white.opacity(0.55)))
            .overlay(alignment: .top) {
                if look == "tape" {
                    Rectangle()
                        .fill(Color(inkHex: Self.tapeHex[index % 3], opacity: 0.8))
                        .frame(width: 34, height: 9)
                        .rotationEffect(.degrees(Self.tapeRotation[index % 3]))
                        .offset(y: -4)
                }
            }
            .shadow(color: .black.opacity(0.08), radius: 2, x: 0, y: 1)
    }
}

/// `HelpiiInkQuiet`: stamp `ALL QUIET`, rotate -6, breathing circle.
struct InkQuietView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    let block: InkLiveNote.Block

    static func detail(_ value: InkDocument.Block) -> String {
        var parts: [String] = []
        if let since = value.attributes["since"] { parts.append("nothing new since " + since) }
        if let checked = value.attribute("checked", "at") { parts.append("checked " + checked) }
        if let sources = value.attributes["sources"] { parts.append(sources + " sources") }
        if let runs = value.attribute("runs", "streak") { parts.append(runs + " quiet runs in a row") }
        return parts.joined(separator: " \u{00B7} ")
    }

    var body: some View {
        let value = block.stamp(at: clock).value
        let t = InkEase.progress(clock, from: block.landsAt, to: block.landsAt + 0.35)
        let breath = 0.95 + 0.05 * sin(clock.truncatingRemainder(dividingBy: 5) / 5 * 2 * .pi)
        HStack(spacing: 10) {
            Circle().stroke(style.quiet.opacity(0.45), lineWidth: 1.2).frame(width: 18, height: 18).scaleEffect(clock.isFinite && clock < 1e12 ? breath : 1)
            Text("ALL QUIET")
                .font(.system(size: 13, weight: .heavy))
                .foregroundColor(style.quiet)
                .padding(.horizontal, 6)
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(style.quiet))
                .rotationEffect(.degrees(-6))
                .scaleEffect(1 + 0.3 * (1 - InkEase.back(t)))
            VStack(alignment: .leading, spacing: 1) {
                InkLine(words: block.words, font: InkFont.hand(15))
                Text(Self.detail(value)).font(InkFont.hand(12)).foregroundColor(style.quiet)
            }
            Spacer(minLength: 0)
        }
        .opacity(min(1, t * 2.5))
    }
}
