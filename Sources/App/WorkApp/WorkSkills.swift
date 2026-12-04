import AppKit
import HelpiiDesign
import Combine
import SkillsKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// The skills panel's state, on `SkillLibraryManager`. Telemetry goes nowhere. Publish and team share are hosted, so they aren't offered
/// (the backend throws `hostedActionUnavailable`).
@MainActor
public final class WorkSkillsModel: ObservableObject {
    public enum Filter: Equatable, Hashable, Sendable {
        case all, mine, team
        case category(String)
    }

    @Published public var search = ""
    @Published public var filter: Filter = .all
    @Published public var selectedID: String?
    /// `selectedAuthorID`: the author page in place of the detail column.
    @Published public var selectedAuthor: String?
    /// `All 3 skill slots are full.`: the skill waiting for a swap.
    @Published public private(set) var swapCandidate: PowerUp?
    @Published public private(set) var error: String?
    @Published public private(set) var presentationGeneration = 0
    @Published public private(set) var isRefreshing = false

    /// Here, while the opening refresh runs on an empty list.
    public static let shimmerRowCount = 5
    public var showsShimmerRows: Bool { isRefreshing && visibleSkills.isEmpty && search.isEmpty }

    public let manager: SkillLibraryManager
    private var cancellable: AnyCancellable?

    public init(manager: SkillLibraryManager) {
        self.manager = manager
        cancellable = manager.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.objectWillChange.send() } }
    }

    /// Refresh if older than 10 s, select, bump the generation.
    public func prepareToOpen(preselected: String?) async {
        selectedID = preselected ?? selectedID
        selectedAuthor = nil  // Clears the author.
        presentationGeneration += 1
        isRefreshing = true
        await manager.refreshForPanelOpen()
        isRefreshing = false
        if selectedID == nil { selectedID = visibleSkills.first?.id }
    }

    /// `All`, `My Skills`, `Team`, then the library's categories.
    public var filterChips: [(filter: Filter, title: String, symbol: String?, hex: String?)] {
        var chips: [(Filter, String, String?, String?)] = [
            (.all, "All", "sparkles", "#A78BFA"),
            (.mine, "My Skills", "person.fill", "#34D399"),
            (.team, "Team", "person.2.fill", "#60A5FA"),
        ]
        for category in manager.categories {
            chips.append((.category(category.name), category.name, SkillCategoryStyle.symbol(for: category.name, remote: category.symbol),
                          SkillCategoryStyle.colorHex(for: category.name, remote: category.color)))
        }
        return chips
    }

    public var visibleSkills: [PowerUp] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return manager.powerUps.filter { skill in
            switch filter {
            case .all: break
            case .mine: guard skill.isMine else { return false }
            case .team: guard skill.isTeamShared else { return false }
            case .category(let name): guard skill.category == name else { return false }
            }
            guard !query.isEmpty else { return true }
            return ([skill.displayName, skill.creator, skill.oneLiner] + skill.tags).contains { $0.lowercased().contains(query) }
        }
    }

    public var emptyLine: String? {
        guard visibleSkills.isEmpty else { return nil }
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? "No skills available yet." : "No skills match \"\(query)\""
    }

    /// Key for an author page: the slug, or the name for local skills, which have none.
    public static func authorKey(_ skill: PowerUp) -> String { skill.authorSlug ?? skill.creator }
    public func skills(byAuthor key: String) -> [PowerUp] { manager.powerUps.filter { Self.authorKey($0) == key } }
    public func authorName(_ key: String) -> String { skills(byAuthor: key).first?.creator ?? key }

    /// Author page copy.
    public static func authorCounts(skills: Int, people: Int) -> (skills: String, people: String) {
        (skills == 1 ? "1 skill" : "\(skills) skills", people == 1 ? "1 person used their skills" : "\(people) people used their skills")
    }

    public var selected: PowerUp? { selectedID.flatMap { id in manager.powerUps.first { $0.id == id } } }

    /// `Activate`. With three active it asks which to swap out.
    public func activate(_ skill: PowerUp) {
        if manager.isActive(skill.id) { return }
        if manager.canActivateMore {
            _ = manager.activate(skill)
        } else {
            swapCandidate = skill
        }
    }

    public func deactivate(_ id: String) { manager.deactivate(id) }
    public func removeAll() { manager.removeAll() }

    public func swap(out id: String) {
        guard let candidate = swapCandidate else { return }
        _ = manager.swap(out: id, for: candidate)
        swapCandidate = nil
    }

    public func cancelSwap() { swapCandidate = nil }

    public func delete(_ skill: PowerUp) async {
        do {
            try await manager.delete(skill)
            if selectedID == skill.id { selectedID = visibleSkills.first?.id }
        } catch {
            self.error = SkillCopy.couldNotDelete
        }
    }

    public func importSkill(from url: URL) {
        do {
            selectedID = try manager.importSkill(from: url).id
        } catch {
            self.error = (error as? SkillMarkdownImporter.ImportError)?.errorDescription ?? SkillCopy.importUnreadable
        }
    }

    /// Their own skills, and a skill they imported, since the panel now has an Import button.
    public static func canDelete(_ skill: PowerUp) -> Bool { skill.isMine || skill.origin == .imported }

    public func export(_ skill: PowerUp, to url: URL) {
        guard SkillMarkdownExporter.canExport(skill) else { return }
        do {
            try SkillMarkdownExporter.markdown(for: skill).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            self.error = SkillCopy.exportFailed
        }
    }

    /// Zero shows nothing here; the detail column has its own line.
    public static func usedThisLine(_ skill: PowerUp) -> String? {
        guard let count = skill.remoteUsersCount, count > 0 else { return nil }
        return count == 1 ? "1 used this" : "\(count) used this"
    }

    /// None or fewer, one, or a decimal-formatted count.
    public func usersLine(_ skill: PowerUp) -> String {
        let count = skill.remoteUsersCount ?? 0
        if count <= 0 { return "Be the first to use this" }
        if count == 1 { return "1 person used this" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return "\(formatter.string(from: NSNumber(value: count)) ?? String(count)) people used this"
    }

    /// The detail column names a skill as its file.
    public static func detailTitle(_ skill: PowerUp) -> String { "\(skill.displayName).md" }
}

