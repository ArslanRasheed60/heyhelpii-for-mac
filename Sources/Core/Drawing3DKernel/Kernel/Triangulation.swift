/// Triangulation of a polygon with holes for an extrusion's lids.
///
/// Three.js is MIT). Nodes live in parallel arrays addressed by number (−1 is none), which keeps the ring's cycles free
/// of reference counting.
enum Triangulation {
    struct Triangle: Equatable {
        var a: Int
        var b: Int
        var c: Int
    }

    /// Triangles over the vertex numbering `outer` then each hole in order, as `ShapeUtils.triangulateShape` returns them
    /// (its end-point de-duplication never fires here: the extrusion has merged overlapping points first).
    static func triangulate(outer: [Vec2], holes: [[Vec2]]) -> [Triangle] {
        var data: [Double] = []
        data.reserveCapacity((outer.count + holes.reduce(0) { $0 + $1.count }) * 2)
        for p in outer { data.append(p.x); data.append(p.y) }
        var holeIndices: [Int] = []
        var holeIndex = outer.count
        for hole in holes where !hole.isEmpty {
            holeIndices.append(holeIndex)
            holeIndex += hole.count
            for p in hole { data.append(p.x); data.append(p.y) }
        }
        let flat = Earcut.triangulate(data, holeIndices: holeIndices)
        return stride(from: 0, to: flat.count - 2, by: 3).map { Triangle(a: flat[$0], b: flat[$0 + 1], c: flat[$0 + 2]) }
    }
}

/// Earcut 3.0, two dimensions. Each function keeps the name and the order of tests of the one it ports.
struct Earcut {
    private var xs: [Double] = [], ys: [Double] = [], ids: [Int] = []
    private var prev: [Int] = [], next: [Int] = [], prevZ: [Int] = [], nextZ: [Int] = []
    private var z: [Int32] = [], steiner: [Bool] = []
    private var triangles: [Int] = []
    private var minX = 0.0, minY = 0.0, invSize = 0.0

    static func triangulate(_ data: [Double], holeIndices: [Int]) -> [Int] {
        var earcut = Earcut()
        earcut.run(data, holeIndices)
        return earcut.triangles
    }

    private mutating func run(_ data: [Double], _ holeIndices: [Int]) {
        let hasHoles = !holeIndices.isEmpty
        let outerLen = hasHoles ? holeIndices[0] * 2 : data.count
        var outerNode = linkedList(data, 0, outerLen, clockwise: true)
        if outerNode < 0 || next[outerNode] == prev[outerNode] { return }
        if hasHoles { outerNode = eliminateHoles(data, holeIndices, outerNode) }
        if data.count > 80 * 2 {
            minX = data[0]; minY = data[1]
            var maxX = minX, maxY = minY
            for i in stride(from: 2, to: outerLen, by: 2) {
                let x = data[i], y = data[i + 1]
                if x < minX { minX = x }
                if y < minY { minY = y }
                if x > maxX { maxX = x }
                if y > maxY { maxY = y }
            }
            invSize = Swift.max(maxX - minX, maxY - minY)
            invSize = invSize != 0 ? 32767 / invSize : 0
        }
        earcutLinked(outerNode, pass: 0)
    }

    // MARK: Nodes

    private mutating func createNode(_ i: Int, _ x: Double, _ y: Double) -> Int {
        xs.append(x); ys.append(y); ids.append(i)
        prev.append(-1); next.append(-1); prevZ.append(-1); nextZ.append(-1)
        z.append(0); steiner.append(false)
        return xs.count - 1
    }

    private mutating func insertNode(_ i: Int, _ x: Double, _ y: Double, _ last: Int) -> Int {
        let p = createNode(i, x, y)
        if last >= 0 {
            next[p] = next[last]; prev[p] = last
            prev[next[last]] = p; next[last] = p
        } else {
            prev[p] = p; next[p] = p
        }
        return p
    }

    private mutating func removeNode(_ p: Int) {
        prev[next[p]] = prev[p]
        next[prev[p]] = next[p]
        if prevZ[p] >= 0 { nextZ[prevZ[p]] = nextZ[p] }
        if nextZ[p] >= 0 { prevZ[nextZ[p]] = prevZ[p] }
    }

