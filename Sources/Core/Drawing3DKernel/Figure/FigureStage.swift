/// A window mark a figure may stand on: not erased, with `inner` and `at`.
public struct StageWindow: Sendable, Equatable {
    public var id: String
    public var rect: FigureRect
    public var inner: RecipeValue

    public init(id: String, rect: FigureRect, inner: RecipeValue) {
        self.id = id
        self.rect = rect
        self.inner = inner
    }
}

/// What `standStage` asks of its host.
public struct StageEnvironment {
    /// `__busyFor`: how busy a rectangle of the screen is. Absent reads 0.
    public var busyFor: ((FigureRect) -> Double)?
    /// `__figuresFloat() === true`: the app's Stream mode.
    public var figuresFloat: Bool
    /// `__inkFor`: the ink that reads over a rectangle. Absent reads white.
    public var inkFor: ((FigureRect) -> String)?
    /// The run's window marks, for `hostCardFor`.
    public var windows: [StageWindow]
    /// `api.__card3d`: draws the figure's own window behind it. In the app the pieces install it, so it is the normal
    /// path on a busy screen.
    public var drawCard: ((FigureRect, [String: RecipeValue]) throws -> Void)?

    public init(busyFor: ((FigureRect) -> Double)? = nil, figuresFloat: Bool = false, inkFor: ((FigureRect) -> String)? = nil,
                windows: [StageWindow] = [], drawCard: ((FigureRect, [String: RecipeValue]) throws -> Void)? = nil) {
        self.busyFor = busyFor
        self.figuresFloat = figuresFloat
        self.inkFor = inkFor
        self.windows = windows
        self.drawCard = drawCard
    }
}

/// What `figure()` returns to its caller beyond the marks.
public struct StandingFigure: Sendable, Equatable {
    /// The figure's id, `st<n>`.
    public var id: String
    public var ink: String
    /// The program's card it stands on. That card's board must turn plain, and repaint if already on screen.
    public var onWindow: StageWindow?
    /// True when `drawCard` drew it a window of its own.
    public var windowed: Bool
}

/// `stage3d` tilt, field of view and turntable speed at creation.
public struct StageCamera: Sendable, Equatable {
    public var tilt: Double
    public var fieldOfView: Double
    public var spin: Double

    public static let defaultTilt = 15.0
    public static let defaultFieldOfView = 35.0
    public static let defaultSpin = 0.7
    public static let tiltRange = -80.0...80.0
    /// Every figure turns on its own: a program's spin 0 or a crawl is raised.
    public static let creationSpinRange = 0.5...2.0

    public init(tilt: Double = defaultTilt, fieldOfView: Double = defaultFieldOfView, spin: Double = defaultSpin) {
        self.tilt = tilt
        self.fieldOfView = fieldOfView
        self.spin = spin
    }

    /// The camera `figure()` creates from its options.
    public init(options: [String: RecipeValue]) {
        tilt = options["tilt"]?.finiteNumber.map { $0.clamped(to: Self.tiltRange) } ?? Self.defaultTilt
        fieldOfView = options["fov"]?.finiteNumber ?? Self.defaultFieldOfView
        spin = options["spin"]?.finiteNumber.map { $0.clamped(to: Self.creationSpinRange) } ?? Self.defaultSpin
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { Swift.min(range.upperBound, Swift.max(range.lowerBound, self)) }
}

/// The pure decisions of `standStage`.
enum StageStanding {
    static let cardPad = 10.0
    static let canvasMargin = 4.0
    static let tileSize = 64.0
    static let busyTileLevel = 0.02
    static let busyShare = 0.08
    static let hostCardOverlap = 0.6

    /// The card rectangle: padded and kept 4 units inside the canvas.
    static func cardRect(for rect: FigureRect, canvasWidth: Double, canvasHeight: Double) -> FigureRect {
        let x0 = max(canvasMargin, rect.x - cardPad)
        let y0 = max(canvasMargin, rect.y - cardPad)
        let x1 = min(canvasWidth - canvasMargin, rect.x + rect.width + cardPad)
        let y1 = min(canvasHeight - canvasMargin, rect.y + rect.height + cardPad)
        return FigureRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Tiles of 64 over the rectangle, partial at the edges, and how many are busier than 0.02.
    static func busyTiles(in rect: FigureRect, busyFor: ((FigureRect) -> Double)?) -> (tiles: Int, busy: Int) {
        var tiles = 0, busy = 0
        var y = rect.y
        while y < rect.y + rect.height {
            var x = rect.x
            while x < rect.x + rect.width {
                tiles += 1
                let tile = FigureRect(x: x, y: y, width: min(tileSize, rect.x + rect.width - x), height: min(tileSize, rect.y + rect.height - y))
                if (busyFor?(tile) ?? 0) > busyTileLevel { busy += 1 }
                x += tileSize
            }
            y += tileSize
        }
        return (tiles, busy)
    }

    /// The smallest window holding at least 60% of the rectangle.
    static func hostWindow(for rect: FigureRect, among windows: [StageWindow]) -> StageWindow? {
        var best: StageWindow?
        for window in windows {
            let w = min(rect.x + rect.width, window.rect.x + window.rect.width) - max(rect.x, window.rect.x)
            let h = min(rect.y + rect.height, window.rect.y + window.rect.height) - max(rect.y, window.rect.y)
            if w <= 0 || h <= 0 || w * h < hostCardOverlap * rect.width * rect.height { continue }
            if best == nil || window.rect.width * window.rect.height < best!.rect.width * best!.rect.height { best = window }
        }
        return best
    }
}