/// The create panel's steps.
@MainActor
public final class WorkCreateSkillModel: ObservableObject {
    public enum Step: Equatable, Sendable { case form, confirm, progress, edit }
    public static func placeholder(appName: String) -> String {
        "e.g. Teach me to be great at cutting YouTube videos.\n\nAdd notes, tips or links. \(appName) reads them and looks up the rest."
    }

    public static func confirmLine(appName: String) -> String {
        "\(appName) researches the topic and writes the skill. It lands in your library as a draft, so you can close this window."
    }

    /// Its 10 to 15 minutes is the hosted route's and is left out.
    public static func progressLine(appName: String) -> String {
        "\(appName) is reading the best sources on the web."
    }

    /// Editing 460×300, every create step 500×475.
    public static func panelSize(step: Step) -> CGSize {
        step == .edit ? CGSize(width: 460, height: 300) : CGSize(width: 500, height: 475)
    }

    /// 80 looks, 15 s apart, then the stalled message. 20 minutes.
    public static let pollAttempts = 80
    public static let pollSeconds: TimeInterval = 15
    public static let logoLimit = 2_000_000
    public static let logoTooLarge = "Logo must be under 2MB."
    public static let logoTypes = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp"]

    @Published public private(set) var step: Step = .form
    @Published public var text = ""
    @Published public var name = ""
    @Published public private(set) var error: String?
    @Published public private(set) var isStarting = false
    /// Picked and not saved yet.
    @Published public private(set) var logoData: Data?
    @Published public private(set) var logoContentType: String?
    /// The saved logo was removed in the form.
    @Published public private(set) var removesLogo = false
    public private(set) var editing: PowerUp?

    private let start: (String) async -> String?
    private let update: (String, SkillWrite) async throws -> PowerUp
    private let finished: (String) async -> String?
    private let sleep: (TimeInterval) async throws -> Void
    private var pollTask: Task<Void, Never>?
    var close: () -> Void = {}
    /// `onCreated`: the library with the new skill selected.
    var onCreated: (String) -> Void = { _ in }
    var onBackgrounded: () -> Void = {}

    init(
        start: @escaping (String) async -> String?, update: @escaping (String, SkillWrite) async throws -> PowerUp, editing: PowerUp? = nil,
        finished: @escaping (String) async -> String? = { _ in nil },
        sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.start = start
        self.update = update
        self.editing = editing
        self.finished = finished
        self.sleep = sleep
        if let editing {
            step = .edit
            name = editing.displayName
            text = editing.content
        }
    }

    deinit { pollTask?.cancel() }

    public var canContinue: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public func next() { if canContinue { step = .confirm } }
    public func back() { step = .form }

    /// `Start creating`: a research job writes the draft, and the panel can go to the background.
    public func beginCreating() async {
        guard canContinue, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        if let handle = await start(text) {
            step = .progress
            pollTask?.cancel()
            pollTask = Task { [weak self] in await self?.poll(handle: handle) }
        } else {
            error = SkillCopy.couldNotStartCreation
            step = .form
        }
    }

