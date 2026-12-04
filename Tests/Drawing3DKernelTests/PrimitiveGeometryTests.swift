import Foundation
import Testing
@testable import Drawing3DKernel

/// Worked positions, normals and winding from the formulas of.
@Suite struct PrimitiveGeometryTests {
    // MARK: Winding: closed parts face out, so the volume they enclose is positive and close to analytic.

    private struct VolumeCase: Sendable, CustomTestStringConvertible {
        var kind: String
        var recipe: [String: RecipeValue]
        var volume: Double
        var tolerance: Double
        var testDescription: String { kind }
    }

    private static let volumeCases: [VolumeCase] = [
        VolumeCase(kind: "box", recipe: ["w": 1, "h": 2, "d": 3], volume: 6, tolerance: 1e-5),
        VolumeCase(kind: "sphere", recipe: ["r": 0.5], volume: 4.0 / 3.0 * Double.pi * 0.125, tolerance: 0.03),
        VolumeCase(kind: "cyl", recipe: ["r": 0.5, "h": 1], volume: Double.pi * 0.25, tolerance: 0.03),
        VolumeCase(kind: "cone", recipe: ["r": 0.5, "h": 1], volume: Double.pi * 0.25 / 3, tolerance: 0.03),
        VolumeCase(kind: "capsule", recipe: ["r": 0.3, "h": 1], volume: Double.pi * 0.09 + 4.0 / 3.0 * Double.pi * 0.027, tolerance: 0.03),
        VolumeCase(kind: "torus", recipe: ["r": 1, "tube": 0.2], volume: 2 * Double.pi * Double.pi * 0.04, tolerance: 0.03),
        VolumeCase(kind: "tube", recipe: ["r": 1, "inner": 0.8, "h": 1], volume: Double.pi * (1 - 0.64), tolerance: 0.03),
    ]

    @Test(arguments: volumeCases)
    private func closedPartsEncloseTheirVolume(_ item: VolumeCase) throws {
        let mesh = try build(item.kind, item.recipe)
        #expect(mesh.signedVolume > 0)
        #expect(abs(mesh.signedVolume - item.volume) / item.volume < item.tolerance)
    }

    private struct ClosedCase: Sendable, CustomTestStringConvertible {
        var kind: String
        var recipe: [String: RecipeValue]
        var testDescription: String { kind + " " + RecipeValue.object(recipe).canonicalJSON }
    }

    private static let closedCases: [ClosedCase] = [
        ClosedCase(kind: "box", recipe: ["r": 0.1]),
        ClosedCase(kind: "cyl", recipe: ["bevel": 0.05]),
        ClosedCase(kind: "cone", recipe: ["bevel": 0.05]),
        ClosedCase(kind: "tube", recipe: ["bevel": 0.05]),
        ClosedCase(kind: "poly", recipe: ["faces": 4]),
        ClosedCase(kind: "poly", recipe: ["faces": 8]),
        ClosedCase(kind: "poly", recipe: ["faces": 12]),
        ClosedCase(kind: "poly", recipe: ["faces": 20]),
        ClosedCase(kind: "poly", recipe: ["faces": 20, "detail": 2]),
        ClosedCase(kind: "gear", recipe: [:]),
        ClosedCase(kind: "gear", recipe: ["hole": 0.2]),
        ClosedCase(kind: "extrude", recipe: [:]),
        ClosedCase(kind: "blob", recipe: [:]),
        ClosedCase(kind: "blob", recipe: ["balls": [[0, 0, 0, 1]]]),
        ClosedCase(kind: "lathe", recipe: ["profile": [[0, 0], [1, 0], [1, 1], [0, 1]]]),
    ]

    @Test(arguments: closedCases)
    private func closedPartsFaceOut(_ item: ClosedCase) throws {
        #expect(try build(item.kind, item.recipe).signedVolume > 0)
    }

