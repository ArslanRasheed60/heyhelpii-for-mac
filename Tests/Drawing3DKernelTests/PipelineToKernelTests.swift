import Foundation
import Testing
@testable import Drawing3DKernel

/// A placement and its built mesh together: where a part's vertices end up in the figure.
@Suite struct PipelineToKernelTests {
    private func placed(_ kind: String, _ params: [String: RecipeValue]) throws -> [(mark: PartMark, mesh: PartMesh)] {
        var (run, sink, figure) = try figureRun()
        _ = try run.part(figure: figure, kind: kind, params: params, sink: &sink)
        return try sink.partMarks.map { ($0, try PartKernel.build(kind: $0.kind, recipeJSON: $0.recipe)) }
    }

    /// A vertex in figure space: scale, then the Euler turn, then the placement.
    private func world(_ vertex: SIMD3<Float>, _ mark: PartMark) -> SIMD3<Double> {
        FigureRotation.turn3(mark.rotate3, double3(vertex) * mark.scale3) + mark.pos
    }

    @Test func fromToPutsTheCylindersEndsOnThePoints() throws {
        let from = SIMD3<Double>(1, 2, 3), to = SIMD3<Double>(4, 6, 3)
        let (mark, mesh) = try placed("cone", ["from": [1, 2, 3], "to": [4, 6, 3], "r": 0.1, "seg": 8])[0]
        // A cone's apex row is at +h/2 along its axis, so it lands on `to`. The bottom cap's center lands on `from`.
        #expect(near(world(mesh.positions[0], mark), to, 1e-5))
        let bottomCenter = mesh.positions[18]
        #expect(near(world(bottomCenter, mark), from, 1e-5))
    }

    @Test func aTwiceTurnedConePointsAlongItsAxisOnce() throws {
        let (mark, mesh) = try placed("cone", ["axis": "x", "rot": [0, 0, -90], "seg": 8, "h": 2])[0]
        #expect(mark.rotate3 == .zero)
        #expect(near(world(mesh.positions[0], mark), SIMD3(1, 0, 0), 1e-5))
    }

    @Test func rightAngleStretchReadsAlongTheFigure() throws {
        // A unit box laid down with rot [90,0,0] and flattened along the figure's y.
        let (mark, mesh) = try placed("box", ["rot": [90, 0, 0], "scale": [1, 0.7, 1]])[0]
        var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
        for vertex in mesh.positions {
            let p = world(vertex, mark)
            low = pointwiseMin(low, p)
            high = pointwiseMax(high, p)
        }
        #expect(near(high - low, SIMD3(1, 0.7, 1), 1e-5))
    }

    @Test func aMirroredCopyIsTheReflectionOfTheOriginal() throws {
        let marks = try placed("cone", ["at": [1, 2, 3], "rot": [10, 20, 30], "mirror": "x", "seg": 8, "r": 0.5, "h": 2])
        let (original, originalMesh) = marks[0]
        let (mirror, mirrorMesh) = marks[1]
        for (a, b) in zip(originalMesh.positions, mirrorMesh.positions) {
            let reflected = world(a, original) * SIMD3(-1, 1, 1)
            #expect(near(world(b, mirror), reflected, 1e-4))
        }
        // And it still faces out, so back-face culling keeps it visible.
        #expect(near(mirrorMesh.signedVolume, originalMesh.signedVolume, 1e-4))
    }

    @Test(arguments: [SIMD3<Double>(-1, 1, 1), SIMD3(1, -1, 1), SIMD3(1, 1, -1), SIMD3(-1, -1, 1), SIMD3(-1, 1, -1), SIMD3(1, -1, -1), SIMD3(-1, -1, -1)])
    func mirrorEulerRuleIsTheConjugatedRotation(s: SIMD3<Double>) {
        // A reflection M stands at M·pos turned M·R·M: each Euler angle times the other two axes' signs.
        let rot = SIMD3<Double>(10, 20, 30)
        let mirrored = SIMD3(rot.x * s.y * s.z, rot.y * s.x * s.z, rot.z * s.x * s.y)
        for v in [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 2, 3)] {
            #expect(near(FigureRotation.turn3(mirrored, v * s), FigureRotation.turn3(rot, v) * s, 1e-12))
        }
    }

    @Test func aroundCarriesEachVertexAboutTheAxis() throws {
        let marks = try placed("cone", ["at": [2, 0, 1], "rot": [0, 0, 30], "around": ["count": 5, "axis": [0, 1, 0], "center": [1, 0, 0]], "seg": 8])
        #expect(marks.count == 5)
        let (first, mesh) = marks[0]
        let center = SIMD3<Double>(1, 0, 0)
        for (index, (mark, _)) in marks.enumerated() {
            let q = FigureRotation.quaternion(axis: SIMD3(0, 1, 0), degrees: 72 * Double(index))
            for vertex in mesh.positions.prefix(12) {
                let expected = FigureRotation.rotate(q, world(vertex, first) - center) + center
                #expect(near(world(vertex, mark), expected, 1e-3))
            }
        }
    }

    @Test func copiesBuildToTheSameMesh() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.part(figure: figure, kind: "gear", params: ["around": ["count": 3], "copies": ["count": 2, "step": [1, 0, 0]]], sink: &sink)
        #expect(sink.partMarks.count == 6)
        #expect(Set(sink.partMarks.map(\.recipe)).count == 1)
        var cache = PartMeshCache()
        for mark in sink.partMarks { _ = try cache.mesh(kind: mark.kind, recipeJSON: mark.recipe) }
        #expect(cache.count == 1)
    }

    @Test func aMirroredCopyBuildsItsOwnMesh() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.part(figure: figure, kind: "gear", params: ["mirror": "x"], sink: &sink)
        var cache = PartMeshCache()
        for mark in sink.partMarks { _ = try cache.mesh(kind: mark.kind, recipeJSON: mark.recipe) }
        #expect(cache.count == 2)
    }

    @Test func autoCentredArrowStillEndsAtItsLastPoint() throws {
        let (mark, mesh) = try placed("arrow", ["points": [[1, 1, 1], [3, 1, 1]]])[0]
        #expect(mark.pos == SIMD3(2, 1, 1))
        // Cone apex row right after the shaft's rings.
        let rings = (mesh.vertexCount - 99 - 117) / 13
        #expect(near(world(mesh.positions[rings * 13], mark), SIMD3(3, 1, 1), 1e-5))
    }

    @Test func surfaceProgramToMesh() throws {
        var (run, sink, figure) = try figureRun()
        _ = try run.surface(figure: figure, options: ["segments": 4, "rows": 2], sink: &sink) { u, v in
            [.number(u), .number(v), .number(u * v)]
        }
        let mark = try #require(sink.partMarks.first)
        let mesh = try PartKernel.build(kind: mark.kind, recipeJSON: mark.recipe)
        #expect(mesh.vertexCount == 5 * 3)
        #expect(near(mesh.positions[14], SIMD3(1, 1, 1)))
        // uv.y runs across rows, the coordinate bands read.
        #expect(mesh.uvs?[10].y == 1)
    }

    @Test func aCutPartKeepsItsGeometryWhole() throws {
        // A cut is only a material plane: the shader discards, the mesh is unchanged.
        let cut = try placed("box", ["cut": true])[0]
        let plain = try placed("box", [:])[0]
        #expect(cut.mark.recipe == plain.mark.recipe)
        #expect(cut.mesh == plain.mesh)
    }
}