    /// The first look is after the first wait. Cancelled by `Do in background` and the panel closing.
    func poll(handle: String) async {
        for _ in 0..<Self.pollAttempts {
            do { try await sleep(Self.pollSeconds) } catch { return }
            guard !Task.isCancelled else { return }
            if let id = await finished(handle) {
                onCreated(id)
                return
            }
        }
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) { error = SkillCopy.creationStalled }
    }

    public func doInBackground() {
        pollTask?.cancel()
        close()
        onBackgrounded()
    }

    /// 2 MB, png, jpeg or webp.
    public func setLogo(data: Data, fileExtension: String) {
        guard let type = Self.logoTypes[fileExtension.lowercased()] else { return }
        guard data.count <= Self.logoLimit else {
            error = Self.logoTooLarge
            return
        }
        error = nil
        logoData = data
        logoContentType = type
        removesLogo = false
    }

    /// `Remove the logo`, or `Keep the current logo instead` when a new one was picked.
    public func removeLogo() {
        if logoData != nil {
            logoData = nil
            logoContentType = nil
        } else {
            removesLogo = true
        }
    }

    public var currentLogoURL: URL? { removesLogo ? nil : editing?.logoURL }

    public func saveEdit() async {
        guard let editing else { return }
        // The edit form has the logo and the name (`Name and logo changes apply right away.`). The content stays as it was.
        var write = SkillWrite(displayName: name, oneLiner: editing.oneLiner, blurb: editing.blurb, content: editing.content, category: editing.category, tags: editing.tags)
        if let logoData {
            write.logoBase64 = logoData.base64EncodedString()
            write.logoContentType = logoContentType
        } else if removesLogo {
            write.logoBase64 = ""
        }
        do {
            _ = try await update(editing.id, write)
            close()
        } catch {
            self.error = SkillCopy.couldNotUpdate
        }
    }
}

/// Opens the two panels through the presenter.
@MainActor
public final class WorkSkillsPanels {
    public let model: WorkSkillsModel
    private let presenter: () -> WorkPanelPresenting?
    private let startResearch: (String) async -> String?
    private let finishedSkill: (String) async -> String?

    init(
        model: WorkSkillsModel, presenter: @escaping () -> WorkPanelPresenting?, startResearch: @escaping (String) async -> String?,
        finishedSkill: @escaping (String) async -> String? = { _ in nil }
    ) {
        self.finishedSkill = finishedSkill
        self.model = model
        self.presenter = presenter
        self.startResearch = startResearch
    }

    public func open(preselected: String? = nil) {
        presenter()?.present(.skills, content: AnyView(WorkSkillsPanelView(model: model, onCreate: { [weak self] in self?.openCreate() }, onEdit: { [weak self] in self?.openCreate(editing: $0) }, onClose: { [weak self] in self?.close() })))
        Task { await model.prepareToOpen(preselected: preselected) }
    }

    public func close() { presenter()?.close(id: WorkPanelSpec.skills.id) }
    public var isOpen: Bool { presenter()?.isPresented(id: WorkPanelSpec.skills.id) ?? false }
    /// Checks both the power-up panel and the create panel.
    var isShowingAnyPanel: Bool { isOpen || (presenter()?.isPresented(id: WorkPanelSpec.createSkill.id) ?? false) }

    public func openCreate(editing: PowerUp? = nil) {
        let manager = model.manager
        let create = WorkCreateSkillModel(start: startResearch, update: { try await manager.updateSkill(slug: $0, $1) }, editing: editing, finished: finishedSkill)
        create.close = { [weak self] in self?.presenter()?.close(id: WorkPanelSpec.createSkill.id) }
        create.onCreated = { [weak self] id in
            self?.presenter()?.close(id: WorkPanelSpec.createSkill.id)
            self?.open(preselected: id)
        }
        create.onBackgrounded = { [weak self] in self?.open() }
        presenter()?.present(.createSkill, content: AnyView(WorkCreateSkillView(model: create)))
    }
}

// MARK: Views.

/// The skill's logo if it has one, else a hashed gradient and first letter. Corner radius `size × 0.24`.
struct WorkSkillAvatar: View {
    /// Six pairs, drawn top leading to bottom trailing.
    static let gradients: [(String, String)] = [
        ("#6366F1", "#8B5CF6"), ("#EC4899", "#F97316"), ("#06B6D4", "#3B82F6"), ("#10B981", "#84CC16"), ("#F59E0B", "#EF4444"), ("#8B5CF6", "#EC4899"),
    ]
    var name: String
    var size: CGFloat
    var logo: URL? = nil

    /// Over the unicode scalars from 0: `h × 31 + scalar`, masked to 31 bits. Then `h mod 6`.
    static func gradient(for name: String) -> (String, String) {
        var hash: UInt64 = 0
        for scalar in name.unicodeScalars { hash = (hash &* 31 &+ UInt64(scalar.value)) & 0x7fff_ffff }
        return gradients[Int(hash % UInt64(gradients.count))]
    }

    var body: some View {
        let pair = Self.gradient(for: name)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(LinearGradient(colors: [Color(hex: pair.0), Color(hex: pair.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.5, weight: .bold, design: .rounded)).foregroundStyle(.white))
            if let logo, logo.isFileURL, let image = NSImage(contentsOf: logo) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.24))
            }
        }
        .frame(width: size, height: size)
    }
}

/// The mark with active skills orbiting. Radius 44, angle ≈ elapsed × 0.55 rad/s, paused on hover.
public struct WorkOrbitMath: Equatable, Sendable {
    public static let radius: CGFloat = 44
    public static let radiansPerSecond = 0.55
    public private(set) var offset: Double = 0
    public private(set) var pausedAt: TimeInterval?

    public init() {}

    public func angle(at time: TimeInterval) -> Double { ((pausedAt ?? time) * Self.radiansPerSecond) - offset }

