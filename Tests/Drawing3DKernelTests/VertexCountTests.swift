import Testing
@testable import Drawing3DKernel

/// Every row, plus what the formulas beside it give.
@Suite struct VertexCountTests {
    @Test func boxAndBevelledBox() throws {
        #expect(try build("box").vertexCount == 24)
        #expect(try build("box", ["r": 0.1]).vertexCount == 1764)
        #expect(try build("box", ["bevel": 0.1]).vertexCount == 1764)
    }

    @Test func bevelledBoxIsNonIndexed() throws {
        let mesh = try build("box", ["r": 0.1])
        #expect(mesh.indices == Array(0..<UInt32(1764)))
    }

    @Test func cylinder() throws {
        #expect(try build("cyl").vertexCount == 292)
        #expect(try build("cylinder").vertexCount == 292)
        #expect(try build("cyl", ["bevel": 0.05]).vertexCount == 780)
    }

    @Test func cone() throws {
        #expect(try build("cone").vertexCount == 195)
        #expect(try build("cone", ["bevel": 0.05]).vertexCount == 455)
    }

    @Test func tube() throws {
        #expect(try build("tube").vertexCount == 325)
        #expect(try build("tube", ["bevel": 0.05]).vertexCount == 1430)
    }

    @Test func sphere() throws {
        #expect(try build("sphere", ["seg": 48]).vertexCount == 1617)
    }

    @Test func torus() throws {
        #expect(try build("torus").vertexCount == 1825)
    }

    @Test func capsule() throws {
        #expect(try build("capsule").vertexCount == 450)
    }

    @Test func spring() throws {
        #expect(try build("spring", ["coils": 8]).vertexCount == 3531)
        #expect(try build("spring", ["coils": 60]).vertexCount == 26411)
    }

    @Test func pipeAtItsLargest() throws {
        let points = (0..<200).map { i -> RecipeValue in .array([.number(Double(i)), .number(Double(i % 7)), .number(Double(i % 3))]) }
        let mesh = try build("pipe", ["points": .array(points), "seg": 32])
        #expect(mesh.vertexCount == 79233)
    }

    @Test func thickPipeExceedsTheLimit() throws {
        let points = (0..<200).map { i -> RecipeValue in .array([.number(Double(i)), .number(Double(i % 7)), .number(Double(i % 3))]) }
        var failure: PartKernelError?
        do {
            _ = try build("pipe", ["points": .array(points), "seg": 32, "thick": 0.01])
        } catch let error as PartKernelError {
            failure = error
        }
        guard case .tooDetailed(let vertices)? = failure else {
            Issue.record("expected the vertex limit to throw, got \(String(describing: failure))")
            return
        }
        // 2 × 79233 plus a 6-vertex rim quad on each of the 64 edges of the two open ends.
        #expect(vertices == 79233 * 2 + 64 * 6)
        #expect(vertices > PartKernel.maximumVertices)
        #expect(failure?.description == "part too detailed (\(vertices) vertices)")
    }

    @Test func lumpyBlobMergesToTheFormula() throws {
        // 10(d+1)²+2 vertices.
        #expect(try build("blob").vertexCount == 362)
        #expect(try build("blob", ["detail": 2]).vertexCount == 10 * 9 + 2)
        #expect(try build("blob", ["detail": 8]).vertexCount == 10 * 81 + 2)
    }