    private func signedArea(_ data: [Double], _ start: Int, _ end: Int) -> Double {
        var sum = 0.0
        var j = end - 2
        for i in stride(from: start, to: end, by: 2) {
            sum += (data[j] - data[i]) * (data[i + 1] + data[j + 1])
            j = i
        }
        return sum
    }

    private mutating func linkedList(_ data: [Double], _ start: Int, _ end: Int, clockwise: Bool) -> Int {
        var last = -1
        if clockwise == (signedArea(data, start, end) > 0) {
            for i in stride(from: start, to: end, by: 2) { last = insertNode(i / 2, data[i], data[i + 1], last) }
        } else {
            for i in stride(from: end - 2, through: start, by: -2) { last = insertNode(i / 2, data[i], data[i + 1], last) }
        }
        if last >= 0 && equals(last, next[last]) {
            removeNode(last)
            last = next[last]
        }
        return last
    }

    private mutating func filterPoints(_ start: Int, _ endNode: Int = -1) -> Int {
        if start < 0 { return start }
        var end = endNode < 0 ? start : endNode
        var p = start
        var again: Bool
        repeat {
            again = false
            if !steiner[p] && (equals(p, next[p]) || area(prev[p], p, next[p]) == 0) {
                removeNode(p)
                p = prev[p]; end = p
                if p == next[p] { break }
                again = true
            } else {
                p = next[p]
            }
        } while again || p != end
        return end
    }

    // MARK: Ears

    private mutating func earcutLinked(_ start: Int, pass: Int) {
        if start < 0 { return }
        var ear = start
        if pass == 0 && invSize != 0 { indexCurve(ear) }
        var stop = ear
        while prev[ear] != next[ear] {
            let p = prev[ear], n = next[ear]
            if invSize != 0 ? isEarHashed(ear) : isEar(ear) {
                triangles.append(ids[p]); triangles.append(ids[ear]); triangles.append(ids[n])
                removeNode(ear)
                ear = next[n]; stop = next[n]
                continue
            }
            ear = n
            if ear == stop {
                if pass == 0 {
                    earcutLinked(filterPoints(ear), pass: 1)
                } else if pass == 1 {
                    ear = cureLocalIntersections(filterPoints(ear))
                    earcutLinked(ear, pass: 2)
                } else if pass == 2 {
                    splitEarcut(ear)
                }
                break
            }
        }
    }

    private func isEar(_ ear: Int) -> Bool {
        let a = prev[ear], b = ear, c = next[ear]
        if area(a, b, c) >= 0 { return false }
        let ax = xs[a], bx = xs[b], cx = xs[c], ay = ys[a], by = ys[b], cy = ys[c]
        let x0 = jsMin(ax, bx, cx), y0 = jsMin(ay, by, cy), x1 = jsMax(ax, bx, cx), y1 = jsMax(ay, by, cy)
        var p = next[c]
        while p != a {
            if xs[p] >= x0 && xs[p] <= x1 && ys[p] >= y0 && ys[p] <= y1
                && pointInTriangleExceptFirst(ax, ay, bx, by, cx, cy, xs[p], ys[p]) && area(prev[p], p, next[p]) >= 0 {
                return false
            }
            p = next[p]
        }
        return true
    }

    private func isEarHashed(_ ear: Int) -> Bool {
        let a = prev[ear], b = ear, c = next[ear]
        if area(a, b, c) >= 0 { return false }
        let ax = xs[a], bx = xs[b], cx = xs[c], ay = ys[a], by = ys[b], cy = ys[c]
        let x0 = jsMin(ax, bx, cx), y0 = jsMin(ay, by, cy), x1 = jsMax(ax, bx, cx), y1 = jsMax(ay, by, cy)
        let minZ = zOrder(x0, y0), maxZ = zOrder(x1, y1)
        func blocks(_ q: Int) -> Bool {
            xs[q] >= x0 && xs[q] <= x1 && ys[q] >= y0 && ys[q] <= y1 && q != a && q != c
                && pointInTriangleExceptFirst(ax, ay, bx, by, cx, cy, xs[q], ys[q]) && area(prev[q], q, next[q]) >= 0
        }
        var p = prevZ[ear], n = nextZ[ear]
        while p >= 0 && z[p] >= minZ && n >= 0 && z[n] <= maxZ {
            if blocks(p) { return false }
            p = prevZ[p]
            if blocks(n) { return false }
            n = nextZ[n]
        }
        while p >= 0 && z[p] >= minZ {
            if blocks(p) { return false }
            p = prevZ[p]
        }
        while n >= 0 && z[n] <= maxZ {
            if blocks(n) { return false }
            n = nextZ[n]
        }
        return true
    }