    public var baseOffset: Double { -offset }

    public mutating func pause(at time: TimeInterval) { if pausedAt == nil { pausedAt = time } }

    /// `orbitAngleOffset` accumulates, so the items don't jump on resume.
    public mutating func resume(at time: TimeInterval) {
        guard let pausedAt else { return }
        offset += (time - pausedAt) * Self.radiansPerSecond
        self.pausedAt = nil
    }

    public static func position(index: Int, count: Int, angle: Double) -> CGPoint {
        let step = 2 * Double.pi / Double(max(count, 1))
        let theta = angle + step * Double(index)
        return CGPoint(x: cos(theta) * radius, y: sin(theta) * radius)
    }
}

struct WorkSkillGlyph: View {
    @ObservedObject var model: WorkSkillsModel
    @ViewState private var orbit = WorkOrbitMath()
    @ViewState private var isHovering = false
    @ViewState private var lastActiveCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func scaleKeyframes(growing: Bool) -> [(value: Double, duration: Double)] {
        growing
            ? [(0.86, 0.04), (1.12, 0.14), (1.04, 0.18), (1.0, 0.3)]
            : [(1.0, 0.04), (0.84, 0.12), (0.94, 0.12), (1.0, 0.22)]
    }

    private var isRunning: Bool { !isHovering && !reduceMotion }

    /// Two copies swapped by opacity. Running: the render-server loop, not hit-testable. Paused: the static copy at the
    /// same formula, the only one that takes clicks.
    var body: some View {
        let active = model.manager.activeSkills
        let base = orbit.baseOffset
        let time = orbit.pausedAt ?? Date().timeIntervalSinceReferenceDate
        ZStack {
            Circle().fill(.white.opacity(0.12)).frame(width: 46 + 18 * CGFloat(active.count), height: 46 + 18 * CGFloat(active.count)).blur(radius: 10)
            HelpiiIntroMark().fill(.white).frame(width: 34, height: 34)
                .keyframeAnimator(initialValue: 1.0, trigger: active.count) { mark, scale in
                    mark.scaleEffect(reduceMotion ? 1 : scale)
                } keyframes: { _ in
                    for key in WorkSkillGlyph.scaleKeyframes(growing: active.count >= lastActiveCount) {
                        CubicKeyframe(key.value, duration: key.duration)
                    }
                }
                .onChange(of: active.count) { _, count in lastActiveCount = count }
            ForEach(Array(active.enumerated()), id: \.element.id) { index, skill in
                let path = CoreAnimationOrbitPath.skill(index: index, count: active.count, baseOffset: base)
                let point = path.position(at: time)
                ZStack {
                    CoreAnimationOrbitLoop(size: CGSize(width: 58, height: 58), path: path, isRunning: isRunning) { avatar(skill) }
                        .opacity(isRunning ? 1 : 0)
                        .allowsHitTesting(false)
                    avatar(skill)
                        .overlay(alignment: .topLeading) {
                            // 22x22 black 0.82 with shadow 0.25.
                            Button { model.deactivate(skill.id) } label: {
                                Image(systemName: "xmark.circle.fill").font(.system(size: 12, weight: .bold))
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(.black.opacity(0.82)))
                                    .shadow(color: .black.opacity(0.25), radius: 2)
                            }
                                .buttonStyle(.plain)
                                .help("Remove this skill")
                                .offset(x: -3, y: 3)
                        }
                        .offset(x: point.x, y: point.y)
                        .opacity(isRunning ? 0 : 1)
                        .allowsHitTesting(!isRunning)
                }
            }
        }
        .frame(width: 140, height: 140)
        .onHover { hovering in
            let now = Date().timeIntervalSinceReferenceDate
            if hovering { orbit.pause(at: now) } else { orbit.resume(at: now) }
            isHovering = hovering
        }
        .animation(.easeOut(duration: 0.18), value: model.manager.activePowerUpIDs)
    }

    private func avatar(_ skill: PowerUp) -> some View {
        WorkSkillAvatar(name: skill.displayName, size: 34, logo: skill.logoURL)
            .overlay(RoundedRectangle(cornerRadius: 34 * 0.24).strokeBorder(.white, lineWidth: 34 * 0.04))
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
    }
}

struct WorkSkillListShimmerRow: View {
    var body: some View {
        CoreAnimationPingPongLoop(size: CGSize(width: 250, height: 56), tracks: CoreAnimationPingPongTrack.skillShimmerRow) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08)).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.1)).frame(width: 120, height: 12)
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.06)).frame(width: 180, height: 10)
                }
            }
            .padding(.vertical, 8)
        }
    }
}

struct WorkSkillsPanelView: View {
    @ObservedObject var model: WorkSkillsModel
    @Environment(\.colorScheme) private var colorScheme
    var onCreate: () -> Void
    var onEdit: (PowerUp) -> Void
    var onClose: () -> Void
    @ViewState private var isSearching = false

