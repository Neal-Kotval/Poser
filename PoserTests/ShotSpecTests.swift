import Vision
import XCTest
import simd
import UIKit
@testable import Poser

final class ShotSpecTests: XCTestCase {
    func testLocalCoachTurnsMeasuredDifferencesIntoTips() throws {
        let box = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.7)
        let reference = ShotSpec(source: .pose3D, cameraHeightRatio: 0.5, distanceMeters: 2,
                                 pitchDegrees: 10, subjectYawDegrees: 170, subjectBox: box)
        let shot = ShotSpec(source: .pose3D, cameraHeightRatio: 0.9, distanceMeters: 3,
                            pitchDegrees: 0, subjectYawDegrees: 170, subjectBox: box)
        let tips = try XCTUnwrap(LocalShotCoach.tips(reference: reference, shot: shot, match: nil))
        XCTAssertEqual(tips.count, 3)
        XCTAssertTrue(tips[0].hasPrefix("Step closer"))
        XCTAssertTrue(tips[1].hasPrefix("Lower the phone"))
        XCTAssertEqual(tips[2], "Tilt the phone up about 10°.")
        XCTAssertEqual(LocalShotCoach.tips(reference: reference, shot: reference, match: nil), [])

        // 170° to -160° is a 30° turn, not 330°.
        let turned = ShotSpec(source: .pose3D, subjectYawDegrees: -160)
        XCTAssertEqual(LocalShotCoach.tips(reference: reference, shot: turned, match: nil),
                       ["Turn your body about 30° to your left."])

