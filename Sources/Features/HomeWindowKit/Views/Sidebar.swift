import HelpiiDesign
import SwiftUI

/// Header squiggle: (0, 2) → (64, 2.5), wobble 0.8, segment 8.
struct SidebarSquiggle: Shape {
    var seed: Int

    func path(in rect: CGRect) -> Path {
        let points = HeyHelpiiSketchGeometry.wavyLinePoints(
            from: CGPoint(x: 0, y: 2),
            to: CGPoint(x: 64, y: 2.5),
            wobble: 0.8,
            segment: 8,
            seed: seed
        )
        var path = Path(HeyHelpiiSketchGeometry.smoothedPath(points, closed: false))
        if let last = points.last { path.addLine(to: last) }
        return path
    }
}

struct HeyHelpiiWindowSidebar: View {
    @ObservedObject var model: HeyHelpiiWindowModel
    @ObservedObject var viewModel: HeyHelpiiWindowViewModel
    var actions: HeyHelpiiWindowActions

    @ViewState private var isEarlierExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.clear
                HeyHelpiiWindowDragArea()
            }
            .frame(height: HeyHelpiiWindowMetrics.chromeBandHeight)
            ScrollView(.vertical) {
                sections
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            HeyHelpiiWindowAccountRow(
                account: viewModel.account,
                openAccount: actions.openAccount,
                openSettings: { model.select(HeyHelpiiWindowKey.settingsRaw) }
            )
        }
        .onAppear { actions.sidebarAppeared() }
    }

    private var sections: some View {
        let buckets = viewModel.sidebarEntries
        return VStack(alignment: .leading, spacing: 3) {
            row(HeyHelpiiWindowSidebarEntry.main(state: viewModel.mainThreadIsBusy ? .working : .idle), moveToEarlier: nil)
            Color.clear.frame(height: 10)
            if !buckets.working.isEmpty {
                SidebarSectionHeader(title: HeyHelpiiWindowCopy.working, symbolName: "pencil.and.scribble")
                ForEach(buckets.working) { row($0, moveToEarlier: nil) }
                Color.clear.frame(height: 12)
            }
            if !buckets.recents.isEmpty {
                SidebarSectionHeader(title: HeyHelpiiWindowCopy.recents, symbolName: "clock")
                ForEach(buckets.recents) { entry in
                    // Only Recents rows ask, and only a movable entry gets the `xmark`.
                    row(entry, moveToEarlier: entry.isMovableToEarlier ? {
                        withAnimation(HeyHelpiiWindowSidebarAnimation.moveToEarlier) { actions.moveToEarlier(key: entry.key) }
                    } : nil)
                }
                Color.clear.frame(height: 12)
            }
            earlierSection(buckets.earlier)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private func earlierSection(_ earlier: [HeyHelpiiWindowSidebarEntry]) -> some View {
        if !earlier.isEmpty {
            Button {
                withAnimation(HeyHelpiiWindowSidebarAnimation.earlierToggle) {
                    isEarlierExpanded.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 6) {
                    SidebarSectionHeader(title: HeyHelpiiWindowCopy.earlier, symbolName: "archivebox")
                        .padding(.trailing, -10)
                    Text("\(earlier.count)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(WindowInk.secondary)
                        .padding(.top, 8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(WindowInk.tertiary)
                        .rotationEffect(.degrees(isEarlierExpanded ? 90 : 0))
                        .padding(.top, 9)
                        .padding(.trailing, 12)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isEarlierExpanded ? HeyHelpiiWindowCopy.hideEarlierChats : HeyHelpiiWindowCopy.showEarlierChats)
            if isEarlierExpanded {
                ForEach(earlier) { row($0, moveToEarlier: nil) }
            }
        }
    }

    private func row(_ entry: HeyHelpiiWindowSidebarEntry, moveToEarlier: (() -> Void)?) -> some View {
        HeyHelpiiWindowSidebarRow(
            entry: entry,
            isSelected: (model.selectedKey ?? HeyHelpiiWindowKey.mainRaw) == entry.key,
            select: {
                withAnimation(HeyHelpiiWindowAnimation.columns) { model.select(entry.key) }
            },
            moveToEarlier: moveToEarlier
        )
    }
}

struct HelpiiNoteChip: View {
    var stock: HelpiiPaperStock
    var symbolName: String
    var seed: Int
    var size: CGFloat

    static func cornerRadius(size: CGFloat) -> CGFloat { size * 5 / 24 }
    static func symbolPointSize(size: CGFloat) -> CGFloat { size * 11 / 24 }
    static let strokeSeedOffset = 9
    static let strokeJitter: CGFloat = 0.6
    static let strokeOpacity = 0.55
    static let strokeWidth: CGFloat = 1.1
    static let defaultFillJitter: CGFloat = 0.5

    var body: some View {
        let radius = Self.cornerRadius(size: size)
        ZStack {
            HelpiiSketchRect(radius: radius, seed: seed, jitter: Self.defaultFillJitter)
                .fill(stock.fill.color)
            HelpiiSketchRect(radius: radius, seed: seed + Self.strokeSeedOffset, jitter: Self.strokeJitter)
                .stroke(stock.ink.color.opacity(Self.strokeOpacity), style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round, lineJoin: .round))
            Image(systemName: symbolName)
                .font(.system(size: Self.symbolPointSize(size: size), weight: .semibold))
                .foregroundStyle(stock.ink.color)
        }
        .frame(width: size, height: size)
    }
}

/// Sidebar animations. The 0.38/0.86 spring belongs to the row `xmark`, not the Earlier toggle; the toggle animates
/// with the gel spring at 0.25.
public enum HeyHelpiiWindowSidebarAnimation {
    public static let moveToEarlierResponse = 0.38
    public static let moveToEarlierDamping = 0.86
    public static let earlierToggleResponse = 0.25

    public static let moveToEarlier = Animation.spring(response: moveToEarlierResponse, dampingFraction: moveToEarlierDamping, blendDuration: 0)
    public static let earlierToggle = HelpiiGelSpring.animation(response: earlierToggleResponse)
}

struct SidebarSectionHeader: View {
    var title: String
    var symbolName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbolName).font(.system(size: 9, weight: .bold))
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.3)
            }
            .foregroundStyle(WindowInk.tertiary)
            SidebarSquiggle(seed: HeyHelpiiWindowRowMath.seed(forKey: title))
                .stroke(WindowInk.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(width: 66, height: 5, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

struct HeyHelpiiWindowSidebarRow: View {
    static let rowHeight: CGFloat = 38
    static let glyphSize: CGFloat = 24

    var entry: HeyHelpiiWindowSidebarEntry
    var isSelected: Bool
    var select: () -> Void
    var moveToEarlier: (() -> Void)?

    @ViewState private var isHovered = false
    @ViewState private var isCloseHovered = false

    private var seed: Int { HeyHelpiiWindowRowMath.seed(forKey: entry.key) }

    var body: some View {
        Button(action: select) { label }
            .buttonStyle(.plain)
            .overlay(alignment: .trailing) {
                if let moveToEarlier, isHovered {
                    Button(action: moveToEarlier) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(WindowInk.tertiary)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(WindowInk.primary.opacity(isCloseHovered ? 0.12 : 0)))
                    }
                    .buttonStyle(.plain)
                    .onHover { isCloseHovered = $0 }
                    .padding(.trailing, 9)
                }
            }
            .onHover { isHovered = $0 }
            .animation(.spring(response: 0.3, dampingFraction: 0.7, blendDuration: 0), value: isSelected)
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var label: some View {
        HStack(spacing: 10) {
            // No glyph draws the entry's note chip on its paper; a glyph draws the hand-off tile.
            Group {
                if entry.glyph == nil {
                    HelpiiNoteChip(stock: entry.stock, symbolName: entry.symbolName, seed: seed, size: Self.glyphSize)
                } else {
                    WindowAgentAvatar(key: entry.key, name: entry.name, symbolName: entry.symbolName, glyph: entry.glyph, size: Self.glyphSize)
                }
            }
                .rotationEffect(.degrees(HeyHelpiiWindowRowMath.glyphRotationDegrees(seed: seed, isHovered: isHovered, isSelected: isSelected)))
                .scaleEffect(HeyHelpiiWindowRowMath.glyphScale(isHovered: isHovered, isSelected: isSelected))
            Text(entry.name)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(WindowInk.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if let dot = entry.unreadDot {
                HomeSpaceSidebarUnreadDot(state: dot)
            }
            if let tag = entry.state.sidebarTag {
                Text(tag)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WindowInk.secondary)
                    .lineLimit(1)
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 9)
        .frame(height: Self.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { SidebarRowPaper(stock: entry.stock, seed: seed, isSelected: isSelected) }
        .rotationEffect(.degrees(HeyHelpiiWindowRowMath.rowRotationDegrees(isSelected: isSelected)))
        .contentShape(Rectangle())
    }
}

struct SidebarRowPaper: View {
    var stock: HelpiiPaperStock
    var seed: Int
    var isSelected: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            HelpiiSketchRect(radius: 7, seed: seed + 2, jitter: 0.5)
                .fill(stock.fill.color)
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1.5)
            HelpiiSketchRect(radius: 7, seed: seed + 2, jitter: 0.6)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
            HelpiiSketchRect(radius: 7, seed: seed + 2, jitter: 0.6)
                .stroke(
                    LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            Rectangle()
                .fill(stock.fill.color.opacity(0.9))
                .overlay(Rectangle().stroke(stock.fill.color.opacity(0.4), lineWidth: 1.2))
                .frame(width: 24, height: 8)
                .rotationEffect(.degrees(-28))
                .shadow(color: .black.opacity(0.25), radius: 0.6, y: 0.4)
                .offset(x: -6, y: -3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .opacity(isSelected ? 1 : 0)
    }
}

struct HeyHelpiiWindowAccountRow: View {
    var account: HeyHelpiiWindowAccount
    var openAccount: () -> Void
    var openSettings: () -> Void

    @ViewState private var isHovered = false
    @ViewState private var isGearHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: openAccount) {
                HStack(spacing: 9) {
                    HomeSpaceAccountAvatarDisc(size: 28, initial: HeyHelpiiWindowFormat.initials(name: account.name))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.name ?? HeyHelpiiWindowCopy.yourAccount)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(WindowInk.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        HStack(spacing: 6) {
                            Text(account.planLabel)
                                .font(.system(size: 11))
                                .foregroundStyle(WindowInk.secondary)
                            if let usage = account.usage {
                                HeyHelpiiWindowUsageRing(usage: usage)
                            }
                        }
                        .frame(height: 13)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(HeyHelpiiWindowCopy.account)
            Button(action: openSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(WindowInk.primary.opacity(0.6))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(WindowInk.hairline.opacity(isGearHovered ? 0.05 : 0)))
            }
            .buttonStyle(.plain)
            .help(HeyHelpiiWindowCopy.settings)
            .onHover { isGearHovered = $0 }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(WindowInk.hairline.opacity(isHovered ? 0.09 : 0.05)))
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .overlay(alignment: .top) {
            WindowHairline().padding(.horizontal, 14).offset(y: -6)
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

struct HeyHelpiiWindowUsageRing: View {
    var usage: HeyHelpiiWindowUsage
    @ViewState private var isHovered = false

    var body: some View {
        ZStack {
            Circle().stroke(WindowInk.primary.opacity(0.18), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: usage.arcFraction)
                .stroke(
                    usage.isNearLimit ? Color(.sRGB, red: 0.96, green: 0.3, blue: 0.28, opacity: 1) : WindowInk.primary.opacity(0.9),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .padding(3)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .overlay(alignment: .bottomLeading) {
            if isHovered {
                HelpiiUsageCard(usage: usage)
                    .fixedSize()
                    .offset(x: -40, y: -26)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                    .zIndex(10)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .accessibilityLabel(HeyHelpiiWindowCopy.monthlyUsage)
        .accessibilityValue(usage.accessibilityValue)
    }
}

struct HelpiiUsageCard: View {
    var usage: HeyHelpiiWindowUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            UsageCardRow(title: HeyHelpiiWindowCopy.agentMessages, used: usage.agentUsed, limit: usage.agentLimit, isUnlimited: false, fraction: usage.agentFraction)
            WindowInk.primary.opacity(0.12).frame(height: 1)
            UsageCardRow(title: HeyHelpiiWindowCopy.voiceMessages, used: usage.voiceUsed, limit: usage.voiceLimit, isUnlimited: usage.isVoiceUnlimited, fraction: usage.voiceFraction)
            Text("Resets \(usage.resetsPhrase)")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(WindowInk.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(HomeSpaceWindowTheme.receivedBubble)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(WindowInk.hairline.opacity(0.08), lineWidth: 1))
    }
}

/// The minimum fill width is not captured.
struct UsageCardRow: View {
    var title: String
    var used: Int
    var limit: Int
    var isUnlimited: Bool
    var fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .kerning(0.5)
                .foregroundStyle(WindowInk.tertiary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(isUnlimited ? HeyHelpiiWindowCopy.unlimited : "\(used)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(WindowInk.primary)
                if !isUnlimited {
                    Text("/ \(limit) this month")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WindowInk.secondary)
                }
            }
            ZStack(alignment: .leading) {
                Capsule().fill(WindowInk.primary.opacity(0.14)).frame(width: 150, height: 4)
                Capsule().fill(WindowInk.primary).frame(width: 150 * fraction, height: 4)
            }
        }
    }
}
