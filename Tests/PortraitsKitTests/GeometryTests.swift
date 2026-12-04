import CoreGraphics
import Testing
@testable import PortraitsKit

@Suite struct FramingGeometryTests {
    private func rect(_ framing: HelpiiPortraitFraming, _ pack: HelpiiPortraitPack) -> CGRect {
        PortraitFaceGeometry.visibleRect(framing: framing, pack: pack)
    }

    @Test func contractTable() {
        #expect(rect(.faceOnly, .puffPals) == CGRect(x: 0, y: -20, width: 320, height: 320))
        #expect(rect(.hairDetail, .kiCrew) == CGRect(x: 0, y: -4, width: 320, height: 348))
        #expect(rect(.skinDetail, .arcadeAllStars) == CGRect(x: 42, y: 48, width: 244, height: 210))
        #expect(rect(.eyesDetail, .storybookSpirits) == CGRect(x: 54, y: 102, width: 218, height: 124))
        #expect(rect(.faceOnly, .classicClouds) == CGRect(x: -32, y: -28, width: 384, height: 384))
        #expect(rect(.faceOnly, .cloudClub) == CGRect(x: 0, y: 4, width: 320, height: 320))
        #expect(rect(.hairDetail, .classicClouds) == CGRect(x: 0, y: 4, width: 320, height: 320))
        #expect(rect(.skinDetail, .cloudClub) == CGRect(x: 0, y: 4, width: 320, height: 320))
        #expect(rect(.eyesDetail, .classicClouds) == CGRect(x: 54, y: 110, width: 218, height: 106))
    }

    @Test func fullBodyFramesAsFace() {
        #expect(rect(.fullBody, .puffPals) == rect(.faceOnly, .puffPals))
        #expect(rect(.outfitDetail, .classicClouds) == rect(.faceOnly, .classicClouds))
    }

    @Test func placementFormula() {
        let placement = PortraitFaceGeometry.rootPlacement(viewSize: CGSize(width: 160, height: 160), framing: .faceOnly, pack: .puffPals)
        #expect(placement.scale == 0.5)
        #expect(placement.position == CGPoint(x: 80, y: 80 + (200 - 140) * 0.5))
    }

    @Test func placementScaleHasFloor() {
        #expect(PortraitFaceGeometry.rootPlacement(viewSize: .zero, framing: .faceOnly, pack: .puffPals).scale == 0.01)
    }

    @Test func viewPointInvertsPlacement() {
        let size = CGSize(width: 200, height: 120)
        let center = PortraitFaceGeometry.rigPoint(forViewPoint: CGPoint(x: 100, y: 60), viewSize: size, framing: .faceOnly, pack: .puffPals)
        #expect(center == CGPoint(x: 160, y: 140))
    }

    @Test func emptyViewUsesDesignPoint() {
        let point = PortraitFaceGeometry.rigPoint(forViewPoint: .zero, viewSize: .zero, framing: .faceOnly, pack: .puffPals)
        #expect(point == CGPoint(x: 162, y: 164))
    }

    @Test func pointerGaze() {
        #expect(PortraitFaceGeometry.gaze(forRigPoint: CGPoint(x: 162, y: 164)) == .zero)
        let inner = PortraitFaceGeometry.gaze(forRigPoint: CGPoint(x: 162 + 70, y: 164))
        #expect(inner == CGPoint(x: 0.5, y: 0))
        let far = PortraitFaceGeometry.gaze(forRigPoint: CGPoint(x: 5000, y: 5000))
        #expect(abs(hypot(far.x, far.y) - 1) < 1e-9)
    }
}

@Suite struct ShapeGeometryTests {
    @Test func headTops() {
        #expect(PortraitFaceGeometry.headTop(.topknot) == 82)
        #expect(PortraitFaceGeometry.headTop(.twinBuns) == 72)
        #expect(PortraitFaceGeometry.headTop(.braids) == 68)
        #expect(PortraitFaceGeometry.headTop(.bob) == 58)
        #expect(PortraitFaceGeometry.headTop(.heroCap) == 116)
        #expect(PortraitFaceGeometry.headTop(.seedHood) == 116)
    }

    @Test func eyeBoxes() {
        #expect(PortraitFaceGeometry.eyeSize(.kiCrew) == CGSize(width: 86, height: 64))
        #expect(PortraitFaceGeometry.eyeSize(.storybookSpirits) == CGSize(width: 44, height: 54))
        #expect(PortraitFaceGeometry.eyeSize(.arcadeAllStars) == CGSize(width: 82, height: 92))
        #expect(PortraitFaceGeometry.eyeSize(.puffPals) == CGSize(width: 90, height: 112))
    }

    @Test func mouthPathEndpoints() {
        let box = PortraitFaceGeometry.mouthPath(.happy).boundingBoxOfPath
        // Width 22 around x = 162; the curves stay within the endpoints horizontally.
        #expect(abs(box.minX - 151) < 0.001)
        #expect(abs(box.maxX - 173) < 0.001)
    }

    @Test func caretLegsAndPoint() {
        let box = PortraitFaceGeometry.caretPath(center: CGPoint(x: 100, y: 50), height: 16).boundingBoxOfPath
        #expect(box == CGRect(x: 76, y: 42, width: 48, height: 16))
    }

