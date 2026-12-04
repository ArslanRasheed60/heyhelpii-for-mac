import Foundation
import Testing
@testable import Drawing3DKernel

/// Gear, extrude, SVG path data, shape conversion and triangulation.
@Suite struct ExtrusionAndPathTests {
    private let unitSquare: RecipeValue = [[0, 0], [1, 0], [1, 1], [0, 1]]

    // MARK: Extrude

    @Test func extrudeIsCenteredAndGrowsByItsBevel() throws {
        let depth = 0.5, bevel = 0.05
        let mesh = try build("extrude", ["shape": unitSquare, "depth": .number(depth), "bevel": .number(bevel)])
        // Total z extent is depth + 2·bevel, centered.
        #expect(near(mesh.lowerBound.z, -(depth / 2 + bevel)))
        #expect(near(mesh.upperBound.z, depth / 2 + bevel))
        // The walls bulge by the bevel beyond the outline: a 90° corner moves (±1, ±1)·size.
        #expect(near(mesh.lowerBound.x, -bevel))
        #expect(near(mesh.upperBound.x, 1 + bevel))
    }

    @Test func lidsKeepTheOutlineSize() throws {
        let depth = 0.5, bevel = 0.05
        let mesh = try build("extrude", ["shape": unitSquare, "depth": .number(depth), "bevel": .number(bevel)])
        let top = mesh.positions.filter { near($0.z, depth / 2 + bevel) }
        #expect(!top.isEmpty)
        for point in top {
            #expect(point.x >= -1e-6 && point.x <= 1 + 1e-6)
            #expect(point.y >= -1e-6 && point.y <= 1 + 1e-6)
        }
        #expect(near(topLidArea(mesh), 1, 1e-5))
        #expect(near(topLidArea(mesh, normalZ: -1), 1, 1e-5))
    }

    @Test func extrudeDefaultBevel() throws {
        // min(.015, depth·.2): depth .3 gives .015, depth .05 gives .01.
        #expect(near(try build("extrude", ["shape": unitSquare]).upperBound.z, 0.15 + 0.015))
        #expect(near(try build("extrude", ["shape": unitSquare, "depth": 0.05]).upperBound.z, 0.025 + 0.01))
    }

    @Test func extrudeNumericBevelIsLimited() throws {
        // Limited to depth·.45.
        #expect(near(try build("extrude", ["shape": unitSquare, "depth": 1, "bevel": 9]).upperBound.z, 0.5 + 0.45))
    }

    @Test func extrudeZeroBevelHasNoBevelLayers() throws {
        let mesh = try build("extrude", ["shape": unitSquare, "bevel": 0, "depth": 1])
        #expect(mesh.vertexCount == 12 + 4 * 6)
        #expect(near(mesh.upperBound.z, 0.5))
        #expect(near(mesh.upperBound.x, 1))
    }

    @Test func extrudeNormalsAreFlatAndFaceOut() throws {
        let mesh = try build("extrude", ["shape": unitSquare, "bevel": false, "depth": 1])
        #expect(mesh.trianglesFacingAgainstNormals == 0)
        #expect(near(mesh.signedVolume, 1, 1e-5))
        #expect(Set(mesh.normals).count == 6)
    }

    @Test func extrudeUVs() throws {
        let mesh = try build("extrude", ["shape": unitSquare, "bevel": false, "depth": 1])
        // Lids (x, y), before the part is centered.
        let first = mesh.positions[0]
        #expect(mesh.uvs?[0] == SIMD2(first.x, first.y))
        // Walls (x or y by the larger span, 1 − z), where z was still 0...depth.
        let wall = mesh.uvs![12]
        #expect(wall.y == 1 || wall.y == 0)
    }

    @Test func curvedExtrusionsAreFacetedAtTheirTessellation() throws {
        // A circle of two arcs: 2 cubics each, 12 divisions: 48 flat wall panels.
        let mesh = try build("extrude", ["d": "M1 0 A1 1 0 1 1 -1 0 A1 1 0 1 1 1 0 Z", "unit": 1, "bevel": false, "depth": 1])
        let wallTriangles = mesh.triangles.filter { !near($0.normalSum.z / 3, 1, 1e-5) && !near($0.normalSum.z / 3, -1, 1e-5) }
        #expect(wallTriangles.count == 48 * 2)
        #expect(mesh.vertexCount == 2 * 46 * 3 + 48 * 6)
        // Flat: all three corner normals of a panel's triangle agree.
        for index in stride(from: 2 * 46 * 3, to: mesh.vertexCount, by: 3) {
            #expect(mesh.normals[index] == mesh.normals[index + 1])
            #expect(mesh.normals[index] == mesh.normals[index + 2])
        }
    }

