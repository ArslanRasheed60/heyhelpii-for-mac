import Foundation
import Testing
@testable import Drawing3DKernel

@Suite struct PlacementPipelineTests {
    private func place(_ kind: String, _ params: [String: RecipeValue]) throws -> (marks: [PartMark], sink: FigureMarkLog, handle: PartHandle) {
        var (run, sink, figure) = try figureRun()
        let handle = try run.part(figure: figure, kind: kind, params: params, sink: &sink)
        return (sink.partMarks, sink, handle)
    }

    private func recipe(_ mark: PartMark) throws -> RecipeValue { try RecipeValue(parsingJSON: mark.recipe) }

    // MARK: Ids

    @Test func idsArePerRun() throws {
        var run = FigureRun(canvasWidth: 1280, canvasHeight: 800)
        var sink = FigureMarkLog()
        let first = try #require(try run.figure(x: 0, y: 0, width: 100, height: 100, sink: &sink))
        let second = try #require(try run.figure(x: 200, y: 0, width: 100, height: 100, sink: &sink))
        #expect(first.id == "st1")
        #expect(second.id == "st2")
        #expect(try run.part(figure: "st1", kind: "box", params: [:], sink: &sink).id == "st1p1")
        #expect(try run.part(figure: "st2", kind: "box", params: [:], sink: &sink).id == "st2p1")
        #expect(try run.part(figure: "st1", kind: "box", params: [:], sink: &sink).id == "st1p2")
        #expect(try run.label(figure: "st2", point: .point([0, 0, 0]), text: "x", sink: &sink)?.id == "st2l1")
        // A tick's number is global across the run's figures.
        #expect(try run.tick(figure: "st1", sink: &sink) == "st1t1")
        #expect(try run.tick(figure: "st2", sink: &sink) == "st2t2")
    }

    @Test func cylinderMethodGoesOutAsKindCyl() throws {
        #expect(try place("cylinder", [:]).marks[0].kind == "cyl")
    }

    // MARK: 1. Name

    @Test func explicitNameIsTrimmedAndCut() throws {
        let long = String(repeating: "n", count: 50)
        #expect(try place("box", ["name": .string("  " + long + " ")]).marks[0].name == String(repeating: "n", count: 40))
    }

    @Test func pendingNameHoldsOnlyUntilTheNextMark() throws {
        var (run, sink, figure) = try figureRun()
        run.pendName("piston", sink: &sink)
        let named = try run.part(figure: figure, kind: "cyl", params: [:], sink: &sink)
        #expect(named.name == "piston")
        // Consumed: the next part has no name.
        #expect(try run.part(figure: figure, kind: "cyl", params: [:], sink: &sink).name == nil)
        // A mark pushed in between makes it stale.
        run.pendName("stale", sink: &sink)
        try run.view(figure: figure, options: [:], sink: &sink)
        #expect(try run.part(figure: figure, kind: "cyl", params: [:], sink: &sink).name == nil)
    }

    @Test func explicitNameWinsOverPending() throws {
        var (run, sink, figure) = try figureRun()
        run.pendName("auto", sink: &sink)
        #expect(try run.part(figure: figure, kind: "cyl", params: ["name": "own"], sink: &sink).name == "own")
        run.pendName("auto", sink: &sink)
        #expect(try run.part(figure: figure, kind: "cyl", params: ["name": "   "], sink: &sink).name == "auto")
    }

    @Test func arrowIsNotAmongTheAutoNamedMethods() {
        #expect(!FigureRun.autoNamedMethods.contains("arrow"))
        #expect(FigureRun.autoNamedMethods.contains("surface"))
        #expect(FigureRun.autoNamedMethods.contains("group"))
    }

    // MARK: 2. Pose inputs

    @Test func poseInputsPreferAtAndRot() throws {
        let mark = try place("box", ["at": [1, 2, 3], "pos": [9, 9, 9], "rot": [10, 20, 30], "rotate": [9, 9, 9]]).marks[0]
        #expect(mark.pos == SIMD3(1, 2, 3))
        #expect(mark.rotate3 == SIMD3(10, 20, 30))
    }