    var body: some View {
        VStack(spacing: 0) {
            header
            filterBar
            Rectangle().fill(.white.opacity(0.05)).frame(height: 1).padding(.top, 12).padding(.bottom, 12)
            HStack(spacing: 0) {
                list.frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.07)).frame(width: 1)
                detail.frame(width: 400)
            }
        }
        .frame(width: 880, height: 700)
        .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
        .overlay { if let candidate = model.swapCandidate { swapPrompt(candidate) } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            // A 96x62 slot; the 140 orbit overflows it.
            VStack(spacing: 3) {
                WorkSkillGlyph(model: model).frame(width: 96, height: 0)
            }
            .frame(width: 96, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Skills library").font(.system(size: 20, weight: .bold))
                    HomeSpaceSettingsInfoButton("Active skills shape \(appName)'s answers and guide every agent it runs for you.", topic: "skills")
                }
            }
            .padding(.top, 8)
            Spacer()
            if !model.manager.activePowerUpIDs.isEmpty {
                Button("Remove all") { model.removeAll() }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.05)))
                    .help("Turn off all active skills")
            }
            HelpiiGelButton("Import…", systemImageName: "square.and.arrow.down", appearance: .secondaryWhite, action: chooseSkillFile)
            HelpiiGelButton("Create a skill", systemImageName: "plus.circle.fill", action: onCreate)
            Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24).background(Circle().fill(.white.opacity(0.07))) }
                .buttonStyle(.plain)
                .help("Close")
        }
        .padding(10)
    }

    private var appName: String { WorkFeature.appName }

    private var filterBar: some View {
        HStack(spacing: 8) {
            searchControl
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.filterChips, id: \.title) { chip in
                        // A picked chip is solid (white in dark, black in light) with inverse content.
                        let picked = model.filter == chip.filter
                        let solid: Color = colorScheme == .dark ? .white : .black
                        let inverse: Color = colorScheme == .dark ? .black : .white
                        Button { model.filter = chip.filter } label: {
                            HStack(spacing: 4) {
                                if let symbol = chip.symbol {
                                    Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(picked ? inverse : (chip.hex.map { Color(hex: $0) } ?? .secondary))
                                }
                                Text(chip.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                                    .foregroundStyle(picked ? inverse : Color(hex: "#ECECEF"))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(Capsule().fill(picked ? solid : .white.opacity(0.08)))
                            .overlay(Capsule().strokeBorder(.white.opacity(picked ? 0 : 0.1), lineWidth: 0.5))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.leading, 20).padding(.trailing, 20).padding(.bottom, 8)
    }

    private var searchControl: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    isSearching.toggle()
                    if !isSearching { model.search = "" }
                }
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 10.5, weight: .semibold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            if isSearching {
                TextField("Search skills, creators, tags", text: $model.search).textFieldStyle(.plain).font(.system(size: 11.5))
                    .frame(width: 180)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                if !model.search.isEmpty {
                    Button { model.search = "" } label: { Image(systemName: "xmark").font(.system(size: 9)).frame(width: 24, height: 24) }.buttonStyle(.plain)
                }
            }
        }
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                if model.showsShimmerRows {
                    ForEach(0..<WorkSkillsModel.shimmerRowCount, id: \.self) { _ in WorkSkillListShimmerRow() }
                } else if let empty = model.emptyLine {
                    Text(empty).font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 24)
                }
                ForEach(model.visibleSkills) { skill in
                    Button { model.selectedID = skill.id } label: { row(skill) }.buttonStyle(.plain)
                }
            }
            .padding(10)
        }
    }

    private func row(_ skill: PowerUp) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                WorkSkillAvatar(name: skill.displayName, size: 40, logo: skill.logoURL)
                if model.manager.isActive(skill.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(skill.displayName).font(.system(size: 13.5, weight: .semibold))
                HStack(spacing: 5) {
                    WorkSkillAvatar(name: skill.creator, size: 13)
                    Text(skill.creator)
                    if skill.isCreating { Text("Creating") }
                    if let used = WorkSkillsModel.usedThisLine(skill) { Text(used).fontWeight(.medium) }
                }
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 21).fill(.white.opacity(model.selectedID == skill.id ? 0.08 : 0)))
    }

    private func authorPage(_ key: String) -> some View {
        let skills = model.skills(byAuthor: key)
        let counts = WorkSkillsModel.authorCounts(skills: skills.count, people: skills.reduce(0) { $0 + ($1.remoteUsersCount ?? 0) })
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { model.selectedAuthor = nil } label: { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)) }.buttonStyle(.plain)
                WorkSkillAvatar(name: model.authorName(key), size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Skills by \(model.authorName(key))").font(.system(size: 18, weight: .bold))
                    Text(counts.skills).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(counts.people).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(skills) { skill in
                    Button {
                        model.selectedID = skill.id
                        model.selectedAuthor = nil
                    } label: {
                        HStack(spacing: 10) {
                            WorkSkillAvatar(name: skill.displayName, size: 38, logo: skill.logoURL)
                            Text(skill.displayName).font(.system(size: 13, weight: .semibold))
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder private var detail: some View {
        if let key = model.selectedAuthor {
            authorPage(key)
        } else if let skill = model.selected {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        detailHeader(skill)
                        if skill.reviewStatus == .inReview { SkillStatusPillView(pill: .inReview) }
                        if skill.isTeamShared { SkillStatusPillView(pill: .shared(teamName: model.manager.callerTeam?.name)) }
                        if skill.isCreating {
                            Text("Creating \"\(skill.displayName)\"").font(.system(size: 14.5, weight: .bold))
                        } else if skill.reviewStatus == .failed {
                            Label("Creating \"\(skill.displayName)\" failed", systemImage: "exclamationmark.triangle.fill").font(.system(size: 14.5, weight: .bold))
                            Button("Remove") { Task { await model.delete(skill) } }.font(.system(size: 12, weight: .semibold))
                        }
                        if !skill.oneLiner.isEmpty {
                            Text(skill.oneLiner).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(hex: "#ECECEF"))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !skill.blurb.isEmpty {
                            Text(skill.blurb).font(.system(size: 12.5)).foregroundStyle(Color(hex: "#9093A0")).fixedSize(horizontal: false, vertical: true)
                        }
                        if !skill.whatsInside.isEmpty {
                            // A hairline, the title, then sparkle rows.
                            VStack(alignment: .leading, spacing: 8) {
                                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                                Text("INSIDE THIS SKILL").font(.system(size: 8.5, weight: .heavy)).opacity(0.75)
                                ForEach(skill.whatsInside, id: \.self) { line in
                                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                                        Image(systemName: "sparkle").font(.system(size: 8, weight: .semibold))
                                        Text(line).font(.system(size: 11.5))
                                    }
                                    .foregroundStyle(Color(hex: "#9093A0"))
                                }
                            }
                            .padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                VStack(alignment: .leading, spacing: 10) {
                    usageRow(skill)
                    actions(skill)
                }
                .padding(.horizontal, 20).padding(.vertical, 20)
            }
        } else {
            Color.clear
        }
    }

    /// Name, seal, badges and the tag sections on the left; the 56 avatar on the right.
    private func detailHeader(_ skill: PowerUp) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Text(WorkSkillsModel.detailTitle(skill)).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(Color(hex: "#ECECEF"))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if skill.isVerified { SkillVerifiedBadge(size: 13) }
                    ForEach(skill.statusBadges, id: \.self) { SkillStatusBadgeChip(badge: $0, fontSize: 9) }
                }
                if let app = skill.builtForAppName, !app.isEmpty { section("BUILT FOR") { chip(app) } }
                if !skill.tags.isEmpty {
                    section("GOOD FOR") { SkillFlowLayout(spacing: 6, maxRows: 2).rows { ForEach(skill.tags, id: \.self) { chip($0) } } }
                }
            }
            Spacer(minLength: 8)
            WorkSkillAvatar(name: skill.displayName, size: 56, logo: skill.logoURL)
        }
    }

    /// The usage line and "Created by" with the author's button.
    private func usageRow(_ skill: PowerUp) -> some View {
        let count = skill.remoteUsersCount ?? 0
        return HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "person.2.fill").font(.system(size: 10, weight: .semibold))
                Text(model.usersLine(skill)).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(Color(hex: count > 0 ? "#ECECEF" : "#9093A0"))
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 6) {
                Text("Created by").font(.system(size: 11)).foregroundStyle(Color(hex: "#9093A0"))
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { model.selectedAuthor = WorkSkillsModel.authorKey(skill) }
                } label: {
                    HStack(spacing: 6) {
                        WorkSkillAvatar(name: skill.creator, size: 18).clipShape(Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 1))
                        Text(skill.creator).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: "#ECECEF"))
                    }
                    .padding(.leading, 5).padding(.trailing, 10).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.06)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actions(_ skill: PowerUp) -> some View {
        HStack(spacing: 5) {
            if model.manager.isActive(skill.id) {
                HelpiiGelButton("Active", systemImageName: "checkmark", appearance: .secondaryWhite) { model.deactivate(skill.id) }
            } else {
                HelpiiGelButton("Activate", systemImageName: "plus.circle.fill") { model.activate(skill) }
                    .disabled(skill.isCreating)
            }
            if skill.isMine {
                HelpiiGelButton("Edit", systemImageName: "pencil", appearance: .secondaryWhite) { onEdit(skill) }
            }
            if WorkSkillsModel.canDelete(skill) {
                HelpiiGelButton("Delete", systemImageName: "trash", appearance: .secondaryWhite) { confirmDelete(skill) }
            }
            if SkillMarkdownExporter.canExport(skill) {
                HelpiiGelButton("Export…", systemImageName: "square.and.arrow.up", appearance: .secondaryWhite) { chooseExportFile(skill) }
            }
        }
    }

    /// A Markdown skill file into the imported folder.
    private func chooseSkillFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importSkill(from: url)
    }

    /// Where the exported `.md` goes.
    private func chooseExportFile(_ skill: PowerUp) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = SkillMarkdownExporter.fileName(for: skill)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.export(skill, to: url)
    }

    private func confirmDelete(_ skill: PowerUp) {
        let alert = NSAlert()
        alert.messageText = "Delete \"\(skill.displayName)\""
        alert.informativeText = "The skill will be deleted from the library for good. There's no undo."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { Task { await model.delete(skill) } }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 8.5, weight: .heavy)).opacity(0.75)
            content()
        }
    }

    private func chip(_ text: String) -> some View { SkillTagChip(text: text) }

    /// A compact prompt, not a sheet.
    private func swapPrompt(_ candidate: PowerUp) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                Text(SkillCopy.slotsFull(replacing: candidate.displayName)).font(.system(size: 10.5)).multilineTextAlignment(.leading).frame(maxWidth: 220, alignment: .leading)
                ForEach(model.manager.activeSkills) { skill in
                    WorkSkillSwapItem(skill: skill) { model.swap(out: skill.id) }
                }
                Button { model.cancelSwap() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22) }
                    .buttonStyle(.plain)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(.regularMaterial))
            .padding(.bottom, 16)
        }
    }
}