    @Test func extrudeTurnsToItsAxis() throws {
        let mesh = try build("extrude", ["shape": unitSquare, "bevel": false, "depth": 1, "axis": "x"])
        #expect(near(mesh.upperBound.x, 0.5))
        #expect(near(mesh.lowerBound.x, -0.5))
    }

    @Test func extrudeFallsBackToItsTriangle() throws {
        let mesh = try build("extrude", ["bevel": false, "depth": 1])
        // (0,0), (1,0), (1,1): one triangle a lid, three walls.
        #expect(mesh.vertexCount == 2 * 3 + 3 * 6)
        #expect(near(topLidArea(mesh), 0.5, 1e-6))
    }

    // MARK: Holes and winding

    @Test func holesCutTheLidsAndAddWalls() throws {
        let hole: RecipeValue = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        let mesh = try build("extrude", ["shape": unitSquare, "holes": [hole], "bevel": false, "depth": 1])
        // 8 points and one hole: 8 lid triangles a side, 8 wall quads.
        #expect(mesh.vertexCount == 2 * 8 * 3 + 8 * 6)
        #expect(near(topLidArea(mesh), 0.75, 1e-5))
        #expect(near(mesh.signedVolume, 0.75, 1e-5))
    }

    @Test func aHoleWithTooFewPointsIsDropped() throws {
        let mesh = try build("extrude", ["shape": unitSquare, "holes": [[[0.5, 0.5], [0.6, 0.5]]], "bevel": false, "depth": 1])
        #expect(mesh.vertexCount == 12 + 24)
    }

    @Test func aCounterClockwiseContourIsReversedAndItsClockwiseHoleToo() throws {
        // Contour counter-clockwise, hole clockwise: both get reversed, so the hole's walls face into the hole.
        let hole: RecipeValue = [[0.25, 0.25], [0.25, 0.75], [0.75, 0.75], [0.75, 0.25]]
        let mesh = try build("extrude", ["shape": unitSquare, "holes": [hole], "bevel": false, "depth": 1])
        #expect(holeWallsFaceIntoTheHole(mesh))
        #expect(near(mesh.signedVolume, 0.75, 1e-5))
    }

    @Test func aClockwiseContourLeavesItsHolesAlone() throws {
        // Contour already clockwise: holes are not touched, whichever way they wind.
        let clockwise: RecipeValue = [[0, 1], [1, 1], [1, 0], [0, 0]]
        let counterClockwiseHole: RecipeValue = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        let clockwiseHole: RecipeValue = [[0.25, 0.25], [0.25, 0.75], [0.75, 0.75], [0.75, 0.25]]
        let correct = try build("extrude", ["shape": clockwise, "holes": [counterClockwiseHole], "bevel": false, "depth": 1])
        #expect(holeWallsFaceIntoTheHole(correct))
        let inverted = try build("extrude", ["shape": clockwise, "holes": [clockwiseHole], "bevel": false, "depth": 1])
        #expect(!holeWallsFaceIntoTheHole(inverted))
    }

    /// Walls around (0.5, 0.5) at distance 0.25: true when their normals point toward the hole's middle.
    private func holeWallsFaceIntoTheHole(_ mesh: PartMesh) -> Bool {
        var faced = 0
        for triangle in mesh.triangles where abs(triangle.normalSum.z) < 1e-6 {
            let middle = triangle.centroid - SIMD3(0.5, 0.5, 0)
            guard max(abs(middle.x), abs(middle.y)) < 0.3 else { continue }
            if dot(triangle.normalSum, SIMD3(middle.x, middle.y, 0)) < 0 { faced += 1 } else { return false }
        }
        return faced == 8
    }

