import Foundation
import Testing
@testable import Drawing3DKernel

/// Solidify, stretch, mirror, blobs and surfaces.
@Suite struct SolidifyStretchSoftTests {
    private let plane: RecipeValue = [[[0, 0, 0], [1, 0, 0]], [[0, 1, 0], [1, 1, 0]]]

    // MARK: Surface

    @Test func surfaceVerticesAndTrianglesFollowTheGrid() throws {
        let mesh = try build("surface", ["grid": plane])
        #expect(mesh.positions == [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)])
        // (a, b, a+1), (b, b+1, a+1), a = j·cols+i, b = a+cols.
        #expect(mesh.indices == [0, 2, 1, 2, 3, 1])
        // uv (i/(cols−1), j/(rows−1)).
        #expect(mesh.uvs == [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)])
        // Rows growing along +y and columns along +x wind toward −z.
        for normal in mesh.normals { #expect(normal == SIMD3(0, 0, -1)) }
    }

    @Test func surfaceColumnsAreTheShortestRow() throws {
        let grid: RecipeValue = [[[0, 0, 0], [1, 0, 0], [2, 0, 0]], [[0, 1, 0], [1, 1, 0]]]
        let mesh = try build("surface", ["grid": grid])
        #expect(mesh.vertexCount == 4)
    }

    @Test func surfaceDropsBadRowsAndFallsBackToAUnitPlane() throws {
        // A row with an invalid point goes.
        let withBadRow: RecipeValue = [[[0, 0, 0], [1, 0, 0]], [[0, 1, 0], [1, 1]], [[0, 2, 0], [1, 2, 0]]]
        let mesh = try build("surface", ["grid": withBadRow])
        #expect(mesh.vertexCount == 4)
        #expect(near(mesh.upperBound.y, 2))
        // Too few rows or columns: a unit plane, facing +z.
        let fallback = try build("surface", ["grid": [[[0, 0, 0], [1, 0, 0]]]])
        #expect(fallback.positions == [SIMD3(-0.5, 0.5, 0), SIMD3(0.5, 0.5, 0), SIMD3(-0.5, -0.5, 0), SIMD3(0.5, -0.5, 0)])
        #expect(fallback.normals.allSatisfy { $0 == SIMD3(0, 0, 1) })
        #expect(try build("surface") == fallback)
    }

    @Test func surfaceNormalsAreAreaWeighted() throws {
        // A ridge along y. The left panel's triangles each contribute (1, 0, −1) and the right panel's (−1, 0, −1).
        // Vertex 1 touches two left triangles and one right one, vertex 4 the other way round.
        let grid: RecipeValue = [[[0, 0, 0], [1, 0, 1], [2, 0, 0]], [[0, 1, 0], [1, 1, 1], [2, 1, 0]]]
        let mesh = try build("surface", ["grid": grid])
        let unit = 1 / 10.0.squareRoot()
        #expect(near(mesh.normals[1], SIMD3(unit, 0, -3 * unit)))
        #expect(near(mesh.normals[4], SIMD3(-unit, 0, -3 * unit)))
    }

    // MARK: Solidify

    @Test func aSheetGetsAnInnerShellAndARim() throws {
        let thick = 0.1
        let mesh = try build("surface", ["grid": plane, "thick": .number(thick)])
        // Outer 4, inner 4, 4 open edges × 6.
        #expect(mesh.vertexCount == 4 + 4 + 4 * 6)
        #expect(mesh.triangleCount == 2 + 2 + 4 * 2)
        // The sheet's normal is −z, so the wall moves toward +z.
        #expect(near(mesh.upperBound.z, thick))
        #expect(near(mesh.lowerBound.z, 0))
        // The inner shell's normals are the negated source normals.
        #expect(mesh.normals[4] == SIMD3(0, 0, 1))
        // The result is closed and faces out.
        #expect(mesh.openOrOverusedWeldedEdges == 0)
        #expect(near(mesh.signedVolume, thick, 1e-5))
        #expect(mesh.trianglesFacingAgainstNormals == 0)
    }

    @Test func rimUsesTheDirectionOfTheFirstUseWithFlatNormals() throws {
        let thick = 0.1
        let mesh = try build("surface", ["grid": plane, "thick": .number(thick)])
        // Triangle 0 is (0, 2, 1), so the first open edge is 0→2. Rim: A, A', B', A, B', B.
        #expect(mesh.positions[8] == SIMD3(0, 0, 0))
        #expect(near(mesh.positions[9], SIMD3(0, 0, thick)))
        #expect(near(mesh.positions[10], SIMD3(0, 1, thick)))
        #expect(mesh.positions[11] == SIMD3(0, 0, 0))
        #expect(mesh.positions[13] == SIMD3(0, 1, 0))
        for index in 8..<14 { #expect(near(mesh.normals[index], SIMD3(-1, 0, 0), 1e-5)) }
    }

    @Test func aClosedPartGainsAShellAndNoRim() throws {
        let plain = try build("sphere", ["r": 1, "seg": 24])
        let mesh = try build("sphere", ["r": 1, "seg": 24, "thick": 0.1])
        #expect(mesh.vertexCount == plain.vertexCount * 2)
        #expect(mesh.triangleCount == plain.triangleCount * 2)
        // Hollow: the part's volume minus an inner copy at 0.9 of its radius, since welded normals on a sphere are radial.
        #expect(near(mesh.signedVolume, plain.signedVolume * (1 - 0.729), 1e-3))
    }

    @Test func aDomeGetsARimRoundItsOpenEquator() throws {
        let plain = try build("sphere", ["r": 1, "seg": 12, "dome": true])
        let mesh = try build("sphere", ["r": 1, "seg": 12, "dome": true, "thick": 0.1])
        #expect(mesh.vertexCount == plain.vertexCount * 2 + 12 * 6)
        #expect(mesh.openOrOverusedWeldedEdges == 0)
    }

    @Test func wallIsCappedAtTen() throws {
        let capped = try build("surface", ["grid": plane, "thick": 99])
        #expect(near(capped.upperBound.z, 10))
    }

    @Test func thicknessIsInRecipeUnitsBeforeStretch() throws {
        let mesh = try build("surface", ["grid": plane, "thick": 0.1, "stretch": [1, 1, 3]])
        #expect(near(mesh.upperBound.z, 0.3))
    }

    @Test func noThicknessMeansNoShell() throws {
        #expect(try build("cone", ["thick": 0]) == (try build("cone")))
        #expect(try build("cone", ["thick": -1]) == (try build("cone")))
    }

    // MARK: Stretch and mirror

    @Test func stretchScalesPositionsAndKeepsVolumeSign() throws {
        let plain = try build("box")
        let mesh = try build("box", ["stretch": [2, 3, 4]])
        #expect(near(mesh.upperBound, SIMD3(1, 1.5, 2)))
        #expect(near(mesh.signedVolume, plain.signedVolume * 24, 1e-5))
    }

    @Test func aZeroStretchReadsAsOne() throws {
        #expect(try build("box", ["stretch": [0, 2, 0]]) == (try build("box", ["stretch": [1, 2, 1]])))
    }

    @Test func invalidStretchAndMirrorAreIgnored() throws {
        #expect(try build("box", ["stretch": [2, 2]]) == (try build("box")))
        #expect(try build("box", ["mirror": ["x", 1, 1]]) == (try build("box")))
    }

    @Test func normalsGoThroughTheNormalMatrix() throws {
        let scale = SIMD3<Double>(2, 1, 0.5)
        let mesh = try build("sphere", ["r": 1, "seg": 24, "stretch": [2, 1, 0.5]])
        for (position, normal) in zip(mesh.positions, mesh.normals).prefix(400) {
            let p = double3(position)
            // A stretched unit sphere's normal is the inverse transpose applied to the unit normal.
            let unit = p / scale
            let expected = unit / scale
            let length = dot(expected, expected).squareRoot()
            guard length > 1e-3 else { continue }
            #expect(near(normal, expected / length, 1e-4))
        }
    }

    @Test func aMirrorRewindsSoTrianglesStillFaceOut() throws {
        let plain = try build("cone", ["axis": [1, 1, 0], "h": 2])
        let mirrored = try build("cone", ["axis": [1, 1, 0], "h": 2, "mirror": [-1, 1, 1]])
        #expect(near(mirrored.signedVolume, plain.signedVolume, 1e-4))
        #expect(mirrored.trianglesFacingAgainstNormals == 0)
        // Positions and normals reflect; x flips and the rest stay.
        #expect(near(mirrored.positions[0], SIMD3(-Double(plain.positions[0].x), Double(plain.positions[0].y), Double(plain.positions[0].z))))
        // Indexed: each triangle swaps its index 1 and 2.
        #expect(Array(mirrored.indices.prefix(3)) == [plain.indices[0], plain.indices[2], plain.indices[1]])
    }

    @Test func aMirrorOnANonIndexedMeshSwapsVertexDataAcrossAllAttributes() throws {
        let plain = try build("box", ["r": 0.1])
        let mirrored = try build("box", ["r": 0.1, "mirror": [1, -1, 1]])
        #expect(near(mirrored.signedVolume, plain.signedVolume, 1e-4))
        #expect(mirrored.trianglesFacingAgainstNormals == 0)
        // Vertex 1 and 2 of the first triangle trade places in every attribute.
        #expect(mirrored.indices == plain.indices)
        #expect(near(mirrored.positions[1], SIMD3(Double(plain.positions[2].x), -Double(plain.positions[2].y), Double(plain.positions[2].z))))
        #expect(mirrored.uvs?[1] == plain.uvs?[2])
    }

    @Test func twoMirrorsCancelAndDoNotRewind() throws {
        let plain = try build("cone", ["h": 2])
        let mesh = try build("cone", ["h": 2, "mirror": [-1, -1, 1]])
        #expect(mesh.indices == plain.indices)
        #expect(near(mesh.signedVolume, plain.signedVolume, 1e-4))
    }

    @Test func mirrorUsesOnlyTheSign() throws {
        #expect(try build("box", ["w": 3, "mirror": [-5, 2, 0]]) == (try build("box", ["w": 3, "mirror": [-1, 1, 1]])))
    }

    @Test func aNegativeStretchAlsoRewinds() throws {
        let plain = try build("cone", ["h": 2])
        let mesh = try build("cone", ["h": 2, "stretch": [-1, 1, 1]])
        #expect(near(mesh.signedVolume, plain.signedVolume, 1e-4))
        #expect(mesh.trianglesFacingAgainstNormals == 0)
    }

    @Test func stretchAndMirrorCombine() throws {
        let mesh = try build("box", ["stretch": [2, 1, 1], "mirror": [-1, 1, 1]])
        #expect(near(mesh.upperBound.x, 1))
        #expect(near(mesh.signedVolume, 2, 1e-5))
    }

    // MARK: Lumpy blob

    @Test func lumpyBallFollowsItsFormula() throws {
        let seed = 1.0, lumps = 0.12
        let sphere = Polyhedra.icosahedron(radius: 1, detail: 5)
        let mesh = try build("blob")
        // First merged vertex is the first subdivided one: position (x·k, y·k, z·k).
        let v = double3(sphere.positions[0])
        let n = sin(v.x * 3.1 + seed) * sin(v.y * 2.7 + seed * 1.7) * sin(v.z * 3.3 + seed * 0.6)
        let k = 1 + lumps * n
        #expect(near(mesh.positions[0], v * k, 1e-5))
    }

    @Test func lumpyBallSizeSquashAndClamps() throws {
        let sized = try build("blob", ["lumps": 0, "size": [1, 2, 3]])
        #expect(near(sized.upperBound.y, 2, 1e-3))
        #expect(near(sized.upperBound.z, 3, 1e-3))
        let squashed = try build("blob", ["lumps": 0, "r": 2, "squash": 0.5])
        #expect(near(squashed.upperBound.y, 1, 1e-3))
        #expect(near(squashed.upperBound.x, 2, 1e-2))
        // lumps clamps to 0.22.
        #expect(try build("blob", ["lumps": 5]) == (try build("blob", ["lumps": 0.22])))
    }

    @Test func lumpyBallIsWeldedAndSmooth() throws {
        let mesh = try build("blob")
        #expect(mesh.openOrOverusedWeldedEdges == 0)
        #expect(mesh.uvs == nil)
        #expect(mesh.normals.allSatisfy { near(lengthOf($0), 1, 1e-5) })
    }

    @Test func emptyPrimitiveListsFallBackToTheLumpyBall() throws {
        let lumpy = try build("blob")
        #expect(try build("blob", ["balls": [], "sticks": []]) == lumpy)
        #expect(try build("blob", ["balls": [[0, 0, 0, -1]]]) == lumpy)
    }

    // MARK: Soft shapes

    @Test func aSingleBallMeshesToItsSphere() throws {
        let r = 1.0
        let mesh = try build("blob", ["balls": [[0, 0, 0, .number(r)]]])
        // Surface nets stay within a cell (span/48) of the true surface.
        let step = (2 * r + 2 * (0.3 * 0.5 * r + 0.15 * r)) / 48
        for (position, normal) in zip(mesh.positions, mesh.normals) {
            #expect(near(lengthOf(position), r, step))
            // Normals from the field's gradient point out.
            #expect(dot(double3(position), double3(normal)) > 0.9)
        }
        #expect(mesh.signedVolume > 0)
        #expect(abs(mesh.signedVolume - 4.0 / 3.0 * Double.pi) / (4.0 / 3.0 * Double.pi) < 0.03)
    }

    @Test func aSingleBallIsAClosedSurface() throws {
        let mesh = try build("blob", ["balls": [[0, 0, 0, 1]]])
        #expect(mesh.openOrOverusedWeldedEdges == 0)
        #expect(mesh.trianglesFacingAgainstNormals == 0)
        // Euler: V − E + F = 2 for a sphere. Every edge is shared by 2 triangles: E = 3F/2.
        let f = mesh.triangleCount
        #expect(mesh.vertexCount - 3 * f / 2 + f == 2)
    }

    @Test func gridHas48CellsOnTheLongSide() throws {
        // A long thin stick: step = span/48 and points per axis follow, so cross-section rings stay coarse.
        let mesh = try build("blob", ["sticks": [[0, 0, 0, 10, 0, 0, 0.5]]])
        let xs = Set(mesh.positions.map { Int((($0.x + 1) * 1000).rounded()) })
        #expect(xs.count > 48)
        #expect(near(mesh.upperBound.x, 10.5, 0.3))
        #expect(near(mesh.lowerBound.x, -0.5, 0.3))
    }

    @Test func ballAndStickFormsAgree() throws {
        let array = try build("blob", ["balls": [[1, 2, 3, 0.5]]])
        let object = try build("blob", ["balls": [["at": [1, 2, 3], "r": 0.5]]])
        #expect(array == object)
        let flat = try build("blob", ["sticks": [[0, 0, 0, 1, 0, 0, 0.3, 0.2]]])
        let nested = try build("blob", ["sticks": [[[0, 0, 0], [1, 0, 0], 0.3, 0.2]]])
        let named = try build("blob", ["sticks": [["from": [0, 0, 0], "to": [1, 0, 0], "r": 0.3, "r2": 0.2]]])
        #expect(flat == nested)
        #expect(flat == named)
    }

    @Test func aStickSecondRadiusFallsBackToItsFirst() throws {
        let plain = try build("blob", ["sticks": [[0, 0, 0, 1, 0, 0, 0.3, 0.3]]])
        #expect(try build("blob", ["sticks": [[0, 0, 0, 1, 0, 0, 0.3]]]) == plain)
        #expect(try build("blob", ["sticks": [[0, 0, 0, 1, 0, 0, 0.3, -2]]]) == plain)
    }

    @Test func aStickTapers() throws {
        let mesh = try build("blob", ["sticks": [[0, 0, 0, 4, 0, 0, 1, 0.25]], "blend": 0])
        // The wide end reaches the larger radius, measured off the axis.
        func radius(nearX x: Double) -> Double {
            mesh.positions.filter { abs(Double($0.x) - x) < 0.2 }.map { Double(($0.y * $0.y + $0.z * $0.z).squareRoot()) }.max() ?? 0
        }
        #expect(radius(nearX: 0) > 0.85)
        #expect(radius(nearX: 4) < 0.4)
    }

    @Test func blendSwellsTheCrease() throws {
        let balls: RecipeValue = [[-0.9, 0, 0, 1], [0.9, 0, 0, 1]]
        func waist(_ mesh: PartMesh) -> Double {
            mesh.positions.filter { abs($0.x) < 0.05 }.map { Double(($0.y * $0.y + $0.z * $0.z).squareRoot()) }.max() ?? 0
        }
        // At x = 0 both balls read d = √(y² + .81) − 1. With no blend the surface is where d = 0: y = √.19.
        let hard = try build("blob", ["balls": balls, "blend": 0])
        #expect(near(waist(hard), 0.19.squareRoot(), 0.1), "\(waist(hard))")
        // With blend k, two equal distances give d − k/4, so at k = .8 the surface is where d = .2: y = √(1.2² − .81).
        let soft = try build("blob", ["balls": balls, "blend": 0.8])
        #expect(near(waist(soft), (1.44 - 0.81).squareRoot(), 0.03), "\(waist(soft))")
    }

    @Test func defaultBlendIsHalfTheMeanRadius() throws {
        let balls: RecipeValue = [[-0.9, 0, 0, 1], [0.9, 0, 0, 1]]
        #expect(try build("blob", ["balls": balls]) == (try build("blob", ["balls": balls, "blend": 0.5])))
    }

    @Test func blendClampsToFourMeanRadii() throws {
        let balls: RecipeValue = [[0, 0, 0, 1]]
        #expect(try build("blob", ["balls": balls, "blend": 99]) == (try build("blob", ["balls": balls, "blend": 4])))
        #expect(try build("blob", ["balls": balls, "blend": -5]) == (try build("blob", ["balls": balls, "blend": 0])))
    }

    @Test func primitiveListsAreCappedAtSixtyFour() throws {
        let inRange = (0..<64).map { i -> RecipeValue in [.number(Double(i % 8)), .number(Double(i / 8)), 0, 0.4] }
        let plain = try build("blob", ["balls": .array(inRange)])
        // A 65th ball far away is never read, so bounds and mesh stay the same.
        let extended = try build("blob", ["balls": .array(inRange + [[100, 100, 100, 1]])])
        #expect(extended == plain)
    }

    @Test func softShapesHandleMixedBallsAndSticksFacingOut() throws {
        let mesh = try build("blob", ["balls": [[0, 0, 0, 1], [2, 0, 0, 0.5]], "sticks": [[0, 0, 0, 0, 2, 0, 0.4, 0.2]]])
        #expect(mesh.openOrOverusedWeldedEdges == 0)
        #expect(mesh.trianglesFacingAgainstNormals == 0)
        #expect(mesh.signedVolume > 4)
    }

    // MARK: Cache

    @Test func cacheBuildsOnceAndCounts() throws {
        var cache = PartMeshCache()
        let recipe = "{}"
        let first = try cache.mesh(kind: "box", recipeJSON: recipe)
        let second = try cache.mesh(kind: "box", recipeJSON: recipe)
        #expect(first == second)
        #expect(cache.count == 1)
        // 24 vertices × 64, 36 indices × 4, 24 samples × 16.
        #expect(cache.cachedBytes == 24 * 64 + 36 * 4 + 24 * 16)
    }

    @Test func cacheKeySeparatesKinds() throws {
        #expect(PartMeshCache.key(kind: "box", recipeJSON: "{}") == "box|{}")
        var cache = PartMeshCache()
        _ = try cache.mesh(kind: "box", recipeJSON: "{}")
        _ = try cache.mesh(kind: "cone", recipeJSON: "{}")
        #expect(cache.count == 2)
    }

    @Test func cacheEvictsLeastRecentlyUsedAndKeepsAtLeastOne() throws {
        let boxBytes = 24 * 64 + 36 * 4 + 24 * 16
        var cache = PartMeshCache(byteBudget: boxBytes * 2)
        _ = try cache.mesh(kind: "box", recipeJSON: "{\"w\":1}")
        _ = try cache.mesh(kind: "box", recipeJSON: "{\"w\":2}")
        // A hit moves w:1 to the recent end, so w:2 goes first.
        _ = try cache.mesh(kind: "box", recipeJSON: "{\"w\":1}")
        _ = try cache.mesh(kind: "box", recipeJSON: "{\"w\":3}")
        #expect(cache.count == 2)
        #expect(cache.cachedMesh(kind: "box", recipeJSON: "{\"w\":1}") != nil)
        #expect(cache.cachedMesh(kind: "box", recipeJSON: "{\"w\":2}") == nil)

        var tiny = PartMeshCache(byteBudget: 1)
        _ = try tiny.mesh(kind: "box", recipeJSON: "{}")
        #expect(tiny.count == 1)
        _ = try tiny.mesh(kind: "cone", recipeJSON: "{}")
        #expect(tiny.count == 1)
        #expect(tiny.cachedMesh(kind: "cone", recipeJSON: "{}") != nil)
    }

    @Test func cacheRemembersFailures() {
        var cache = PartMeshCache()
        #expect(throws: PartKernelError.unknownKind("nope")) { _ = try cache.mesh(kind: "nope", recipeJSON: "{}") }
        #expect(throws: PartKernelError.unknownKind("nope")) { _ = try cache.mesh(kind: "nope", recipeJSON: "{}") }
        #expect(cache.isEmpty)
    }

    @Test func cacheDefaultBudgetIs48Megabytes() {
        #expect(PartMeshCache.defaultByteBudget == 48 * 1024 * 1024)
    }
}