    @Test func classicLidTable() {
        #expect(PortraitFaceGeometry.classicLidHeight(.laughing) == 16)
        #expect(PortraitFaceGeometry.classicLidHeight(.sleepy) == -16)
        #expect(PortraitFaceGeometry.classicLidHeight(.sad) == -16)
        #expect(PortraitFaceGeometry.classicLidHeight(.happy) == 0)
    }

    @Test func classicEyeCenterFormula() {
        let left = PortraitFaceGeometry.classicEyeCenter(eye: 0, restingGaze: 0.5)
        let right = PortraitFaceGeometry.classicEyeCenter(eye: 1, restingGaze: 0)
        #expect(abs(left.x - (160 - 45.6 + 12.8)) < 1e-9)
        #expect(abs(left.y - 170.4) < 1e-9)
        #expect(abs(right.x - 205.6) < 1e-9)
    }

    @Test func ledgeHandScalesFromDesignBox() {
        let box = PortraitFaceGeometry.ledgeHandPath(in: CGRect(x: 0, y: 0, width: 34, height: 26)).boundingBoxOfPath
        #expect(abs(box.minX - 2) < 0.01)
        #expect(abs(box.maxX - 32) < 0.01)
        #expect(box.minY >= 3.9 && box.maxY <= 23.1)
    }

    @Test func pathParserHandlesAllCommands() {
        let path = PortraitPathParser.path(from: "M 0 0 L 10 0 Q 10 10 0 10 C -2 8 -2 2 0 0 Z")
        #expect(path.boundingBoxOfPath.maxX == 10)
        #expect(path.boundingBoxOfPath.maxY == 10)
    }

    @Test func classicRect() {
        #expect(CloudSilhouettes.classicRect == CGRect(x: 0, y: 45.6, width: 320, height: 236.8))
    }

    @Test(arguments: [AgentCloudSilhouette.wide, .compact]) func fittedStaysInRectAndCentres(silhouette: AgentCloudSilhouette) {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 200)
        let box = CloudSilhouettes.fitted(silhouette, mirrored: false, in: rect).boundingBoxOfPath
        #expect(box.minX >= rect.minX - 0.01 && box.maxX <= rect.maxX + 0.01)
        #expect(box.minY >= rect.minY - 0.01 && box.maxY <= rect.maxY + 0.01)
        #expect(abs(box.midX - rect.midX) < 0.01 && abs(box.midY - rect.midY) < 0.01)
        let touchesWidth = abs(box.width - rect.width) < 0.01
        let touchesHeight = abs(box.height - rect.height) < 0.01
        #expect(touchesWidth || touchesHeight)
    }

    @Test func mirroringFlipsAboutCentre() {
        let rect = CGRect(x: 0, y: 0, width: 320, height: 240)
        let plain = CloudSilhouettes.fitted(.wide, mirrored: false, in: rect).boundingBoxOfPath
        let flipped = CloudSilhouettes.fitted(.wide, mirrored: true, in: rect).boundingBoxOfPath
        #expect(abs(plain.midX - flipped.midX) < 0.01)
        #expect(abs(plain.width - flipped.width) < 0.01)
    }
}

@Suite struct HairAndOutfitDataTests {
    private static let nonCloud = HelpiiPortraitHairstyle.allCases.filter { !$0.isCloud }
    private static let clouds = HelpiiPortraitHairstyle.allCases.filter(\.isCloud)

    @Test func cloudsHaveNoHair() {
        for style in Self.clouds {
            #expect(PortraitHairPieces.back(style, framing: .faceOnly).isEmpty)
            #expect(PortraitHairPieces.front(style).isEmpty)
        }
    }

    @Test func everyStyleHasFrontOrBackPieces() {
        for style in Self.nonCloud {
            let count = PortraitHairPieces.back(style, framing: .faceOnly).count + PortraitHairPieces.front(style).count
            #expect(count > 0, "\(style)")
        }
    }

    @Test func piecesAreFiniteNonEmptyPathsInsideAReasonableCanvas() {
        for style in Self.nonCloud {
            for piece in PortraitHairPieces.back(style, framing: .faceOnly) + PortraitHairPieces.front(style) {
                let box = piece.shape.cgPath.boundingBoxOfPath
                #expect(!box.isNull, "\(style)")
                #expect(box.minX > -200 && box.maxX < 520 && box.minY > -200 && box.maxY < 600, "\(style) \(box)")
            }
        }
    }

    @Test func packOutfitsHavePiecesAndBaseOutfitsDoNot() {
        for outfit in HelpiiPortraitOutfit.allCases {
            let pieces = PortraitHairPieces.outfit(outfit)
            let isBase = [HelpiiPortraitOutfit.classic, .hoodie, .dress, .overalls, .jacket].contains(outfit)
            #expect(pieces.isEmpty == isBase, "\(outfit)")
        }
    }

    @Test func cloudClubVariantsAreDistinct() {
        let texts = Self.clouds.filter { $0.pack == .cloudClub }.map(CloudSilhouettes.cloudClubPath)
        #expect(texts.count == 10)
        #expect(Set(texts).count == 10)
        for text in texts { #expect(!PortraitPathParser.path(from: text).boundingBoxOfPath.isNull) }
    }

    @Test func cloudClubFallsBackToCumulus() {
        #expect(CloudSilhouettes.cloudClubPath(.bob) == CloudSilhouettes.cloudClubPath(.cloudCumulus))
    }
}