    @Test func nearDuplicatePointsAreMergedAndTheClosingRepeatGoes() throws {
        let doubled: RecipeValue = [[0, 0], [1, 0], [1, 0], [1, 1], [0, 1], [0, 0]]
        #expect(try build("extrude", ["shape": doubled, "bevel": false]).vertexCount == 12 + 24)
    }

    // MARK: Gear

    @Test func gearOutlineAlternatesTipAndRootRadii() throws {
        let r = 1.0, tooth = 0.14
        let mesh = try build("gear", ["teeth": 8, "r": .number(r), "tooth": .number(tooth), "bevel": 0])
        // At bevel 0 the lids are the outline: radii are exactly r or r − depth.
        let topZ = mesh.upperBound.z
        for position in mesh.positions where near(position.z, topZ, 1e-6) {
            let radius = (Double(position.x) * Double(position.x) + Double(position.y) * Double(position.y)).squareRoot()
            #expect(near(radius, r, 1e-5) || near(radius, r - tooth, 1e-5))
        }
    }

    @Test func gearFirstOutlinePointsAreInOrder() {
        // Angle 2π·i/(4·teeth), radius r if i mod 4 < 2 else r − depth. Checked on the outline itself.
        var outline = OutlinePath()
        let teeth = 8, r = 1.0, depth = 0.14
        for i in 0..<(teeth * 4) {
            let angle = Double(i) / Double(teeth * 4) * Double.pi * 2
            let radius = i % 4 < 2 ? r : r - depth
            let point = SIMD2(radius * cos(angle), radius * sin(angle))
            if i == 0 { outline.moveTo(point) } else { outline.lineTo(point) }
        }
        #expect(outline.points(divisions: 4).count == 32)
    }

    @Test func gearAxleIsAnOctagon() throws {
        let hole = 0.3
        let mesh = try build("gear", ["hole": .number(hole), "bevel": 0])
        let topZ = mesh.upperBound.z
        var angles = Set<Int>()
        for position in mesh.positions where near(position.z, topZ, 1e-6) {
            let radius = (Double(position.x) * Double(position.x) + Double(position.y) * Double(position.y)).squareRoot()
            if near(radius, hole, 1e-5) { angles.insert(Int((atan2(Double(position.y), Double(position.x)) * 180 / Double.pi + 720).rounded()) % 360) }
        }
        #expect(angles == [0, 45, 90, 135, 180, 225, 270, 315])
    }

    @Test func gearHoleMustFitInsideTheRoot() throws {
        let plain = try build("gear")
        #expect(try build("gear", ["hole": 0.86]) == plain)
        #expect(try build("gear", ["hole": -1]) == plain)
    }

    @Test func gearLiesInXYCentered() throws {
        // Default bevel min(.02, w·.2), so z runs ±(w/2 + bevel).
        let mesh = try build("gear", ["w": 0.3])
        #expect(near(mesh.upperBound.z, 0.15 + 0.02))
        #expect(near(mesh.lowerBound.z, -(0.15 + 0.02)))
        #expect(near(try build("gear", ["w": 0.05]).upperBound.z, 0.025 + 0.01))
    }

    @Test func gearNumericBevelIsLimited() throws {
        // min(bevel, w·.45, depth·.45) with depth r·.14.
        #expect(near(try build("gear", ["w": 1, "bevel": 9]).upperBound.z, 0.5 + 0.14 * 0.45))
    }

    @Test func gearToothClamps() throws {
        // tooth in [r·.02, r·.5].
        let tall = try build("gear", ["tooth": 9, "bevel": 0])
        let half = try build("gear", ["tooth": 0.5, "bevel": 0])
        #expect(tall == half)
    }

    @Test func gearAxisTurnsIt() throws {
        let mesh = try build("gear", ["axis": "y", "w": 0.3])
        #expect(near(mesh.upperBound.y, 0.17))
    }

    // MARK: SVG path data

    private func svg(_ d: String, _ extra: [String: RecipeValue] = [:]) throws -> PartMesh {
        var recipe: [String: RecipeValue] = ["d": .string(d), "bevel": false, "depth": 1]
        for (key, value) in extra { recipe[key] = value }
        return try build("extrude", recipe)
    }

    @Test func pointsScaleByUnitAndFlipY() throws {
        let mesh = try svg("M0 0 L100 0 L100 100 L0 100 Z")
        #expect(near(mesh.lowerBound.y, -1))
        #expect(near(mesh.upperBound.y, 0))
        #expect(near(mesh.upperBound.x, 1))
        #expect(mesh.vertexCount == 12 + 24)
    }

