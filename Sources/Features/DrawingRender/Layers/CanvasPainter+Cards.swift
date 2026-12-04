import DrawingMarks
import QuartzCore

/// Card moves, isolation, backdrop.
extension CanvasPainter {
    fileprivate func topLayer(_ unit: Unit) -> CALayer {
        var layer = unit.layer
        if let parent = layer.superlayer, parent.value(forKey: LayerTag.maskedContainer) != nil { layer = parent }
        if let parent = layer.superlayer, parent.value(forKey: LayerTag.wrapper) != nil { layer = parent }
        return layer
    }

    private func dedupedTopLayers(_ ids: [Int]) -> [CALayer] {
        var seen = Set<ObjectIdentifier>()
        var out: [CALayer] = []
        for id in ids {
            guard let unit = units[id] else { continue }
            for layer in [topLayer(unit), unit.glow].compactMap({ $0 }) where seen.insert(ObjectIdentifier(layer)).inserted {
                out.append(layer)
            }
        }
        return out
    }
}

extension CanvasPainter: CardDragPainting {
    public func beginCardDrag(units ids: [Int]) {
        cardDragLayers = dedupedTopLayers(ids).map { ($0, $0.position) }
    }

    public func updateCardDrag(dx: Double, dy: Double) {
        noActions {
            for entry in cardDragLayers {
                entry.layer.position = CGPoint(x: entry.position.x + dx, y: entry.position.y + dy)
            }
        }
    }

    /// Restores positions. The caller moves the marks in the same transaction.
    public func endCardDrag() {
        for entry in cardDragLayers { entry.layer.position = entry.position }
        cardDragLayers.removeAll()
    }

    public func performWithoutActions(_ body: () -> Void) { noActions(body) }
}

extension CanvasPainter {
    /// Hides every unit but `keeping`, for full screen.
    public func isolate(keeping ids: Set<Int>) {
        let keep = Set(dedupedTopLayers(Array(ids)).map(ObjectIdentifier.init))
        let others = dedupedTopLayers(Array(units.keys)).filter { !keep.contains(ObjectIdentifier($0)) && !$0.isHidden }
        noActions { others.forEach { $0.isHidden = true } }
        isolationHiddenLayers = others
    }

    /// Hides every unit but `keeping`, and the backdrop, while the window is captured.
    public func hideForPicture(keeping ids: Set<Int>) -> [CALayer] {
        let keep = Set(dedupedTopLayers(Array(ids)).map(ObjectIdentifier.init))
        var others = dedupedTopLayers(Array(units.keys)).filter { !keep.contains(ObjectIdentifier($0)) && !$0.isHidden }
        if let fullScreenBackdrop, !fullScreenBackdrop.isHidden { others.append(fullScreenBackdrop) }
        noActions { others.forEach { $0.isHidden = true } }
        return others
    }

    public func restoreAfterPicture(_ layers: [CALayer]) {
        noActions { layers.forEach { $0.isHidden = false } }
    }

    /// A stage label's words follow their box: moved from where they were written.
    public func offsetUnit(_ id: Int, from start: CGPoint, by offset: CGVector) {
        guard let unit = units[id] else { return }
        noActions { topLayer(unit).position = CGPoint(x: start.x + offset.dx, y: start.y + offset.dy) }
    }

    public var unitIDsForTest: [Int] { Array(units.keys) }

    public func positionOfUnit(_ id: Int) -> CGPoint? { units[id].map { topLayer($0).position } }

    public func endIsolation() {
        noActions { isolationHiddenLayers.forEach { $0.isHidden = false } }
        isolationHiddenLayers.removeAll()
    }

    public func fadeInBackdrop() {
        let backdrop = fullScreenBackdrop ?? CALayer()
        noActions {
            backdrop.anchorPoint = .zero
            backdrop.bounds = stageLayer.bounds
            backdrop.position = .zero
            backdrop.backgroundColor = CGColor(gray: 0, alpha: PainterConstants.fullScreenBackdropAlpha)
            backdrop.isHidden = false
            backdrop.opacity = 1
            if fullScreenBackdrop == nil { stageLayer.insertSublayer(backdrop, at: 0) }
        }
        fullScreenBackdrop = backdrop
        let duration = reduceMotion() ? 0 : PainterConstants.fullScreenBackdropFadeIn
        guard duration > 0 else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.toValue = 1
        a.duration = duration
        add(a, key: "fadeIn", to: backdrop)
    }

    public func fadeOutBackdrop(animated: Bool = true) {
        guard let backdrop = fullScreenBackdrop else { return }
        fullScreenBackdrop = nil
        if !animated || reduceMotion() {
            noActions { backdrop.removeFromSuperlayer() }
            return
        }
        let shown = backdrop.presentation()?.opacity ?? backdrop.opacity
        CATransaction.begin()
        CATransaction.setCompletionBlock { backdrop.removeFromSuperlayer() }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = shown
        a.toValue = 0
        a.duration = PainterConstants.fullScreenBackdropFadeOut
        backdrop.opacity = 0
        add(a, key: "fadeOut", to: backdrop)
        CATransaction.commit()
    }
}