private struct WorkSkillSwapItem: View {
    let skill: PowerUp
    let action: () -> Void
    @ViewState private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                WorkSkillAvatar(name: skill.displayName, size: 34, logo: skill.logoURL)
                    .overlay(alignment: .topTrailing) {
                        if isHovering {
                            Image(systemName: "arrow.left.arrow.right.circle.fill").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .background(Circle().fill(.black.opacity(0.82)))
                                .offset(x: 5, y: -5)
                        }
                    }
                Text(skill.displayName).font(.system(size: 9)).frame(maxWidth: 64).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(isHovering ? 0.1 : 0)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SkillCopy.swapOut(skill.displayName))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
}

struct WorkCreateSkillView: View {
    @ObservedObject var model: WorkCreateSkillModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.step == .edit ? "Edit skill" : "Create a skill").font(.system(size: 17, weight: .bold))
                if model.step == .edit {
                    Text("Published skills go back through review after edits.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 12)
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            content.padding(18)
            Spacer(minLength: 0)
        }
        .frame(width: WorkCreateSkillModel.panelSize(step: model.step).width, height: WorkCreateSkillModel.panelSize(step: model.step).height)
        .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .form:
            VStack(alignment: .leading, spacing: 14) {
                Text("What should \(WorkFeature.appName) learn?").font(.system(size: 12, weight: .medium))
                TextEditor(text: $model.text)
                    .font(.system(size: 12))
                    .frame(height: 260)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.08)))
                    .overlay(alignment: .topLeading) {
                        if model.text.isEmpty {
                            Text(WorkCreateSkillModel.placeholder(appName: WorkFeature.appName))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                if let error = model.error { Label(error, systemImage: "exclamationmark.circle.fill").font(.system(size: 10.5)) }
                HelpiiGelButton("Create my skill", systemImageName: "wand.and.stars", fillsWidth: true) { model.next() }
                    .disabled(!model.canContinue)
                HStack {
                    Spacer()
                    // The panel is borderless and no other way out was read.
                    Button("Close") { model.close() }.buttonStyle(.plain).font(.system(size: 11))
                }
            }
        case .confirm:
            VStack(spacing: 12) {
                Image(systemName: "wand.and.stars").font(.system(size: 26, weight: .bold))
                Text("Ready to create your skill?").font(.system(size: 15, weight: .bold))
                Text(WorkCreateSkillModel.confirmLine(appName: WorkFeature.appName)).font(.system(size: 11.5)).multilineTextAlignment(.center).frame(maxWidth: 400)
                HStack(spacing: 10) {
                    HelpiiGelButton("Back", appearance: .secondaryWhite) { model.back() }
                    HelpiiGelButton(model.isStarting ? "Starting" : "Start creating") { Task { await model.beginCreating() } }.disabled(model.isStarting)
                }
            }
        case .progress:
            VStack(spacing: 12) {
                Text("Building your skill").font(.system(size: 15, weight: .bold))
                Text(WorkCreateSkillModel.progressLine(appName: WorkFeature.appName)).font(.system(size: 11.5)).frame(maxWidth: 380).multilineTextAlignment(.center)
                if let error = model.error { Label(error, systemImage: "exclamationmark.circle.fill").font(.system(size: 10.5)).multilineTextAlignment(.center).frame(maxWidth: 380) }
                HelpiiGelButton("Do in background", appearance: .secondaryWhite) { model.doInBackground() }
            }
        case .edit:
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    WorkSkillLogoWell(model: model)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("e.g. Meeting Notes Ninja", text: $model.name)
                            .textFieldStyle(.plain).font(.system(size: 12))
                            .padding(.horizontal, 11).padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.06)))
                        Text("Name and logo apply right away.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                if let error = model.error { Label(error, systemImage: "exclamationmark.circle.fill").font(.system(size: 10.5)) }
                HelpiiGelButton("Save changes", systemImageName: "checkmark.circle.fill", fillsWidth: true) { Task { await model.saveEdit() } }
                HStack {
                    Spacer()
                    // The panel is borderless and no other way out was read.
                    Button("Close") { model.close() }.buttonStyle(.plain).font(.system(size: 11))
                }
            }
        }
    }
}

