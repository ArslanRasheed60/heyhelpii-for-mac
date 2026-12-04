import CoreGraphics
import Drawing3DKernel
import Foundation
import simd

public struct SceneCamera: Sendable, Equatable {
    public var distance: Double = 6
    public var tilt: Double = 15
    public var fieldOfView: Double = 35
    public var spin: Double = 0.3
    public var fits = true
    public var zoom: Double = 1

    public init() {}

    public init(value: RecipeValue?) {
        let o = value?.objectValue ?? [:]
        if let v = o["distance"]?.finiteNumber { distance = v }
        if let v = o["tilt"]?.finiteNumber { tilt = v }
        if let v = o["fov"]?.finiteNumber { fieldOfView = v }
        if let v = o["spin"]?.finiteNumber { spin = v }
        if let v = o["fits"]?.boolValue { fits = v }
        if let v = o["zoom"]?.finiteNumber { zoom = v }
    }
}

struct FrontSwing: Equatable {
    var start: Double
    var from: Double
    var to: Double
    var speed: Double
    var duration: Double
}

public struct SceneMotion {
    public let nodeID: String
    public let motion: ActiveMotion

    /// Loops never finish.
    func isFinished(at t: Double) -> Bool {
        switch motion.kind {
        case .set: return motion.start <= t
        case .tween: return motion.start + motion.period + 1.5 <= t
        default: return motion.once && motion.start + motion.period + 1.5 <= t
        }
    }
}

/// Main-thread object; holds no GPU state.
public final class FigureScene {
    public let id: String
    /// Canvas-free size the camera and silhouette work in. See `FigureStageModel` for why this is the object rectangle.
    public var size: CGSize
    public var camera: SceneCamera
    public private(set) var nodes: [String: FigureNode] = [:]
    public private(set) var rootNodes: [FigureNode] = []
    public private(set) var motions: [SceneMotion] = []

    public var orbitTarget: SIMD3<Double> = .zero
    public var orbitRadius: Double
    public var theta: Double = 0
    public var phi: Double
    public var dragThetaDelta: Double = 0
    public var dragPhiDelta: Double = 0
    public var isUserDragging = false

    public internal(set) var framing: (center: SIMD3<Double>, distance: Double)?
    public internal(set) var objectBox: (min: SIMD3<Float>, max: SIMD3<Float>)?
    var settledExtentTarget: CGRect?
    public internal(set) var settledExtent: CGRect?
    public internal(set) var settledLeft: [CGFloat] = []
    public internal(set) var settledRight: [CGFloat] = []
    public internal(set) var framingRevision = 0
    public var needsRefit = false
    var lastTravelRefitTime = -Double.infinity
    public internal(set) var lastUpdateTime: Double?
    public internal(set) var nearPlane: Double = 0.05
    public internal(set) var farPlane: Double = 500
    public var spinScale: Double = 1
    public private(set) var restingYaw: Double = 0
    public private(set) var hasRestingView = false
    var swayStartTime: Double?
    public private(set) var highlightStarts: [String: Double] = [:]
    var frontSwing: FrontSwing?
    public private(set) var tickedPartIDs: Set<String> = []
    var lastTickRefitTime = -Double.infinity
    var tickEnvelope: TickEnvelope?
    /// Sway angle in radians. `CANVAS_3D_CUT_SWAY`
    let cutSway: Double

    public init(id: String, size: CGSize, camera: SceneCamera, knobs: StageKnobs = StageKnobs(environment: [:])) {
        self.id = id
        self.size = size
        self.camera = camera
        orbitRadius = camera.distance
        phi = Double.pi / 2 - camera.tilt * Double.pi / 180
        cutSway = knobs.cutSwayDegrees * Double.pi / 180
    }

    public var hasViewerFacingCut: Bool { nodes.values.contains { $0.material.cutFacesViewer } }
    public var isSwinging: Bool { frontSwing != nil }

    // MARK: Parts