    @Test func poseInputsFallBack() throws {
        let mark = try place("box", ["at": [1, 2], "pos": [4, 5, 6], "rot": "x", "rotate": [7, 8, 9]]).marks[0]
        #expect(mark.pos == SIMD3(4, 5, 6))
        #expect(mark.rotate3 == SIMD3(7, 8, 9))
        let empty = try place("box", [:]).marks[0]
        #expect(empty.pos == .zero)
        #expect(empty.rotate3 == .zero)
        #expect(empty.scale3 == 1)
    }

    @Test func scaleIsANumberOrAStretch() throws {
        let numeric = try place("box", ["scale": 2]).marks[0]
        #expect(numeric.scale3 == 2)
        #expect(try recipe(numeric)["stretch"] == nil)
        let vector = try place("box", ["scale": [1, 2, 3]]).marks[0]
        #expect(vector.scale3 == 1)
        #expect(try recipe(vector)["stretch"] == [1, 2, 3])
    }

    // MARK: 3-4. Material, shape, recipe

    @Test func placeAndMaterialKeysStayOutOfTheRecipe() throws {
        let mark = try place("cyl", ["r": 1, "at": [0, 0, 0], "rot": [0, 0, 0], "mat": "steel", "color": "red", "opacity": 0.5,
                                     "name": "n", "parent": ["id": "st1p9"], "copies": ["count": 1], "around": ["count": 1],
                                     "cut": false, "mirror": []]).marks[0]
        #expect(try recipe(mark) == ["r": 1])
        #expect(mark.params == ["r": 1])
        #expect(mark.material["color"] == "#A8352D")
        #expect(mark.material["opacity"] == 0.5)
        #expect(mark.material["mat"] == "steel")
    }

    @Test func unknownKeysPassIntoTheRecipe() throws {
        #expect(try recipe(place("cyl", ["wobble": 3]).marks[0]) == ["wobble": 3])
    }

    @Test func recipeIsCanonicalWithFourDecimals() throws {
        #expect(try place("cyl", ["top": 0.123456, "h": 2]).marks[0].recipe == #"{"h":2,"top":0.1235}"#)
        #expect(try place("cyl", ["seg": .number(.nan)]).marks[0].recipe == "{}")
    }

    // MARK: 5. from/to

    @Test func fromToStandsBetweenTwoPoints() throws {
        let mark = try place("cyl", ["from": [0, 0, 0], "to": [0, 0, 4], "r": 0.1]).marks[0]
        #expect(mark.pos == SIMD3(0, 0, 2))
        let fields = try recipe(mark)
        #expect(fields["h"] == 4)
        #expect(fields["axis"] == [0, 0, 1])
        #expect(fields["from"] == nil)
        // Stored for the card text regardless.
        #expect(mark.params["from"] == [0, 0, 0])
        #expect(mark.params["to"] == [0, 0, 4])
    }

    @Test func fromToAppliesToItsKindsOnly() throws {
        #expect(try recipe(place("capsule", ["from": [0, 0, 0], "to": [2, 0, 0]]).marks[0])["h"] == 2)
        #expect(try recipe(place("cone", ["from": [0, 0, 0], "to": [2, 0, 0]]).marks[0])["h"] == 2)
        #expect(try recipe(place("tube", ["from": [0, 0, 0], "to": [2, 0, 0]]).marks[0])["h"] == 2)
        #expect(try recipe(place("sphere", ["from": [0, 0, 0], "to": [2, 0, 0]]).marks[0])["h"] == nil)
    }

    @Test func coincidentFromToLeavesThePlacementAlone() throws {
        let mark = try place("cyl", ["from": [1, 1, 1], "to": [1, 1, 1]]).marks[0]
        #expect(mark.pos == .zero)
        #expect(try recipe(mark)["axis"] == nil)
        #expect(mark.params["from"] == [1, 1, 1])
    }

    // MARK: 6. Double-turn correction