        let unmeasured = ShotSpec(source: .fallback)
        XCTAssertNil(LocalShotCoach.tips(reference: unmeasured, shot: unmeasured, match: nil))
    }

    func testLocalCoachAimsAtTheAdjustedLiveGuide() {
        let box = CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.4)
        let reference = ShotSpec(source: .fallback, subjectBox: box)
        let guide = PoseGuidePlacement(scale: 1, offset: CGSize(width: 0.15, height: 0))
        let onGuide = ShotSpec(source: .fallback, subjectBox: box.offsetBy(dx: 0.15, dy: 0))
        XCTAssertEqual(LocalShotCoach.tips(reference: reference, shot: onGuide, match: nil, guide: guide), [])
        XCTAssertEqual(LocalShotCoach.tips(reference: reference, shot: onGuide, match: nil),
                       ["Reframe so the subject sits further left in the photo."])
    }

    func testLocalCoachFlagsCutOffSubjectAndLight() {
        let reference = ShotSpec(source: .fallback, subjectBox: CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8))
        let cutOff = ShotSpec(source: .fallback, subjectBox: CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.8))
        let even = PhotoLight(backgroundStops: -2, blownBackground: 0, faceSideStops: 0)
        func light(_ stops: Double = -2, blown: Double = 0, face: Double? = 0) -> PhotoLight {
            PhotoLight(backgroundStops: stops, blownBackground: blown, faceSideStops: face)
        }
        func first(_ shot: ShotSpec, _ target: PhotoLight, _ current: PhotoLight) -> String? {
            LocalShotCoach.tips(reference: reference, shot: shot, match: nil,
                                referenceLight: target, shotLight: current)?.first
        }
        XCTAssertEqual(first(cutOff, even, even), "Leave some space at the bottom so nothing is cut off.")
        XCTAssertNil(first(reference, even, even))
        XCTAssertEqual(first(reference, even, light(blown: 0.4))?.hasPrefix("The background is too bright"), true)
        XCTAssertEqual(first(reference, even, light(-4))?.contains("much darker"), true)
        XCTAssertEqual(first(reference, light(face: 1.2), light(face: -1))?.contains("hits the left side"), true)
        XCTAssertNil(first(reference, light(face: 1.2), light(face: nil)))
    }

    func testPhotoLightMeasuresFaceSideAndIgnoresTheSubject() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { context in
            UIColor(white: 0.5, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
            UIColor.white.setFill()
            context.fill(CGRect(x: 90, y: 40, width: 60, height: 120))
            UIColor.black.setFill()
            context.fill(CGRect(x: 150, y: 40, width: 60, height: 120))
        }
        let face = CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.3)
        let light = try XCTUnwrap(PhotoLight.measure(image, outline: [], subjectBox: face, faceBox: face))
        XCTAssertGreaterThan(try XCTUnwrap(light.faceSideStops), 2)
        XCTAssertEqual(light.blownBackground, 0, accuracy: 0.01)
        XCTAssertEqual(light.backgroundStops, -2.2, accuracy: 0.3)
    }

    func testBundledFullBodyReferenceProducesOutlineOnDevice() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Person segmentation is unavailable in this simulator runtime")
        #else
        let reference = ReferenceCatalog.items[0]
        let image = try XCTUnwrap(reference.image)
        let estimate = await ShotSpecEstimator.estimate(image: image, imageData: reference.imageData)
        XCTAssertGreaterThan(estimate.spec.silhouette.count, 2, estimate.diagnostics.text)
        #endif
    }

    private let leftHip = SIMD3<Float>(0.1, 0, 0)
    private let rightHip = SIMD3<Float>(-0.1, 0, 0)
    private let leftAnkle = SIMD3<Float>(0.1, -0.8, 0)
    private let rightAnkle = SIMD3<Float>(-0.1, -0.8, 0)

    func testCaptureFrameKeepsLongSideOfTallCrop() {
        XCTAssertEqual(LensModel.captureFrame(containing: CGSize(width: 900, height: 1600)),
                       CGSize(width: 1200, height: 1600))
    }

    func testCroppedImageKeepsOriginalFocalLength() {
        let full = LensModel.focalLengthPixels(imageSize: CGSize(width: 3024, height: 4032), equivalentMM: 26)
        let square = LensModel.focalLengthPixels(imageSize: CGSize(width: 3024, height: 3024), equivalentMM: 26)
        XCTAssertEqual(full, 5040 * 26 / 43.27, accuracy: 0.5)
        XCTAssertEqual(square, full, accuracy: 0.5)
    }

    func testIntrinsicsRoundTrip() {
        let data = LensModel.intrinsicsData(width: 3024, height: 4032, focalPixels: 3028)
        XCTAssertEqual(LensModel.focalPixels(fromIntrinsics: data) ?? 0, 3028, accuracy: 0.01)
    }

    func testEyeLevelCameraInFrontOfSubject() {
        let placement = placement(camera: SIMD3(0, 0.62, 2.5))
        XCTAssertEqual(placement.heightRatio, 0.874, accuracy: 0.001)
        XCTAssertEqual(CameraHeightBucket(ratio: placement.heightRatio), .eye)
        XCTAssertEqual(placement.horizontalDistance, 2.5, accuracy: 0.001)
        XCTAssertEqual(placement.subjectYawDegrees, 0, accuracy: 0.01)
        XCTAssertEqual(placement.pitchDegrees, 0, accuracy: 0.01)
    }

    func testCrouchedCameraOnSubjectsLeft() {
        let placement = placement(camera: SIMD3(2, -0.4, 0))
        XCTAssertEqual(CameraHeightBucket(ratio: placement.heightRatio), .knee)
        XCTAssertEqual(placement.subjectYawDegrees, 90, accuracy: 0.01)
    }

    func testVisibleLongLegsSetTheGround() {
        let placement = placement(camera: SIMD3(0, 0, 2.5), ankleY: -1.0)
        XCTAssertEqual(placement.heightRatio, 1.081 / 1.8, accuracy: 0.001)
    }

    func testPitchComesFromCameraOrientation() {
        XCTAssertEqual(placement(camera: SIMD3(0, -0.5, 2.5), pitch: 12).pitchDegrees, 12, accuracy: 0.01)
        XCTAssertEqual(placement(camera: SIMD3(0, 0.5, 2.5), pitch: -8).pitchDegrees, -8, accuracy: 0.01)
    }

    func testCameraPoseInvertsCameraOriginMatrix() {
        let pose = cameraPose(position: SIMD3(0.3, 0.4, 2), pitch: 10)
        let recovered = BodyFrameGeometry.cameraPose(fromCameraOriginMatrix: pose.inverse)
        XCTAssertEqual(recovered.columns.3.z, 2, accuracy: 0.0001)
        XCTAssertEqual(recovered.columns.3.y, 0.4, accuracy: 0.0001)
    }

    func testPinholeDistance() {
        let distance = BodyFrameGeometry.pinholeDistance(focalPixels: 3028, subjectHeightMeters: 1.7,
                                                         visibleFraction: 0.955, spanPixels: 2016)
        XCTAssertEqual(distance ?? 0, 2.438, accuracy: 0.001)
    }

    func testFaceSizeProvidesApproximateDistanceForCroppedPortrait() {
        XCTAssertEqual(FaceDistanceEstimator.distance(focalPixels: 1000, imageWidth: 1000,
                                                      faceWidthFraction: 0.25) ?? 0,
                       0.64, accuracy: 0.001)
        XCTAssertNil(FaceDistanceEstimator.distance(focalPixels: 1000, imageWidth: 1000,
                                                    faceWidthFraction: 0.01))
    }

    func testCroppedReferenceStartsWithFaceDistanceAndAdjustableHeightAndTilt() {
        let setup = ReferenceStartingSetup(spec: ShotSpec(source: .fallback), faceDistanceMeters: 0.64)
        XCTAssertEqual(setup.distanceMeters, 0.64, accuracy: 0.001)
        XCTAssertEqual(setup.heightMeters, 1.5, accuracy: 0.001)
        XCTAssertEqual(setup.tiltDegrees, 0, accuracy: 0.001)
    }

    func testCroppedLegsDoNotSupportCameraPlacement() {
        let cropped: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.4, y: 0.2), .rightShoulder: CGPoint(x: 0.6, y: 0.2),
            .leftHip: CGPoint(x: 0.45, y: 0.6), .rightHip: CGPoint(x: 0.55, y: 0.6),
            .leftKnee: CGPoint(x: 0.45, y: 0.9), .rightKnee: CGPoint(x: 0.55, y: 0.9)
        ]
        XCTAssertFalse(Pose2DReader.hasFullBodyEvidence(cropped))
        var complete = cropped
        complete[.leftAnkle] = CGPoint(x: 0.44, y: 0.96)
        complete[.rightAnkle] = CGPoint(x: 0.56, y: 0.96)
        XCTAssertTrue(Pose2DReader.hasFullBodyEvidence(complete))
    }

    func testOneVisibleLegSupportsApproximateDistance() {
        let pose: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.12),
            .leftShoulder: CGPoint(x: 0.4, y: 0.25), .rightShoulder: CGPoint(x: 0.6, y: 0.25),
            .leftHip: CGPoint(x: 0.45, y: 0.54), .rightHip: CGPoint(x: 0.55, y: 0.54),
            .leftKnee: CGPoint(x: 0.44, y: 0.72), .leftAnkle: CGPoint(x: 0.43, y: 0.92)
        ]
        XCTAssertTrue(Pose2DReader.hasFullBodyEvidence(pose))
        XCTAssertTrue(Pose2DReader.hasUprightBodyEvidence(pose))
        XCTAssertEqual(Pose2DReader.noseToAnkle(pose) ?? 0, 0.8, accuracy: 0.001)
    }

    func testCroppedPortraitDoesNotClaim3DCameraGeometry() async throws {
        let portrait = try XCTUnwrap(UIImage(named: "InspirationPortrait"))
        let source = try XCTUnwrap(portrait.cgImage)
        let crop = CGRect(x: 0, y: 0, width: source.width, height: Int(Double(source.height) * 0.65))
        let croppedImage = UIImage(cgImage: try XCTUnwrap(source.cropping(to: crop)))
        let estimate = await ShotSpecEstimator.estimate(image: croppedImage)
        XCTAssertNotEqual(estimate.spec.source, .pose3D, estimate.diagnostics.text)
    }

    #if !targetEnvironment(simulator)
    func testBundledFullBodyReferenceProvidesCameraMeasurementsOnDevice() async throws {
        let portrait = try XCTUnwrap(UIImage(named: "InspirationPortrait"))
        let estimate = await ShotSpecEstimator.estimate(image: portrait)
        XCTAssertNotNil(estimate.spec.distanceMeters, estimate.diagnostics.text)
        XCTAssertNotNil(estimate.spec.cameraHeightRatio, estimate.diagnostics.text)
        XCTAssertNotNil(estimate.spec.pitchDegrees, estimate.diagnostics.text)
    }
    #endif

    func testSilhouetteSelectsPersonMatchedByPoseInsteadOfLongestContour() {
        let target = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.35, y: 0.1),
                      CGPoint(x: 0.35, y: 0.85), CGPoint(x: 0.1, y: 0.85)]
        let other = [CGPoint(x: 0.55, y: 0.1), CGPoint(x: 0.9, y: 0.1),
                     CGPoint(x: 0.9, y: 0.85), CGPoint(x: 0.75, y: 0.85),
                     CGPoint(x: 0.55, y: 0.85)]
        let selected = ShotSpecEstimator.selectSilhouette(
            contours: [other, target], personBox: CGRect(x: 0.14, y: 0.18, width: 0.16, height: 0.56))
        XCTAssertEqual(selected, target)
    }

    func testBestSilhouetteKeepsTheOutlineHoldingMoreOfTheBody() {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> [CGPoint] {
            [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)]
        }
        let joints = [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.3, y: 0.5), CGPoint(x: 0.3, y: 0.8)]
        let full = rect(0.2, 0.1, 0.2, 0.8), legless = rect(0.2, 0.1, 0.2, 0.5), stranger = rect(0.7, 0.1, 0.2, 0.8)
        let merged = rect(0.1, 0.1, 0.85, 0.8)
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: full, people: [legless], joints: joints), full)
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: [], people: [stranger, full], joints: joints), full)
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: merged, people: [stranger, full], joints: joints), full)
        let closeUp = rect(0.4, 0.05, 0.6, 0.9), bystander = rect(0.25, 0.15, 0.1, 0.7)
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: merged, people: [bystander, closeUp], joints: joints), closeUp)
        XCTAssertTrue(ShotSpecEstimator.bestSilhouette(combined: [], people: [stranger], joints: joints).isEmpty)
        XCTAssertTrue(ShotSpecEstimator.bestSilhouette(combined: [], people: [full, stranger], joints: []).isEmpty)
    }

    func testSilhouetteRejectsUnassociatedOrAmbiguousPeople() {
        let left = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.35, y: 0.1),
                    CGPoint(x: 0.35, y: 0.8), CGPoint(x: 0.1, y: 0.8)]
        let right = left.map { CGPoint(x: $0.x + 0.5, y: $0.y) }
        XCTAssertTrue(ShotSpecEstimator.selectSilhouette(contours: [left, right], personBox: nil).isEmpty)
        XCTAssertTrue(ShotSpecEstimator.selectSilhouette(
            contours: [left, right], personBox: CGRect(x: 0.38, y: 0.2, width: 0.12, height: 0.4)).isEmpty)
    }

    func test2DAnd3DGeometryMustDescribeSamePerson() {
        let body = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.75)
        XCTAssertTrue(Pose2DReader.boxesLikelySamePerson(body,
            CGRect(x: 0.08, y: 0.08, width: 0.25, height: 0.8)))
        XCTAssertFalse(Pose2DReader.boxesLikelySamePerson(body,
            CGRect(x: 0.65, y: 0.1, width: 0.2, height: 0.75)))
    }

    func testContradictoryDistanceEstimatesAreRejected() {
        XCTAssertTrue(BodyFrameGeometry.distancesAgree(vision: 2, pinhole: 2.2))
        XCTAssertFalse(BodyFrameGeometry.distancesAgree(vision: 2, pinhole: 5))
    }

    func testDepthMeasuredHeightKeepsMetricCameraDistance() {
        XCTAssertEqual(BodyFrameGeometry.scale(bodyHeight: 1.9, heightIsMeasured: true,
                                               assumedHeight: 1.7) ?? 0, 1)
        XCTAssertEqual(BodyFrameGeometry.scale(bodyHeight: 1.8, heightIsMeasured: false,
                                               assumedHeight: 1.7) ?? 0, 1.7 / 1.8, accuracy: 0.0001)
        XCTAssertNil(BodyFrameGeometry.scale(bodyHeight: 0, heightIsMeasured: true,
                                             assumedHeight: 1.7))
    }

    func testImpossibleCameraPlacementIsRejected() {
        let invalid = CameraPlacement(heightRatio: -0.2, horizontalDistance: 2,
                                      subjectYawDegrees: 0, pitchDegrees: 0)
        XCTAssertFalse(BodyFrameGeometry.isPlausible(invalid))
    }

    func testDistanceLabelRoundsToHalfUnits() {
        XCTAssertEqual(ShotSpec.formatDistance(1.93), "≈2 m (6.5 ft)")
    }

    func testShotGeometryUsesRelativeHeightAndAbsoluteDistance() {
        let spec = ShotSpec(source: .pose3D, cameraHeightRatio: 0.3, distanceMeters: 2.1,
                            pitchDegrees: 8, subjectHeightMeters: 1.6)
        let geometry = spec.shotGeometry(fallback: ShotGeometryEstimator.fallback(for: ShotRecipe.presets[0]))
        XCTAssertEqual(geometry.cameraHeightMeters, 0.48, accuracy: 0.001)
        XCTAssertEqual(geometry.distanceMeters, 2.0)
        XCTAssertEqual(geometry.tiltDegrees, 10)
        XCTAssertEqual(geometry.heightLabel, "Knee height")
        XCTAssertEqual(geometry.adjustmentLabel, "Knee height")
        XCTAssertTrue(geometry.inferredFromPose)
    }

    func test2DShotSpecDisplaysOnlyEstimatedDistance() {
        let spec = ShotSpec(source: .pose2D, distanceMeters: 2.1)
        let fallback = ShotGeometryEstimator.fallback(for: ShotRecipe.presets[0])
        let geometry = spec.shotGeometry(fallback: fallback)
        XCTAssertEqual(geometry.distanceLabel, "Stand ≈2 m (7 ft) away")
        XCTAssertEqual(geometry.adjustmentLabel, "Height not measured")
        XCTAssertEqual(geometry.angleLabel, "Match background lines")
        XCTAssertEqual(geometry.heightLabel, "Camera height unknown")
        XCTAssertNotNil(geometry.spec)
    }

    func testFallbackShotSpecKeepsOutlineWithoutInventingMeasurements() {
        let outline = [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.7, y: 0.2),
                       CGPoint(x: 0.7, y: 0.8), CGPoint(x: 0.3, y: 0.8)]
        let spec = ShotSpec(source: .fallback, silhouette: outline)
        let geometry = spec.shotGeometry(fallback: ShotGeometryEstimator.fallback(for: ShotRecipe.presets[0]))
        XCTAssertEqual(geometry.spec?.silhouette, outline)
        XCTAssertNil(geometry.spec?.cameraHeightMeters)
        XCTAssertNil(geometry.spec?.distanceMeters)
        XCTAssertEqual(geometry.adjustmentLabel, "Height not measured")
    }

    private func placement(camera: SIMD3<Float>, pitch: Float = 0, ankleY: Float = -0.8) -> CameraPlacement {
        BodyFrameGeometry.placement(cameraPose: cameraPose(position: camera, pitch: pitch),
                                    leftHip: leftHip, rightHip: rightHip,
                                    leftAnkle: SIMD3(leftAnkle.x, ankleY, leftAnkle.z),
                                    rightAnkle: SIMD3(rightAnkle.x, ankleY, rightAnkle.z),
                                    bodyHeight: 1.8)
    }

    /// A camera looking down -z, tilted up by `pitch` degrees.
    private func cameraPose(position: SIMD3<Float>, pitch: Float) -> simd_float4x4 {
        let angle = pitch * .pi / 180
        return simd_float4x4(columns: (
            SIMD4(1, 0, 0, 0),
            SIMD4(0, cos(angle), sin(angle), 0),
            SIMD4(0, -sin(angle), cos(angle), 0),
            SIMD4(position.x, position.y, position.z, 1)
        ))
    }

    func testFinishingTipNamesTheDetailThatDiffers() {
        let coffee = PhotoDetails(smiling: true, hands: .touchingFaceOrHair, prop: .cup)
        let pockets = PhotoDetails(smiling: false, hands: .inPockets)
        let smile = PhotoDetails(smiling: true, hands: .inPockets)
        XCTAssertEqual(PhotoDetails.tip(reference: coffee, shot: pockets), "Ask them to hold a cup")
        XCTAssertEqual(PhotoDetails.tip(reference: pockets, shot: coffee), "Ask them to put a hand in their pocket")
        XCTAssertEqual(PhotoDetails.tip(reference: smile, shot: pockets), "Ask them to smile")
        XCTAssertEqual(PhotoDetails.tip(reference: pockets, shot: smile), "Ask them to relax their smile")
    }

    func testFinishingTipStaysQuietWhenUnsureOrMatching() {
        let pockets = PhotoDetails(smiling: false, hands: .inPockets)
        XCTAssertNil(PhotoDetails.tip(reference: pockets, shot: pockets))
        XCTAssertNil(PhotoDetails.tip(reference: pockets, shot: PhotoDetails()))
        XCTAssertNil(PhotoDetails.tip(reference: PhotoDetails(), shot: pockets))
        XCTAssertNil(PhotoDetails.tip(reference: PhotoDetails(hands: .other), shot: pockets))
    }

    func testFinishingTipCorrectsGazeOnlyWhenBothAreClear() {
        let camera = PhotoDetails(looksAtCamera: true)
        let away = PhotoDetails(looksAtCamera: false)
        XCTAssertEqual(PhotoDetails.tip(reference: camera, shot: away), "Ask them to look at the camera")
        XCTAssertEqual(PhotoDetails.tip(reference: away, shot: camera), "Ask them to look away from the camera")
        XCTAssertNil(PhotoDetails.tip(reference: camera, shot: PhotoDetails()))
    }

    func testADetailShowsOnceAfterThePoseSettles() {
        var tips = DetailTips()
        let start = Date()
        func check(_ seconds: Double, matched: Bool = true) -> Bool { tips.shouldCheck(isMatched: matched, now: start.addingTimeInterval(seconds)) }
        func shown(_ seconds: Double) -> String? { tips.current(now: start.addingTimeInterval(seconds)) }
        XCTAssertFalse(check(0), "They may still be moving")
        XCTAssertTrue(check(1))
        XCTAssertFalse(check(1.1), "One look is enough while they hold the pose")
        XCTAssertNil(shown(1.1), "Taking the shot never waits for the look")
        XCTAssertTrue(tips.found("Ask them to smile"))
        XCTAssertNil(shown(2), "One look can be wrong")
        XCTAssertFalse(tips.found("Ask them to smile"))
        XCTAssertEqual(shown(3), "Ask them to smile")
        XCTAssertEqual(shown(8), "Ask them to smile")
        XCTAssertNil(shown(9.5))
        XCTAssertFalse(check(12, matched: false))
        XCTAssertFalse(check(13))
        XCTAssertTrue(check(14))
        XCTAssertFalse(tips.found("Ask them to smile"))
        XCTAssertNil(shown(15), "Already asked")
        XCTAssertTrue(tips.found("Ask them to hold a cup"))
        XCTAssertFalse(tips.found("Ask them to look at the camera"))
        XCTAssertNil(shown(15), "The two looks disagree")
        XCTAssertFalse(check(16, matched: false))
        XCTAssertFalse(tips.found("Ask them to hold a cup"))
        XCTAssertNil(shown(16), "They moved on before the look finished")
    }

    func testHandTipStaysQuietWhenTheWristIsAlreadyThere() {
        let pockets = PhotoDetails(hands: .inPockets)
        XCTAssertNil(PhotoDetails.tip(reference: pockets, shot: PhotoDetails(hands: .other, wristGaps: [.inPockets: 0.2])))
        XCTAssertNotNil(PhotoDetails.tip(reference: pockets, shot: PhotoDetails(hands: .other, wristGaps: [.inPockets: 0.9])))
    }

    /// Someone standing in the middle of a photo with their left hand held out toward the camera.
    private var standing: [Double] {
        [0.6, 0.3, 0, 0.4, 0.3, 0, 0.62, 0.42, 0.1, 0.38, 0.42, 0, 0.55, 0.4, 0.35, 0.38, 0.53, 0,
         0.56, 0.52, 0, 0.44, 0.52, 0, 0.56, 0.7, 0.05, 0.44, 0.7, 0.05, 0.56, 0.88, 0, 0.44, 0.88, 0, 0.5, 0.2, 0.02, 0.45]
    }

    func testPoseBodyKeepsThePhotosJointsAndDepth() throws {
        let photo = try XCTUnwrap(Body3D(values: standing))
        let placed = photo.moved { CGPoint(x: $0.x * 300 + 20, y: $0.y * 400 + 10) }
        XCTAssertEqual(placed.pointsPerMeter, 180, accuracy: 0.01)
        let body = PoseBody(placed)
        for (joint, point) in photo.points {
            let drawn = try XCTUnwrap(body.joints[joint])
            XCTAssertEqual(CGFloat(drawn.x * body.pointsPerMeter), point.x * 300 + 20, accuracy: 0.01)
            XCTAssertEqual(CGFloat(-drawn.y * body.pointsPerMeter), point.y * 400 + 10, accuracy: 0.01)
        }
        XCTAssertEqual(body.joints[.leftWrist]!.z, 0.35)
        XCTAssertNil(Body3D(values: Array(standing.dropLast())))

        let drawn = try XCTUnwrap(PoseBodyRenderer.shared?.render([placed], focus: [.leftArm], in: CGSize(width: 340, height: 420), scale: 2))
        XCTAssertEqual(CGFloat(drawn.image.width), drawn.frame.width * 2, accuracy: 0.01)
        XCTAssertLessThan(drawn.frame.maxY, 420)
    }

    func testWhoeverThePhotoShowsInFrontCoversTheOther() throws {
        let one = try XCTUnwrap(Body3D(values: standing))
        // The same person a little to the right and slightly smaller, so size says they are behind.
        let other = one.moved { CGPoint(x: $0.x * 0.97 + 0.08, y: $0.y * 0.97) }
        let size = CGSize(width: 300, height: 400)
        func photo(_ parts: [(UIColor, CGRect)]) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { context in
                UIColor(white: Body3D.blank, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                for (color, area) in parts { color.setFill(); context.fill(area) }
            }
        }
        let left = CGRect(x: 60, y: 60, width: 150, height: 320), right = CGRect(x: 120, y: 60, width: 160, height: 320)
        let hidden = CGRect(x: 60, y: 60, width: 60, height: 320), hiddenRight = CGRect(x: 210, y: 60, width: 70, height: 320)
        let rightInFront = Body3D.sideBySide([one, other], alone: [photo([(.blue, hidden)]), photo([(.red, right)])])
        let leftInFront = Body3D.sideBySide([one, other], alone: [photo([(.blue, left)]), photo([(.red, hiddenRight)])])
        XCTAssertGreaterThan(try XCTUnwrap(rightInFront[1].ahead), try XCTUnwrap(leftInFront[1].ahead))

        /// Whether pink is what shows in the middle of where the two chests overlap.
        func isPink(_ pair: [Body3D]) throws -> Bool {
            let placed = pair.map { $0.moved { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
            let drawn = try XCTUnwrap(PoseBodyRenderer.shared?.render(placed, pink: [1], in: size, scale: 1))
            let spot = CGPoint(x: (placed[0].middle.x + placed[1].middle.x) / 2 - drawn.frame.minX, y: placed[0].middle.y - drawn.frame.minY)
            let bytes = try XCTUnwrap(drawn.image.dataProvider?.data as Data?), index = Int(spot.y) * drawn.image.bytesPerRow + Int(spot.x) * 4
            return bytes[index] > bytes[index + 2]
        }
        XCTAssertTrue(try isPink(rightInFront))
        XCTAssertFalse(try isPink(leftInFront))
    }

    func testAFewStrayPixelsDoNotBringSomeoneFartherAwayForward() throws {
        let one = try XCTUnwrap(Body3D(values: standing)), other = one.moved { CGPoint(x: $0.x * 0.82 + 0.13, y: $0.y * 0.82 + 0.05) }
        func alone(_ area: CGRect) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { context in
                UIColor(white: Body3D.blank, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
                UIColor.red.setFill()
                context.fill(area)
            }
        }
        let blank = alone(.zero), middle = CGPoint(x: (one.middle.x + other.middle.x) / 2 * 300, y: one.middle.y * 400)
        func ahead(_ side: CGFloat) throws -> Float {
            try XCTUnwrap(Body3D.sideBySide([one, other], alone: [blank, alone(CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side))])[1].ahead)
        }
        XCTAssertLessThan(try ahead(15), -0.4)
        XCTAssertGreaterThan(try ahead(60), -0.2, "but the photo wins when it clearly shows them in front")
    }

    func testAHandOnSomeoneIsInFrontOfThemAndBelongsToOnePerson() throws {
        let one = try XCTUnwrap(Body3D(values: standing)), other = one.moved { CGPoint(x: $0.x + 0.1, y: $0.y) }
        let blank = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { context in
            UIColor(white: Body3D.blank, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        func ahead(_ hands: [[PoseJoint: CGPoint]]) throws -> Float {
            try XCTUnwrap(Body3D.sideBySide([one, other], alone: [blank, blank], hands: hands)[1].ahead)
        }
        XCTAssertEqual(try ahead([[:], [:]]), 0, accuracy: 0.03)
        XCTAssertGreaterThan(try ahead([[:], [.rightWrist: other.points[.rightWrist]!]]), 0.03, "their hand is on the left one's hip")
    }

    func testAHandFarFromEveryWristGoesToTheArmItMostLikelyBelongsTo() throws {
        let one = try XCTUnwrap(Body3D(values: standing)), other = one.moved { CGPoint(x: $0.x + 0.2, y: $0.y) }
        func missed(_ spot: CGPoint, _ side: VNChirality = .unknown, seen: [Body3D] = []) -> [[PoseJoint: CGPoint]] {
            HandReader.missed([(wrist: spot, middle: spot, side: side)], by: [one, other], seen: seen.map(\.points), aspect: 0.75)
        }
        XCTAssertEqual(missed(other.points[.leftWrist]!), [[:], [:]], "that arm is right already")
        let shoulder = one.points[.leftShoulder]!
        XCTAssertEqual(missed(shoulder), [[.leftWrist: shoulder], [:]])
        XCTAssertEqual(missed(shoulder, .right).flatMap(\.keys), [.rightWrist], "a right hand")
        XCTAssertEqual(missed(shoulder, .left, seen: [one]), [[:], [.leftWrist: shoulder]], "Vision sees both of the first one's arms where they are")
        XCTAssertEqual(missed(CGPoint(x: 0.5, y: -2)), [[:], [:]], "out of everyone's reach")
    }

    func testLegsAreOnlyDrawnWhenThePhotoShowsSome() throws {
        let body = try XCTUnwrap(Body3D(values: standing))
        XCTAssertTrue(body.trimmed { $0.y < 0.72 }.hiddenLegs.isEmpty, "tall grass hides only the feet")
        let atTable = body.trimmed { $0.y < 0.47 }
        XCTAssertEqual(atTable.hiddenLegs, [.leftHip, .rightHip])
        XCTAssertEqual(atTable.backShown, 0.75, accuracy: 0.06)
        XCTAssertFalse(PoseBody(atTable).tubes.contains { $0.part == .leftLeg || $0.part == .rightLeg })
        XCTAssertEqual(body.trimmed { _ in false }, body, "an outline of someone else changes nothing")
    }

    func testLimbsEndWhereThePhotoStopsShowingThem() throws {
        let body = try XCTUnwrap(Body3D(values: standing))
        func lowest(_ drawn: PoseBody, _ part: PoseBody.Part) throws -> Float {
            try XCTUnwrap(drawn.tubes.filter { $0.part == part }.map { -min($0.a.y, $0.b.y) * drawn.pointsPerMeter }.max())
        }
        let cropped = body.trimmed { $0.y < 0.75 }
        XCTAssertEqual(try lowest(PoseBody(body), .leftLeg), 0.88, accuracy: 0.01)
        XCTAssertEqual(try lowest(PoseBody(cropped), .leftLeg), 0.75, accuracy: 0.03)
        XCTAssertEqual(try lowest(PoseBody(cropped, showing: [.leftLeg]), .leftLeg), 0.88, accuracy: 0.01, "a leg to fix is drawn whole")
        XCTAssertFalse(PoseBody(body.trimmed { $0.y < 0.6 }).tubes.contains { $0.part == .leftLeg }, "no stumps")

        func outline(from left: CGFloat) -> [CGPoint] {
            [CGPoint(x: left, y: 0.1), CGPoint(x: 0.7, y: 0.1), CGPoint(x: 0.7, y: 0.95), CGPoint(x: left, y: 0.95)]
        }
        func hasRightArm(_ seen: Set<PoseJoint>?, hands: [PoseJoint: CGPoint] = [:], from left: CGFloat) -> Bool {
            let shown = body.withoutHiddenArm(seen: seen, hands: hands, outline: outline(from: left), aspect: 0.75)
            return PoseBody(shown).tubes.contains { $0.part == .rightArm }
        }
        XCTAssertFalse(hasRightArm([.leftElbow], from: 0.42), "nothing but background there")
        XCTAssertFalse(hasRightArm(nil, hands: [.leftWrist: CGPoint(x: 0.55, y: 0.4)], from: 0.42))
        XCTAssertTrue(hasRightArm([.leftElbow], from: 0.3), "it is on the person")
        XCTAssertTrue(hasRightArm([.leftElbow, .rightWrist], from: 0.42), "Vision sees it")
        XCTAssertTrue(hasRightArm([], from: 0.42), "Vision saw neither arm, so that says nothing")
    }

    func testBodyUsesVisionsSidesAndSpotsAnotherPerson() throws {
        let body = try XCTUnwrap(Body3D(values: standing))
        XCTAssertEqual(body.named(like: body.points, aspect: 0.75), body)
        var mirrored = body.points
        for (left, right) in [(PoseJoint.leftShoulder, PoseJoint.rightShoulder), (.leftElbow, .rightElbow), (.leftWrist, .rightWrist)] {
            (mirrored[left], mirrored[right]) = (mirrored[right], mirrored[left])
        }
        mirrored = mirrored.filter { [.leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist].contains($0.key) }
        XCTAssertEqual(body.named(like: mirrored, aspect: 0.75).depth[.rightWrist], 0.35)
        let passerby = body.points.mapValues { CGPoint(x: $0.x * 0.2 + 0.8, y: $0.y * 0.2 + 0.4) }
        XCTAssertGreaterThan(body.miss(passerby, aspect: 0.75), 0.15)
        XCTAssertEqual(body.miss([:], aspect: 0.75), .infinity)
    }

    func testEveryLibraryPhotoHasABody() {
        XCTAssertFalse(ReferenceCatalog.items.isEmpty)
        XCTAssertEqual(ReferenceCatalog.items.filter { $0.body == nil }.map(\.assetName), [])
    }

    func testStickersStartFromAnUprightPhoto() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let sideways = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
        }
        let photo = UIImage(cgImage: try XCTUnwrap(sideways.cgImage), scale: 1, orientation: .right)
        let upright = try XCTUnwrap(photo.uprightCIImage)
        XCTAssertEqual(upright.extent.size, photo.size)
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(upright, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 10, y: 35, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        XCTAssertGreaterThan(pixel[0], 200, "the photo's left edge belongs at the top")
    }

    @MainActor func testAFigureShowsEvenWithTooLittleToCoachOn() throws {
        var spec = ShotSpec(source: .fallback, subjectBox: CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8))
        // Only the head is in the photo.
        spec.body = Body3D(values: standing)?.moved { CGPoint(x: $0.x, y: $0.y + 0.75) }
        let recipe = ShotRecipe.presets[0]
        let analysis = PhotoAnalysis(labels: [], subjectPoint: nil, hasPerson: true, poseSkeleton: nil, faceDistanceMeters: nil,
                                     subjectBox: spec.subjectBox, geometry: ShotGeometryEstimator.fallback(for: recipe), shotSpec: spec,
                                     summary: "", recipe: recipe, light: nil, torsoJoints: [:])
        let camera = CameraModel()
        camera.configure(analysis)
        XCTAssertEqual(camera.guides.count, 1)
        XCTAssertEqual(camera.instruction.kind, .checkSetup, "nothing claims to be coaching")
    }

    @MainActor func testShotsTakenInARowAllArrive() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Uses the simulator's sample photo")
        #else
        let camera = CameraModel()
        camera.start()
        camera.finderSize = CGSize(width: 200, height: 400)
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { _ in }
        let arrived = expectation(description: "every photo")
        arrived.expectedFulfillmentCount = 3
        var order: [Int] = []
        for number in 0..<3 {
            XCTAssertTrue(camera.canShoot)
            var showed = false
            camera.capture(sample: photo) { print in
                XCTAssertEqual(print.size.width / print.size.height, 0.5, accuracy: 0.01)
                showed = true
            } completion: { image in
                XCTAssertTrue(showed, "the live picture doesn't wait for the photo")
                XCTAssertEqual(image.size.width / image.size.height, 0.5, accuracy: 0.01)
                order.append(number)
                arrived.fulfill()
            }
        }
        await fulfillment(of: [arrived], timeout: 5)
        XCTAssertEqual(order, [0, 1, 2])
        XCTAssertEqual(camera.photosDeveloping, 0)
        #endif
    }

    @MainActor func testZoomStaysInRangeAndFocusPointsTurnWithTheSensor() {
        let camera = CameraModel()
        camera.setZoom(0.1)
        XCTAssertEqual(camera.zoom, camera.minZoom)
        camera.setZoom(9)
        XCTAssertEqual(camera.zoom, 5)
        XCTAssertEqual(CameraModel.sensorPoint(CGPoint(x: 1, y: 0)), .zero, "upright top right is the sensor's top left")
        XCTAssertEqual(CameraModel.sensorPoint(CGPoint(x: 0.25, y: 0.1)), CGPoint(x: 0.1, y: 0.75))
    }

    func testThePhoneReadsABodyFromAPhoto() throws {
        // A library photo whose pose is known, read as if it had been imported.
        let asset = try XCTUnwrap(ReferenceCatalog.items.first { $0.assetName == "dupe-eda677e5-2d68-4c64-adaf-800c7c83556f" }), known = try XCTUnwrap(asset.body)
        let photo = try XCTUnwrap(asset.image?.uprightCIImage), aspect = photo.extent.width / photo.extent.height
        let xs = known.visible.values.map(\.x), ys = known.visible.values.map(\.y) + [known.head.y]
        let person = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -0.03, dy: -0.04)
        let read = try XCTUnwrap(BodyReader.read(photo, person: person))
        XCTAssertLessThan(read.miss(known.points, aspect: aspect), 0.05)
        XCTAssertEqual(read.pointsPerMeter / known.pointsPerMeter, 1, accuracy: 0.25)
    }

    @MainActor
    func testAnImportGetsTheLibrarysPose() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("The large body model only runs on a phone")
        #else
        try XCTSkipIf(Bundle.main.url(forResource: "BodyFeatures", withExtension: "mlmodelc", subdirectory: "BodyModels") == nil,
                      "The large body model isn't in this build")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InspirationStore(folder: folder)
        // The small model puts a joint of each of these at least 20% of the body away.
        for name in ["dupe-83f63601-01cf-4584-b9c4-361c2e1fb6a3", "dupe-3c9fd212-57e9-4d12-beb7-90a77bdc37ee", "dupe-e6d7cb4f-2566-4a5c-826a-caee11149f0f"] {
            let asset = try XCTUnwrap(ReferenceCatalog.items.first { $0.assetName == name }), known = try XCTUnwrap(asset.body)
            let item = try store.add(try XCTUnwrap(asset.image), source: .photoLibrary)
            let photo = try XCTUnwrap(store.image(for: item))
            let start = Date()
            let read = try await AnalysisService.analyze(photo)
            let body = try XCTUnwrap(read.shotSpec.body), miss = body.miss(known.points, aspect: photo.size.width / photo.size.height)
            print("[import] \(name) miss \(miss) seconds \(Date().timeIntervalSince(start)) cutout \(ImportedStickers.sticker(for: photo) != nil)")
            XCTAssertLessThan(miss, 0.02, name)
        }
        #endif
    }
}