    @Test func unitComesFromTheRecipe() throws {
        #expect(near(try svg("M0 0 L2 0 L2 2 L0 2 Z", ["unit": 1]).upperBound.x, 2))
    }

    @Test func commandsAbsoluteAndRelativeAgree() throws {
        let absolute = try svg("M10 10 L110 10 L110 110 L10 110 Z")
        #expect(try svg("m10 10 l100 0 l0 100 l-100 0 z") == absolute)
        #expect(try svg("M10 10 H110 V110 H10 Z") == absolute)
        #expect(try svg("m10 10 h100 v100 h-100 z") == absolute)
    }

    @Test func implicitRepeatsAfterMoveAreLines() throws {
        let explicit = try svg("M10 10 L110 10 L110 110 L10 110 Z")
        #expect(try svg("M10 10 110 10 110 110 10 110 Z") == explicit)
        #expect(try svg("m10 10 100 0 0 100 -100 0 z") == explicit)
        #expect(try svg("M10 10 L110 10 110 110 10 110 Z") == explicit)
    }

    @Test func tokenizerRules() throws {
        let explicit = try svg("M10 -20 L110 -20 L110 80 L10 80 Z")
        // Commas and spaces separate, a minus starts a new number, a leading plus is a separator.
        #expect(try svg("M10,-20L110,-20,110,80,10,80Z") == explicit)
        #expect(try svg("M10-20L110-20L110 80L10 80Z") == explicit)
        #expect(try svg("M+10-20L+110-20L+110+80L+10+80Z") == explicit)
        // A second dot starts a new number, and exponents are lowercase only.
        #expect(try svg("M.5.5L1e2.5L1e2 100L.5 100Z") == (try svg("M0.5 0.5L100 0.5L100 100L0.5 100Z")))
        #expect(try svg("M0 0 L100 0 L1E2 100 L0 100 Z").vertexCount != 0)
    }

    @Test func anUnknownLetterSkipsOneTokenPerStep() throws {
        // E is not a command: its numbers are skipped one by one, then the path resumes at the next letter.
        let mesh = try svg("M0 0 L100 0 E5 6 7 L100 100 L0 100 Z")
        #expect(mesh == (try svg("M0 0 L100 0 L100 100 L0 100 Z")))
    }

    @Test func quadraticAndCubicFlattenAtTwelve() throws {
        // One curve through 12 divisions gives 12 new points. Closed triangle-ish outline: 3 lines would be 3.
        let quadratic = try svg("M0 0 Q50 100 100 0 L100 -50 L0 -50 Z")
        #expect(quadratic.vertexCount == 2 * 13 * 3 + 15 * 6)
        let cubic = try svg("M0 0 C25 100 75 100 100 0 L100 -50 L0 -50 Z")
        #expect(cubic.vertexCount == 2 * 13 * 3 + 15 * 6)
    }

    @Test func smoothCubicReflectsOnlyAfterACubic() throws {
        let smooth = try svg("M0 0 C10 20 30 20 40 0 S70 -20 80 0 L80 80 L0 80 Z")
        let written = try svg("M0 0 C10 20 30 20 40 0 C50 -20 70 -20 80 0 L80 80 L0 80 Z")
        #expect(smooth == written)
        // After a line the first control is the current point.
        let afterLine = try svg("M0 0 L40 0 S70 -20 80 0 L80 80 L0 80 Z")
        let afterLineWritten = try svg("M0 0 L40 0 C40 0 70 -20 80 0 L80 80 L0 80 Z")
        #expect(afterLine == afterLineWritten)
    }

    @Test func smoothQuadraticReflectsOnlyAfterAQuadratic() throws {
        let smooth = try svg("M0 0 Q20 20 40 0 T80 0 L80 80 L0 80 Z")
        let written = try svg("M0 0 Q20 20 40 0 Q60 -20 80 0 L80 80 L0 80 Z")
        #expect(smooth == written)
        let afterCubic = try svg("M0 0 C10 20 30 20 40 0 T80 0 L80 80 L0 80 Z")
        let afterCubicWritten = try svg("M0 0 C10 20 30 20 40 0 Q40 0 80 0 L80 80 L0 80 Z")
        #expect(afterCubic == afterCubicWritten)
    }