    @Test func aRoundPartTurnedTwiceTakesTheRotAsItsAxis() throws {
        let placed = try place("cyl", ["axis": "x", "rot": [0, 0, -90], "name": "casing"])
        let mark = placed.marks[0]
        // The rot lays y along +x, which is the axis's own line.
        #expect(try recipe(mark)["axis"] == [1, 0, 0])
        #expect(mark.params["axis"] == [1, 0, 0])
        #expect(mark.rotate3 == .zero)
        #expect(placed.sink.warnings == ["casing: axis and rot both apply the same turn; drew it turned once"])
    }

    @Test func theKindNamesTheWarningWhenThereIsNoName() throws {
        #expect(try place("cyl", ["axis": "x", "rot": [0, 0, -90]]).sink.warnings == ["cyl: axis and rot both apply the same turn; drew it turned once"])
    }

    @Test func aRotAgainstTheAxisLineStaysAsItIs() throws {
        let mark = try place("cyl", ["axis": "x", "rot": [90, 0, 0]]).marks[0]
        // That rot lays y along +z, not along x.
        #expect(mark.rotate3 == SIMD3(90, 0, 0))
        #expect(try recipe(mark)["axis"] == "x")
    }

    @Test func anAxisAlongTheNaturalDirectionIsNotCorrected() throws {
        // |unit·natural| is not below 0.999.
        let mark = try place("cyl", ["axis": "y", "rot": [0, 0, 180]]).marks[0]
        #expect(mark.rotate3 == SIMD3(0, 0, 180))
    }

    @Test func gearAndExtrudeStandAlongZ() throws {
        // A rot about y turning z to +x, with axis x: the rot alone already points it.
        let gear = try place("gear", ["axis": "x", "rot": [0, 90, 0]]).marks[0]
        #expect(gear.rotate3 == .zero)
        #expect(try recipe(gear)["axis"] == [1, 0, 0])
        // An extrusion drops the axis and keeps the rot, which also sets which way the shape faces.
        let extrude = try place("extrude", ["axis": "x", "rot": [0, 90, 0]]).marks[0]
        #expect(extrude.rotate3 == SIMD3(0, 90, 0))
        #expect(try recipe(extrude)["axis"] == nil)
        #expect(extrude.params["axis"] == nil)
    }

    @Test func fromToKeepsItsTwoPointsAndZeroesTheRot() throws {
        let mark = try place("cyl", ["from": [0, 0, 0], "to": [2, 0, 0], "rot": [0, 0, -90]]).marks[0]
        #expect(mark.rotate3 == .zero)
        #expect(try recipe(mark)["axis"] == [1, 0, 0])
        #expect(mark.pos == SIMD3(1, 0, 0))
    }

    @Test func aPartThatIsNotRoundIsNotCorrected() throws {
        let mark = try place("box", ["axis": "x", "rot": [0, 0, -90]]).marks[0]
        #expect(mark.rotate3 == SIMD3(0, 0, -90))
    }

    // MARK: 7. Right-angle stretch remap

    @Test func aRightAngleRotStretchesAlongTheFiguresAxes() throws {
        // The engine's own case: a fuselage laid along z with rot [90,0,0], flattened by scale [1,.7,1].
        // Local y becomes figure z, local z becomes figure −y, so local z takes the figure's y factor.
        let mark = try place("cyl", ["rot": [90, 0, 0], "scale": [1, 0.7, 1]]).marks[0]
        #expect(try recipe(mark)["stretch"] == [1, 1, 0.7])
    }

    @Test func anotherRightAngleCase() throws {
        // rot [0,0,90]: local x lies along figure y, local y along figure −x.
        #expect(try recipe(place("box", ["rot": [0, 0, 90], "scale": [2, 3, 4]]).marks[0])["stretch"] == [3, 2, 4])
    }

    @Test func anyOtherRotKeepsStretchInPartAxes() throws {
        #expect(try recipe(place("box", ["rot": [45, 0, 0], "scale": [2, 3, 4]]).marks[0])["stretch"] == [2, 3, 4])
        #expect(try recipe(place("box", ["scale": [2, 3, 4]]).marks[0])["stretch"] == [2, 3, 4])
    }