    private mutating func cureLocalIntersections(_ startNode: Int) -> Int {
        var start = startNode
        var p = start
        repeat {
            let a = prev[p], b = next[next[p]]
            if !equals(a, b) && intersects(a, p, next[p], b) && locallyInside(a, b) && locallyInside(b, a) {
                triangles.append(ids[a]); triangles.append(ids[p]); triangles.append(ids[b])
                removeNode(p)
                removeNode(next[p])
                p = b; start = b
            }
            p = next[p]
        } while p != start
        return filterPoints(p)
    }

    private mutating func splitEarcut(_ start: Int) {
        var a = start
        repeat {
            var b = next[next[a]]
            while b != prev[a] {
                if ids[a] != ids[b] && isValidDiagonal(a, b) {
                    var c = splitPolygon(a, b)
                    a = filterPoints(a, next[a])
                    c = filterPoints(c, next[c])
                    earcutLinked(a, pass: 0)
                    earcutLinked(c, pass: 0)
                    return
                }
                b = next[b]
            }
            a = next[a]
        } while a != start
    }

    // MARK: Holes

    private mutating func eliminateHoles(_ data: [Double], _ holeIndices: [Int], _ outer: Int) -> Int {
        var outerNode = outer
        var queue: [Int] = []
        for i in holeIndices.indices {
            let start = holeIndices[i] * 2
            let end = i < holeIndices.count - 1 ? holeIndices[i + 1] * 2 : data.count
            let list = linkedList(data, start, end, clockwise: false)
            if list < 0 { continue }
            if list == next[list] { steiner[list] = true }
            queue.append(getLeftmost(list))
        }
        // Array.prototype.sort is stable: ties keep their order.
        queue = queue.enumerated().sorted { lhs, rhs in
            let result = compareXYSlope(lhs.element, rhs.element)
            return result < 0 || (!(result > 0) && lhs.offset < rhs.offset)
        }.map(\.element)
        for hole in queue { outerNode = eliminateHole(hole, outerNode) }
        return outerNode
    }

    private func compareXYSlope(_ a: Int, _ b: Int) -> Double {
        var result = xs[a] - xs[b]
        if result == 0 {
            result = ys[a] - ys[b]
            if result == 0 {
                let aSlope = (ys[next[a]] - ys[a]) / (xs[next[a]] - xs[a])
                let bSlope = (ys[next[b]] - ys[b]) / (xs[next[b]] - xs[b])
                result = aSlope - bSlope
            }
        }
        return result
    }

    private mutating func eliminateHole(_ hole: Int, _ outerNode: Int) -> Int {
        let bridge = findHoleBridge(hole, outerNode)
        if bridge < 0 { return outerNode }
        let bridgeReverse = splitPolygon(bridge, hole)
        _ = filterPoints(bridgeReverse, next[bridgeReverse])
        return filterPoints(bridge, next[bridge])
    }

    private func findHoleBridge(_ hole: Int, _ outerNode: Int) -> Int {
        var p = outerNode
        let hx = xs[hole], hy = ys[hole]
        var qx = -Double.infinity
        var m = -1
        if equals(hole, p) { return p }
        repeat {
            if equals(hole, next[p]) { return next[p] }
            if hy <= ys[p] && hy >= ys[next[p]] && ys[next[p]] != ys[p] {
                let x = xs[p] + (hy - ys[p]) * (xs[next[p]] - xs[p]) / (ys[next[p]] - ys[p])
                if x <= hx && x > qx {
                    qx = x
                    m = xs[p] < xs[next[p]] ? p : next[p]
                    if x == hx { return m }
                }
            }
            p = next[p]
        } while p != outerNode
        if m < 0 { return -1 }
        let stop = m, mx = xs[m], my = ys[m]
        var tanMin = Double.infinity
        p = m
        repeat {
            if hx >= xs[p] && xs[p] >= mx && hx != xs[p]
                && pointInTriangle(hy < my ? hx : qx, hy, mx, my, hy < my ? qx : hx, hy, xs[p], ys[p]) {
                let tan = abs(hy - ys[p]) / (hx - xs[p])
                if locallyInside(p, hole)
                    && (tan < tanMin || (tan == tanMin && (xs[p] > xs[m] || (xs[p] == xs[m] && sectorContainsSector(m, p))))) {
                    m = p
                    tanMin = tan
                }
            }
            p = next[p]
        } while p != stop
        return m
    }

