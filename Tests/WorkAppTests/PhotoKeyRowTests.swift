import Foundation
import Testing
@testable import WorkApp

@MainActor @Suite struct PhotoKeyRowTests {
    @Test func theRowIsAbsentUntilTheShellGivesItAControl() {
        let h = WorkHarness(); defer { h.cleanUp() }
        #expect(h.work.settings.photoKey == nil)
        var stored: String?
        h.work.settings.photoKey = PhotoKeyControl(hasKey: { stored != nil }, save: { stored = $0 }, remove: { stored = nil })
        let control = h.work.settings.photoKey
        #expect(control?.hasKey() == false)
        try? control?.save("k")
        #expect(control?.hasKey() == true)
        try? control?.remove()
        #expect(control?.hasKey() == false)
    }
}