final class DuoTests: XCTestCase {
    func testWideTilesGetTheirOwnRow() {
        XCTAssertEqual(PoseWall.rows([]), [])
        XCTAssertEqual(PoseWall.rows([false, false, false, false, false]), [[0, 1, 2, 3], [4]])
        XCTAssertEqual(PoseWall.rows([true, false, false, true]), [[0], [1, 2], [3]])
        XCTAssertEqual(PoseWall.rows([false, true, false]), [[1], [0, 2]], "a tile without a neighbor waits for one")
        let mixed = [false, true, true, false, false, false, true, false, false, false]
        XCTAssertEqual(PoseWall.rows(mixed).flatMap { $0 }.sorted(), Array(mixed.indices))
    }

    @MainActor func testAPairGetsTwoFigures() throws {
        let asset = try XCTUnwrap(ReferenceCatalog.items.first(where: \.isDuo))
        let pair = try XCTUnwrap(asset.pair)
        XCTAssertLessThan(try XCTUnwrap(pair[0].head).x, try XCTUnwrap(pair[1].head).x)
        let recipe = ShotRecipe.presets[0]
        let specs = pair.map { body in
            var spec = ShotSpec(source: .fallback, subjectBox: body.box(aspect: 0.75))
            spec.body = body
            return spec
        }
        var analysis = PhotoAnalysis(labels: [], subjectPoint: nil, hasPerson: true, poseSkeleton: nil, faceDistanceMeters: nil,
                                     subjectBox: specs[0].subjectBox, geometry: ShotGeometryEstimator.fallback(for: recipe), shotSpec: specs[0],
                                     summary: "", recipe: recipe, light: nil, torsoJoints: [:])
        analysis.partner = specs[1]
        let camera = CameraModel()
        camera.configure(analysis)
        XCTAssertEqual(camera.guides.count, 2)
        analysis.partner?.body = nil
        let blind = CameraModel()
        blind.configure(analysis)
        XCTAssertTrue(blind.guides.isEmpty, "coaching only one of two would be wrong")
    }

    @MainActor func testADuoShotRemembersWhoWasPeeled() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asset = try XCTUnwrap(ReferenceCatalog.items.first(where: \.isDuo))
        let photo = try XCTUnwrap(asset.preview)
        let store = ShootStore(folder: folder)
        let shot = try store.add(photo: photo, reference: photo, referenceID: asset.id, createdAt: .now, pair: asset.pair)
        XCTAssertTrue(shot.isDuo)
        XCTAssertEqual(store.stickerURL(for: shot), store.photoURL(for: shot))
        try store.peel(1, of: shot)
        let peeled = try XCTUnwrap(ShootStore(folder: folder).shots.first)
        XCTAssertEqual(peeled.peeled, 1)
        XCTAssertEqual(store.stickerURL(for: peeled).fragment, "1")
        XCTAssertEqual(store.stickerURL(for: peeled).path, store.photoURL(for: peeled).path)
    }
}
