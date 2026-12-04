import HelpiiDesign
import AppKit
import AVFoundation
import InkNotesKit
import SwiftUI


/// Splits an `a | b | c` attribute.
func inkOptions(_ text: String?) -> [String] {
    guard let text else { return [] }
    return text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// `HelpiiInkBlankLine`: dotted, 0.4 opacity, 0.1/3.5, 1.2..
struct InkBlankLine: View {
    var color: Color

    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: geometry.size.height / 2))
                path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height / 2))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.1, 3.5]))
            .foregroundColor(color.opacity(0.4))
        }
        .frame(height: 2)
    }
}

/// `HelpiiInkInlineAnswerField`. Send capsule 12, disabled 0.5.
struct InkInlineAnswerField: View {
    var placeholder = "Type your answer"
    var color: Color
    var onSend: (String) -> Void
    @ViewState private var text = ""

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 2) {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(InkFont.hand(16))
                    .onSubmit(send)
                InkBlankLine(color: color)
            }
            let isEmpty = text.trimmingCharacters(in: .whitespaces).isEmpty
            Button("Send", action: send)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(color))
                .opacity(isEmpty ? 0.5 : 1)
                .disabled(isEmpty)
        }
    }

    private func send() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onSend(trimmed)
        text = ""
    }
}

/// `HelpiiInkFilePicker`: files yes, directories no, single, activates the app, `runModal`.
enum InkFilePicker {
    @MainActor
    static func chooseFile() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp?.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// A `HelpiiPaperGelButton` at the object's height. Primary actions are blue, secondary white, read at.
struct InkPillButton: View {
    let title: String
    var filled = false
    var gel: InkPaperGelButton.Gel?
    var height: CGFloat = 28
    var fontSize: CGFloat = 12.5
    var isDisabled = false
    var action: () -> Void

    var body: some View {
        InkPaperGelButton(title: title, gel: gel ?? (filled ? .blue : .white), height: height, horizontalPadding: 12, fontSize: fontSize, action: action)
            .lineLimit(1)
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.5 : 1)
    }
}

struct InkQuestionView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x8A5300)

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("needs you").font(InkFont.hand(17).weight(.semibold)).foregroundColor(Self.ink)
                Spacer()
                if let since = value.attribute("since", "asked") {
                    Text("waiting since \(since)").font(InkFont.hand(14)).foregroundColor(Self.ink.opacity(0.75))
                }
            }
            InkLine(words: block.words, font: InkFont.hand(20), color: Self.ink)
                .fixedSize(horizontal: false, vertical: true)
            answers(value)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(inkHex: 0xFFE9B0, opacity: 0.7)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(inkHex: 0xE0A030, opacity: 0.6), lineWidth: 1))
        .inkLanding(block.landsAt)
    }

    @ViewBuilder
    private func answers(_ value: InkDocument.Block) -> some View {
        let options = inkOptions(value.attribute("options", "choices"))
        if !options.isEmpty {
            InkFlowRow(spacing: 6) {
                ForEach(options, id: \.self) { option in
                    InkPillButton(title: option) {
                        actions.perform(InkNoteActions.option(block: value, chosen: option, wasTyped: false))
                    }
                }
            }
            if let other = value.attributes["other"] {
                InkInlineAnswerField(placeholder: other.isEmpty ? "Something else" : other, color: Self.ink) { typed in
                    actions.perform(InkNoteActions.option(block: value, chosen: typed, wasTyped: true))
                }
            }
        } else if let input = value.attributes["input"] {
            InkInlineAnswerField(placeholder: input.isEmpty ? "Type your answer" : input, color: Self.ink) { typed in
                actions.perform(InkNoteActions.option(block: value, chosen: typed, wasTyped: true))
            }
        } else if let file = value.attributes["file"] {
            Button {
                if let path = InkFilePicker.chooseFile() {
                    actions.perform(InkNoteActions.option(block: value, chosen: path, wasTyped: true))
                }
            } label: {
                Label(file.isEmpty ? "Choose file" : file, systemImage: "paperclip")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Self.ink)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                let yes = value.attributes["yes"] ?? "Yes"
                let no = value.attributes["no"] ?? "No"
                let yesLabel = value.attributes["yes_label"] ?? "Yes"
                let noLabel = value.attributes["no_label"] ?? "No"
                InkPillButton(title: yesLabel, filled: true) {
                    actions.perform(InkNoteActions.question(block: value, label: yesLabel, value: yes))
                }
                InkPillButton(title: noLabel) {
                    actions.perform(InkNoteActions.question(block: value, label: noLabel, value: no))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// A wrapping row for buttons and chips.
struct InkFlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews: subviews, width: proposal.width ?? .greatestFiniteMagnitude)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(proposal.width ?? width, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += (rows[last].indices.isEmpty ? 0 : spacing) + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(index)
        }
        return rows
    }
}