    /// `false` when the part is left out: no id, or a mesh the kernel failed on.
    @discardableResult
    public func addPart(_ spec: PartSpec, start: Double, duration: Double, meshes: StageMeshProviding) -> Bool {
        guard let id = spec.id else { return false }
        var mesh: StageMesh?
        if spec.kind != "group" {
            if spec.three {
                mesh = meshes.mesh(kind: spec.kind, recipeJSON: spec.recipe ?? "{}")
                if mesh == nil { return false }
            } else if let native = NativeShapeRecipe.make(kind: spec.kind, params: spec.params) {
                mesh = meshes.mesh(kind: PartKernel.nativePrefix + native.kind, recipeJSON: native.recipe.canonicalJSON)
            }
        }
        let material = spec.three ? StudioMaterial.resolve(spec.material) : IllustratedMaterial.resolve(spec.material)
        if material.usesVertexColors, let built = mesh { mesh = StageMesh(built.mesh.withColourRamp(alongTube: spec.kind == "tube")) }
        let rotation = eulerQuaternion(degrees: spec.rotate)
        let midpoint = spec.three ? nil : NativeShapeRecipe.cylinderMidpoint(kind: spec.kind, params: spec.params)
        let old = nodes[id]
        let node = FigureNode(id: id, kind: spec.kind, mesh: mesh, material: material, position: spec.at + (midpoint.map { rotation.act($0) } ?? .zero), rotation: rotation,
                              scale: spec.scale, name: spec.name ?? old?.name,
                              growStart: old?.growStart ?? start, growDuration: old?.growDuration ?? duration,
                              creationOrder: old?.creationOrder ?? nodes.count)
        if let old {
            // Replacement in place: same place in the tree, same grow clock, motions follow by id.
            node.children = old.children
            for child in node.children { child.parent = node }
            node.parent = old.parent
            if let parent = old.parent, let i = parent.children.firstIndex(where: { $0 === old }) { parent.children[i] = node }
            if let i = rootNodes.firstIndex(where: { $0 === old }) { rootNodes[i] = node }
        } else if let parentID = spec.parent, let parent = nodes[parentID] {
            node.parent = parent
            parent.children.append(node)
        } else {
            rootNodes.append(node)
        }
        nodes[id] = node
        needsRefit = true
        return true
    }

    public func removePart(id: String) {
        guard let node = nodes[id] else { return }
        func forget(_ n: FigureNode) {
            nodes[n.id] = nil
            highlightStarts[n.id] = nil
            tickedPartIDs.remove(n.id)
            motions.removeAll { $0.nodeID == n.id }
            n.children.forEach(forget)
        }
        forget(node)
        if let parent = node.parent { parent.children.removeAll { $0 === node } } else { rootNodes.removeAll { $0 === node } }
        needsRefit = true
    }

    // MARK: Motions

    public func addMotion(_ op: MotionOp, start: Double) {
        guard let node = nodes[op.target] else { return }
        let pivot = op.kind == .spin ? spinPivot(of: node) : nil
        motions.append(SceneMotion(nodeID: op.target, motion: ActiveMotion(op: op, start: start, node: node.state, spinPivot: pivot)))
    }

