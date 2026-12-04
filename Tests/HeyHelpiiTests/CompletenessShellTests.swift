import Darwin
import Foundation
import Testing
@testable import SurfacesApp
@testable import WorkApp
@testable import HeyHelpii

/// Audit round 1, completeness list, through the shell over fakes. Wiring only.
@MainActor @Suite struct CompletenessShellTests {
    @Test func aBareURLGreetsAndOtherSchemesDoNothing() throws {
        let rig = ShellRig(replies: [])
        defer { rig.cleanUp() }
        #expect(HomeBridge.isBareURL(try #require(URL(string: "heyhelpii://"))))
        #expect(!HomeBridge.isBareURL(try #require(URL(string: "helpii://"))))
        #expect(!HomeBridge.isBareURL(try #require(URL(string: "heyhelpii://settings"))))
        rig.surfaces.startCursorAndNotch()
        #expect(rig.shell.open(url: try #require(URL(string: "heyhelpii://"))))
        #expect(rig.shell.surfaces.cursor.model.state.showStreamedCursorBubble)
        #expect(!rig.shell.open(url: try #require(URL(string: "other://"))))
    }

    @Test func brokenPipesAreIgnored() {
        HeyHelpiiApplication.ignoreBrokenPipes()
        var action = sigaction()
        sigaction(SIGPIPE, nil, &action)
        #expect(unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self))
    }
}