struct InkLetterView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    @Environment(\.inkContentWidth) private var width
    let block: InkLiveNote.Block
    @ViewState private var copiedAt: Date?
    @ViewState private var isSending = false

    private static let body = Color(inkHex: 0x2B2620)
    static let tones = ["Shorter", "Warmer", "More formal"]

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if let to = value.attributes["to"] {
                    Text(to).font(InkFont.hand(16)).foregroundColor(Self.body)
                }
                if let subject = value.attributes["subject"] {
                    HStack(spacing: 4) {
                        Text("Subject").font(.system(size: 11, weight: .semibold)).foregroundColor(Self.body.opacity(0.55))
                        Text(subject).font(.system(size: 12.5, weight: .semibold)).foregroundColor(Self.body)
                    }
                }
                Divider()
                InkLine(words: block.words, font: .system(size: width < 360 ? 11.5 : 12.5), color: Self.body, lineSpacing: 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(Color(inkHex: 0xFFFEFA).shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1))
            HStack(spacing: 6) {
                ForEach(inkTones(value), id: \.self) { tone in
                    Button(tone) { actions.perform(InkNoteActions.letterRetone(block: value, tone: tone)) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(style.quiet)
                }
                Spacer()
                InkPillButton(title: isCopied ? "Copied" : "Copy", height: 26, fontSize: 12) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(inkPlain(value.text), forType: .string)
                    copiedAt = Date()
                }
                if value.attributes["send"] != nil {
                    InkPillButton(title: isSending ? "Sending" : "Send", filled: true, height: 26, fontSize: 12, isDisabled: isSending) {
                        isSending = true
                        actions.perform(InkNoteActions.letterSend(block: value))
                    }
                }
            }
        }
        .padding(10)
        .background(
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8).fill(Color(inkHex: 0xE9DCC3))
                InkEnvelopeFlap().fill(Color(inkHex: 0xC9B791)).frame(height: 28)
            })
        .inkLanding(block.landsAt)
    }

    private var isCopied: Bool {
        copiedAt.map { Date().timeIntervalSince($0) < 1.6 } ?? false
    }

    private func inkTones(_ value: InkDocument.Block) -> [String] {
        let custom = inkOptions(value.attributes["tones"])
        return custom.isEmpty ? Self.tones : custom
    }
}

struct InkEnvelopeFlap: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: rect.origin)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// One form field. Spec parse: `Name`, `Name: hint`, `Name: A | B`, `Name: file`.
struct InkFormField: Equatable {
    enum Kind: Equatable {
        case text(hint: String?)
        case choices([String])
        case file
    }

    var name: String
    var kind: Kind

    init(item: InkDocument.Item) {
        name = inkPlain(item.text)
        guard let detail = item.detail.map(inkPlain), !detail.isEmpty else {
            kind = .text(hint: nil)
            return
        }
        if detail.lowercased() == "file" {
            kind = .file
        } else if detail.contains("|") {
            kind = .choices(inkOptions(detail))
        } else {
            kind = .text(hint: detail)
        }
    }
}

/// `HelpiiInkForm`. Paper `#FFFDF8`, ink `#2E2A24`, corner 16, shadow 0.1, rotate -0.2, folder tab 68 x 24.
struct InkFormView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var values: [String: String] = [:]

    private static let ink = Color(inkHex: 0x2E2A24)

    var body: some View {
        let value = block.stamp(at: clock).value
        let fields = value.items.map(InkFormField.init(item:))
        VStack(alignment: .leading, spacing: 10) {
            Text("needs you").font(InkFont.hand(17)).foregroundColor(Color(inkHex: 0xB86A00))
            InkLine(words: block.words, font: InkFont.hand(20), color: Self.ink)
            ForEach(fields, id: \.name) { field($0) }
            HStack(spacing: 8) {
                InkPillButton(title: value.attributes["submit"] ?? "Here are my answers", filled: true) {
                    actions.perform(InkNoteActions.form(block: value, answers: answers(fields), usedBestGuess: false))
                    actions.track("form_sent", ["filled": String(answers(fields).filter { !$0.value.isEmpty }.count), "best_guess": "false"])
                }
                InkPillButton(title: value.attributes["defaults_label"] ?? "Use your best guess") {
                    actions.perform(InkNoteActions.form(block: value, answers: answers(fields), usedBestGuess: true))
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(inkHex: 0xFFFDF8)))
        .overlay(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(Color(inkHex: 0xF2E6CD)).frame(width: 68, height: 24).offset(x: 14, y: -12)
        }
        .shadow(color: .black.opacity(0.1), radius: 4, x: 0, y: 2)
        .rotationEffect(.degrees(-0.2))
        .inkLanding(block.landsAt)
    }

    private func answers(_ fields: [InkFormField]) -> [(field: String, value: String)] {
        fields.map { ($0.name, values[$0.name] ?? "") }
    }

    @ViewBuilder
    private func field(_ field: InkFormField) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(field.name).font(.system(size: 12, weight: .semibold)).foregroundColor(Self.ink.opacity(0.7))
            switch field.kind {
            case .text(let hint):
                TextField(hint ?? "", text: Binding(get: { values[field.name] ?? "" }, set: { values[field.name] = $0 }))
                    .textFieldStyle(.plain)
                    .font(InkFont.hand(16))
                InkBlankLine(color: Self.ink)
            case .choices(let options):
                InkFlowRow(spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        InkPillButton(title: option, filled: values[field.name] == option, height: 24, fontSize: 12) {
                            values[field.name] = option
                        }
                    }
                }
            case .file:
                Button {
                    if let path = InkFilePicker.chooseFile() { values[field.name] = path }
                } label: {
                    Label(values[field.name].map { ($0 as NSString).lastPathComponent } ?? "Choose file", systemImage: "paperclip")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Self.ink)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// `HelpiiInkConnect`: a luggage tag.
struct InkConnectView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x3A2A12)

    var body: some View {
        let value = block.stamp(at: clock).value
        let slug = InkConnections.slug(for: value)
        let name = inkPlain(value.text)
        InkConnectBody(connections: actions.connections, slug: slug, name: name, why: value.attributes["why"]) { isRetry in
            guard let connections = actions.connections else { return }
            Task {
                await connections.refresh()
                await connections.connect(slug: slug, isRetry: isRetry) {
                    actions.perform(InkNoteActions.connect(block: value, app: name))
                }
            }
        } onCarryOn: {
            actions.perform(InkNoteActions.connect(block: value, app: name))
        }
        .inkLanding(block.landsAt)
    }
}