    @Test func surfaceAtItsLargest() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.surface(figure: figure, options: ["segments": 1000, "rows": 1000], sink: &sink) { u, v in
            [.number(u), .number(v), 0]
        }
        let mark = try #require(sink.partMarks.first)
        let mesh = try PartKernel.build(kind: mark.kind, recipeJSON: mark.recipe)
        #expect(mesh.vertexCount == 13041)
        #expect(mesh.triangleCount == 160 * 80 * 2)
    }

    @Test func gearFollowsItsOutlineAndLayers() throws {
        // 64 outline points: 2×62 lid triangles and 64 quads through 5 layers of walls.
        #expect(try build("gear").vertexCount == 2 * 62 * 3 + 64 * 5 * 6)
        // The axle hole adds 8 points and one hole: 72 lid triangles a side.
        #expect(try build("gear", ["hole": 0.2]).vertexCount == 2 * 72 * 3 + 72 * 5 * 6)
    }

    @Test func extrudeLayersFollowItsBevel() throws {
        let square: RecipeValue = [[0, 0], [1, 0], [1, 1], [0, 1]]
        // Default bevel: 2 segments, so 5 wall layers.
        #expect(try build("extrude", ["shape": square]).vertexCount == 2 * 2 * 3 + 4 * 5 * 6)
        // Numeric bevel: 3 segments, so 7 wall layers.
        #expect(try build("extrude", ["shape": square, "bevel": 0.05]).vertexCount == 2 * 2 * 3 + 4 * 7 * 6)
        #expect(try build("extrude", ["shape": square, "bevel": false]).vertexCount == 2 * 2 * 3 + 4 * 6)
    }

    @Test func polyhedraAreNonIndexedAtThreeTimesFacesTimesDetailSquared() throws {
        #expect(try build("poly", ["faces": 4]).vertexCount == 3 * 4)
        #expect(try build("poly", ["faces": 8]).vertexCount == 3 * 8)
        #expect(try build("poly", ["faces": 12]).vertexCount == 3 * 36)
        #expect(try build("poly", ["faces": 20]).vertexCount == 3 * 20)
        #expect(try build("poly", ["faces": 20, "detail": 2]).vertexCount == 3 * 20 * 9)
        #expect(try build("poly", ["faces": 8, "detail": 3]).vertexCount == 3 * 8 * 16)
    }

    @Test func aHexahedronIsABoxAndIgnoresDetail() throws {
        let mesh = try build("poly", ["faces": 6, "detail": 3, "r": 1])
        #expect(mesh.vertexCount == 24)
        #expect(near(mesh.upperBound.x, 1.15 / 2))
    }

    @Test func anyOtherFaceCountIsAnIcosahedron() throws {
        #expect(try build("poly", ["faces": 7]).vertexCount == 60)
    }

    @Test func arrowOfUnitLength() throws {
        // Shaft: segments = round(1/.04·2) = 50, so 51 rings of 13. Cone: 2 rows of 25 and a cap of 24 + 25.
        // Start sphere: 13 × 9.
        let mesh = try build("arrow", ["points": [[0, 0, 0], [1, 0, 0]]])
        #expect(mesh.vertexCount == 51 * 13 + (25 * 2 + 24 + 25) + 13 * 9)
    }

    @Test func clampedParameters() throws {
        #expect(try build("cyl", ["seg": 1]).vertexCount == (3 + 1) * 2 + 2 * (3 + 3 + 1))
        #expect(try build("cyl", ["seg": 500]).vertexCount == (128 + 1) * 2 + 2 * (128 + 128 + 1))
        #expect(try build("lathe", ["seg": 1]).vertexCount == 9 * 4)
        #expect(try build("sphere", ["seg": 1]).vertexCount == 9 * 7)
        #expect(try build("sphere", ["seg": 500]).vertexCount == 129 * 97)
        #expect(try build("spring", ["coils": 0.1]).vertexCount == 17 * 11)
        #expect(try build("pipe", ["seg": 100]).vertexCount == 49 * 33)
        #expect(try build("gear", ["teeth": 2]).vertexCount == (try build("gear", ["teeth": 6])).vertexCount)
        #expect(try build("gear", ["teeth": 900]).vertexCount == (try build("gear", ["teeth": 200])).vertexCount)
    }

    @Test func kindsListMatchesTheProtocol() {
        #expect(PartKernel.kinds == ["box", "cyl", "cone", "tube", "arrow", "lathe", "sphere", "torus", "capsule", "pipe", "spring",
                                     "gear", "extrude", "blob", "poly", "surface", "cylinder"])
    }

    @Test func unknownKindThrowsItsMessage() {
        #expect(throws: PartKernelError.unknownKind("group")) { _ = try PartKernel.build(kind: "group", recipeJSON: "{}") }
        #expect(PartKernelError.unknownKind("foo").description == "unknown 3D part \"foo\"")
    }

    @Test func limitsAreTheContractNumbers() {
        #expect(PartKernel.maximumVertices == 120000)
        #expect(PartKernel.maximumFramingSamples == 600)
    }

    @Test func framingSamplesKeepEveryPositionUpToTheLimit() throws {
        let mesh = try build("cone")
        #expect(mesh.samples == mesh.positions)
    }

    @Test func framingSamplesPickExtremesFirstBeyondTheLimit() throws {
        let mesh = try build("sphere")
        #expect(mesh.samples.count <= 600)
        #expect(mesh.samples.count > 590)
        let lower = mesh.lowerBound, upper = mesh.upperBound
        for axis in 0..<3 {
            #expect(mesh.samples.contains { Double($0[axis]) == lower[axis] })
            #expect(mesh.samples.contains { Double($0[axis]) == upper[axis] })
        }
        // First found wins a tie: y's lowest is the first vertex of the last row, y's highest the first of the top row.
        #expect(mesh.samples[2] == mesh.positions[mesh.positions.firstIndex { Double($0.y) == lower.y }!])
        #expect(mesh.samples[3] == mesh.positions[0])
    }

    @Test func framingSamplesAreSpacedByStride() {
        // A line of 1000 vertices along x: the extremes on x are 0 and 999; y and z tie at vertex 0.
        let positions = (0..<1000).map { SIMD3<Float>(Float($0), 0, 0) }
        let samples = PartKernel.framingSamples(positions)
        // Picks: 0, 999, then stride 1000/598 floored, skipping repeats.
        let stride = 1000.0 / 598.0
        var expected = [0, 999]
        var k = 0
        while expected.count < 600 && Double(k) * stride < 1000 {
            let index = Int((Double(k) * stride).rounded(.down))
            if !expected.contains(index) { expected.append(index) }
            k += 1
        }
        #expect(samples.map { Int($0.x) } == expected)
    }

    @Test func flatArraysMatchTheProtocol() throws {
        let mesh = try build("cone")
        #expect(mesh.flatPositions.count == 195 * 3)
        #expect(mesh.flatNormals.count == 195 * 3)
        #expect(mesh.flatUVs?.count == 195 * 2)
        #expect(mesh.flatSamples.count == 195 * 3)
        #expect(mesh.flatPositions[1] == mesh.positions[0].y)
    }

    @Test func uvsAreAbsentOnlyWhereTheShapeHasNone() throws {
        #expect(try build("blob").uvs == nil)
        #expect(try build("blob", ["balls": [[0, 0, 0, 1]]]).uvs == nil)
        #expect(try build("box").uvs != nil)
        #expect(try build("arrow").uvs != nil)
        #expect(try build("extrude").uvs != nil)
        // `thick` merges pieces, and merging always carries uvs.
        #expect(try build("blob", ["thick": 0.01]).uvs != nil)
    }
}