    // MARK: 8. Auto-centring

    @Test func arrowsAndPipesStandAtTheirMiddle() throws {
        let mark = try place("arrow", ["points": [[0, 0, 0], [2, 0, 0], [4, 3, 0]]]).marks[0]
        #expect(mark.pos == SIMD3(2, 1, 0))
        #expect(try recipe(mark)["points"] == [[-2, -1, 0], [0, -1, 0], [2, 2, 0]])
        #expect(try place("pipe", ["points": [[0, 0, 0], [0, 2, 0]]]).marks[0].pos == SIMD3(0, 1, 0))
    }

    @Test func middleIsRoundedToThreeDecimals() throws {
        let mark = try place("pipe", ["points": [[0, 0, 0], [1, 0, 0], [1, 0, 0]]]).marks[0]
        #expect(mark.pos == SIMD3(0.667, 0, 0))
        #expect(try recipe(mark)["points"] == [[-0.667, 0, 0], [0.333, 0, 0], [0.333, 0, 0]])
    }

    @Test func aGivenPlacementSuppressesCentring() throws {
        let mark = try place("arrow", ["at": [5, 5, 5], "points": [[0, 0, 0], [2, 0, 0]]]).marks[0]
        #expect(mark.pos == SIMD3(5, 5, 5))
        #expect(try recipe(mark)["points"] == [[0, 0, 0], [2, 0, 0]])
    }

    @Test func tooFewPointsAreNotCentred() throws {
        #expect(try place("arrow", ["points": [[3, 3, 3]]]).marks[0].pos == .zero)
    }

    // MARK: 9. Cut

    @Test func cutTrueCutsAlongZFacingTheViewer() throws {
        let mark = try place("box", ["cut": true]).marks[0]
        #expect(mark.material["cut"] == [0, 0, 1, 0])
        #expect(mark.material["cutFacing"] == true)
    }

    @Test func cutAStringIsAnAxis() throws {
        let mark = try place("box", ["cut": "-y"]).marks[0]
        #expect(mark.material["cut"] == [0, -1, 0, 0])
        #expect(mark.material["cutFacing"] == nil)
    }

    @Test func cutWIsAtTimesSideTimesLargestComponent() throws {
        #expect(try place("box", ["cut": ["axis": "x", "at": 0.5]]).marks[0].material["cut"] == [1, 0, 0, 0.5])
        // sum(n) < 0 flips the sign.
        #expect(try place("box", ["cut": ["axis": "-x", "at": 0.5]]).marks[0].material["cut"] == [-1, 0, 0, -0.5])
        // An object with no axis cuts along z, and `at` defaults to 0.
        #expect(try place("box", ["cut": ["at": 2]]).marks[0].material["cut"] == [0, 0, 1, 2])
        #expect(try place("box", ["cut": [:]]).marks[0].material["cut"] == [0, 0, 1, 0])
    }

    @Test func cutVectorAxisIsNormalizedAndRounded() throws {
        let mark = try place("box", ["cut": ["axis": [1, 1, 0], "at": 1]]).marks[0]
        #expect(mark.material["cut"] == [0.707, 0.707, 0, 0.707])
    }

    @Test func invalidCutsAreIgnored() throws {
        #expect(try place("box", ["cut": false]).marks[0].material["cut"] == nil)
        #expect(try place("box", ["cut": ""]).marks[0].material["cut"] == nil)
        #expect(try place("box", ["cut": "w"]).marks[0].material["cut"] == nil)
        #expect(try place("box", ["cut": 5]).marks[0].material["cut"] == nil)
        #expect(try place("box", ["cut": ["axis": [0, 0, 0]]]).marks[0].material["cut"] == nil)
    }

    @Test func aCutArrayIsAnObjectWithNoAxis() throws {
        // typeof [] is 'object', and it has no .axis, so z.
        #expect(try place("box", ["cut": [1, 0, 0]]).marks[0].material["cut"] == [0, 0, 1, 0])
    }

    // MARK: 10. Copies