/// The tag's contents, driven by the phases.
struct InkConnectBody: View {
    var connections: InkConnections?
    let slug: String
    let name: String
    let why: String?
    var onConnect: (_ isRetry: Bool) -> Void
    var onCarryOn: () -> Void

    private static let ink = Color(inkHex: 0x3A2A12)

    var body: some View {
        if let connections {
            InkConnectObserved(connections: connections, slug: slug, name: name, why: why, onConnect: onConnect, onCarryOn: onCarryOn)
        } else {
            InkConnectContent(phase: nil, app: nil, name: name, why: why, onConnect: onConnect, onCarryOn: onCarryOn)
        }
    }
}

struct InkConnectObserved: View {
    @ObservedObject var connections: InkConnections
    let slug: String
    let name: String
    let why: String?
    var onConnect: (_ isRetry: Bool) -> Void
    var onCarryOn: () -> Void

    var body: some View {
        InkConnectContent(phase: connections.phases[slug], app: connections.apps[slug], name: name, why: why, onConnect: onConnect, onCarryOn: onCarryOn)
    }
}

struct InkConnectContent: View {
    let phase: InkConnections.Phase?
    let app: InkConnections.App?
    let name: String
    let why: String?
    var onConnect: (_ isRetry: Bool) -> Void
    var onCarryOn: () -> Void

    private static let ink = Color(inkHex: 0x3A2A12)

    private var isConnected: Bool { phase == .connected || (app?.isConnected == true && app?.needsReconnect != true) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "powerplug.fill")
                .font(.system(size: 20))
                .foregroundColor(Color(inkHex: 0x8A5300))
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                .rotationEffect(.degrees(-1.5))
            VStack(alignment: .leading, spacing: 6) {
                Text(isConnected ? InkConnections.Message.accessGranted : InkConnections.Message.accessNeeded)
                    .font(InkFont.hand(14))
                    .foregroundColor(Self.ink.opacity(0.7))
                Text(isConnected ? InkConnections.Message.connected(name) : (why ?? name))
                    .font(InkFont.hand(18))
                    .foregroundColor(Self.ink)
                    .fixedSize(horizontal: false, vertical: true)
                controls
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.leading, 30)
        .padding(.trailing, 14)
        .background(
            InkLuggageTagShape().fill(LinearGradient(colors: [Color(inkHex: 0xFDF9F0), Color(inkHex: 0xF7EFDE)], startPoint: .top, endPoint: .bottom)))
        .overlay(InkLuggageTagShape().stroke(Color(inkHex: 0xA9824B, opacity: 0.22), lineWidth: 1))
        .overlay(alignment: .leading) {
            Circle()
                .stroke(Color(inkHex: 0xC9A15E), lineWidth: 2)
                .background(Circle().fill(Color(inkHex: 0x8A6A33)))
                .frame(width: 9, height: 9)
                .padding(.leading, 9)
        }
        .rotationEffect(.degrees(-0.3))
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: isConnected)
    }

    @ViewBuilder
    private var controls: some View {
        switch phase {
        case .opening:
            Text(InkConnections.Message.opening).font(InkFont.hand(14)).foregroundColor(Self.ink)
        case .waitingForSignIn:
            Text(InkConnections.Message.signIn(name)).font(InkFont.hand(14)).foregroundColor(Self.ink)
            Button(InkConnections.Message.openAgain) { onConnect(true) }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(inkHex: 0x8A5300))
        case .checking:
            Text(InkConnections.Message.checking).font(InkFont.hand(14)).foregroundColor(Self.ink)
        case .connected:
            Text(InkConnections.Message.carryingOn).font(InkFont.hand(14)).foregroundColor(Self.ink)
        case .failed(let message):
            Text(message).font(InkFont.hand(14)).foregroundColor(Color(inkHex: 0xC2410C))
            Button { onConnect(true) } label: {
                Label("Try again", systemImage: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(inkHex: 0x8A5300))
        case nil:
            if isConnected {
                InkPillButton(title: "Carry on", filled: true, action: onCarryOn)
            } else {
                let title = app?.needsReconnect == true ? InkConnections.Message.reconnect(name) : InkConnections.Message.connect(name)
                InkPillButton(title: title, filled: true) { onConnect(false) }
            }
        }
    }
}

/// `HelpiiInkLuggageTagShape`: corner 24 on the eyelet side.
struct InkLuggageTagShape: Shape {
    func path(in rect: CGRect) -> Path {
        let cut: CGFloat = 18
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - 10, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + 10), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 10))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - 10, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
        path.closeSubpath()
        return path
    }
}