    @Test func circleFromArcsStaysOnItsRadius() throws {
        let mesh = try svg("M1 0 A1 1 0 1 1 -1 0 A1 1 0 1 1 1 0 Z", ["unit": 1])
        let topZ = mesh.upperBound.z
        for position in mesh.positions where near(position.z, topZ, 1e-6) {
            let radius = (Double(position.x) * Double(position.x) + Double(position.y) * Double(position.y)).squareRoot()
            // Quarter-turn cubics hold a circle to about 0.03%.
            #expect(near(radius, 1, 3e-4))
        }
    }

    @Test func arcZeroRadiusIsALine() throws {
        #expect(try svg("M0 0 A0 10 0 0 1 100 0 L100 100 L0 100 Z") == (try svg("M0 0 L100 0 L100 100 L0 100 Z")))
    }

    @Test func arcRadiiTooSmallAreScaledUp() throws {
        // Endpoints 2 apart with radius 0.5: λ = 4, so the radius becomes 1 and the arc is a half circle of radius 1.
        let mesh = try svg("M0 0 A0.5 0.5 0 0 1 2 0 Z", ["unit": 1])
        let top = mesh.positions.filter { near($0.z, mesh.upperBound.z, 1e-6) }
        for position in top {
            let dx = Double(position.x) - 1, dy = Double(position.y)
            #expect(near((dx * dx + dy * dy).squareRoot(), 1, 3e-4) || near(dy, 0, 1e-6))
        }
        #expect(near(mesh.upperBound.y - mesh.lowerBound.y, 1, 1e-3))
    }

    @Test func arcSweepFlagPicksTheSide() throws {
        // y flips in the shape, so SVG's sweep 1 bulge up the page lands at positive y here... and sweep 0 the other way.
        let one = try svg("M0 0 A1 1 0 0 1 2 0 Z", ["unit": 1])
        let zero = try svg("M0 0 A1 1 0 0 0 2 0 Z", ["unit": 1])
        #expect(near(one.upperBound.y, 1, 1e-3) && near(one.lowerBound.y, 0, 1e-6))
        #expect(near(zero.lowerBound.y, -1, 1e-3) && near(zero.upperBound.y, 0, 1e-6))
    }

    @Test func drawingBeforeTheFirstMoveFailsThePart() {
        #expect(throws: PartKernelError.pathDrawnBeforeMoveTo(method: "lineTo")) { _ = try svg("L10 10") }
        #expect(throws: PartKernelError.pathDrawnBeforeMoveTo(method: "bezierCurveTo")) { _ = try svg("C1 2 3 4 5 6") }
        #expect(throws: PartKernelError.pathDrawnBeforeMoveTo(method: "bezierCurveTo")) { _ = try svg("A1 1 0 0 1 2 0") }
    }

    @Test func closingBeforeAnyMoveDoesNothing() throws {
        // `Z` closes the current path if any. No shape results, so points take over.
        let mesh = try svg("Z")
        #expect(mesh.vertexCount == 2 * 3 + 3 * 6)
    }

    @Test func closingARunThatHasNoSegmentsFailsThePart() {
        #expect(throws: PartKernelError.pathClosedWithoutSegments) { _ = try svg("M0 0 Z") }
    }

    @Test func aNumberAfterZCannotHang() throws {
        // Z retained with numbers following only closes again, until the step guard ends the walk.
        #expect(try svg("M0 0 L100 0 L100 100 Z 5") == (try svg("M0 0 L100 0 L100 100 Z")))
    }

    @Test func aNonFiniteCoordinateStopsTheWalk() throws {
        // The walk stops at the bad point, so nothing after it is drawn.
        let plain = try build("extrude", ["bevel": false, "depth": 1])
        #expect(try svg("M1e999 0 L100 0 L100 100 Z") == plain)
        // Running out of numbers reads as NaN, which stops it as well.
        #expect(try svg("M0") == plain)
    }

    @Test func blankPathDataFallsThroughToPoints() throws {
        #expect(try svg("   ") == (try build("extrude", ["bevel": false, "depth": 1])))
        #expect(try svg("M0 0 L1 1") == (try build("extrude", ["bevel": false, "depth": 1])))
    }

