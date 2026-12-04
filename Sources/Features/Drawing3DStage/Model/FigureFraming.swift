import Drawing3DKernel
import CoreGraphics
import Foundation
import simd

struct TickEnvelope {
    var min: SIMD3<Float>
    var max: SIMD3<Float>
    var reaches: [Float]
}

/// One framing view: its look axes and four planes.
struct FramingView {
    var right: SIMD3<Float>
    var up: SIMD3<Float>
    var forward: SIMD3<Float>
    var yaw: Double
}

extension FigureScene {
    static let fitMargin: Float = 0.88

    func framingViews() -> [FramingView] {
        let count = camera.spin != 0 ? 8 : 1
        let first = (count == 1 && hasRestingView) ? restingYaw : 0
        let elevation = Double.pi / 2 - camera.tilt * Double.pi / 180
        return (0..<count).map { i in
            let yaw = first - Double(i) * Double.pi / 4
            let toEye = SIMD3<Float>(Float(sin(elevation) * sin(yaw)), Float(cos(elevation)), Float(sin(elevation) * cos(yaw)))
            let right = StageMath.safeNormalize(cross(SIMD3(0, 1, 0), toEye), fallback: SIMD3(1, 0, 0))
            return FramingView(right: right, up: cross(toEye, right), forward: -toEye, yaw: yaw)
        }
    }

    /// Normals whose dot with a sample, less the dot with the centre, is the distance that sample needs: x·k − z ≤ d.
    /// The construction is exact.
    func framingPlanes(_ views: [FramingView]) -> [SIMD3<Float>] {
        let f = 1 / tan(Float(camera.fieldOfView) * .pi / 360)
        let fx = f / max(aspect, 1e-4) / Self.fitMargin, fy = f / Self.fitMargin
        return views.flatMap { v in
            [fx * v.right - v.forward, -fx * v.right - v.forward, fy * v.up - v.forward, -fy * v.up - v.forward]
        }
    }

    /// Step 9's silhouette uses projected framing samples and gives the same outputs.
    func refit() {
        guard camera.fits, !nodes.isEmpty else { return }
        let views = framingViews()
        let planes = framingPlanes(views)
        let viewKey = planes.map { "\($0)" }.joined()

        var low = SIMD3<Float>(repeating: .infinity), high = -low
        var reaches = [Float](repeating: -.infinity, count: planes.count)
        var any = false
        for node in nodes.values {
            guard let samples = node.mesh?.mesh.samples, !samples.isEmpty else { continue }
            let matrix = node.framingWorldMatrix()
            let key = FramingCacheKey(matrix: matrix, viewKey: viewKey)
            if node.framingKey != key {
                var boxLow = SIMD3<Float>(repeating: .infinity), boxHigh = -boxLow
                var nodeReaches = [Float](repeating: -.infinity, count: planes.count)
                for sample in samples {
                    let p = StageMath.transform(matrix, sample)
                    boxLow = pointwiseMin(boxLow, p)
                    boxHigh = pointwiseMax(boxHigh, p)
                    for i in planes.indices { nodeReaches[i] = max(nodeReaches[i], dot(p, planes[i])) }
                }
                node.framingKey = key
                node.framingBox = (boxLow, boxHigh)
                node.framingReaches = nodeReaches
            }
            guard let box = node.framingBox else { continue }
            any = true
            low = pointwiseMin(low, box.min)
            high = pointwiseMax(high, box.max)
            for i in planes.indices { reaches[i] = max(reaches[i], node.framingReaches[i]) }
        }
        guard any else { return }
        if !tickedPartIDs.isEmpty {
            if let envelope = tickEnvelope, envelope.reaches.count == reaches.count {
                low = pointwiseMin(low, envelope.min)
                high = pointwiseMax(high, envelope.max)
                for i in reaches.indices { reaches[i] = max(reaches[i], envelope.reaches[i]) }
            }
            tickEnvelope = TickEnvelope(min: low, max: high, reaches: reaches)
        }
        objectBox = (low, high)

        let center = (low + high) / 2
        var required = -Float.infinity
        for i in planes.indices { required = max(required, reaches[i] - dot(planes[i], center)) }

        var distance = Self.bisectDistance(required: Double(required))
        if camera.zoom != 1 { distance /= min(camera.zoom, 1.1) }

        framing = (SIMD3<Double>(center), distance)
        nearPlane = max(0.01, distance / 500)
        farPlane = max(500, distance * 20)
        settleSilhouette(views: views, center: SIMD3<Double>(center), distance: distance)
    }

    /// [0.1, 1000], 26 iterations, the upper bound.
    static func bisectDistance(required: Double) -> Double {
        var lower = 0.1, upper = 1000.0
        for _ in 0..<26 {
            let middle = (lower + upper) / 2
            if middle >= required { upper = middle } else { lower = middle }
        }
        return upper
    }