    private func sectorContainsSector(_ m: Int, _ p: Int) -> Bool {
        area(prev[m], m, prev[p]) < 0 && area(next[p], m, next[m]) < 0
    }

    private func getLeftmost(_ start: Int) -> Int {
        var p = start, leftmost = start
        repeat {
            if xs[p] < xs[leftmost] || (xs[p] == xs[leftmost] && ys[p] < ys[leftmost]) { leftmost = p }
            p = next[p]
        } while p != start
        return leftmost
    }

    // MARK: Z-order hashing (more than 80 points)

    private mutating func indexCurve(_ start: Int) {
        var p = start
        repeat {
            if z[p] == 0 { z[p] = zOrder(xs[p], ys[p]) }
            prevZ[p] = prev[p]
            nextZ[p] = next[p]
            p = next[p]
        } while p != start
        nextZ[prevZ[p]] = -1
        prevZ[p] = -1
        _ = sortLinked(p)
    }

    private mutating func sortLinked(_ start: Int) -> Int {
        var list = start
        var inSize = 1
        var numMerges: Int
        repeat {
            var p = list
            list = -1
            var tail = -1
            numMerges = 0
            while p >= 0 {
                numMerges += 1
                var q = p
                var pSize = 0
                for _ in 0..<inSize {
                    pSize += 1
                    q = nextZ[q]
                    if q < 0 { break }
                }
                var qSize = inSize
                while pSize > 0 || (qSize > 0 && q >= 0) {
                    let e: Int
                    if pSize != 0 && (qSize == 0 || q < 0 || z[p] <= z[q]) {
                        e = p; p = nextZ[p]; pSize -= 1
                    } else {
                        e = q; q = nextZ[q]; qSize -= 1
                    }
                    if tail >= 0 { nextZ[tail] = e } else { list = e }
                    prevZ[e] = tail
                    tail = e
                }
                p = q
            }
            nextZ[tail] = -1
            inSize *= 2
        } while numMerges > 1
        return list
    }

    private func zOrder(_ px: Double, _ py: Double) -> Int32 {
        var x = Self.toInt32((px - minX) * invSize), y = Self.toInt32((py - minY) * invSize)
        x = (x | (x &<< 8)) & 0x00FF00FF
        x = (x | (x &<< 4)) & 0x0F0F0F0F
        x = (x | (x &<< 2)) & 0x33333333
        x = (x | (x &<< 1)) & 0x55555555
        y = (y | (y &<< 8)) & 0x00FF00FF
        y = (y | (y &<< 4)) & 0x0F0F0F0F
        y = (y | (y &<< 2)) & 0x33333333
        y = (y | (y &<< 1)) & 0x55555555
        return x | (y &<< 1)
    }

    /// JavaScript's `value | 0`.
    private static func toInt32(_ value: Double) -> Int32 {
        guard value.isFinite else { return 0 }
        let truncated = value.rounded(.towardZero)
        let wrapped = truncated.truncatingRemainder(dividingBy: 4_294_967_296)
        return Int32(truncatingIfNeeded: Int64(wrapped))
    }

    // MARK: Geometry

    private func pointInTriangle(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ cx: Double, _ cy: Double,
                                 _ px: Double, _ py: Double) -> Bool {
        (cx - px) * (ay - py) >= (ax - px) * (cy - py) && (ax - px) * (by - py) >= (bx - px) * (ay - py)
            && (bx - px) * (cy - py) >= (cx - px) * (by - py)
    }

    private func pointInTriangleExceptFirst(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ cx: Double, _ cy: Double,
                                            _ px: Double, _ py: Double) -> Bool {
        !(ax == px && ay == py) && pointInTriangle(ax, ay, bx, by, cx, cy, px, py)
    }