struct InkItemsView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var acted: [String: String] = [:]

    private static let ink = Color(inkHex: 0x2B2620)

    var body: some View {
        let value = block.stamp(at: clock).value
        let buttons = inkButtons(value)
        VStack(alignment: .leading, spacing: 0) {
            if !value.text.isEmpty {
                InkLine(words: block.words, font: InkFont.hand(18), color: Self.ink).padding(.bottom, 6)
            }
            ForEach(block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }) { item in
                row(item: item, value: value, buttons: buttons)
                Rectangle().fill(Color(inkHex: 0x6E9BD6, opacity: 0.25)).frame(height: 1)
            }
        }
        .padding(10)
        .padding(.leading, 12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(inkHex: 0xFFFEF9)))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color(inkHex: 0xE5484D, opacity: 0.4)).frame(width: 1).padding(.leading, 12)
        }
        .shadow(color: .black.opacity(0.07), radius: 3, x: 0, y: 1)
        .inkLanding(block.landsAt)
    }

    private func inkButtons(_ value: InkDocument.Block) -> [String] {
        let buttons = inkOptions(value.attribute("actions", "buttons"))
        return buttons.isEmpty ? ["Go ahead"] : buttons
    }

    private func row(item: InkLiveNote.Item, value: InkDocument.Block, buttons: [String]) -> some View {
        let itemValue = item.stamp(at: clock).value
        let stamp = stampWord(item: item, itemValue: itemValue)
        return VStack(alignment: .leading, spacing: 4) {
            InkLine(words: item.words, font: InkFont.hand(19), color: Self.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = item.detail { InkLine(words: detail, font: InkFont.hand(13), color: Self.ink.opacity(0.6)) }
            if stamp == nil {
                HStack(spacing: 6) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
                        InkPillButton(title: button, filled: index == 0, height: 24, fontSize: 12) {
                            acted[item.id] = button
                            actions.perform(InkNoteActions.item(block: value, action: button, row: itemValue.text))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            if let stamp {
                Text(stamp)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundColor(Color(inkHex: 0xC0392B))
                    .rotationEffect(.degrees(-8))
                    .opacity(0.8)
            }
        }
        .contentShape(Rectangle())
    }

    private func stampWord(item: InkLiveNote.Item, itemValue: InkDocument.Item) -> String? {
        switch itemValue.mark {
        case .done: return "done"
        case .gone: return "skipped"
        default: return acted[item.id] != nil ? "done" : nil
        }
    }
}

/// The quiz's state. Pure, so it is testable.
struct InkQuizState: Equatable {
    enum Grade: Equatable { case got, missed }

    var isShowingAnswer = false
    var grades: [Int: Grade] = [:]
    var current = 0
    let count: Int

    var right: Int { grades.values.filter { $0 == .got }.count }
    var isFinished: Bool { grades.count >= count && count > 0 }

    mutating func turn() { isShowingAnswer.toggle() }

    mutating func grade(_ grade: Grade) {
        grades[current] = grade
        isShowingAnswer = false
        if let next = (0..<count).first(where: { grades[$0] == nil }) { current = next }
    }

    mutating func reset() {
        grades = [:]
        current = 0
        isShowingAnswer = false
    }
}

struct InkQuizView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var state: InkQuizState?
    @ViewState private var sent = false

    private static let accent = Color(inkHex: 0x2D5BE3)
    private static let wrong = Color(inkHex: 0xD9453B)
    private static let ink = Color(inkHex: 0x2B2620)

    var body: some View {
        let value = block.stamp(at: clock).value
        let quiz = state ?? InkQuizState(count: value.items.count)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(value.text.isEmpty ? "flashcards" : inkPlain(value.text)).font(InkFont.hand(18)).foregroundColor(Self.ink)
                Spacer()
                Text("\(quiz.right)\(" right")").font(InkFont.hand(14)).foregroundColor(Self.ink.opacity(0.6))
            }
            if quiz.isFinished {
                finished(quiz: quiz, value: value)
            } else if quiz.current < value.items.count {
                card(item: value.items[quiz.current], quiz: quiz)
            }
        }
        .inkLanding(block.landsAt)
    }

    private func card(item: InkDocument.Item, quiz: InkQuizState) -> some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color(inkHex: 0xFBF8F0)).offset(x: 3, y: 4).rotationEffect(.degrees(0.9))
                RoundedRectangle(cornerRadius: 12).fill(Color(inkHex: 0xFFF7D6)).offset(x: 1.5, y: 2).rotationEffect(.degrees(-0.8))
                RoundedRectangle(cornerRadius: 12).fill(Color(inkHex: 0xFFFEF9)).shadow(color: .black.opacity(0.13), radius: 4, x: 0, y: 2)
                VStack(spacing: 6) {
                    Text(inkPlain(quiz.isShowingAnswer ? (item.detail ?? "") : item.text))
                        .font(InkFont.hand(20))
                        .foregroundColor(Self.ink)
                        .multilineTextAlignment(.center)
                        .scaleEffect(x: quiz.isShowingAnswer ? -1 : 1)
                    if !quiz.isShowingAnswer {
                        Text("tap to turn it over").font(InkFont.hand(13)).foregroundColor(Self.ink.opacity(0.5))
                    }
                }
                .padding(16)
            }
            .frame(minHeight: 120)
            .rotation3DEffect(.degrees(quiz.isShowingAnswer ? 180 : 0), axis: (x: 0, y: 1, z: 0))
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: quiz.isShowingAnswer)
            .contentShape(Rectangle())
            .onTapGesture {
                update { $0.turn() }
                actions.track("quiz_card_revealed", ["card_index": String(quiz.current)])
            }
            .accessibilityHint(quiz.isShowingAnswer ? "Shows the question" : "Shows the answer")
            if quiz.isShowingAnswer {
                HStack(spacing: 8) {
                    InkPillButton(title: "Got it", gel: .mint, height: 24, fontSize: 11.5) {
                        grade(.got, quiz: quiz)
                    }
                    InkPillButton(title: "Missed it", height: 24, fontSize: 11.5) {
                        grade(.missed, quiz: quiz)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func grade(_ grade: InkQuizState.Grade, quiz: InkQuizState) {
        actions.track("quiz_card_graded", ["result": grade == .got ? "got_it" : "missed", "card_index": String(quiz.current)])
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            update { $0.grade(grade) }
        }
    }

    private func update(_ change: (inout InkQuizState) -> Void) {
        var next = state ?? InkQuizState(count: block.stamp(at: clock).value.items.count)
        change(&next)
        state = next
    }

    private func finished(quiz: InkQuizState, value: InkDocument.Block) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(value.items.enumerated()), id: \.offset) { index, item in
                HStack {
                    Text(inkPlain(item.text)).font(InkFont.hand(16)).foregroundColor(Self.ink).lineLimit(1)
                    Spacer()
                    let got = quiz.grades[index] == .got
                    Text(got ? "got it" : "missed")
                        .font(InkFont.hand(14))
                        .foregroundColor(got ? Self.accent : Color(inkHex: 0xC2410C))
                        .rotationEffect(.degrees(-6))
                }
            }
            HStack(spacing: 8) {
                InkPillButton(title: sent ? "Sent" : "Send my score", filled: true, isDisabled: sent) {
                    sent = true
                    let misses = value.items.enumerated().filter { quiz.grades[$0.offset] != .got }.map { inkPlain($0.element.text) }
                    actions.perform(InkNoteActions.quizScore(block: value, right: quiz.right, total: quiz.count, misses: misses))
                }
                InkPillButton(title: "Shuffle back") {
                    actions.track("quiz_reset", ["graded": String(quiz.grades.count), "cards": String(quiz.count)])
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        update { $0.reset() }
                    }
                    sent = false
                }
            }
        }
    }
}

