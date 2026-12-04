import Foundation
import Testing
import AppCore
@testable import HeyHelpii

/// Commands and outside tool actions ask first unless the person turns "Ask before commands" off, and the switch
/// takes effect without a relaunch.
@MainActor @Suite struct CommandApprovalSettingTests {
    @Test func commandsAskFirstByDefault() {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        #expect(AppShell.asksBeforeCommands(rig.defaults))
        rig.shell.followCommandApprovalSetting()
        #expect(!rig.environment.approvals.allowsEverything)
    }

    @Test func turningTheSwitchOffLetsCommandsRunAndBackOnAsksAgain() async {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        rig.shell.followCommandApprovalSetting()
        rig.defaults.set(false, forKey: SharedPreferenceKey.asksBeforeCommands)
        await Task.yield()
        #expect(rig.environment.approvals.allowsEverything)
        rig.defaults.set(true, forKey: SharedPreferenceKey.asksBeforeCommands)
        await Task.yield()
        #expect(!rig.environment.approvals.allowsEverything)
    }
}
