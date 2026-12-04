import HelpiiDesign
import SwiftUI
import UniformTypeIdentifiers

/// Root of the window.
public struct HeyHelpiiWindowContent<SettingsContent: View>: View {
    @ObservedObject var model: HeyHelpiiWindowModel
    @ObservedObject var viewModel: HeyHelpiiWindowViewModel
    var actions: HeyHelpiiWindowActions
    var analytics: HeyHelpiiWindowAnalytics
    var close: () -> Void
    var miniaturize: () -> Void
    var toggleFullScreen: () -> Void
    var settingsContent: () -> SettingsContent

    public init(
        model: HeyHelpiiWindowModel,
        viewModel: HeyHelpiiWindowViewModel,
        actions: HeyHelpiiWindowActions,
        analytics: HeyHelpiiWindowAnalytics = HeyHelpiiWindowNoAnalytics(),
        close: @escaping () -> Void,
        miniaturize: @escaping () -> Void,
        toggleFullScreen: @escaping () -> Void,
        @ViewBuilder settingsContent: @escaping () -> SettingsContent
    ) {
        self.model = model
        self.viewModel = viewModel
        self.actions = actions
        self.analytics = analytics
        self.close = close
        self.miniaturize = miniaturize
        self.toggleFullScreen = toggleFullScreen
        self.settingsContent = settingsContent
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                columns(size: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                chromeRow
            }
            .animation(HeyHelpiiWindowAnimation.columns, value: model.isSidebarShown)
            .animation(HeyHelpiiWindowAnimation.columns, value: model.documentPath)
        }
        // Under glass the window's own glass sheet is the background.
        .background(HelpiiGlassAwareFill(HomeSpaceWindowTheme.windowBackground, glassOpacity: 0))
        .ignoresSafeArea(.all)
    }

    private func columns(size: CGSize) -> some View {
        HStack(spacing: 0) {
            if model.isSidebarShown {
                HeyHelpiiWindowSidebar(model: model, viewModel: viewModel, actions: actions)
                    .frame(width: HeyHelpiiWindowMetrics.sidebarWidth, height: size.height)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            mainCard
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            if let path = model.documentPath {
                HeyHelpiiWindowDocumentColumn(path: path, actions: actions, analytics: analytics) {
                    withAnimation(HeyHelpiiWindowAnimation.columns) {
                        _ = model.setDocument(path: nil, threadID: nil)
                    }
                }
                .frame(width: model.documentWidth, height: size.height)
                .overlay(alignment: .leading) {
                    HeyHelpiiWindowColumnResizeHandle(model: model, windowWidth: size.width)
                        .offset(x: -8)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private var mainCard: some View {
        mainContent
            .animation(.easeOut(duration: 0.16), value: model.selectedKey)
            .background(HelpiiGlassAwareFill(HomeSpaceWindowTheme.mainCardSurface, glassOpacity: HeyHelpiiWindowMetrics.glassCardOpacity))
            .clipShape(RoundedRectangle(cornerRadius: HeyHelpiiWindowMetrics.cardCornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: HeyHelpiiWindowMetrics.cardCornerRadius)
                    .stroke(WindowInk.hairline.opacity(HeyHelpiiWindowMetrics.cardStrokeOpacity), lineWidth: 1)
            }
            .overlay {
                // The card shows it.
                if model.isFileDragOverWindow {
                    HeyHelpiiWindowDropTargetOverlay(cornerRadius: HeyHelpiiWindowMetrics.cardCornerRadius)
                }
            }
            .animation(.easeOut(duration: 0.14), value: model.isFileDragOverWindow)
            .padding(.top, HeyHelpiiWindowMetrics.cardPaddingTop)
            .padding(.bottom, HeyHelpiiWindowMetrics.cardPaddingBottom)
            .padding(.leading, HeyHelpiiWindowGeometry.cardLeadingPadding(sidebarShown: model.isSidebarShown))
            .padding(.trailing, HeyHelpiiWindowMetrics.cardPaddingTrailing)
    }

    @ViewBuilder
    private var mainContent: some View {
        let key = model.selectedKey ?? HeyHelpiiWindowKey.mainRaw
        if key == HeyHelpiiWindowKey.settingsRaw {
            VStack(spacing: 0) {
                HeyHelpiiWindowSettingsHeader(
                    titleLeading: HeyHelpiiWindowGeometry.titleLeading(sidebarShown: model.isSidebarShown)
                )
                settingsContent()
                    .padding(.top, 6)
                    .padding(.trailing, 12)
            }
        } else if let thread = viewModel.thread(forKey: key) {
            HeyHelpiiWindowConversation(
                thread: thread,
                model: model,
                viewModel: viewModel,
                actions: actions,
                analytics: analytics
            )
            .id(key)
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(HeyHelpiiWindowCopy.chatGone)
                    .font(.system(size: 13))
                    .foregroundStyle(WindowInk.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var chromeRow: some View {
        HStack(spacing: HeyHelpiiWindowMetrics.chromeSpacing) {
            HeyHelpiiWindowTrafficLights(
                isFullScreen: model.isFullScreen,
                close: close,
                miniaturize: miniaturize,
                toggleFullScreen: toggleFullScreen
            )
            if model.selectedKey == HeyHelpiiWindowKey.settingsRaw {
                HeyHelpiiWindowBackChip { model.leaveSettings() }
            } else {
                HeyHelpiiWindowHeaderButton(
                    systemImageName: "sidebar.left",
                    help: model.isSidebarShown ? HeyHelpiiWindowCopy.hideSidebar : HeyHelpiiWindowCopy.showSidebar
                ) {
                    withAnimation(HeyHelpiiWindowAnimation.columns) { model.toggleSidebar() }
                }
            }
        }
        .padding(.leading, HeyHelpiiWindowMetrics.chromeLeading)
        .frame(height: HeyHelpiiWindowMetrics.chromeBandHeight)
    }
}

struct HeyHelpiiWindowDropTargetOverlay: View {
    var cornerRadius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(HomeSpaceWindowTheme.mainCardSurface.opacity(0.72))
            RoundedRectangle(cornerRadius: cornerRadius)
                .inset(by: 1)
                .stroke(WindowInk.dropBlue.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            VStack(spacing: 6) {
                Image(systemName: "paperclip")
                    .font(.system(size: 22, weight: .semibold))
                Text(HeyHelpiiWindowCopy.dropToAttach)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(WindowInk.dropBlue)
        }
        .allowsHitTesting(false)
    }
}

/// The horizontal padding constant was not captured.
public struct HeyHelpiiWindowEmptyConversation: View {
    static let defaultHorizontalPadding: CGFloat = 24

    public init() {}

    public var body: some View {
        VStack(spacing: 6) {
            Text(HeyHelpiiWindowCopy.noAgentsTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(WindowInk.primary)
            Text(HeyHelpiiWindowCopy.noAgentsBody)
                .font(.system(size: 12))
                .foregroundStyle(WindowInk.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Self.defaultHorizontalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HelpiiGlassAwareFill(HomeSpaceWindowTheme.mainCardSurface, glassOpacity: 0))
    }
}

struct HeyHelpiiWindowSettingsHeader: View {
    var titleLeading: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text(HeyHelpiiWindowCopy.settings)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(WindowInk.primary)
            Spacer(minLength: 0)
        }
        .padding(.leading, HeyHelpiiWindowGeometry.settingsHeaderLeading(titleLeading: titleLeading))
        .padding(.trailing, 12)
        .frame(height: HeyHelpiiWindowMetrics.columnHeaderHeight)
        .overlay(alignment: .bottom) { WindowHairline() }
    }
}

/// Bottom line of title rows: primary @0.07, 1 pt.
struct WindowHairline: View {
    var body: some View {
        WindowInk.hairline.opacity(0.07).frame(height: 1)
    }
}