    @Test func copiesStepAndTurnEachRoundedToThreeDecimals() throws {
        let marks = try place("box", ["at": [1, 0, 0], "rot": [0, 10, 0], "copies": ["count": 3, "step": [0.1111, 0, 0], "turn": [0, 5, 0]]]).marks
        #expect(marks.count == 3)
        #expect(marks[1].pos == SIMD3(1.111, 0, 0))
        #expect(marks[2].pos == SIMD3(1.222, 0, 0))
        #expect(marks[1].rotate3 == SIMD3(0, 15, 0))
        #expect(marks[2].rotate3 == SIMD3(0, 20, 0))
    }

    @Test func copiesCountClamps() throws {
        #expect(try place("box", ["copies": ["count": 500]]).marks.count == 200)
        #expect(try place("box", ["copies": ["count": 0]]).marks.count == 1)
        #expect(try place("box", ["copies": ["count": 2.5]]).marks.count == 3)
        #expect(try place("box", ["copies": [:]]).marks.count == 1)
    }

    @Test func copiesShareOneRecipeStringAndOneMaterial() throws {
        let placed = try place("box", ["w": 2, "color": "red", "copies": ["count": 3], "name": "bolt"])
        let marks = placed.marks
        #expect(marks[0].recipe == marks[2].recipe)
        #expect(marks[0].material == marks[2].material)
        #expect(marks[0].copyOf == nil)
        #expect(marks[1].copyOf == marks[0].id)
        #expect(marks[2].copyOf == marks[0].id)
        #expect(marks.map(\.name) == ["bolt", "bolt 2", "bolt 3"])
        // Each placement asks for its shape at once.
        #expect(placed.sink.shapeRequests.count == 3)
        #expect(placed.sink.shapeRequests[0].kind == "box")
        #expect(placed.sink.shapeRequests[0].recipeJSON == marks[0].recipe)
    }

    @Test func onlyTheFirstPlacementsHandleComesBack() throws {
        let placed = try place("box", ["copies": ["count": 3]])
        #expect(placed.handle.id == "st1p1")
    }

    // MARK: 11. Around

    @Test func aroundSpreadsAFullCircle() throws {
        let marks = try place("box", ["at": [1, 0, 0], "around": ["count": 4]]).marks
        #expect(marks.count == 4)
        // Quarter turns about y: +x goes to −z, then −x, then +z. Rounding clears the float noise.
        #expect(marks[1].pos == SIMD3(0, 0, -1))
        #expect(marks[2].pos == SIMD3(-1, 0, 0))
        #expect(marks[3].pos == SIMD3(0, 0, 1))
        #expect(marks[1].rotate3 == SIMD3(0, 90, 0))
    }

    @Test func aroundUsesItsAxisCenterAndArc() throws {
        let marks = try place("box", ["at": [2, 0, 0], "around": ["count": 3, "axis": "z", "center": [1, 0, 0], "arc": 180]]).marks
        // gap = arc/(count−1) when |arc| < 360: 90 degrees, about z through (1,0,0).
        #expect(marks[1].pos == SIMD3(1, 1, 0))
        #expect(marks[2].pos == SIMD3(0, 0, 0))
        #expect(marks[1].rotate3 == SIMD3(0, 0, 90))
    }

    @Test func aroundCountAndArcClamp() throws {
        #expect(try place("box", ["around": ["count": 999]]).marks.count == 240)
        // An arc beyond 360 clamps to it and spreads as a full circle: arc/count.
        let wide = try place("box", ["at": [1, 0, 0], "around": ["count": 2, "arc": 999]]).marks
        #expect(wide[1].pos == SIMD3(-1, 0, 0))
    }

    @Test func aroundLoopOrderIsAllOfOneStepThenTheNext() throws {
        let marks = try place("box", ["at": [1, 0, 0], "copies": ["count": 2, "step": [1, 0, 0]], "around": ["count": 3, "axis": "z", "arc": 180]]).marks
        #expect(marks.count == 6)
        // Row: (1,0,0), (2,0,0). i = 1 at 90 degrees for each, then i = 2 at 180 degrees for each.
        #expect(marks[2].pos == SIMD3(0, 1, 0))
        #expect(marks[3].pos == SIMD3(0, 2, 0))
        #expect(marks[4].pos == SIMD3(-1, 0, 0))
        #expect(marks[5].pos == SIMD3(-2, 0, 0))
    }