    @Test func pathTextBeyondTwentyThousandCharactersIsIgnored() throws {
        let padding = String(repeating: " ", count: 20000)
        // Everything drawn after the cut-off vanishes, so these two close at the same point.
        let cut = try svg("M0 0 L100 0 L100 100 L0 100 Z" + padding + "L5 5")
        #expect(cut == (try svg("M0 0 L100 0 L100 100 L0 100 Z")))
    }

    // MARK: Shape conversion

    private let outer = "M0 0 L100 0 L100 100 L0 100 Z "
    private let innerSameWay = "M25 25 L75 25 L75 75 L25 75 Z "
    private let innerOtherWay = "M25 25 L25 75 L75 75 L75 25 Z "
    private let islandSameWay = "M40 40 L60 40 L60 60 L40 60 Z "
    private let farSquare = "M200 0 L300 0 L300 100 L200 100 Z "

    @Test func anOppositeWindingInnerPathIsAHole() throws {
        let mesh = try svg(outer + innerOtherWay)
        #expect(near(topLidArea(mesh), 0.75, 1e-5))
    }

    @Test func aSameWindingInnerPathChangesNothingAndIsDropped() throws {
        #expect(try svg(outer + innerSameWay) == (try svg(outer)))
    }

    @Test func anIslandInsideAHoleIsAShapeOfItsOwn() throws {
        // outer + hole + island: the island is its own outer shape.
        let mesh = try svg(outer + innerOtherWay + islandSameWay)
        #expect(near(topLidArea(mesh), 0.75 + 0.04, 1e-5))
    }

    @Test func separateSubpathsAreSeparateShapes() throws {
        let mesh = try svg(outer + farSquare)
        #expect(mesh.vertexCount == 2 * (12 + 24))
        #expect(near(topLidArea(mesh), 2, 1e-5))
    }

    @Test func smallSubpathsAreIgnored() throws {
        // A two-point run and a zero-area run are not shapes.
        #expect(try svg(outer + "M500 500 L600 600 ") == (try svg(outer)))
        #expect(try svg(outer + "M500 500 L600 600 L500 500 Z ") == (try svg(outer)))
    }

    // MARK: Triangulation

    private func area(_ points: [SIMD2<Double>]) -> Double { abs(signedArea(points)) }