    @Test(arguments: ["box", "cyl", "cylinder", "cone", "tube", "arrow", "lathe", "sphere", "torus", "capsule", "pipe", "spring", "gear",
                      "extrude", "blob", "poly"])
    func trianglesAgreeWithTheirNormals(kind: String) throws {
        let mesh = try build(kind)
        #expect(mesh.trianglesFacingAgainstNormals == 0)
        #expect(mesh.indices.allSatisfy { Int($0) < mesh.vertexCount })
        #expect(mesh.normals.count == mesh.vertexCount)
    }

    // MARK: Box

    @Test func plainBoxHasFlatFacesInTheExpectedOrder() throws {
        let mesh = try build("box", ["size": [2, 4, 6]])
        #expect(near(mesh.lowerBound, SIMD3(-1, -2, -3)))
        #expect(near(mesh.upperBound, SIMD3(1, 2, 3)))
        let faceNormals: [SIMD3<Float>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]
        for (face, normal) in faceNormals.enumerated() {
            for vertex in 0..<4 { #expect(mesh.normals[face * 4 + vertex] == normal) }
        }
        #expect(mesh.indices.count == 36)
    }

    @Test func boxSizeKeysAndDefaults() throws {
        let fromKeys = try build("box", ["w": 2, "h": 4, "d": 6])
        let fromSize = try build("box", ["size": [2, 4, 6]])
        #expect(fromKeys == fromSize)
        // A size missing or not a number defaults to 1; never below 1e-4.
        #expect(near(try build("box").upperBound, SIMD3(0.5, 0.5, 0.5)))
        #expect(near(try build("box", ["w": 0]).upperBound.x, 0.00005, 1e-8))
    }

    @Test func boxAxisIsIgnored() throws {
        #expect(try build("box", ["w": 2, "axis": "x"]) == (try build("box", ["w": 2])))
    }

    @Test func aTinyBevelStaysAPlainBox() throws {
        #expect(try build("box", ["r": 0.0005]).vertexCount == 24)
        #expect(try build("box", ["r": 0.0006]).vertexCount == 1764)
        // A recipe carries 4 decimals, so this rounds down to the threshold and stays plain.
        #expect(try build("box", ["r": 0.00051]).vertexCount == 24)
    }

    @Test func roundedBoxKeepsItsSizeAndRoundsWithItsRadius() throws {
        let radius = 0.2
        let mesh = try build("box", ["w": 2, "h": 1, "d": 1, "r": .number(radius)])
        #expect(near(mesh.lowerBound, SIMD3(-1, -0.5, -0.5)))
        #expect(near(mesh.upperBound, SIMD3(1, 0.5, 0.5)))
        let core = SIMD3<Double>(1 - radius, 0.5 - radius, 0.5 - radius)
        for (position, normal) in zip(mesh.positions, mesh.normals) {
            let p = double3(position)
            let corner = SIMD3(p.x < 0 ? -core.x : core.x, p.y < 0 ? -core.y : core.y, p.z < 0 ? -core.z : core.z)
            #expect(near(lengthOf(normal), 1, 1e-5))
            // Each vertex is its corner of the inner box plus radius along its normal.
            #expect(near(p, corner + double3(normal) * radius, 1e-5))
        }
    }

    @Test func roundedBoxRadiusIsLimitedTo45PercentOfTheSmallestSide() throws {
        let limited = try build("box", ["size": [1, 1, 1], "r": 5])
        let exact = try build("box", ["size": [1, 1, 1], "r": 0.45])
        #expect(limited == exact)
    }

    // MARK: Cylinder

    @Test func cylinderRowsRunFromTopToBottomWithSlopedNormals() throws {
        let mesh = try build("cyl", ["r": 1, "top": 0.5, "h": 2, "seg": 4])
        // Row 0 at +h/2 with the top radius, vertex (ρ sin θ, y, ρ cos θ).
        #expect(near(mesh.positions[0], SIMD3(0, 1, 0.5)))
        #expect(near(mesh.positions[1], SIMD3(0.5, 1, 0)))
        // Row 1 at -h/2 with the bottom radius.
        #expect(near(mesh.positions[5], SIMD3(0, -1, 1)))
        // Normal normalize(sin θ, slope, cos θ), slope = (bottom − top)/h = 0.25.
        let slope = 0.25, unit = 1 / (1 + slope * slope).squareRoot()
        #expect(near(mesh.normals[0], SIMD3(0, slope * unit, unit)))
        // uv (u, 1 − v).
        #expect(mesh.uvs?[0] == SIMD2(0, 1))
        #expect(mesh.uvs?[6] == SIMD2(0.25, 0))
    }

    @Test func cylinderCapsAreRepeatedCentersPlusARimRing() throws {
        let mesh = try build("cyl", ["r": 1, "h": 2, "seg": 4])
        // Torso 10, then the top cap: 4 centers and 5 rim points, all with normal +y.
        #expect(mesh.vertexCount == 10 + 9 + 9)
        for index in 10..<19 { #expect(mesh.normals[index] == SIMD3(0, 1, 0)) }
        for index in 19..<28 { #expect(mesh.normals[index] == SIMD3(0, -1, 0)) }
        #expect(mesh.positions[10] == SIMD3(0, 1, 0))
        #expect(mesh.positions[11] == SIMD3(0, 1, 0))
        // Cap uv: (cos θ·.5+.5, sin θ·.5·sign+.5).
        #expect(mesh.uvs?[14] == SIMD2(1, 0.5))
    }

    @Test func openCylinderHasNoCapsAndCannotBevel() throws {
        let open = try build("cyl", ["seg": 8, "open": true])
        #expect(open.vertexCount == 18)
        #expect(open.triangleCount == 16)
        // `open` forces the bevel to 0, so this is still the same plain cylinder.
        #expect(try build("cyl", ["seg": 8, "open": true, "bevel": 0.1]) == open)
    }

    @Test func partialArcHasNoWallAcrossTheOpening() throws {
        let mesh = try build("cyl", ["r": 1, "h": 2, "seg": 48, "arc": 180])
        #expect(mesh.vertexCount == 292)
        #expect(mesh.triangleCount == 48 * 4)
        // The wall ends at θ = π, where x is back at 0. Nothing has x < 0.
        #expect(mesh.lowerBound.x > -1e-5)
        #expect(near(mesh.positions[48], SIMD3(0, 1, -1)))
    }

    @Test func coneSkipsItsDegenerateUpperTriangles() throws {
        let mesh = try build("cone", ["seg": 48])
        #expect(mesh.triangleCount == 48 + 48)
        // The apex row sits at +h/2 and collapses to the axis.
        #expect(near(mesh.positions[0], SIMD3(0, 0.5, 0)))
    }

    @Test func coneArcAffectsOnlyTheBevelPath() throws {
        #expect(try build("cone", ["arc": 90]) == (try build("cone")))
        #expect(try build("cone", ["bevel": 0.05, "arc": 90]) != (try build("cone", ["bevel": 0.05])))
    }

    @Test func bevelledCylinderOutlineUsesFiveCornerPoints() throws {
        // Outline (0,−h/2), (r,−h/2), (top,h/2), (0,h/2), rounding its two rims.
        let bevel = 0.1
        let mesh = try build("cyl", ["r": 1, "h": 2, "seg": 8, "bevel": .number(bevel)])
        #expect(mesh.vertexCount == 9 * 12)
        // At φ = 0 the profile lies in +z: (px·sin φ, py, px·cos φ).
        #expect(near(mesh.positions[0], SIMD3(0, -1, 0)))
        #expect(near(mesh.positions[1], SIMD3(0, -1, 1 - bevel)))
        // Corner midpoint of the quadratic Bézier: ¼start + ½corner + ¼end.
        #expect(near(mesh.positions[3], SIMD3(0, -1 + bevel / 4, 1 - bevel / 4)))
        #expect(near(mesh.positions[5], SIMD3(0, -1 + bevel, 1)))
    }

    @Test func coneTopOfZeroLeavesThePointSharp() throws {
        // With top = 0 only corner 1 rounds: 2 + 5 + 1 profile points.
        let mesh = try build("cyl", ["r": 1, "top": 0, "h": 2, "seg": 8, "bevel": 0.1])
        #expect(mesh.vertexCount == 9 * 8)
    }

    // MARK: Lathe

    @Test func lathesAverageUnnormalizedSegmentNormals() throws {
        let mesh = try build("lathe", ["profile": [[1, 0], [1, 1], [2, 1]], "seg": 8])
        // Segment normals (dy, −dx): (1, 0) then (0, −1). The middle vertex averages them, unit length.
        // At φ = 0: (n.x·sin φ, n.y, n.x·cos φ).
        let half = 0.5.squareRoot()
        #expect(near(mesh.normals[0], SIMD3(0, 0, 1)))
        #expect(near(mesh.normals[1], SIMD3(0, -half, half)))
    }

    @Test func aLathesLastNormalStaysUnnormalized() throws {
        let mesh = try build("lathe", ["profile": [[1, 0], [1, 2]], "seg": 8])
        // The last vertex keeps the previous segment's (dy, −dx) = (2, 0).
        #expect(near(mesh.normals[1], SIMD3(0, 0, 2)))
        #expect(near(mesh.normals[0], SIMD3(0, 0, 1)))
    }

    @Test func turningALatheNormalizesThatNormal() throws {
        // A rotation goes through the normal matrix, whose application normalizes every normal.
        let mesh = try build("lathe", ["profile": [[1, 0], [1, 2]], "seg": 8, "axis": "x"])
        for normal in mesh.normals { #expect(near(lengthOf(normal), 1, 1e-5)) }
    }

    @Test func nonBevelledTubeBlendsItsRimNormals() throws {
        let mesh = try build("tube", ["r": 1, "inner": 0.8, "h": 1, "seg": 8])
        // Profile index 1 is (r, −h/2): segments (0, −0.2) and (1, 0), summed then normalized.
        let length = (1 + 0.04).squareRoot()
        #expect(near(mesh.normals[1], SIMD3(0, -0.2 / length, 1 / length)))
    }

    @Test func lathePositionsAndWinding() throws {
        let mesh = try build("lathe", ["profile": [[1, 0], [1, 1]], "seg": 8])
        #expect(near(mesh.positions[0], SIMD3(0, 0, 1)))
        // Next meridian at φ = 2π/8.
        let c = (0.5).squareRoot()
        #expect(near(mesh.positions[2], SIMD3(c, 0, c)))
        // Triangles (a,b,d),(c,d,b), a = j + i·n.
        #expect(Array(mesh.indices.prefix(6)) == [0, 2, 1, 3, 1, 2])
        #expect(mesh.uvs?[3] == SIMD2(0.125, 1))
    }

    @Test func latheProfileRules() throws {
        // Fewer than 2 points: the unit-square profile. x is clamped at 0. Strings coerce through vec2.
        #expect(try build("lathe", ["seg": 8]).vertexCount == 9 * 4)
        #expect(try build("lathe", ["profile": [[1, 1]], "seg": 8]).vertexCount == 9 * 4)
        let clamped = try build("lathe", ["profile": [[-3, 0], [1, 1]], "seg": 8])
        #expect(near(clamped.positions[0], SIMD3(0, 0, 0)))
        let coerced = try build("lathe", ["profile": [["1", "0"], ["2", "1"]], "seg": 8])
        #expect(near(coerced.positions[1], SIMD3(0, 1, 2)))
        // Up to 400 profile points.
        let long = (0..<500).map { i -> RecipeValue in [1, .number(Double(i))] }
        #expect(try build("lathe", ["profile": .array(long), "seg": 8]).vertexCount == 9 * 400)
    }

    @Test func bevelledTubeOutlineStartsTwoBevelsUpTheInnerWall() throws {
        let bevel = 0.02
        let mesh = try build("tube", ["r": 1, "inner": 0.5, "h": 1, "seg": 8, "bevel": .number(bevel)])
        #expect(near(mesh.positions[0], SIMD3(0, -0.5 + 2 * bevel, 0.5)))
        // And it ends where it started, so the interface of the profile closes.
        #expect(near(mesh.positions[21], SIMD3(0, -0.5 + 2 * bevel, 0.5)))
    }

    @Test func tubeInnerDefaultAndClamp() throws {
        #expect(near(try build("tube", ["r": 2, "seg": 8]).positions[0], SIMD3(0, -0.5, 1.6)))
        #expect(near(try build("tube", ["r": 2, "inner": 5, "seg": 8]).positions[0], SIMD3(0, -0.5, 2 * 0.999)))
    }

    // MARK: Sphere

    @Test func spherePositionsNormalsAndPoleUVs() throws {
        let radius = 2.0
        let mesh = try build("sphere", ["r": .number(radius), "seg": 12])
        // width 12, height 8: (−ρ cos φ, r cos θ, ρ sin φ).
        #expect(mesh.vertexCount == 13 * 9)
        #expect(near(mesh.positions[0], SIMD3(0, radius, 0), 1e-5))
        let equatorRow = 13 * 4
        #expect(near(mesh.positions[equatorRow], SIMD3(-radius, 0, 0), 1e-5))
        #expect(near(mesh.positions[equatorRow + 3], SIMD3(0, 0, radius), 1e-5))
        #expect(near(mesh.normals[equatorRow + 3], SIMD3(0, 0, 1), 1e-5))
        // Pole rows shift u by half a segment and skip their degenerate triangles.
        #expect(near(mesh.uvs![0].x, 0.5 / 12))
        #expect(near(mesh.uvs![13 * 8].x, -0.5 / 12))
        #expect(mesh.uvs![equatorRow].x == 0)
        #expect(mesh.triangleCount == 2 * 12 * 7)
    }

    @Test func domeIsOpenAtItsEquatorFacingDown() throws {
        let mesh = try build("sphere", ["r": 1, "seg": 12, "dome": true])
        #expect(near(mesh.lowerBound.y, 0, 1e-5))
        #expect(near(mesh.upperBound.y, 1, 1e-5))
        // Only the pole row skips triangles, because the equator is no pole.
        #expect(mesh.triangleCount == 12 + 2 * 12 * 7)
        #expect(mesh.openOrOverusedWeldedEdges == 12)
        // Its last row carries no pole offset.
        #expect(mesh.uvs![13 * 8].x == 0)
    }

    @Test func sphereHeightSegmentsAreTwoThirdsOfSeg() throws {
        #expect(try build("sphere", ["seg": 30]).vertexCount == 31 * 21)
    }

    // MARK: Torus

    @Test func torusDefaultHoleRunsAlongY() throws {
        let mesh = try build("torus", ["r": 1, "tube": 0.25])
        #expect(near(mesh.upperBound.y, 0.25, 1e-3))
        #expect(near(mesh.upperBound.x, 1.25, 1e-3))
        #expect(near(mesh.upperBound.z, 1.25, 1e-3))
        // Before turning, vertex 0 is (R + t, 0, 0), and the turn from z to y leaves the x axis alone.
        #expect(near(mesh.positions[0], SIMD3(1.25, 0, 0)))
        #expect(near(mesh.normals[0], SIMD3(1, 0, 0)))
    }

    @Test func torusAxisZLeavesItLyingInXY() throws {
        let mesh = try build("torus", ["r": 1, "tube": 0.25, "axis": "z"])
        #expect(near(mesh.upperBound.z, 0.25, 1e-3))
        #expect(near(mesh.upperBound.y, 1.25, 1e-3))
    }

    @Test func torusArcEndsWhereItSays() throws {
        let mesh = try build("torus", ["r": 1, "tube": 0.25, "arc": 90, "axis": "z"])
        // Ring j = 0 has t cos v = t, so tubular index 72 ends at angle 90 degrees: (0, R + t, 0).
        #expect(near(mesh.positions[72], SIMD3(0, 1.25, 0)))
        #expect(mesh.uvs?[72] == SIMD2(1, 0))
    }

    // MARK: Capsule

    @Test func capsuleHIsTheStraightSection() throws {
        let mesh = try build("capsule", ["r": 0.3, "h": 1])
        #expect(near(mesh.upperBound.y, 0.5 + 0.3))
        #expect(near(mesh.lowerBound.y, -(0.5 + 0.3)))
        #expect(near(mesh.upperBound.x, 0.3, 1e-5))
    }

    @Test func capsuleRowsRunBottomCapStraightTopCap() throws {
        let mesh = try build("capsule", ["r": 1, "h": 2])
        let row = 25
        // Row 0 is the bottom pole, row 8 the straight section's start at (−ρ, −h/2, 0).
        #expect(near(mesh.positions[0], SIMD3(0, -2, 0), 1e-5))
        #expect(near(mesh.positions[8 * row], SIMD3(-1, -1, 0), 1e-5))
        #expect(near(mesh.positions[9 * row], SIMD3(-1, 1, 0), 1e-5))
        #expect(near(mesh.normals[8 * row], SIMD3(-1, 0, 0), 1e-5))
        #expect(near(mesh.normals[0], SIMD3(0, -1, 0), 1e-5))
        // Pole rows shift u by half a segment, v runs along the arc.
        #expect(near(mesh.uvs![0].x, 0.5 / 24))
        #expect(mesh.uvs![0].y == 0)
        #expect(near(mesh.uvs![17 * row].y, 1))
    }

    @Test func capsuleWithNoStraightSectionIsASphere() throws {
        let mesh = try build("capsule", ["r": 1, "h": 0])
        #expect(near(mesh.upperBound.y, 1))
    }

    // MARK: Polyhedra

    @Test(arguments: [4, 8, 12, 20])
    func detailZeroIsFlatShaded(faces: Int) throws {
        let mesh = try build("poly", ["faces": .number(Double(faces)), "r": 1])
        for triangle in stride(from: 0, to: mesh.vertexCount, by: 3) {
            #expect(mesh.normals[triangle] == mesh.normals[triangle + 1])
            #expect(mesh.normals[triangle] == mesh.normals[triangle + 2])
            let a = double3(mesh.positions[triangle]), b = double3(mesh.positions[triangle + 1]), c = double3(mesh.positions[triangle + 2])
            #expect(near(lengthOf(mesh.positions[triangle]), 1, 1e-5))
            // Outward, and perpendicular to its face.
            #expect(dot(double3(mesh.normals[triangle]), (a + b + c) / 3) > 0)
            #expect(near(dot(double3(mesh.normals[triangle]), b - a), 0, 1e-5))
        }
    }

    @Test func detailAboveZeroIsSmooth() throws {
        let mesh = try build("poly", ["faces": 20, "r": 2, "detail": 2])
        for (position, normal) in zip(mesh.positions, mesh.normals) {
            #expect(near(lengthOf(position), 2, 1e-5))
            #expect(near(normal, double3(position) / 2, 1e-5))
        }
    }

    @Test func polyDetailClamps() throws {
        #expect(try build("poly", ["faces": 4, "detail": 9]).vertexCount == 3 * 4 * 16)
        #expect(try build("poly", ["faces": 4, "detail": -3]).vertexCount == 12)
    }

    // MARK: Axis orientation

    @Test func axisByNameAndVectorAgree() throws {
        let named = try build("cyl", ["axis": "x"])
        let vector = try build("cyl", ["axis": [2, 0, 0]])
        #expect(named == vector)
        #expect(near(named.upperBound.x, 0.5))
    }

    @Test func axisNamesAreCaseAndSpaceTolerant() throws {
        let plain = try build("cyl", ["axis": "-z"])
        #expect(plain == (try build("cyl", ["axis": " - Z "])))
        #expect(plain == (try build("cyl", ["axis": [0, 0, -1]])))
    }

    @Test func aTopRadiusShowsWhichWayTheAxisPoints() throws {
        // A cone's apex is at +h/2 along its natural y, so an axis points the apex.
        let plusX = try build("cone", ["axis": "x", "h": 2, "seg": 8])
        #expect(near(plusX.positions[0], SIMD3(1, 0, 0)))
        let minusY = try build("cone", ["axis": "-y", "h": 2, "seg": 8])
        #expect(near(minusY.positions[0], SIMD3(0, -1, 0)))
    }

    @Test func axisDownIsAHalfTurnAboutZ() throws {
        // Opposite vectors with |from.x| ≤ |from.z| take q = (0, −from.z, from.y, 0) = (0, 0, 1, 0): 180 degrees about z.
        let q = KernelQuaternion.shortestArc(from: SIMD3(0, 1, 0), to: SIMD3(0, -1, 0))
        #expect(q == KernelQuaternion(x: 0, y: 0, z: 1, w: 0))
        let up = try build("cyl", ["r": 1, "top": 0.5, "h": 2, "seg": 8])
        let down = try build("cyl", ["r": 1, "top": 0.5, "h": 2, "seg": 8, "axis": "-y"])
        let p = up.positions[2], turned = down.positions[2]
        #expect(near(turned, SIMD3(-Double(p.x), -Double(p.y), Double(p.z)), 1e-5))
    }

    @Test func oppositeFromXUsesItsOwnFormula() {
        // |from.x| > |from.z|: q = (−from.y, from.x, 0, 0).
        let q = KernelQuaternion.shortestArc(from: SIMD3(1, 0, 0), to: SIMD3(-1, 0, 0))
        #expect(q == KernelQuaternion(x: 0, y: 1, z: 0, w: 0))
    }

    @Test func invalidOrNaturalAxisChangesNothing() throws {
        let plain = try build("cyl")
        #expect(try build("cyl", ["axis": "y"]) == plain)
        #expect(try build("cyl", ["axis": "w"]) == plain)
        #expect(try build("cyl", ["axis": [0, 0, 0]]) == plain)
        #expect(try build("cyl", ["axis": [1, 0]]) == plain)
        #expect(try build("cyl", ["axis": [0, 1, 0, "x"]]) == plain)
    }

    @Test func axisKeepsTheVolume() throws {
        let plain = try build("capsule")
        let turned = try build("capsule", ["axis": [1, 1, 1]])
        #expect(near(plain.signedVolume, turned.signedVolume, 1e-4))
        #expect(turned.trianglesFacingAgainstNormals == 0)
    }

    // MARK: Determinism

    @Test(arguments: ["arrow", "blob", "gear", "spring", "extrude", "pipe"])
    func buildingTwiceGivesTheSameMesh(kind: String) throws {
        #expect(try build(kind) == (try build(kind)))
    }

    @Test func emptyRecipeTextReadsAsAnEmptyObject() throws {
        #expect(try PartKernel.build(kind: "cone", recipeJSON: "") == (try build("cone")))
    }

    @Test func recipeJSONErrorsAreReported() {
        #expect(throws: (any Error).self) { _ = try PartKernel.build(kind: "cone", recipeJSON: "{") }
        #expect(throws: (any Error).self) { _ = try PartKernel.build(kind: "cone", recipeJSON: "null") }
    }
}