/// `HelpiiInkTodo`. Paper `#FFFCEC` 0.18, ink `#2E2A1F`, margin `#E5484D` 0.28, corner 8, rotate -0.2, progress
/// `#A6D85A` 0.55.
struct InkTodoView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block

    private static let ink = Color(inkHex: 0x2E2A1F)

    var body: some View {
        let value = block.stamp(at: clock).value
        let items = block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }
        let doneCount = items.filter { $0.stamp(at: clock).value.isChecked == true }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                InkLine(words: block.words, font: InkFont.hand(18), color: Self.ink)
                Spacer()
                Text("\(doneCount)/\(items.count) done").font(InkFont.hand(13)).foregroundColor(Self.ink.opacity(0.6))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Self.ink.opacity(0.08))
                    Capsule()
                        .fill(Color(inkHex: 0xA6D85A, opacity: 0.55))
                        .frame(width: geometry.size.width * (items.isEmpty ? 0 : CGFloat(doneCount) / CGFloat(items.count)))
                        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: doneCount)
                }
            }
            .frame(height: 6)
            ForEach(items) { item in
                let itemValue = item.stamp(at: clock).value
                Button {
                    let isChecked = itemValue.isChecked == true
                    actions.toggle(inkPlain(itemValue.text), actions.noteID)
                    actions.track(isChecked ? "item_unticked" : "item_ticked", [:])
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        InkBox(isChecked: itemValue.isChecked == true, color: Self.ink, size: 13)
                        InkLine(words: item.words, font: InkFont.hand(18), color: Self.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(itemValue.isChecked == true ? "done" : "not done")
            }
        }
        .padding(12)
        .padding(.leading, 20)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(inkHex: 0xFFFCEC)).overlay(RoundedRectangle(cornerRadius: 8).fill(Color(inkHex: 0xFFFCEC, opacity: 0.18))))
        .overlay(alignment: .leading) {
            HStack(spacing: 4) {
                VStack(spacing: 22) {
                    Circle().fill(Color(inkHex: 0xC46A62)).frame(width: 7, height: 7)
                    Circle().fill(Color(inkHex: 0xB05A53)).frame(width: 7, height: 7)
                }
                .padding(.leading, 4)
                Rectangle().fill(Color(inkHex: 0xE5484D, opacity: 0.28)).frame(width: 1)
            }
        }
        .shadow(color: .black.opacity(0.08), radius: 3, x: 0, y: 1)
        .rotationEffect(.degrees(-0.2))
        .inkLanding(block.landsAt)
    }
}

/// `pathExtension` picks the kind.
struct InkGalleryView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var picked: String?

    private static let rotations: [Double] = [-1.1, 0.8, -0.5, 1, -0.8, 0.6]

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                InkLine(words: block.words, font: InkFont.hand(18))
                Spacer()
                if value.attributes["pick"] != nil { Text("pick one").font(InkFont.hand(14)).foregroundColor(style.quiet) }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Array(value.items.enumerated()), id: \.offset) { index, item in
                    InkGalleryTile(item: item, rotation: Self.rotations[index % Self.rotations.count], isPicked: picked == item.text || item.mark == .pick, canPick: value.attributes["pick"] != nil, seed: index) {
                        picked = item.text
                        actions.perform(InkNoteActions.galleryPick(block: value, pick: inkPlain(item.text)))
                    }
                }
            }
        }
        .inkLanding(block.landsAt)
    }
}

struct InkGalleryTile: View {
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let item: InkDocument.Item
    let rotation: Double
    let isPicked: Bool
    let canPick: Bool
    var seed = 0
    var onPick: () -> Void
    @ViewState private var isHovering = false
    @ViewState private var image: NSImage?