    func spinPivot(of node: FigureNode) -> SIMD3<Float>? {
        var points: [SIMD3<Float>] = []
        func gather(_ n: FigureNode, _ matrix: simd_float4x4) {
            if let samples = n.mesh?.mesh.samples {
                for p in samples where points.count < 200 { points.append(StageMath.transform(matrix, p)) }
            }
            for child in n.children where points.count < 200 {
                gather(child, matrix * child.framingLocalMatrix)
            }
        }
        gather(node, StageMath.trs(position: .zero, rotation: node.state.rotation, scale: node.state.settledScale))
        guard !points.isEmpty else { return nil }
        var low = points[0], high = points[0]
        for p in points { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
        let center = (low + high) / 2
        guard length(center) > length(high - low) * 0.05 + 1e-4 else { return nil }
        return node.state.position + center
    }

    // MARK: Ticks

    public func applyTickRecords(_ flat: [Float]) {
        for record in TickRecord.decode(flat) where record.partNumber >= 1 {
            let partID = id + "p" + String(record.partNumber)
            guard let node = nodes[partID] else { continue }
            tickedPartIDs.insert(partID)
            node.state.apply(record)
        }
        if !tickedPartIDs.isEmpty, let now = lastUpdateTime, now - lastTickRefitTime >= 0.5 {
            lastTickRefitTime = now
            needsRefit = true
        }
    }

    /// The last tick went away.
    public func clearTickState() {
        for partID in tickedPartIDs {
            guard let node = nodes[partID] else { continue }
            node.state.tickPosition = nil
            node.state.tickRotation = nil
            node.state.tickScale = 1
            node.state.isHiddenByTick = false
            node.state.tickGlow = 0
            node.state.tickColor = nil
        }
        tickedPartIDs.removeAll()
        tickEnvelope = nil
    }

    // MARK: Camera op

    public func applyCameraSettings(_ op: CameraOp) {
        if let tilt = op.tilt {
            camera.tilt = tilt
            phi = Double.pi / 2 - tilt * Double.pi / 180
            needsRefit = true
        }
        if let fov = op.fieldOfView { camera.fieldOfView = fov; needsRefit = true }
        if let spin = op.spin { camera.spin = spin }
        if let target = op.target { orbitTarget = target }
        if let zoom = op.zoom, let applied = StudioCamera.appliedZoom(zoom) { camera.zoom = applied; needsRefit = true }
    }

    public func setDistance(_ distance: Double) {
        camera.distance = distance
        orbitRadius = distance
    }

    public func setRestingYaw(_ yaw: Double) {
        if yaw != restingYaw { needsRefit = true }
        restingYaw = yaw
    }

    // MARK: Swing

    public func beginFrontSwing(start: Double, yaw: Double, speed: Double, minDuration: Double, maxDuration: Double) {
        guard !isUserDragging else { return }
        if !hasRestingView, camera.spin == 0 { needsRefit = true }
        hasRestingView = true
        let v0 = dragThetaDelta * 0.05 * 60
        let n = ((theta + 0.5 * v0 - yaw) / (2 * Double.pi)).rounded()
        let target = yaw + 2 * Double.pi * n
        dragThetaDelta = 0
        let delta = abs(target - theta)
        if delta > 0.002 {
            frontSwing = FrontSwing(start: start, from: theta, to: target, speed: v0,
                                    duration: min(maxDuration, max(minDuration, delta / speed)))
        } else {
            theta = target
        }
    }

    public func highlight(partID: String, at now: Double) { highlightStarts[partID] = now }

    // MARK: Rest

    public func isAtRest(at t: Double) -> Bool {
        motions.allSatisfy { $0.isFinished(at: t) }
            && (camera.spin == 0 || spinScale == 0)
            && abs(dragThetaDelta) < 1e-4 && abs(dragPhiDelta) < 1e-4
            && frontSwing == nil
    }

    // MARK: Update

    public func update(to t: Double) {
        let n = lastUpdateTime.map { min(4, max(0, (t - $0) * 60)) } ?? 0
        lastUpdateTime = t

        for node in nodes.values {
            node.state.growScale = PartNodeState.growScale(now: t, growStart: node.growStart, growDuration: node.growDuration)
        }

        for entry in motions {
            guard let node = nodes[entry.nodeID] else { continue }
            entry.motion.apply(to: &node.state, now: t, isTicked: tickedPartIDs.contains(entry.nodeID))
        }

        for partID in tickedPartIDs { nodes[partID]?.state.applyTickPoseOverride() }

        for (partID, start) in highlightStarts {
            let x = t - start
            if x >= 0 && x <= 0.7 {
                nodes[partID]?.highlight = Float(sin(Double.pi * x / 0.7))
            } else {
                nodes[partID]?.highlight = 0
                highlightStarts[partID] = nil
            }
        }

        let travelling = motions.contains { $0.motion.once && $0.motion.start <= t && t <= $0.motion.start + $0.motion.period + 0.3 }
        if travelling && t - lastTravelRefitTime >= 0.25 {
            lastTravelRefitTime = t
            needsRefit = true
        }

        if needsRefit {
            needsRefit = false
            refit()
        }

        let ease = 1 - pow(0.94, n)
        if let framing, ease > 0 {
            orbitTarget += (framing.center - orbitTarget) * ease
            orbitRadius += (framing.distance - orbitRadius) * ease
        }
        easeSettledExtent(by: ease)

        if camera.spin != 0 && !isUserDragging && frontSwing == nil {
            if hasViewerFacingCut && cutSway > 0 {
                if spinScale > 0 {
                    let swayStart = swayStartTime ?? t
                    swayStartTime = swayStart
                    let rate = 2 * Double.pi / 60 * camera.spin * 2.5
                    let center = restingYaw + 2 * Double.pi * ((theta - restingYaw) / (2 * Double.pi)).rounded()
                    let sign: Double = rate < 0 ? -1 : 1
                    dragThetaDelta = center - sign * cutSway * sin((t - swayStart) * abs(rate) / cutSway) - theta
                }
            } else {
                dragThetaDelta -= StudioCamera.thetaStep(spin: camera.spin, spinScale: spinScale, steps: n)
            }
        }

        let k = 1 - pow(0.95, max(n, 0))
        theta += dragThetaDelta * k
        phi = min(Double.pi - 1e-6, max(1e-6, phi + dragPhiDelta * k))
        dragThetaDelta *= 1 - k
        dragPhiDelta *= 1 - k

        if !isUserDragging && abs(dragPhiDelta) < 0.001 {
            let tilt = min(89, max(-89, 90 - phi * 180 / Double.pi))
            if abs(tilt - camera.tilt) > 2 {
                camera.tilt = tilt
                needsRefit = true
            }
        }

        if let swing = frontSwing {
            if isUserDragging {
                frontSwing = nil
            } else {
                let u = min(1, max(0, (t - swing.start) / swing.duration))
                theta = Self.hermite(u: u, from: swing.from, to: swing.to, velocity: swing.speed, duration: swing.duration)
                dragThetaDelta = 0
                if u >= 1 { frontSwing = nil }
            }
        }
    }

    static func hermite(u: Double, from: Double, to: Double, velocity: Double, duration: Double) -> Double {
        let u2 = u * u, u3 = u2 * u
        return (2 * u3 - 3 * u2 + 1) * from + (u3 - 2 * u2 + u) * duration * velocity + (3 * u2 - 2 * u3) * to
    }

    private func easeSettledExtent(by ease: Double) {
        guard let target = settledExtentTarget else { return }
        guard let current = settledExtent else { settledExtent = target; return }
        let e = CGFloat(ease)
        settledExtent = CGRect(x: current.minX + (target.minX - current.minX) * e,
                               y: current.minY + (target.minY - current.minY) * e,
                               width: current.width + (target.width - current.width) * e,
                               height: current.height + (target.height - current.height) * e)
    }

    // MARK: Camera

    public var aspect: Float { size.height > 0 ? Float(size.width / size.height) : 1 }

    public var eye: SIMD3<Double> {
        StudioCamera.eyePosition(target: orbitTarget, radius: orbitRadius, theta: theta, phi: phi)
    }

    public var viewMatrix: simd_float4x4 {
        StageMath.lookAt(eye: SIMD3<Float>(eye), target: SIMD3<Float>(orbitTarget), up: SIMD3(0, 1, 0))
    }

    public var projectionMatrix: simd_float4x4 {
        StageMath.perspective(fieldOfViewDegrees: Float(camera.fieldOfView), aspect: aspect, near: Float(nearPlane), far: Float(farPlane))
    }

    /// A world point in scene units, origin top-left of the object rectangle, by the live camera.
    public func projectLive(_ world: SIMD3<Float>) -> CGPoint {
        Self.toScene(projectionMatrix * viewMatrix * SIMD4(world, 1), size: size)
    }

    /// The same by the settled camera: framing centre and distance.
    public func projectSettled(_ world: SIMD3<Float>) -> CGPoint {
        if needsRefit {
            needsRefit = false
            refit()
        }
        let center = framing?.center ?? orbitTarget, distance = framing?.distance ?? orbitRadius
        let eye = StudioCamera.eyePosition(target: center, radius: distance, theta: theta, phi: phi)
        let view = StageMath.lookAt(eye: SIMD3<Float>(eye), target: SIMD3<Float>(center), up: SIMD3(0, 1, 0))
        return Self.toScene(projectionMatrix * view * SIMD4(world, 1), size: size)
    }

    static func toScene(_ clip: SIMD4<Float>, size: CGSize) -> CGPoint {
        let w = clip.w != 0 ? clip.w : 1
        return CGPoint(x: (CGFloat(clip.x / w) + 1) / 2 * size.width, y: (1 - CGFloat(clip.y / w)) / 2 * size.height)
    }

    /// Extent of the figure in the current view.
    public func currentViewExtent() -> CGRect? {
        let vp = projectionMatrix * viewMatrix
        var extent = CGRect.null
        func walk(_ node: FigureNode, _ parent: simd_float4x4) {
            let world = parent * node.framingLocalMatrix
            if !node.state.isHiddenByTick {
                for p in node.mesh?.mesh.samples ?? [] {
                    let s = Self.toScene(vp * world * SIMD4(p, 1), size: size)
                    extent = extent.union(CGRect(origin: s, size: .zero))
                }
                node.children.forEach { walk($0, world) }
            }
        }
        rootNodes.forEach { walk($0, matrix_identity_float4x4) }
        return extent.isNull ? nil : extent
    }

    /// Where a label's dot sits in the world. With `follow`: the node's mesh centre under the framing transform.
    /// Otherwise the point.
    public func anchor(follow: String?, point: SIMD3<Float>?) -> SIMD3<Float>? {
        if let follow, let node = nodes[follow] {
            return StageMath.transform(node.framingWorldMatrix(), node.mesh?.center ?? .zero)
        }
        return point
    }
}
