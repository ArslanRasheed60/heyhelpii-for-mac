import Foundation

public struct StageKnobs: Sendable {
    public var environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    func number(_ key: String) -> Double? { environment[key].flatMap { Double($0) } }
    func isOne(_ key: String) -> Bool { environment[key] == "1" }

    public var restYawDegrees: Double { number("CANVAS_3D_REST_YAW") ?? -20 }
    public var turnFramesPerSecond: Double { number("CANVAS_3D_TURN_FPS") ?? 30 }
    public var keepTurning: Bool { isOne("CANVAS_3D_KEEP_TURNING") }
    public var cutSwayDegrees: Double { number("CANVAS_3D_CUT_SWAY") ?? 28 }
    public var isStylized: Bool { environment["CANVAS_3D_STYLE"] != "physical" }
    public var profilesFrames: Bool { isOne("CANVAS_3D_PROFILE") }
    /// What its value means was only read by digest; here it is the output directory.
    public var dumpStageDirectory: String? { environment["CANVAS_DUMP_STAGE"] }
}

public struct StudioLook: Sendable, Equatable {
    public enum Debug: Sendable, Equatable { case none, shadow, ambientOcclusion, depth }

    public var keyIntensity: Float
    public var rimIntensity: Float
    public var environmentIntensity: Float
    public var exposure: Float
    public var groundShadowOpacity: Float
    public var shadowSoftness: Float
    public var occlusionRadius: Float
    public var occlusionStrength: Float
    public var usesAgX: Bool
    public var lookPower: Float
    public var lookSaturation: Float
    public var roomLevel: Float
    public var debug: Debug

    public init(knobs: StageKnobs = StageKnobs(environment: [:])) {
        func f(_ key: String, _ fallback: Float) -> Float { knobs.number(key).map(Float.init) ?? fallback }
        usesAgX = knobs.environment["CANVAS_STUDIO_TONEMAP"] != "neutral"
        keyIntensity = f("CANVAS_STUDIO_KEY", 2.4)
        rimIntensity = f("CANVAS_STUDIO_RIM", 0.55)
        environmentIntensity = f("CANVAS_STUDIO_ENV", 0.9)
        exposure = f("CANVAS_STUDIO_EXPOSURE", usesAgX ? 1.7 : 1)
        groundShadowOpacity = f("CANVAS_STUDIO_GROUND", 0.3)
        shadowSoftness = f("CANVAS_STUDIO_SOFT", 1.6)
        occlusionRadius = f("CANVAS_STUDIO_AO_RADIUS", 0.2)
        occlusionStrength = f("CANVAS_STUDIO_AO", 2.2)
        lookPower = f("CANVAS_STUDIO_POWER", usesAgX ? 1.3 : 1)
        lookSaturation = f("CANVAS_STUDIO_SAT", usesAgX ? 1.365 : 1)
        roomLevel = f("CANVAS_STUDIO_ROOM", usesAgX ? 0.3 : 0.85)
        switch knobs.environment["CANVAS_STUDIO_DEBUG"] {
        case "shadow": debug = .shadow
        case "ao": debug = .ambientOcclusion
        case "depth": debug = .depth
        default: debug = .none
        }
    }
}

public enum StageLookKind: Sendable, Equatable { case illustrated, studio }

/// The ink pass's pens, in drawable pixels.
public struct OutlinePens: Sendable, Equatable {
    public var ink: SIMD4<Float>
    public var width: Float
    public var seamWidth: Float?
    public var seamStrength: Float
    public var seamShade: Float?

    public var halfWidth: Float { width / 2 }
    public var seamHalfWidth: Float { (seamWidth ?? width) / 2 }

    /// `px` is drawable width / outerRect width. Knobs override the studio pens in canvas units.
    public static func make(look: StageLookKind, ink: SIMD4<Float>, px: Float, knobs: StageKnobs) -> OutlinePens {
        switch look {
        case .studio:
            let width = (knobs.number("CANVAS_3D_SILHOUETTE").map(Float.init) ?? 0.9) * px
            let seam = (knobs.number("CANVAS_3D_SEAM").map(Float.init) ?? 0.6) * px
            let strength = knobs.number("CANVAS_3D_SEAM_STRENGTH").map(Float.init) ?? 1
            let shade = knobs.number("CANVAS_3D_SEAM_SHADE").map(Float.init) ?? 0.6
            return OutlinePens(ink: ink, width: width, seamWidth: seam, seamStrength: strength, seamShade: shade <= 0 ? nil : shade)
        case .illustrated:
            return OutlinePens(ink: ink, width: 1.9 * px, seamWidth: nil, seamStrength: 1, seamShade: nil)
        }
    }

    /// The pixels round a pixel, nearest first, each `(x, y, distance)`, out to `reach`.
    public static func neighbours(reach: Int) -> [SIMD4<Float>] {
        var table: [SIMD4<Float>] = []
        guard reach > 0 else { return table }
        for y in -reach...reach {
            for x in -reach...reach where !(x == 0 && y == 0) {
                let d = (Float(x * x + y * y)).squareRoot()
                if d <= Float(reach) { table.append(SIMD4(Float(x), Float(y), d, 0)) }
            }
        }
        return table.sorted { $0.z == $1.z ? ($0.y, $0.x) < ($1.y, $1.x) : $0.z < $1.z }
    }

    /// Coverage is zero past half width + 1, so that is as far as the table has to go.
    public var neighbourReach: Int { Int(ceil(max(halfWidth, seamHalfWidth))) + 1 }
}