/// Logo well, integrations layout table: 72×72, radius 17, stroke 0.16; empty fill 0.04 with dashed stroke 0.22 (4,3), stack 4, icon 17 semibold,
/// label 9 semibold; edit badge 16 bold black 0.82 at offset y 5; remove 13 bold at offset (5,-5). `NSOpenPanel`, single selection.
struct WorkSkillLogoWell: View {
    @ObservedObject var model: WorkCreateSkillModel

    private var image: NSImage? {
        if let data = model.logoData { return NSImage(data: data) }
        if let url = model.currentLogoURL, url.isFileURL { return NSImage(contentsOf: url) }
        return nil
    }

    var body: some View {
        Button(action: pick) {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill().frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 17))
                    RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.16))
                } else {
                    RoundedRectangle(cornerRadius: 17).fill(.white.opacity(0.04))
                    RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 17, weight: .semibold))
                        Text("Skill logo").font(.system(size: 9, weight: .semibold))
                    }
                }
            }
            .frame(width: 72, height: 72)
            .overlay(alignment: .bottomTrailing) {
                if image != nil {
                    Image(systemName: "pencil.circle.fill").font(.system(size: 16, weight: .bold)).shadow(color: .black.opacity(0.82), radius: 1.5, y: 0.5).offset(y: 5)
                }
            }
        }
        .buttonStyle(.plain)
        .help(image == nil ? "Add a square skill logo" : (model.logoData == nil ? "Change the skill logo" : "Replace the skill logo"))
        .overlay(alignment: .topTrailing) {
            if image != nil {
                Button(action: model.removeLogo) { Image(systemName: "xmark.circle.fill").font(.system(size: 13, weight: .bold)) }
                    .buttonStyle(.plain)
                    .help(model.logoData == nil ? "Remove the logo" : "Keep the current logo instead")
                    .offset(x: 5, y: -5)
            }
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .webP]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        model.setLogo(data: data, fileExtension: url.pathExtension)
    }
}

