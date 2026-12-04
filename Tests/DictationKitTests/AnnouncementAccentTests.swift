import Foundation
import Testing
@testable import DictationKitUI

/// The dictation window's accent follows the cursor colour for every choice, not only the first four.
@Suite struct AnnouncementAccentTests {
    @Test func everyCursorColourHasItsOwnAccentAndAnUnknownIndexIsBlue() {
        let all = (0..<10).map { DictationAnnouncementStyle.accentComponents(forChoice: $0) }
        #expect(Set(all.map { "\($0.0),\($0.1),\($0.2)" }).count == 10)
        #expect(all[3] == (0.149, 0.761, 0.506))
        #expect(all[4] == (0.5569, 0.3608, 0.9686))
        #expect(DictationAnnouncementStyle.accentComponents(forChoice: 42) == (0.2, 0.502, 1.0))
        #expect(DictationAnnouncementStyle.accentComponents(forChoice: -1) == (0.2, 0.502, 1.0))
    }
}