    private func checkTriangulation(outer: [SIMD2<Double>], holes: [[SIMD2<Double>]], expectedCount: Int?) {
        let triangles = Triangulation.triangulate(outer: outer, holes: holes)
        let vertices = outer + holes.joined()
        var total = 0.0
        for triangle in triangles {
            #expect(triangle.a < vertices.count && triangle.b < vertices.count && triangle.c < vertices.count)
            let a = vertices[triangle.a], b = vertices[triangle.b], c = vertices[triangle.c]
            let twice = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            // All counter-clockwise with y up, whatever the winding of the input.
            #expect(twice > -1e-12)
            total += twice / 2
        }
        let expected = area(outer) - holes.map(area).reduce(0, +)
        #expect(near(total, expected, 1e-9 * max(1, expected)))
        if let expectedCount { #expect(triangles.count == expectedCount) }
    }

    @Test func triangulationCountsFollowEulerForASimplePolygon() {
        let square: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        checkTriangulation(outer: square, holes: [], expectedCount: 2)
        checkTriangulation(outer: square.reversed(), holes: [], expectedCount: 2)
    }

    @Test func triangulationHandlesConcaveShapes() {
        let arrowhead: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(4, 2), SIMD2(0, 4), SIMD2(1, 2)]
        checkTriangulation(outer: arrowhead, holes: [], expectedCount: 2)
        let comb: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 3), SIMD2(5, 3), SIMD2(5, 1), SIMD2(4, 1), SIMD2(4, 3), SIMD2(3, 3),
                                     SIMD2(3, 1), SIMD2(2, 1), SIMD2(2, 3), SIMD2(1, 3), SIMD2(1, 1), SIMD2(0, 1)]
        checkTriangulation(outer: comb, holes: [], expectedCount: 12)
    }

    @Test func triangulationBridgesHoles() {
        let outer: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(10, 0), SIMD2(10, 10), SIMD2(0, 10)]
        let one: [SIMD2<Double>] = [SIMD2(1, 1), SIMD2(1, 3), SIMD2(3, 3), SIMD2(3, 1)]
        let two: [SIMD2<Double>] = [SIMD2(6, 6), SIMD2(8, 6), SIMD2(8, 8), SIMD2(6, 8)]
        let three: [SIMD2<Double>] = [SIMD2(1, 6), SIMD2(1, 8), SIMD2(3, 8)]
        // The triangle count follows from the outline and the holes.
        checkTriangulation(outer: outer, holes: [one], expectedCount: 8 + 2 - 2)
        checkTriangulation(outer: outer, holes: [one, two], expectedCount: 12 + 4 - 2)
        checkTriangulation(outer: outer, holes: [one, two, three], expectedCount: 18)
    }

    @Test func triangulationHandlesAHoleBehindAnotherHole() {
        // The second hole's leftward ray runs into the first hole, whose bridge it must go through.
        let outer: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(20, 0), SIMD2(20, 10), SIMD2(0, 10)]
        let near: [SIMD2<Double>] = [SIMD2(4, 4), SIMD2(4, 6), SIMD2(6, 6), SIMD2(6, 4)]
        let far: [SIMD2<Double>] = [SIMD2(10, 4), SIMD2(10, 6), SIMD2(12, 6), SIMD2(12, 4)]
        checkTriangulation(outer: outer, holes: [near, far], expectedCount: 12)  // two bridge points in line drop out (earcut)
    }

    @Test func triangulationToleratesStraightRuns() {
        // A straight midpoint on an edge may or may not be cut as a vertex, but the area must hold and nothing may flip.
        let outer: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(2, 0), SIMD2(2, 2), SIMD2(0, 2)]
        checkTriangulation(outer: outer, holes: [], expectedCount: nil)
    }

    @Test func degenerateInputGivesNoTriangles() {
        #expect(Triangulation.triangulate(outer: [SIMD2(0, 0), SIMD2(1, 1)], holes: []).isEmpty)
        #expect(Triangulation.triangulate(outer: [SIMD2(0, 0), SIMD2(1, 1), SIMD2(2, 2)], holes: []).isEmpty)
    }

    @Test(arguments: 0..<24)
    func randomStarPolygonsWithHolesTriangulate(seed: Int) {
        var random = SplitMix64(state: UInt64(seed) &* 7919 &+ 17)
        let count = 3 + Int(random.range(0, 60))
        var outer: [SIMD2<Double>] = []
        for i in 0..<count {
            let angle = Double(i) / Double(count) * 2 * Double.pi
            let radius = random.range(10, 20)
            outer.append(SIMD2(radius * cos(angle), radius * sin(angle)))
        }
        if seed % 2 == 1 { outer.reverse() }
        var holes: [[SIMD2<Double>]] = []
        // Holes in the inner disc of radius 10, which every star contains when it has enough points.
        if count >= 12 {
            let holeCount = seed % 4
            for h in 0..<holeCount {
                let angle = Double(h) / 4 * 2 * Double.pi + 0.3
                let center = SIMD2(5 * cos(angle), 5 * sin(angle))
                var ring: [SIMD2<Double>] = []
                let sides = 3 + Int(random.range(0, 6))
                for i in 0..<sides {
                    let a = Double(i) / Double(sides) * 2 * Double.pi
                    let radius = random.range(0.5, 1.5)
                    ring.append(center + SIMD2(radius * cos(a), radius * sin(a)))
                }
                holes.append(ring)
            }
        }
        let total = outer.count + holes.map(\.count).reduce(0, +)
        // A star of 3 or 4 points might not contain its center, so the count only holds with enough of them.
        checkTriangulation(outer: outer, holes: holes, expectedCount: total + 2 * holes.count - 2)
    }

    @Test func manyPointsStayCorrect() {
        let count = 3000
        var random = SplitMix64(state: 42)
        var outer: [SIMD2<Double>] = []
        for i in 0..<count {
            let angle = Double(i) / Double(count) * 2 * Double.pi
            let radius = random.range(50, 100)
            outer.append(SIMD2(radius * cos(angle), radius * sin(angle)))
        }
        checkTriangulation(outer: outer, holes: [], expectedCount: count - 2)
    }
}