    @Test func aroundComposesWithTheBaseRotation() throws {
        // New rot = euler(q · quat(b.rot)), rounded.
        let marks = try place("box", ["at": [1, 0, 0], "rot": [30, 0, 0], "around": ["count": 2, "axis": "x", "arc": 40]]).marks
        #expect(near(marks[1].rotate3, SIMD3(70, 0, 0), 1e-3))
    }

    // MARK: 12. Mirror

    @Test func mirrorAddsTheReflectedPlacementWithItsOwnRecipe() throws {
        let placed = try place("box", ["at": [1, 2, 3], "rot": [10, 20, 30], "mirror": "x", "name": "wing"])
        let marks = placed.marks
        #expect(marks.count == 2)
        #expect(marks[1].pos == SIMD3(-1, 2, 3))
        // Each Euler angle times the other two axes' signs.
        #expect(marks[1].rotate3 == SIMD3(10, -20, -30))
        #expect(try recipe(marks[1])["mirror"] == [-1, 1, 1])
        #expect(try recipe(marks[0])["mirror"] == nil)
        #expect(marks[1].name == "wing mirror")
        #expect(marks[1].copyOf == marks[0].id)
        #expect(placed.sink.shapeRequests[1].recipeJSON == marks[1].recipe)
    }

    @Test func mirrorOnYAndZFlipTheRightAngles() throws {
        #expect(try place("box", ["rot": [10, 20, 30], "mirror": "y"]).marks[1].rotate3 == SIMD3(-10, 20, -30))
        #expect(try place("box", ["rot": [10, 20, 30], "mirror": "z"]).marks[1].rotate3 == SIMD3(-10, -20, 30))
    }

    @Test func mirrorOverSeveralAxesTakesEverySubset() throws {
        let marks = try place("box", ["at": [1, 2, 3], "mirror": ["x", "z"]]).marks
        #expect(marks.count == 4)
        #expect(marks[1].pos == SIMD3(-1, 2, 3))
        #expect(marks[2].pos == SIMD3(1, 2, -3))
        #expect(marks[3].pos == SIMD3(-1, 2, -3))
        #expect(try recipe(marks[3])["mirror"] == [-1, 1, -1])
    }

    @Test func mirrorAxesStripSignAndCaseAndDeduplicate() throws {
        #expect(try place("box", ["mirror": "-X"]).marks.count == 2)
        #expect(try place("box", ["mirror": ["x", " +x "]]).marks.count == 2)
        #expect(try place("box", ["mirror": "w"]).marks.count == 1)
        #expect(try place("box", ["mirror": ["w", 3]]).marks.count == 1)
    }

    @Test func mirrorAppliesToEveryPriorPlacement() throws {
        let marks = try place("box", ["at": [1, 0, 0], "copies": ["count": 2, "step": [1, 0, 0]], "mirror": "x"]).marks
        #expect(marks.map(\.pos.x) == [1, 2, -1, -2])
        #expect(marks.map(\.name) == [nil, nil, nil, nil])
    }