    private func settleSilhouette(views: [FramingView], center: SIMD3<Double>, distance: Double) {
        let projection = StageMath.perspective(fieldOfViewDegrees: Float(camera.fieldOfView), aspect: aspect,
                                               near: Float(nearPlane), far: Float(farPlane))
        let rows = Int(ceil(size.height / 2)) + 1
        var left = [CGFloat](repeating: .infinity, count: rows), right = [CGFloat](repeating: -.infinity, count: rows)
        var lowX = Float.infinity, highX = -Float.infinity, lowY = Float.infinity, highY = -Float.infinity
        for view in views {
            let target = SIMD3<Float>(center)
            let eye = target - view.forward * Float(distance)
            let vp = projection * StageMath.lookAt(eye: eye, target: target, up: SIMD3(0, 1, 0))
            for node in nodes.values {
                guard let samples = node.mesh?.mesh.samples else { continue }
                let world = node.framingWorldMatrix()
                for sample in samples {
                    let clip = vp * world * SIMD4(sample, 1)
                    guard clip.w > 0 else { continue }
                    let x = clip.x / clip.w, y = clip.y / clip.w
                    lowX = min(lowX, x); highX = max(highX, x); lowY = min(lowY, y); highY = max(highY, y)
                    let sy = (1 - CGFloat(y)) / 2 * size.height
                    let row = min(rows - 1, max(0, Int(sy / 2)))
                    let sx = (CGFloat(x) + 1) / 2 * size.width
                    left[row] = min(left[row], sx)
                    right[row] = max(right[row], sx)
                }
            }
        }
        settledLeft = left
        settledRight = right
        framingRevision += 1
        guard lowX <= highX else { return }
        let w = size.width, h = size.height
        settledExtentTarget = CGRect(x: (CGFloat(lowX) + 1) / 2 * w, y: (1 - CGFloat(highY)) / 2 * h,
                                     width: CGFloat(highX - lowX) / 2 * w, height: CGFloat(highY - lowY) / 2 * h)
    }
}

// MARK: - Draw items

public struct DrawItem {
    public var nodeID: String
    public var identifier: UInt32
    public var mesh: StageMesh
    public var model: simd_float4x4
    public var material: StudioMaterial
    public var depth: Float
    public var isTransparent: Bool { material.isGlass || material.opacity < 1 }
}

extension FigureScene {
    public func drawItems() -> [DrawItem] {
        let vp = projectionMatrix * viewMatrix
        let quarter = viewerFacingNormal()
        var items: [DrawItem] = []
        func walk(_ node: FigureNode, _ parent: simd_float4x4, _ inheritedHighlight: Float) {
            guard !node.state.isHiddenByTick else { return }
            let model = parent * node.localMatrix
            let h = max(inheritedHighlight, node.highlight)
            if let mesh = node.mesh {
                var m = node.material
                if m.cutFacesViewer { m.cutPlane = SIMD4(quarter, m.cutPlane.w) }
                if let c = node.state.tickColor { m.color = SIMD4(c, m.color.w) }
                let rgb = SIMD3(m.color.x, m.color.y, m.color.z)
                if h > 0 { m.emissive += (0.42 * rgb + 0.1) * h }
                let g = node.state.tickGlow
                if g > 0 { m.emissive += (0.9 * rgb + 0.08) * g }
                let clip = vp * model * SIMD4(mesh.center, 1)
                items.append(DrawItem(nodeID: node.id, identifier: node.identifier, mesh: mesh, model: model, material: m,
                                      depth: clip.w != 0 ? clip.z / clip.w : 0))
            }
            node.children.forEach { walk($0, model, h) }
        }
        rootNodes.forEach { walk($0, matrix_identity_float4x4, 0) }
        return items
    }

    /// q = round(yaw/(π/2)) mod 4, yaw the resting yaw when set, else 0.
    func viewerFacingNormal() -> SIMD3<Float> {
        let yaw = hasRestingView ? restingYaw : 0
        let q = ((Int((yaw / (Double.pi / 2)).rounded()) % 4) + 4) % 4
        switch q {
        case 0: return SIMD3(0, 0, 1)
        case 1: return SIMD3(1, 0, 0)
        case 2: return SIMD3(0, 0, -1)
        default: return SIMD3(-1, 0, 0)
        }
    }

    public static func split(_ items: [DrawItem]) -> (opaque: [DrawItem], transparent: [DrawItem]) {
        let opaque = items.filter { !$0.isTransparent }
        let transparent = items.filter(\.isTransparent).sorted { $0.depth > $1.depth }
        return (opaque, transparent)
    }
}
