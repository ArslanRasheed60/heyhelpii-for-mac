import CoreGraphics
import Foundation

/// Where the offer sits on a screen, below the menu bar and clear of the notch.
public enum SaveOfferPlacement {
    public static let minimumTopInset = 24.0
    public static let gapBelowTop = 12.0
    public static let notchHitInset = -8.0
    public static let gapBelowNotch = 10.0
    public static let minimumBottomGap = 12.0

    public static func topInset(screen: LessonScreen) -> Double {
        max(minimumTopInset, Double(screen.frame.maxY - screen.visibleFrame.maxY))
    }

    public static func frame(contentSize: CGSize, screen: LessonScreen, notchSurface: CGRect?) -> CGRect {
        let width = Double(contentSize.width)
        let height = Double(contentSize.height)
        let x = roundedAwayFromZero(Double(screen.frame.midX) - width / 2)
        var y = roundedAwayFromZero(Double(screen.frame.maxY) - topInset(screen: screen) - gapBelowTop - height)
        let candidate = CGRect(x: x, y: y, width: width, height: height)
        if let notchSurface, candidate.insetBy(dx: notchHitInset, dy: notchHitInset).intersects(notchSurface) {
            y = max(Double(screen.frame.minY) + minimumBottomGap, roundedAwayFromZero(Double(notchSurface.minY) - gapBelowNotch - height))
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// How the end of an answer and a save talk to the offer.
@MainActor
public protocol LessonSaveOfferShowing: AnyObject {
    func show(displayFrame: CGRect, entry: HelpiiRecentDrawings.Entry?)
    /// A nil handle dismisses whatever is showing; otherwise only if it matches.
    func dismiss(handle: String?)
}

/// The one panel the offer shows, kept behind a protocol so its rules can be tested with no windows.
@MainActor
public protocol LessonOfferPanelHosting: AnyObject {
    var hasPanel: Bool { get }
    var panelFrame: CGRect { get }
    /// Builds the content and returns its fitting size. `saveTitle` nil means no Save button.
    func makeContent(saveTitle: String?, onSave: @escaping () -> Void, onClear: @escaping () -> Void) -> CGSize
    /// Alpha 0, front regardless, then alpha 1 over 0.2 s.
    func present(frame: CGRect)
    /// 0.22 s ease in-out, or at once under Reduce Motion.
    func move(to frame: CGRect, animated: Bool)
    /// Alpha 0 over 0.18 s, then ordered out.
    func fadeOut()
    /// Ordered out now, for a replacement.
    func orderOut()
}

/// The notch's visible surface, which belongs to another package.
@MainActor
public protocol LessonNotchSurfaces: AnyObject {
    func visibleSurface(onScreenFrame frame: CGRect) -> CGRect?
}

/// The canvas callbacks and clear path the offer uses.
@MainActor
public protocol LessonOfferCanvas: AnyObject {
    var onScreenDrawingDidEnd: (() -> Void)? { get set }
    var onDrawingDidLeaveScreen: (() -> Void)? { get set }
    /// `page-clear` at 0.55 through the canvas's sound path.
    func playPageClearSound()
    func clear(fade: Bool, printLesson: Bool)
}

/// `Save drawing` and `Clear` under the top of the screen after an answer's drawing.
///
/// The offer goes when the drawing goes, follows the notch's visible surface, and keeps at most one panel.
@MainActor
public final class HelpiiDrawingSaveOffer: LessonSaveOfferShowing {
    public static let notchSurfacesDidChange = Notification.Name("helpiiNotchVisibleSurfacesDidChange")
    public static let saveTitleText = "Save drawing"
    public static let saveSystemImage = "bookmark.fill"
    public static let clearTitleText = "Clear"
    public static let clearSystemImage = "xmark"
    public static let clearHelp = "Clear the drawing (esc)"
    public static let buttonCornerRadius = 100.0

    public static func saveHelp(title: String) -> String {
        "Keep “\(title)” in Home → Drawings"
    }

    /// Set after construction: the saver also holds this offer.
    public var onSave: ((String?) -> Void)?
    public private(set) var shownHandle: String?
    public private(set) var shownScreenFrame: CGRect?

    private let host: any LessonOfferPanelHosting
    private let screens: any LessonScreenProviding
    private let notch: any LessonNotchSurfaces
    private let canvas: any LessonOfferCanvas
    private let reduceMotion: () -> Bool
    private let log: LessonLog
    private var observer: NSObjectProtocol?

    public init(
        host: any LessonOfferPanelHosting,
        screens: any LessonScreenProviding,
        notch: any LessonNotchSurfaces,
        canvas: any LessonOfferCanvas,
        reduceMotion: @escaping () -> Bool,
        notificationCenter: NotificationCenter = .default,
        log: @escaping LessonLog = LessonLogging.system
    ) {
        self.host = host
        self.screens = screens
        self.notch = notch
        self.canvas = canvas
        self.reduceMotion = reduceMotion
        self.log = log
        canvas.onScreenDrawingDidEnd = { [weak self] in self?.dismiss(handle: nil) }
        canvas.onDrawingDidLeaveScreen = { [weak self] in self?.dismiss(handle: nil) }
        observer = notificationCenter.addObserver(forName: Self.notchSurfacesDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition(animated: true) }
        }
    }

    public func show(displayFrame: CGRect, entry: HelpiiRecentDrawings.Entry?) {
        if host.hasPanel {
            host.orderOut()
        }
        guard let screen = screens.screen(forDisplayFrame: displayFrame) else { return }
        let handle = entry?.handle
        let size = host.makeContent(
            saveTitle: entry?.draft.title,
            onSave: { [weak self] in self?.onSave?(handle) },
            onClear: { [weak self] in self?.clearTapped() }
        )
        let surface = notch.visibleSurface(onScreenFrame: screen.frame)
        host.present(frame: SaveOfferPlacement.frame(contentSize: size, screen: screen, notchSurface: surface))
        shownHandle = handle
        shownScreenFrame = screen.frame
    }

    public func dismiss(handle: String?) {
        guard host.hasPanel else { return }
        if let handle, handle != shownHandle { return }
        host.fadeOut()
        shownHandle = nil
        shownScreenFrame = nil
    }

    /// When the rect changed, moves there. Only a screen with this exact frame counts.
    public func reposition(animated: Bool) {
        guard host.hasPanel, let shownScreenFrame,
              let screen = screens.screens.first(where: { $0.frame == shownScreenFrame })
        else { return }
        let surface = notch.visibleSurface(onScreenFrame: screen.frame)
        let target = SaveOfferPlacement.frame(contentSize: host.panelFrame.size, screen: screen, notchSurface: surface)
        guard target != host.panelFrame else { return }
        host.move(to: target, animated: animated && !reduceMotion())
    }

    private func clearTapped() {
        log("Clear button removed the drawing")
        canvas.playPageClearSound()
        canvas.clear(fade: true, printLesson: false)
    }
}