    @Test func groupsTakeNoCopiesAroundOrMirror() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.group(figure: figure, options: ["copies": ["count": 3], "around": ["count": 3], "mirror": "x"], sink: &sink)
        #expect(sink.partMarks.count == 1)
        #expect(sink.partMarks[0].kind == "group")
        // A group is not a shape, so nothing goes to the kernel.
        #expect(sink.shapeRequests.isEmpty)
    }

    // MARK: 13. Parent

    @Test func parentFromAHandleOrTheCurrentGroup() throws {
        var (run, sink, figure) = try figureRun()
        let group = try run.group(figure: figure, sink: &sink) { run, sink in
            let inside = try run.part(figure: "st1", kind: "box", params: [:], sink: &sink)
            #expect(sink.partMarks.last?.parent == "st1p1")
            #expect(inside.id == "st1p2")
            // An explicit parent wins inside a group.
            _ = try run.part(figure: "st1", kind: "box", params: ["parent": ["id": "st9p9"]], sink: &sink)
            #expect(sink.partMarks.last?.parent == "st9p9")
        }
        #expect(group.id == "st1p1")
        // Restored outside.
        _ = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        #expect(sink.partMarks.last?.parent == nil)
    }

    @Test func buildRunsItsBodyWithAParent() throws {
        var (run, sink, figure) = try figureRun()
        try run.build(figure: figure, parent: "st1p7", sink: &sink) { run, sink in
            _ = try run.part(figure: "st1", kind: "box", params: [:], sink: &sink)
        }
        #expect(sink.partMarks.last?.parent == "st1p7")
        _ = try run.part(figure: figure, kind: "box", params: [:], sink: &sink)
        #expect(sink.partMarks.last?.parent == nil)
    }

    // MARK: 14. Limits

    @Test func theMarkLimitStopsTheStatementPartWay() throws {
        var run = FigureRun(canvasWidth: 1280, canvasHeight: 800)
        var sink = FigureMarkLog(limit: 5)
        let standing = try #require(try run.figure(x: 0, y: 0, width: 100, height: 100, sink: &sink))
        // One stage mark, room for four placements of the ten asked.
        #expect(throws: FigureMarkLimitError(limit: 5)) {
            _ = try run.part(figure: standing.id, kind: "box", params: ["copies": ["count": 10]], sink: &sink)
        }
        #expect(sink.partMarks.count == 4)
        #expect(sink.shapeRequests.count == 4)
        #expect(FigureMarkLimitError(limit: 2000).description == "too many marks (the limit is 2000)")
    }

    @Test func defaultMarkLimitIs2000() {
        #expect(FigureMarkLog.markLimit == 2000)
    }

    @Test func warningsAreDeduplicatedAndCapped() {
        var sink = FigureMarkLog()
        for i in 0..<100 { sink.warn("w\(i % 60)") }
        #expect(sink.warnings.count == 40)
        #expect(Set(sink.warnings).count == 40)
    }

    @Test func aPartOnAnUnknownFigureIsAnError() throws {
        var run = FigureRun(canvasWidth: 100, canvasHeight: 100)
        var sink = FigureMarkLog()
        #expect(throws: FigureRunError.unknownFigure("st9")) {
            _ = try run.part(figure: "st9", kind: "box", params: [:], sink: &sink)
        }
    }

    // MARK: Rotations

    @Test func turn3AppliesZThenYThenX() {
        // Rx·Ry·Rz applied to x: z first takes x to y, y leaves y alone, x takes y to z.
        let turned = FigureRotation.turn3(SIMD3(90, 0, 90), SIMD3(1, 0, 0))
        #expect(near(turned, SIMD3(0, 0, 1), 1e-12))
    }

    @Test func eulerAndQuaternionAgreeWithTurn3() {
        let degrees = SIMD3<Double>(30, -50, 70)
        let q = FigureRotation.quaternion(euler: degrees)
        for v in [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 2, 3)] {
            #expect(near(FigureRotation.rotate(q, v), FigureRotation.turn3(degrees, v), 1e-12))
        }
        #expect(near(FigureRotation.euler(q), degrees, 1e-3))
    }

    @Test func gimbalPoleTakesTheSecondBranch() {
        let q = FigureRotation.quaternion(euler: SIMD3(0, 90, 40))
        let back = FigureRotation.euler(q)
        #expect(near(back.y, 90, 1e-3))
        #expect(back.z == 0)
    }

    @Test func axisAngleNormalizesItsAxis() {
        let q = FigureRotation.quaternion(axis: SIMD3(0, 0, 2), degrees: 90)
        #expect(near(FigureRotation.rotate(q, SIMD3(1, 0, 0)), SIMD3(0, 1, 0), 1e-12))
    }
}