    private var location: String { actions.resolvePath(item.url ?? "") }
    private var kind: InkGalleryKind { InkGalleryKind(path: item.url ?? "") }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.05))
                switch kind {
                case .audio:
                    InkAudioPlayer(location: location)
                case .image, .gif:
                    if let image { Image(nsImage: image).resizable().scaledToFit() }
                case .video, .page, .other:
                    Image(systemName: kind == .video ? "play.rectangle" : kind == .page ? "globe" : "doc")
                        .font(.system(size: 26))
                        .foregroundColor(style.quiet)
                }
            }
            .frame(height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { actions.open(location) }
            Text(inkPlain(item.text)).font(InkFont.hand(14)).foregroundColor(style.ink).lineLimit(2)
            if canPick {
                InkPillButton(title: isPicked ? "picked" : "Pick this", filled: true, height: 24, fontSize: 11.5, action: onPick)
            }
        }
        .overlay {
            // The picked tile is boxed by hand (`HelpiiWobblyRect`, seed + 9, wobble 2.2), ink 0.7, 2 wide, 6 out.
            if isPicked {
                HelpiiWobblyRect(seed: seed + 9, wobble: 2.2)
                    .stroke(style.ink.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .padding(-6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isPicked {
                Text("picked")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(Color(inkHex: 0xC0392B))
                    .rotationEffect(.degrees(-8))
            }
        }
        .scaleEffect(isHovering ? 1.03 : 1)
        .rotationEffect(.degrees(rotation))
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isHovering)
        .onHover { isHovering = $0 }
        .task(id: location) {
            guard kind == .image || kind == .gif else { return }
            image = await actions.images?.image(at: location)
        }
    }
}

/// What a gallery path is.
enum InkGalleryKind: Equatable {
    case image, gif, video, audio, page, other

    init(path: String) {
        let suffix = (path.lowercased() as NSString).pathExtension
        switch suffix {
        case "png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp", "svg": self = .image
        case "gif": self = .gif
        case "mp4", "mov", "m4v", "webm": self = .video
        case "mp3", "m4a", "wav", "aiff", "aac", "flac", "ogg": self = .audio
        case "html", "htm": self = .page
        default: self = path.lowercased().hasPrefix("http") ? .page : .other
        }
    }
}

/// `HelpiiInkAudioPlayer`: play/pause 40 on black 0.55. "note gallery sound".
struct InkAudioPlayer: View {
    let location: String
    @Environment(\.inkActions) private var actions
    @StateObject private var model = InkAudioModel()

    var body: some View {
        ZStack {
            Image(systemName: "waveform").font(.system(size: 34)).foregroundColor(.black.opacity(0.2))
            Button {
                model.toggle(location: location)
                actions.track("gallery_audio_played", [:])
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.black.opacity(0.55)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("note gallery sound")
        }
    }
}

@MainActor
final class InkAudioModel: ObservableObject {
    @Published var isPlaying = false
    private var player: AVPlayer?

    func toggle(location: String) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player == nil {
            let url = location.contains("://") ? URL(string: location) : URL(fileURLWithPath: location)
            if let url { player = AVPlayer(url: url) }
        }
        player?.play()
        isPlaying = player != nil
    }
}

