import Foundation

public struct CloudTraitColor: Sendable, Hashable {
    public var hue: Double
    public var saturation: Double
    public var brightness: Double
}

public struct CloudTraitBlob: Sendable, Hashable {
    public var color: CloudTraitColor
    public var centerX: Double
    public var centerY: Double
    public var diameter: Double
}

/// Deterministic look of a cloud derived from a seed.
public struct AgentCloudFaceTraits: Sendable, Hashable {
    public var baseColor: CloudTraitColor
    public var colorBlobs: [CloudTraitBlob]
    public var silhouette: AgentCloudSilhouette
    public var isMirrored: Bool
    public var restingGazeDirection: Double

    public init(seed: String, baseHue: Double? = nil) {
        var random = CloudTraitRandom(state: IdentityHash.djb2(scalars: seed))
        let r0 = random.next()
        let hue = baseHue ?? r0
        baseColor = CloudTraitColor(hue: hue, saturation: 0.3, brightness: 0.92)

        let blobCount = 2 + (random.next() > 0.4 ? 1 : 0)
        var blobs: [CloudTraitBlob] = []
        blobs.reserveCapacity(blobCount)
        for index in 0..<blobCount {
            let step = random.next() * 0.35 + 0.25
            let blobHue = (hue + step * Double(index + 1)).truncatingRemainder(dividingBy: 1)
            let centerX = random.next() * 0.56 + 0.22
            let centerY = random.next() * 0.5 + 0.25
            let diameter = random.next() * 0.35 + 0.5
            blobs.append(CloudTraitBlob(
                color: CloudTraitColor(hue: blobHue, saturation: 0.6, brightness: 0.95),
                centerX: centerX,
                centerY: centerY,
                diameter: diameter
            ))
        }
        colorBlobs = blobs

        silhouette = random.next() <= 0.5 ? .compact : .wide
        isMirrored = random.next() > 0.5
        restingGazeDirection = (random.next() - 0.5) * 2
    }
}

public extension HelpiiPortraitAppearance {
    /// Classic clouds seed traits with the display name and the colourway hue.
    var classicCloudTraits: AgentCloudFaceTraits {
        AgentCloudFaceTraits(seed: hairstyle.displayName, baseHue: hairColor.classicHue)
    }
}