// MARK: Seeding

/// Copies bundled guidance into the app's skills folder on setup. File tools stay inside the job folder, so the turn gets the text itself.
public struct WorkSkillSeeding: Sendable {
    public let bundled: URL?
    public let destination: URL

    public init(bundled: URL?, skillsRoot: URL) {
        self.bundled = bundled
        destination = skillsRoot.appendingPathComponent("bundled", isDirectory: true)
    }

    /// Replaces a bundled folder only when its contents changed, so an unchanged launch writes nothing. Returns what was copied.
    @discardableResult
    public func seed() -> [String] {
        guard let bundled, let names = try? FileManager.default.contentsOfDirectory(atPath: bundled.path) else { return [] }
        var copied: [String] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let source = bundled.appendingPathComponent(name, isDirectory: true)
            let target = destination.appendingPathComponent(name, isDirectory: true)
            guard !Self.sameContents(source, target) else { continue }
            let manager = FileManager.default
            try? manager.createDirectory(at: destination, withIntermediateDirectories: true)
            let scratch = destination.appendingPathComponent(".\(name)-\(UUID().uuidString)", isDirectory: true)
            guard (try? manager.copyItem(at: source, to: scratch)) != nil else { continue }
            try? manager.removeItem(at: target)
            if (try? manager.moveItem(at: scratch, to: target)) != nil { copied.append(name) } else { try? manager.removeItem(at: scratch) }
        }
        return copied
    }

    /// Nil when none is seeded.
    public func bundledCatalog() -> String? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: destination.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
        let entries = names.compactMap { name -> String? in
            guard let text = guidance(named: name) else { return nil }
            let file = destination.appendingPathComponent(name, isDirectory: true).appendingPathComponent(SkillFileStore.skillFileName)
            return "- \(name) (\(file.path)): \(Self.frontMatterDescription(text) ?? name)"
        }
        guard !entries.isEmpty else { return nil }
        return "Bundled skills. When a task is in one's area, read its file before you begin:\n" + entries.joined(separator: "\n")
    }

    static func frontMatterDescription(_ text: String) -> String? {
        text.components(separatedBy: "\n").prefix(10).first { $0.hasPrefix("description:") }.map { String($0.dropFirst("description:".count)).trimmingCharacters(in: .whitespaces) }
    }

    /// The seeded skill's text for a turn. Nil before seeding.
    public func guidance(named name: String) -> String? {
        try? String(contentsOf: destination.appendingPathComponent(name, isDirectory: true).appendingPathComponent(SkillFileStore.skillFileName), encoding: .utf8)
    }

    private static func sameContents(_ a: URL, _ b: URL) -> Bool { snapshot(a) == snapshot(b) && !snapshot(a).isEmpty }

    private static func snapshot(_ root: URL) -> [String: Data] {
        var found: [String: Data] = [:]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return found }
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            found[String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count))] = try? Data(contentsOf: url)
        }
        return found
    }
}