/// `HelpiiInkEvent`. Paper `#FFFCF4`, ink `#3A2C1A`, accent `#B89150`; tile 62 white.
struct InkEventView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    @Environment(\.inkNow) private var now
    let block: InkLiveNote.Block
    @ViewState private var added = false

    private static let ink = Color(inkHex: 0x3A2C1A)
    private static let accent = Color(inkHex: 0xB89150)

    var body: some View {
        let value = block.stamp(at: clock).value
        let event = InkCalendarEvent(block: value, now: now())
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(event.monthWord).font(.system(size: 11, weight: .bold)).foregroundColor(Self.accent)
                Text(event.dayWord).font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundColor(Self.ink)
            }
            .frame(width: 62, height: 62)
            .background(RoundedRectangle(cornerRadius: 8).fill(.white))
            .overlay(alignment: .top) {
                Capsule().fill(LinearGradient(colors: [Color(inkHex: 0x8E939C), Color(inkHex: 0x4E535C)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 6, height: 12)
                    .offset(y: -6)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("save the date").font(InkFont.hand(13)).foregroundColor(Self.accent)
                InkLine(words: block.words, font: InkFont.hand(19), color: Self.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let when = value.attribute("when", "start") {
                    Text(when).font(InkFont.hand(14)).foregroundColor(Self.ink.opacity(0.7))
                }
                if let place = value.attribute("where", "place") {
                    Label(place, systemImage: "mappin.and.ellipse").font(InkFont.hand(14)).foregroundColor(Self.ink.opacity(0.7))
                }
                if let note = value.attributes["note"] {
                    Text(note).font(InkFont.hand(13)).foregroundColor(Self.ink.opacity(0.6))
                }
                Button {
                    add(value: value, event: event)
                } label: {
                    Label(added ? "Opened in Calendar" : "Add to Calendar", systemImage: "calendar.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Self.ink)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(inkHex: 0xFFFCF4)))
        .shadow(color: .black.opacity(0.1), radius: 3, x: 0, y: 1)
        .inkLanding(block.landsAt)
    }

    private func add(value: InkDocument.Block, event: InkCalendarEvent) {
        let wasAdded = added
        added = true
        actions.track("event_added_to_calendar", ["is_all_day": String(event.isAllDay), "has_end": String(event.end != nil), "was_added_before": String(wasAdded)])
        guard let url = try? event.writeICS() else { return }
        NSWorkspace.shared.open(url)
    }
}

struct InkCalendarEvent {
    var title: String
    var start: Date?
    var end: Date?
    var isAllDay: Bool
    var location: String?
    var note: String?
    var url: String?

    init(block: InkDocument.Block, now: Date, calendar: Calendar = .current) {
        title = inkPlain(block.text).isEmpty ? "Event" : inkPlain(block.text)
        let when = block.attribute("when", "start") ?? ""
        start = InkDates.parse(when, now: now, calendar: calendar)
        isAllDay = start != nil && !when.contains(":") && !when.lowercased().contains("am") && !when.lowercased().contains("pm")
        if let endText = block.attributes["end"] {
            if let parsed = InkDates.parse(endText, now: now, calendar: calendar) {
                end = parsed
            } else if let start, let parsed = InkDates.parse("\(Self.dayFormatter(calendar).string(from: start)) \(endText)", now: now, calendar: calendar) {
                end = parsed
            }
        }
        location = block.attribute("where", "place")
        note = block.attributes["note"]
        url = block.attributes["url"]
    }

    var monthWord: String {
        guard let start else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM"
        return formatter.string(from: start).uppercased()
    }

    var dayWord: String {
        guard let start else { return "?" }
        return String(Calendar.current.component(.day, from: start))
    }

    private static func dayFormatter(_ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    /// Escapes `;`, `,` and newline.
    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    func icsText(uid: String, stamp: Date) -> String {
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let dateOnly = DateFormatter()
        dateOnly.locale = Locale(identifier: "en_US_POSIX")
        dateOnly.dateFormat = "yyyyMMdd"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//HeyHelpii//Note//EN", "BEGIN:VEVENT"]
        lines.append("UID:\(uid)@heyhelpii")
        lines.append("DTSTAMP:\(utc.string(from: stamp))")
        lines.append("SUMMARY:\(Self.escape(title))")
        if let start {
            lines.append(isAllDay ? "DTSTART;VALUE=DATE:\(dateOnly.string(from: start))" : "DTSTART:\(utc.string(from: start))")
        }
        if let end {
            lines.append(isAllDay ? "DTEND;VALUE=DATE:\(dateOnly.string(from: end))" : "DTEND:\(utc.string(from: end))")
        }
        var description = note ?? ""
        if let url { description += description.isEmpty ? url : "\n\(url)" }
        if !description.isEmpty { lines.append("DESCRIPTION:\(Self.escape(description))") }
        if let location { lines.append("LOCATION:\(Self.escape(location))") }
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    func writeICS() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("helpii-events", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = title.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(40)
        let url = folder.appendingPathComponent("\(name.isEmpty ? "Event" : String(name)).ics")
        try icsText(uid: UUID().uuidString, stamp: Date()).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// `HelpiiInkCriteria`. Label width 96, corner 10, rotate 0.2.
struct InkCriteriaView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var edits: [String: String]?

    private static let ink = Color(inkHex: 0x33291A)
    private static let accent = Color(inkHex: 0x2F4FA0)

    var body: some View {
        let value = block.stamp(at: clock).value
        VStack(alignment: .leading, spacing: 6) {
            Text(value.text.isEmpty ? "What I look for" : inkPlain(value.text)).font(InkFont.hand(18)).foregroundColor(Self.ink)
            ForEach(Array(value.items.enumerated()), id: \.offset) { _, item in
                let key = inkPlain(item.text)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(key).font(.system(size: 12, weight: .semibold)).foregroundColor(Self.accent).frame(width: 96, alignment: .leading)
                    if let current = edits {
                        TextField("", text: Binding(get: { current[key] ?? "" }, set: { edits?[key] = $0 }))
                            .textFieldStyle(.plain)
                            .font(InkFont.hand(15))
                    } else {
                        Text(inkPlain(item.detail ?? "")).font(InkFont.hand(15)).foregroundColor(Self.ink)
                    }
                }
            }
            controls(value)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [Color(inkHex: 0xFDF9EF), Color(inkHex: 0xF9F1DF)], startPoint: .top, endPoint: .bottom)))
        .overlay(alignment: .top) {
            Circle().fill(Color(inkHex: 0x6B5634, opacity: 0.2)).frame(width: 8, height: 8).offset(y: -2)
        }
        .rotationEffect(.degrees(0.2))
        .inkLanding(block.landsAt)
    }

    @ViewBuilder
    private func controls(_ value: InkDocument.Block) -> some View {
        if edits != nil {
            HStack {
                InkPillButton(title: "Save changes", filled: true) { save(value) }
                InkPillButton(title: "Cancel") {
                    edits = nil
                    actions.track("criteria_edit_cancelled", [:])
                }
            }
        } else {
            Button("Edit") {
                edits = Dictionary(uniqueKeysWithValues: value.items.map { (inkPlain($0.text), inkPlain($0.detail ?? "")) })
                actions.track("criteria_edit_started", [:])
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(Self.accent)
        }
    }

    private func save(_ value: InkDocument.Block) {
        guard let edits else { return }
        let changed = value.items.compactMap { item -> (key: String, value: String)? in
            let key = inkPlain(item.text)
            guard let edited = edits[key], edited != inkPlain(item.detail ?? "") else { return nil }
            return (key, edited)
        }
        self.edits = nil
        if changed.isEmpty {
            actions.track("criteria_saved_unchanged", [:])
        } else {
            actions.perform(InkNoteActions.criteria(block: value, changed: changed))
        }
    }
}

/// `HelpiiInkReviewList`. Width 372, corner 12, rotate -0.35. `HelpiiInkReviewCompactLine` for a finished list.
struct InkReviewView: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkActions) private var actions
    let block: InkLiveNote.Block
    @ViewState private var ticks: [String: Bool] = [:]

    private static let paper = Color(inkHex: 0xFFF6CF)
    private static let rule = Color(inkHex: 0xE7D58E)
    private static let ink = Color(inkHex: 0x3A3833)
    private static let label = Color(inkHex: 0x8A5300)

    /// A review's summary line: `1 to decide`, `N to decide`.
    static func decideLine(count: Int) -> String {
        count == 1 ? "1 to decide" : "\(count) to decide"
    }

    var body: some View {
        let value = block.stamp(at: clock).value
        let rows = block.items.filter { $0.vanishesAt.map { clock < $0 } ?? true }
        let ticked = rows.filter { isTicked($0) }
        let open = rows.filter { let mark = $0.stamp(at: clock).value.mark; return mark != .done && mark != .gone }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Your OK").font(InkFont.hand(14)).foregroundColor(Self.label)
                Spacer()
                Text(open.isEmpty ? "all done" : "waiting on you").font(InkFont.hand(14)).foregroundColor(Self.label)
            }
            InkLine(words: block.words, font: InkFont.hand(19), color: Self.ink)
            ForEach(rows) { item in
                row(item)
                Rectangle().fill(Self.rule).frame(height: 1)
            }
            if !open.isEmpty {
                Text(ticked.isEmpty ? "tick the ones to do" : "\(ticked.count) ticked").font(InkFont.hand(13)).foregroundColor(Self.ink.opacity(0.6))
                HStack(spacing: 8) {
                    let go = value.attributes["go_label"] ?? (ticked.count == rows.count ? "Go ahead" : "Go ahead with these")
                    InkPillButton(title: go, filled: true, height: 30, fontSize: 13, isDisabled: ticked.isEmpty) {
                        actions.perform(InkNoteActions.review(block: value, ticked: ticked.map { inkPlain($0.stamp(at: clock).value.text) }, total: rows.count))
                    }
                    InkPillButton(title: value.attributes["skip_label"] ?? "Not now", height: 30, fontSize: 13) {
                        actions.perform(InkNoteActions.reviewSkipped(block: value))
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 372, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Self.paper))
        .overlay(alignment: .leading) {
            Rectangle().fill(Color(inkHex: 0xE58A8A)).frame(width: 1).padding(.leading, 8)
        }
        .shadow(color: .black.opacity(0.1), radius: 3, x: 0, y: 1)
        .rotationEffect(.degrees(-0.35))
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkLanding(block.landsAt)
    }

    private func isTicked(_ item: InkLiveNote.Item) -> Bool {
        ticks[item.id] ?? (item.stamp(at: clock).value.isChecked == true)
    }

    private func row(_ item: InkLiveNote.Item) -> some View {
        let value = item.stamp(at: clock).value
        let isFinished = value.mark == .done || value.mark == .gone
        return Button {
            guard !isFinished else { return }
            ticks[item.id] = !isTicked(item)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                InkBox(isChecked: isTicked(item) || value.mark == .done, color: Self.ink, size: 13)
                VStack(alignment: .leading, spacing: 1) {
                    InkLine(words: item.words, font: InkFont.hand(16), color: Self.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = item.detail { InkLine(words: detail, font: InkFont.hand(12), color: Self.ink.opacity(0.6)) }
                }
                Spacer(minLength: 0)
                if value.mark == .done { Text("done").font(InkFont.hand(13)).foregroundColor(Self.label) }
                if value.mark == .gone { Text("couldn't").font(InkFont.hand(13)).foregroundColor(Color(inkHex: 0xC2410C)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isTicked(item) ? "ticked" : "not ticked")
    }
}

struct InkActedOn<Content: View>: View {
    @Environment(\.inkClock) private var clock
    @Environment(\.inkStyle) private var style
    @Environment(\.inkActions) private var actions
    let group: InkGroup
    @ViewBuilder var content: () -> Content

    var body: some View {
        let key = group.blocks.first.map { InkObjectKey.key(for: $0.stamp(at: clock).value) }
        let feedback = actions.feedback()
        VStack(alignment: .leading, spacing: 6) {
            content()
                .overlay {
                    if let key, feedback.pending?.objectKey == key {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                            .foregroundColor(style.fresh.opacity(0.8))
                            .padding(-4)
                    }
                }
            if let key, let pending = feedback.pending, pending.objectKey == key {
                InkYouSaidSlip(words: pending.marginWords, isPending: true)
            } else if let key, let answered = feedback.answered[key], answered.kind == .send || answered.kind == .review {
                InkApprovedStamp(words: answered.kind == .send ? "OK TO SEND" : "APPROVED")
            }
        }
    }
}

/// `HelpiiInkYouSaidSlip`: pencil wiggle, hand 18/17, `on it` while pending, 378 wide, rotate -1.
struct InkYouSaidSlip: View {
    @Environment(\.inkStyle) private var style
    let words: String
    var isPending: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "pencil").rotationEffect(.degrees(isPending ? 7 : 0))
            Text(words).font(InkFont.hand(18)).foregroundColor(style.fresh)
            if isPending {
                Text("on it").font(InkFont.hand(17)).foregroundColor(style.quiet)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 378, alignment: .leading)
        .rotationEffect(.degrees(-1))
    }
}

/// `HelpiiInkApprovedStamp`: heavy tracked word at 0.85, rounded border 0.7 stroke 1.6, rotate -8.
struct InkApprovedStamp: View {
    let words: String

    var body: some View {
        Text(words)
            .font(.system(size: 13, weight: .heavy))
            .tracking(1.5)
            .opacity(0.85)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.7), lineWidth: 1.6))
            .rotationEffect(.degrees(-8))
    }
}
