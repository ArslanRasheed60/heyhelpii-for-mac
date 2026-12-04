import Foundation
import Testing
@testable import Drawing3DKernel

/// Curves, frames, tubes, pipe, spring and arrow.
@Suite struct CurveAndTubeTests {
    private let square: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]

    // MARK: Catmull-Rom

    @Test func catmullRomPassesThroughItsPoints() {
        let curve = CatmullRomCurve(points: square, closed: false)
        #expect(near(curve.point(at: 0), square[0]))
        #expect(near(curve.point(at: 1.0 / 3.0), square[1], 1e-12))
        #expect(near(curve.point(at: 2.0 / 3.0), square[2], 1e-12))
        #expect(near(curve.point(at: 1), square[3]))
    }

    @Test func closedCatmullRomMapsParameterOverAllPoints() {
        let curve = CatmullRomCurve(points: square, closed: true)
        // p = count·t: t = 0.25 lands on point 1, and t = 1 returns to point 0.
        #expect(near(curve.point(at: 0.25), square[1], 1e-12))
        #expect(near(curve.point(at: 1), square[0], 1e-12))
    }

    @Test func centripetalMidpointMatchesTheHermiteFormula() {
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(5, 0, 0), SIMD3(6, 0, 0)]
        let curve = CatmullRomCurve(points: points, closed: false)
        let dt0 = 1.0, dt1 = 2.0, dt2 = 1.0
        var t1 = (1 - 0) / dt0 - (5 - 0) / (dt0 + dt1) + (5 - 1) / dt1
        var t2 = (5 - 1) / dt1 - (6 - 1) / (dt1 + dt2) + (6 - 5) / dt2
        t1 *= dt1
        t2 *= dt1
        // Cubic Hermite at 0.5 between x1 = 1 and x2 = 5.
        let expected = 0.5 * 1 + 0.125 * (t1 - t2) + 0.5 * 5
        #expect(near(curve.point(at: 0.5).x, expected, 1e-12))
    }

    @Test func openEndsReflectAPhantomPoint() {
        // With only two points every phantom is a reflection, so the curve is the straight line.
        let curve = CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(2, 0, 0)], closed: false)
        #expect(near(curve.point(at: 0.5), SIMD3(1, 0, 0), 1e-12))
    }

    @Test func repeatedPointsDoNotDivideByZero() {
        // dt1 < 1e-4 becomes 1, and the others fall back to it.
        let curve = CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 0, 0), SIMD3(1, 0, 0)], closed: false)
        let p = curve.point(at: 0.1)
        #expect(p.x.isFinite && p.y.isFinite && p.z.isFinite)
    }

    // MARK: Arc length

    @Test func arcTableHas200DivisionsAndMapsFractions() {
        let curve = ArcLengthCurve(CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(2, 0, 0)], closed: false))
        #expect(curve.lengths.count == 201)
        #expect(near(curve.totalLength, 2, 1e-9))
        #expect(near(curve.parameter(atFraction: 0), 0))
        #expect(near(curve.parameter(atFraction: 1), 1))
        #expect(near(curve.point(atFraction: 0.25), SIMD3(0.5, 0, 0), 1e-9))
    }

    @Test func arcFractionsAreEvenInDistanceNotParameter() {
        // Uneven points: fraction 0.5 lands near half the length, not at parameter 0.5.
        let points: [SIMD3<Double>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(9, 0, 0)]
        let curve = ArcLengthCurve(CatmullRomCurve(points: points, closed: false))
        #expect(near(curve.point(atFraction: 0.5).x, 4.5, 0.02))
    }

    @Test func tangentIsACentralDifferenceClampedAtTheEnds() {
        let curve = ArcLengthCurve(CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(2, 0, 0)], closed: false))
        #expect(near(curve.tangent(at: 0), SIMD3(1, 0, 0), 1e-9))
        #expect(near(curve.tangent(at: 1), SIMD3(1, 0, 0), 1e-9))
    }

    // MARK: Frames

    @Test func firstNormalFollowsTheLastAxisOnATie() {
        // Tangent +y: |x| and |z| tie at 0. Testing x, y, z with ≤ means z wins, so v = T×z = x and N = T×v = −z.
        let curve = ArcLengthCurve(CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(0, 1, 0)], closed: false))
        let frames = curve.frames(segments: 4, closed: false)
        #expect(near(frames.tangents[0], SIMD3(0, 1, 0), 1e-9))
        #expect(near(frames.normals[0], SIMD3(0, 0, -1), 1e-9))
        #expect(near(frames.binormals[0], SIMD3(-1, 0, 0), 1e-9))
        // On a straight line the frame never turns.
        #expect(near(frames.normals[4], SIMD3(0, 0, -1), 1e-9))
    }

    @Test func framesStayOrthonormalAlongABend() {
        let curve = ArcLengthCurve(CatmullRomCurve(points: square, closed: false))
        let frames = curve.frames(segments: 40, closed: false)
        for i in 0...40 {
            #expect(near(dot(frames.tangents[i], frames.normals[i]), 0, 1e-6))
            #expect(near(dot(frames.normals[i], frames.normals[i]), 1, 1e-6))
            #expect(near(dot(frames.binormals[i], frames.normals[i]), 0, 1e-6))
        }
    }

    @Test func closedFramesCloseWithoutATwistJump() {
        // A planar loop: the total twist is spread, so the last normal comes back to the first.
        let curve = ArcLengthCurve(CatmullRomCurve(points: square, closed: true))
        let frames = curve.frames(segments: 48, closed: true)
        #expect(near(frames.normals[48], frames.normals[0], 1e-6))
    }

    // MARK: Tube

    @Test func tubeRingVertexFollowsItsFormula() throws {
        // Straight along y from the origin: at v = 0, n = −N = +z, so the first vertex is (0, 0, r).
        let radius = 0.1
        let mesh = try build("pipe", ["points": [[0, 0, 0], [0, 1, 0]], "r": .number(radius), "seg": 8])
        #expect(near(mesh.positions[0], SIMD3(0, 0, radius)))
        #expect(near(mesh.normals[0], SIMD3(0, 0, 1)))
        // At v = 2π·2/8 = π/2: n = sin v·B = −x.
        #expect(near(mesh.normals[2], SIMD3(-1, 0, 0)))
        // Rings end at their last point, and every vertex is at radius from the axis.
        #expect(near(mesh.positions[mesh.vertexCount - 1], SIMD3(0, 1, radius)))
        for position in mesh.positions {
            #expect(near((Double(position.x) * Double(position.x) + Double(position.z) * Double(position.z)).squareRoot(), radius, 1e-6))
        }
    }

    @Test func tubeUVsAndTriangles() throws {
        let mesh = try build("pipe", ["points": [[0, 0, 0], [0, 1, 0]], "seg": 4])
        // Segments clamp(2·24, 24, 2400) = 48, radial 4. uv (i/segs, j/radial).
        #expect(mesh.vertexCount == 49 * 5)
        #expect(mesh.uvs?[0] == SIMD2(0, 0))
        #expect(mesh.uvs?[1] == SIMD2(0, 0.25))
        #expect(mesh.uvs?[5] == SIMD2(Float(1.0 / 48.0), 0))
        // a=(j−1,i−1), b=(j,i−1), c=(j,i), d=(j−1,i); (a,b,d),(b,c,d) with rows of 5.
        #expect(Array(mesh.indices.prefix(6)) == [0, 5, 1, 5, 6, 1])
        #expect(mesh.triangleCount == 48 * 4 * 2)
    }

    @Test func pipeHasNoEndCaps() throws {
        let mesh = try build("pipe", ["points": [[0, 0, 0], [0, 1, 0]], "seg": 8])
        // Two open rings of 8 edges.
        #expect(mesh.openOrOverusedWeldedEdges == 16)
    }

    @Test func closedPipeRepeatsItsFirstRing() throws {
        let points: RecipeValue = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]]
        let mesh = try build("pipe", ["points": points, "closed": true, "seg": 8])
        // Segments 4·24, radial 8.
        #expect(mesh.vertexCount == 97 * 9)
        let lastRing = mesh.vertexCount - 9
        for j in 0..<9 { #expect(mesh.positions[lastRing + j] == mesh.positions[j]) }
        #expect(mesh.openOrOverusedWeldedEdges == 0)
    }

    @Test func closedNeedsThreePoints() throws {
        let two = try build("pipe", ["points": [[0, 0, 0], [1, 0, 0]], "closed": true, "seg": 8])
        #expect(two.openOrOverusedWeldedEdges == 16)
    }

    @Test func pipeFallsBackAndCapsItsPoints() throws {
        // Fewer than 2 valid points: (0,0,0) to (0,1,0).
        let fallback = try build("pipe", ["points": [[1, 1, 1]]])
        #expect(near(fallback.upperBound.y, 1, 1e-5))
        // Up to 200 points, each a strict vec3.
        let many = (0..<250).map { i -> RecipeValue in [.number(Double(i)), 0, 0] }
        #expect(try build("pipe", ["points": .array(many), "seg": 4]).vertexCount == 2401 * 5)
        let withBad: RecipeValue = [[0, 0, 0], [1, 0, 0, "x"], [2, 0, 0]]
        #expect(near(try build("pipe", ["points": withBad]).upperBound.x, 2.1, 0.2))
        #expect(try build("pipe", ["points": withBad]).vertexCount == 49 * 17)
    }

    @Test func aPointListWithNoValidPointsUsesTheDefaultLine() throws {
        #expect(try build("pipe", ["points": "nope"]) == (try build("pipe")))
    }

    // MARK: Spring

    @Test func springFollowsItsHelix() throws {
        let mesh = try build("spring", ["r": 1, "h": 2, "coils": 1, "wire": 0.01])
        // t = 0 is (r, −h/2, 0). t = 1 is back round at (r, +h/2, 0), since one coil is 2π.
        func ringCenter(_ ring: Int) -> SIMD3<Double> {
            var sum = SIMD3<Double>.zero
            for j in 0..<10 { sum += double3(mesh.positions[ring * 11 + j]) }
            return sum / 10
        }
        // Segments: round(clamp(1·40, 16, 2400)) = 40.
        #expect(mesh.vertexCount == 41 * 11)
        #expect(near(ringCenter(0), SIMD3(1, -1, 0), 1e-4))
        #expect(near(ringCenter(40), SIMD3(1, 1, 0), 1e-4))
    }

    @Test func springAxisTurnsIt() throws {
        let mesh = try build("spring", ["r": 1, "h": 2, "wire": 0.01, "axis": "x"])
        #expect(near(mesh.upperBound.x, 1, 0.02))
        #expect(near(mesh.lowerBound.x, -1, 0.02))
    }

    @Test func springHasNoCaps() throws {
        let mesh = try build("spring", ["coils": 1])
        #expect(mesh.openOrOverusedWeldedEdges == 20)
    }

    // MARK: Arrow

    @Test func arrowHeadAndStartCap() throws {
        let r = 0.04
        let mesh = try build("arrow", ["points": [[0, 0, 0], [1, 0, 0]], "r": .number(r)])
        // The head defaults to r·5 long and r·2.6 wide; its apex is the last point.
        let headLength = r * 5, headRadius = r * 2.6
        #expect(near(mesh.upperBound.x, 1, 1e-5))
        #expect(near(mesh.upperBound.y, headRadius, 1e-4))
        // The start cap is a sphere of radius r at the first point.
        #expect(near(mesh.lowerBound.x, -r, 1e-5))
        // Cone vertices follow the shaft: 51 rings of 13. Row 0 is the apex at the last point.
        let coneStart = 51 * 13
        #expect(near(mesh.positions[coneStart], SIMD3(1, 0, 0)))
        // Row 1 is the base circle at 1 − head along the shaft.
        #expect(near(Double(mesh.positions[coneStart + 25].x), 1 - headLength, 1e-5))
        // The shaft stops at the cone's base, whose cap closes it.
        #expect(near(Double(mesh.positions[coneStart - 1].x), 1 - headLength, 1e-3))
    }

    @Test func arrowHeadIsLimitedToSixTenthsOfItsLength() throws {
        let mesh = try build("arrow", ["points": [[0, 0, 0], [1, 0, 0]], "head": 5])
        let coneStart = 51 * 13
        #expect(near(mesh.positions[coneStart + 25].x, 0.4, 1e-5))
    }

    @Test func arrowFallsBackToAUnitLine() throws {
        #expect(try build("arrow", ["points": [[3, 3, 3]]]) == (try build("arrow", ["points": [[0, 0, 0], [1, 0, 0]]])))
    }

    @Test func arrowSegmentsFollowLengthOverRadius() throws {
        // clamp(round(L/r·2), 16, 400): short and fat hits the floor, long and thin the ceiling.
        let fat = try build("arrow", ["points": [[0, 0, 0], [1, 0, 0]], "r": 1])
        #expect(fat.vertexCount == 17 * 13 + 99 + 117)
        let thin = try build("arrow", ["points": [[0, 0, 0], [100, 0, 0]], "r": 0.01])
        #expect(thin.vertexCount == 401 * 13 + 99 + 117)
    }

    @Test func arrowThroughACurveStandsItsHeadOnTheChord() throws {
        let points: RecipeValue = [[0, 0, 0], [1, 0, 0], [1, 1, 0]]
        let r = 0.02, head = r * 5
        let mesh = try build("arrow", ["points": points, "r": .number(r)])
        // The cone stands at the curve's point `head` of arc length before the end, and points along the chord from there
        // to the last point. Length `head` along a chord shorter than the arc overshoots the tip very slightly.
        let curve = ArcLengthCurve(CatmullRomCurve(points: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0)], closed: false))
        let base = curve.point(atFraction: (curve.totalLength - head) / curve.totalLength)
        let tip = SIMD3<Double>(1, 1, 0)
        let direction = (tip - base) / dot(tip - base, tip - base).squareRoot()
        let shaftRings = (mesh.vertexCount - 99 - 117) / 13
        #expect(near(mesh.positions[shaftRings * 13], base + direction * head, 1e-5))
        #expect(near(mesh.positions[shaftRings * 13], tip, 1e-2))
    }

    @Test func arrowWhosePointsCoincideFailsThePart() {
        #expect(throws: PartKernelError.arrowWithoutLength) {
            _ = try build("arrow", ["points": [[1, 1, 1], [1, 1, 1]]])
        }
    }
}
