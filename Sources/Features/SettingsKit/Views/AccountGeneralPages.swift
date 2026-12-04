import HelpiiDesign
import SwiftUI

struct AccountSettingsContent: View {
    @ObservedObject var model: AccountSettingsModel
    let providerContent: AnyView?

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.account.title) {
            if !model.isProviderReady {
                // Takes the place of the signed-out card.
                VStack(alignment: .leading, spacing: 12) {
                    Text(AccountCopy.notReadyTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HomeSpaceTheme.primary)
                    Text(AccountCopy.notReadyBody)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(HomeSpaceTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HelpiiGelButton(AccountCopy.addKey, cornerRadius: 100) { model.services.openProviderSetup() }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(HomeSpaceTheme.ink.opacity(0.05)))
            }
            if let providerContent { providerContent }
            if !model.usageLines.isEmpty {
                HomeSpaceSettingsGroup("Usage") {
                    DividedRows(items: model.usageLines) { line in
                        HomeSpaceSettingsRow(line.label) {
                            Text(line.value)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(HomeSpaceTheme.primary)
                        }
                    }
                }
            }
            HomeSpaceSettingsGroup("Account") {
                if model.isProviderReady {
                    HomeSpaceSettingsActionRow(AccountCopy.removeKey) { model.removeAPIKey() }
                    HomeSpaceSettingsRowDivider()
                }
                HomeSpaceSettingsActionRow(AccountCopy.eraseTitle, info: SettingsInfo.erase, isDestructive: true) { model.services.presentLocalErase() }
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsActionRow(AccountCopy.quit) { model.services.quit() }
            }
        }
        .onAppear { model.refresh() }
    }
}

struct GeneralSettingsContent: View {
    @ObservedObject var model: GeneralSettingsModel
    @ObservedObject private var glass = HelpiiGlass.shared

    var body: some View {
        HomeSpaceSettingsScaffold(title: SettingsSection.general.title) {
            if glass.isSupported {
                HomeSpaceSettingsGroup("Appearance") {
                    HomeSpaceSettingsToggleRow(
                        "Glass effect",
                        analyticsKey: "glass_effect",
                        info: SettingsInfo.glass,
                        isOn: Binding(get: { glass.isEnabled }, set: { glass.setEnabled($0) })
                    )
                }
            }
            HomeSpaceSettingsGroup("Behavior") {
                HomeSpaceSettingsToggleRow(
                    "Show in Dock",
                    analyticsKey: "show_in_dock",
                    info: SettingsInfo.dock,
                    isOn: Binding(get: { model.isDockIconEnabled }, set: { model.setDockIcon($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Content protection",
                    analyticsKey: "content_protection",
                    info: SettingsInfo.contentProtection,
                    isOn: Binding(get: { model.isContentProtected }, set: { model.setContentProtection($0) })
                )
                HomeSpaceSettingsRowDivider()
                HomeSpaceSettingsToggleRow(
                    "Open at login",
                    analyticsKey: "open_at_login",
                    isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchesAtLogin($0) })
                )
            }
            HomeSpaceSettingsGroup("Updates") {
                let row = model.updateRow
                HomeSpaceSettingsRow(row.title, subtitle: row.subtitle) {
                    HStack(spacing: 10) {
                        Text(row.versionText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(HomeSpaceTheme.tertiary)
                        if model.updater != nil {
                            HelpiiGelButton(row.buttonTitle, isCompact: true) { model.pressUpdateButton() }
                                .disabled(row.isChecking)
                        }
                    }
                }
            }
            HomeSpaceSettingsGroup("Support") {
                // This one stays on the Mac.
                HomeSpaceSettingsActionRow("Report a bug", info: SettingsInfo.reportBug) { model.reportBug() }
            }
            HomeSpaceSettingsGroup("Welcome tour") {
                HomeSpaceSettingsActionRow(
                    "Replay welcome tour",
                    info: SettingsInfo.welcomeTour,
                    trailingSystemImage: "play.fill"
                ) { model.replayWelcomeTour() }
            }
        }
    }
}