    private func isValidDiagonal(_ a: Int, _ b: Int) -> Bool {
        ids[next[a]] != ids[b] && ids[prev[a]] != ids[b] && !intersectsPolygon(a, b)
            && ((locallyInside(a, b) && locallyInside(b, a) && middleInside(a, b)
                    && (truthy(area(prev[a], a, prev[b])) || truthy(area(a, prev[b], b))))
                || (equals(a, b) && area(prev[a], a, next[a]) > 0 && area(prev[b], b, next[b]) > 0))
    }

    private func truthy(_ value: Double) -> Bool { value != 0 && !value.isNaN }

    private func area(_ p: Int, _ q: Int, _ r: Int) -> Double {
        (ys[q] - ys[p]) * (xs[r] - xs[q]) - (xs[q] - xs[p]) * (ys[r] - ys[q])
    }

    private func equals(_ p1: Int, _ p2: Int) -> Bool { xs[p1] == xs[p2] && ys[p1] == ys[p2] }

    private func intersects(_ p1: Int, _ q1: Int, _ p2: Int, _ q2: Int) -> Bool {
        let o1 = sign(area(p1, q1, p2)), o2 = sign(area(p1, q1, q2)), o3 = sign(area(p2, q2, p1)), o4 = sign(area(p2, q2, q1))
        return (o1 != o2 && o3 != o4) || (o1 == 0 && onSegment(p1, p2, q1)) || (o2 == 0 && onSegment(p1, q2, q1))
            || (o3 == 0 && onSegment(p2, p1, q2)) || (o4 == 0 && onSegment(p2, q1, q2))
    }

    private func onSegment(_ p: Int, _ q: Int, _ r: Int) -> Bool {
        xs[q] <= jsMax(xs[p], xs[r]) && xs[q] >= jsMin(xs[p], xs[r]) && ys[q] <= jsMax(ys[p], ys[r]) && ys[q] >= jsMin(ys[p], ys[r])
    }

    private func sign(_ value: Double) -> Int { value > 0 ? 1 : value < 0 ? -1 : 0 }

    private func intersectsPolygon(_ a: Int, _ b: Int) -> Bool {
        var p = a
        repeat {
            if ids[p] != ids[a] && ids[next[p]] != ids[a] && ids[p] != ids[b] && ids[next[p]] != ids[b] && intersects(p, next[p], a, b) {
                return true
            }
            p = next[p]
        } while p != a
        return false
    }

    private func locallyInside(_ a: Int, _ b: Int) -> Bool {
        area(prev[a], a, next[a]) < 0
            ? area(a, b, next[a]) >= 0 && area(a, prev[a], b) >= 0
            : area(a, b, prev[a]) < 0 || area(a, next[a], b) < 0
    }

    private func middleInside(_ a: Int, _ b: Int) -> Bool {
        var p = a
        var inside = false
        let px = (xs[a] + xs[b]) / 2, py = (ys[a] + ys[b]) / 2
        repeat {
            let n = next[p]
            if (ys[p] > py) != (ys[n] > py) && ys[n] != ys[p] && px < (xs[n] - xs[p]) * (py - ys[p]) / (ys[n] - ys[p]) + xs[p] {
                inside.toggle()
            }
            p = n
        } while p != a
        return inside
    }

    private mutating func splitPolygon(_ a: Int, _ b: Int) -> Int {
        let a2 = createNode(ids[a], xs[a], ys[a]), b2 = createNode(ids[b], xs[b], ys[b])
        let an = next[a], bp = prev[b]
        next[a] = b; prev[b] = a
        next[a2] = an; prev[an] = a2
        next[b2] = a2; prev[a2] = b2
        next[bp] = b2; prev[b2] = bp
        return b2
    }

    // Math.min / Math.max over finite numbers (no variadic arrays in the hot loops).
    @inline(__always) private func jsMin(_ a: Double, _ b: Double) -> Double { a < b ? a : b }
    @inline(__always) private func jsMax(_ a: Double, _ b: Double) -> Double { a > b ? a : b }
    @inline(__always) private func jsMin(_ a: Double, _ b: Double, _ c: Double) -> Double { jsMin(jsMin(a, b), c) }
    @inline(__always) private func jsMax(_ a: Double, _ b: Double, _ c: Double) -> Double { jsMax(jsMax(a, b), c) }
}
