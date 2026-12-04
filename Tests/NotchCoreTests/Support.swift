import CoreGraphics
import Foundation
@testable import NotchCore

/// 1 pt = 6 units per character unless a width is pinned, so every expected value can be worked by hand.
struct FakeMeasuring: NotchTextMeasuring {
    var characterWidth: CGFloat = 6
    var pinnedWidths: [String: CGFloat] = [:]
    var composerLineHeight: CGFloat = 16
    var boundingHeights: [String: CGFloat] = [:]
    var fontMetrics: [NotchMeasuredFont: NotchFontMetrics] = [:]

    func width(of text: String, font: NotchMeasuredFont) -> CGFloat {
        pinnedWidths[text] ?? CGFloat(text.count) * characterWidth
    }

    func boundingHeight(of text: String, font: NotchMeasuredFont, constrainedToWidth width: CGFloat) -> CGFloat {
        boundingHeights[text] ?? 0
    }

    func defaultLineHeight(of font: NotchMeasuredFont) -> CGFloat {
        composerLineHeight
    }

    func metrics(of font: NotchMeasuredFont) -> NotchFontMetrics {
        fontMetrics[font] ?? NotchFontMetrics(ascender: 10, descender: -3, leading: 0)
    }
}

struct FakeTabsEnvironment: HelpiiNotchTabsEnvironment {
    var documents: Set<String> = []
    var replies: Set<String> = []

    func documentExists(atPath path: String) -> Bool { documents.contains(path) }
    func replyEntryExists(_ entryID: String) -> Bool { replies.contains(entryID) }
}

let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

/// `#expect(x == 30 + 4)` compares against an untyped literal expression and fails; this gives it the type.
func pt(_ value: CGFloat) -> CGFloat { value }

func at(_ seconds: TimeInterval) -> Date {
    t0.addingTimeInterval(seconds)
}

func notchedScreen(id: NotchDisplayIdentifier = 1, origin: CGPoint = .zero) -> NotchScreenDescription {
    NotchScreenDescription(
        displayIdentifier: id,
        frame: CGRect(origin: origin, size: CGSize(width: 1512, height: 982)),
        safeAreaTop: 32,
        auxiliaryTopLeftArea: CGRect(x: origin.x, y: origin.y + 950, width: 663.5, height: 32),
        auxiliaryTopRightArea: CGRect(x: origin.x + 848.5, y: origin.y + 950, width: 663.5, height: 32)
    )
}

func externalScreen(id: NotchDisplayIdentifier = 2, origin: CGPoint = CGPoint(x: 1512, y: 0)) -> NotchScreenDescription {
    NotchScreenDescription(displayIdentifier: id, frame: CGRect(origin: origin, size: CGSize(width: 1920, height: 1080)))
}

func onboardedWorld() -> NotchCompanionSnapshot {
    var world = NotchCompanionSnapshot()
    world.isAuthenticated = true
    world.hasCompletedOnboarding = true
    world.permissionsGranted = true
    world.hasAcknowledgedPermissionIntro = true
    world.hasDismissedPreSignInIntro = true
    world.isRestingMarkAllowed = true
    return world
}

func makePresenter(
    world: NotchCompanionSnapshot = onboardedWorld(),
    environment: FakeTabsEnvironment = FakeTabsEnvironment()
) -> NotchPresenter {
    var presenter = NotchPresenter(tabsEnvironment: environment)
    presenter.world = world
    return presenter
}

func makeShell(
    world: NotchCompanionSnapshot = onboardedWorld(),
    screens: [NotchScreenDescription] = [notchedScreen()],
    main: NotchDisplayIdentifier? = 1,
    mouse: CGPoint = CGPoint(x: 100, y: 100),
    measuring: FakeMeasuring = FakeMeasuring()
) -> NotchShell {
    var shell = NotchShell(presenter: makePresenter(world: world), measuring: measuring, ownPID: 42)
    shell.environment.screens = NotchScreenSet(screens: screens, mainDisplayIdentifier: main)
    shell.environment.mouseLocation = mouse
    shell.reconcile(currentPanelFrames: [:], now: t0)
    _ = shell.takeCommands(now: t0)
    return shell
}
