import HelpiiDesign
import SwiftUI

struct AgentsSettingsContent: View {
    @ObservedObject var model: AgentsSettingsModel
    let extraContent: AnyView?

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.agents.title) {
            HomeSpaceSettingsGroup("Workspace") {
                HomeSpaceSettingsActionRow(
                    "Agent folder",
                    info: SettingsInfo.agentFolder,
                    trailingText: model.folderText
                ) { Task { await model.chooseFolder() } }
                if model.folderPath != nil {
                    HomeSpaceSettingsRowDivider()
                    HomeSpaceSettingsActionRow("Reset to default folder") { model.resetFolder() }
                }
            }
            HomeSpaceSettingsGroup("Autonomy") {
                HomeSpaceSettingsToggleRow(
                    "Auto-approve extra usage",
                    analyticsKey: "auto_approve_extra_usage",
                    info: SettingsInfo.autoApprove,
                    isOn: Binding(get: { model.autoApprovesExtraUsage }, set: { model.setAutoApprovesExtraUsage($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Suggest agent tasks",
                    analyticsKey: "suggest_agent_tasks",
                    info: SettingsInfo.suggestTasks,
                    isOn: Binding(get: { model.suggestsAgentTasks }, set: { model.setSuggestsAgentTasks($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Ask before commands",
                    analyticsKey: "asks_before_commands",
                    info: SettingsInfo.askBeforeCommands,
                    isOn: Binding(get: { model.asksBeforeCommands }, set: { model.setAsksBeforeCommands($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Ask before driving",
                    analyticsKey: "asks_before_driving",
                    info: SettingsInfo.askBeforeDriving,
                    isOn: Binding(get: { model.asksBeforeDriving }, set: { model.setAsksBeforeDriving($0) })
                )
            }
            HomeSpaceSettingsGroup("Announcements", info: SettingsInfo.announcements) {
                HomeSpaceSettingsToggleRow(
                    "Spoken updates",
                    analyticsKey: "agent_voice_announcements",
                    info: SettingsInfo.speakUpdates,
                    isOn: Binding(get: { model.speaksAnnouncements }, set: { model.setSpeaksAnnouncements($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Updates by the cursor",
                    analyticsKey: "agent_cursor_text_announcements",
                    info: SettingsInfo.cursorUpdates,
                    isOn: Binding(get: { model.showsCursorText }, set: { model.setShowsCursorText($0) })
                )
            }
            HomeSpaceSettingsGroup("What agents can reach", info: SettingsInfo.agentAccess) {
                let rows = model.visiblePermissionRows
                if rows.isEmpty {
                    if model.isLoadingPermissions {
                        HomeSpaceSettingsRow("Checking permissions…") { EmptyView() }
                    } else {
                        HomeSpaceSettingsRow("Nothing granted yet", info: SettingsInfo.nothingGranted) { EmptyView() }
                    }
                } else {
                    DividedRows(items: rows) { row in
                        AgentPermissionRowView(row: row, onPress: { model.openSettings(for: row) })
                    }
                }
            }
            if let extraContent { extraContent }
        }
        .task { await model.refreshPermissions() }
    }
}

struct AgentPermissionRowView: View {
    let row: AgentPermissionRow
    let onPress: () -> Void
    @ViewState private var isHovered = false

    private var statusColor: Color {
        switch row.status {
        case .granted: HomeSpaceSettingsPalette.successGreen
        case .denied: HomeSpaceSettingsPalette.dangerRed
        case .notDetermined, .unknown: HomeSpaceTheme.tertiary
        }
    }

    var body: some View {
        Button(action: onPress) {
            HStack(spacing: 12) {
                Image(systemName: row.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(HomeSpaceTheme.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(row.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.primary)
                    Text(row.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                }
                Spacer(minLength: 12)
                Text(row.status.label)
                    .font(.system(size: 10, weight: .bold))
                    .kerning(0.4)
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(statusColor.opacity(0.14)))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(HomeSpaceTheme.ink.opacity(isHovered ? 0.05 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(HomeSpaceHoverPointerModifier(isHovered: $isHovered))
    }
}

struct RoutinesSettingsContent: View {
    let items: [RoutineSettingsItem]
    let services: RoutinesSettingsServices?
    let shortcutCaps: AnyView

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.routines.title) {
            if let services {
                HomeSpaceSettingsGroup {
                    if let presenter = services.suggestionsPresenter() {
                        presenter
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HomeSpaceSettingsRowDivider()
                    }
                    HomeSpaceSettingsActionRow(RoutinesCopy.suggestionsTitle, trailingSystemImage: "chevron.right") {
                        services.openSuggestions()
                    }
                }
            }
            if !items.isEmpty {
                HomeSpaceSettingsGroup(RoutinesCopy.listTitle, info: SettingsInfo.routines) {
                    DividedRows(items: RoutinesCopy.sorted(items)) { item in
                        RoutineSettingsRow(item: item, services: services)
                    }
                }
            }
            hint
        }
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 6) {
            if items.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "repeat")
                        .font(.system(size: 12))
                        .foregroundStyle(HomeSpaceTheme.tertiary)
                    Text(RoutinesCopy.sample)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.secondary)
                }
            }
            HStack(spacing: 5) {
                Text("Hold")
                shortcutCaps
                Text(items.isEmpty ? RoutinesCopy.instructionCreate : RoutinesCopy.instructionManage)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(HomeSpaceTheme.tertiary)
        }
        .padding(.horizontal, 4)
    }
}

struct RoutineSettingsRow: View {
    let item: RoutineSettingsItem
    let services: RoutinesSettingsServices?
    @ViewState private var isConfirmingDelete = false
    @ViewState private var isDescriptionExpanded = false
    @ViewState private var isDeleteHovered = false
    @ViewState private var isDescriptionHovered = false

    private var metaColor: Color {
        if isConfirmingDelete { return HomeSpaceTheme.secondary }
        return item.metaTone == .failed ? HomeSpaceSettingsPalette.warnAmber : HomeSpaceTheme.tertiary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(item.isPaused ? HomeSpaceTheme.secondary : HomeSpaceTheme.primary)
                    Text(isConfirmingDelete ? RoutinesCopy.confirmDelete : item.meta)
                        .font(.system(size: 11))
                        .foregroundStyle(metaColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                trailing
            }
            description
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: isConfirmingDelete)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: isDescriptionExpanded)
    }

    @ViewBuilder
    private var trailing: some View {
        if isConfirmingDelete {
            HomeSpaceSettingsPillButton("Cancel") { isConfirmingDelete = false }
            HomeSpaceSettingsPillButton("Delete", isDestructive: true) {
                isConfirmingDelete = false
                services?.delete(item.id)
            }
        } else {
            HomeSpaceSettingsPillButton(item.isRunning ? "Running…" : "Run now") { services?.runNow(item.id) }
                .opacity(item.isRunning ? 0.55 : 1)
                .disabled(item.isRunning)
            Button { isConfirmingDelete = true } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isDeleteHovered ? HomeSpaceSettingsPalette.dangerRed : HomeSpaceTheme.tertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isDeleteHovered ? HomeSpaceTheme.ink.opacity(0.1) : Color.clear))
            }
            .buttonStyle(.plain)
            .modifier(HomeSpaceHoverPointerModifier(isHovered: $isDeleteHovered))
            .help("Delete this routine")
            .accessibilityLabel("Delete \(item.displayTitle)")
            HelpiiGelSwitch(isOn: Binding(get: { !item.isPaused }, set: { services?.setPaused(!$0, id: item.id) }))
                .help(item.isPaused ? "Turn this routine back on" : "Pause this routine")
                .accessibilityLabel(item.isPaused ? "Turn \(item.displayTitle) back on" : "Pause \(item.displayTitle)")
        }
    }

    @ViewBuilder
    private var description: some View {
        if !item.taskPrompt.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.taskPrompt)
                    .font(.system(size: 12))
                    .foregroundStyle(HomeSpaceTheme.secondary)
                    .lineSpacing(2)
                    .lineLimit(item.isDescriptionExpandable && !isDescriptionExpanded ? 2 : nil)
                if item.isDescriptionExpandable {
                    HStack(spacing: 3) {
                        Text(isDescriptionExpanded ? "Show less" : "Show more")
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(isDescriptionExpanded ? 180 : 0))
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isDescriptionHovered ? HomeSpaceTheme.secondary : HomeSpaceTheme.tertiary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if item.isDescriptionExpandable { isDescriptionExpanded.toggle() } }
            .onHover { isDescriptionHovered = $0 }
        }
    }
}

struct DeveloperSettingsContent: View {
    @ObservedObject var model: DeveloperSettingsModel

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.developer.title) {
            HomeSpaceSettingsGroup("One brain") {
                if !model.models.isEmpty {
                    HomeSpaceSettingsRow("One brain model") {
                        Menu {
                            ForEach(model.models) { choice in
                                Button(choice.label) { model.selectModel(choice.id) }
                            }
                        } label: {
                            Text(model.effectiveModel?.label ?? "")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(HomeSpaceTheme.secondary)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    HomeSpaceSettingsRowDivider()
                }
                HomeSpaceSettingsToggleRow("Keep screens in history", analyticsKey: "one_brain_keeps_screens", isOn: Binding(get: { model.keepsScreens }, set: { model.setKeepsScreens($0) }))
                if model.tools.startFreshSession != nil {
                    HomeSpaceSettingsRowDivider()
                    HomeSpaceSettingsActionRow(
                        "Start a fresh session",
                        subtitle: model.freshSessionSubtitle { $0.formatted(date: .omitted, time: .shortened) },
                        info: SettingsInfo.freshSession
                    ) { model.startFreshSession() }
                }
            }
            if model.tools.conversationThread != nil, !model.models.isEmpty {
                HomeSpaceSettingsGroup(DeveloperConversationKeys.sectionTitle, info: SettingsInfo.conversation) {
                    HomeSpaceSettingsRow("Model") {
                        Menu {
                            Button(DeveloperConversationKeys.defaultLabel) { model.setConversationModel("") }
                            ForEach(model.models) { choice in
                                Button(choice.label) { model.setConversationModel(choice.id) }
                            }
                        } label: {
                            Text(model.conversationModelLabel)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(HomeSpaceTheme.secondary)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(!model.hasConversation)
                    }
                    HomeSpaceSettingsRowDivider()
                    HomeSpaceSettingsRow("Effort") {
                        Menu {
                            Button(DeveloperConversationKeys.defaultLabel) { model.setConversationEffort("") }
                            ForEach(model.tools.efforts, id: \.self) { effort in
                                Button(effort) { model.setConversationEffort(effort) }
                            }
                        } label: {
                            Text(model.conversationEffortLabel)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(HomeSpaceTheme.secondary)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(!model.hasConversation)
                    }
                }
                .onAppear { model.refreshConversation() }
            }
            HomeSpaceSettingsGroup("Previews") {
                HomeSpaceSettingsToggleRow("Skills in notch", analyticsKey: "skills_in_notch", info: SettingsInfo.skillsInNotch, isOn: Binding(get: { model.skillsInNotch }, set: { model.setSkillsInNotch($0) }))
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow("Upcoming meetings", analyticsKey: "upcoming_meetings", info: SettingsInfo.upcomingMeetings, isOn: Binding(get: { model.upcomingMeetings }, set: { model.setUpcomingMeetings($0) }))
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow("Onboarding language step", analyticsKey: "onboarding_language_step", info: SettingsInfo.languageStep, isOn: Binding(get: { model.onboardingLanguageStep }, set: { model.setOnboardingLanguageStep($0) }))
            }
            if let reset = model.tools.factoryReset {
                HomeSpaceSettingsGroup("Reset") {
                    HomeSpaceSettingsActionRow("Factory reset", info: SettingsInfo.factoryReset) { isConfirmingReset = true }
                }
                .alert(DeveloperResetCopy.confirmTitle, isPresented: $isConfirmingReset) {
                    Button(DeveloperResetCopy.confirmButton, role: .destructive, action: reset)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(DeveloperResetCopy.confirmMessage)
                }
            }
        }
    }

    @ViewState private var isConfirmingReset = false
}
