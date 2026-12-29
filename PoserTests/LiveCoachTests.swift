import XCTest
import UIKit
import simd
@testable import Poser

final class LiveCoachTests: XCTestCase {
    func testAFigureLandsExactlyOnTheSameBodyElsewhere() throws {
        let body = try XCTUnwrap(Body3D(values: (0..<Body3D.valueCount).map { 0.1 + Double($0 % 7) / 10 }))
        let there = body.moved { CGPoint(x: $0.x * 300 - 20, y: $0.y * 300 + 40) }
        let here = body.moved { CGPoint(x: $0.x * 450 + 7, y: $0.y * 450 - 90) }
        let fit = there.fit(onto: here)
        for (joint, point) in there.points {
            let target = try XCTUnwrap(here.points[joint])
            XCTAssertEqual(point.x * fit.scale + fit.offset.width, target.x, accuracy: 0.001)
            XCTAssertEqual(point.y * fit.scale + fit.offset.height, target.y, accuracy: 0.001)
        }
    }

    func testCaptureKeepsViewfinderAspectForRotatedPhotos() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80), format: format).image { context in
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        let portrait = UIImage(cgImage: try XCTUnwrap(landscape.cgImage), scale: 1, orientation: .right)
        let capture = CameraModel.crop(portrait, aspect: 0.5)
        XCTAssertEqual(capture.size, CGSize(width: 60, height: 120))
        XCTAssertEqual(capture.imageOrientation, .up)
    }

    func testLimbCorrectionIdentifiesThePersonAndTheHighlightedJoint() throws {
        let pose = PoseSkeleton.example(for: ShotRecipe.presets[1])
        let elbow = try XCTUnwrap(pose[.leftElbow])
        var points = pose.points
        points[.leftWrist] = CGPoint(x: elbow.x, y: elbow.y - 0.24)
        let target = ShotSpec(source: .pose2D, subjectBox: box)
        let coach = LiveCoach(spec: target, referencePose: pose, switchAfter: 2)
        var live = reading()
        live.pose = pose
        XCTAssertEqual(coach.update(reading: live, pitchDegrees: 0, rollDegrees: 0).kind, .hold)
        live.pose = PoseSkeleton(points: points)
        XCTAssertEqual(coach.update(reading: live, pitchDegrees: 0, rollDegrees: 0).kind, .hold)
        let correction = coach.update(reading: live, pitchDegrees: 0, rollDegrees: 0)
        XCTAssertEqual(correction.correction, .leftWrist)
        XCTAssertEqual(correction.shootText, "Ask them to lower their left arm")
    }

    func testGuideSnapsToCenterAndKeepsItsScale() {
        let base = CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.4)
        let result = PoseGuideSnapping.snap(.init(scale: 1.2, offset: CGSize(width: 0.19, height: 0.09)),
                                           base: base, viewport: CGRect(x: 0, y: 0, width: 1, height: 1),
                                           threshold: CGSize(width: 0.02, height: 0.02))
        let box = result.placement.applying(to: base)
        XCTAssertEqual(box.midX, 0.5, accuracy: 0.0001)
        XCTAssertEqual(box.midY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(result.placement.scale, 1.2)
        XCTAssertEqual(result.lines, .init(vertical: 0.5, horizontal: 0.5))
    }

    func testGuideSnapsOutlineEdgesToPreviewMargins() {
        let base = CGRect(x: 0.1, y: 0.3, width: 0.2, height: 0.3)
        let viewport = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        for (offset, edge) in [(CGFloat(-0.04), CGFloat(0.05)), (CGFloat(0.64), CGFloat(0.95))] {
            let result = PoseGuideSnapping.snap(.init(offset: CGSize(width: offset, height: 0.34)),
                                               base: base, viewport: viewport,
                                               threshold: CGSize(width: 0.02, height: 0.02))
            let box = result.placement.applying(to: base)
            XCTAssertEqual(offset < 0 ? box.minX : box.maxX, edge, accuracy: 0.0001)
            XCTAssertEqual(box.maxY, viewport.maxY, accuracy: 0.0001)
            XCTAssertEqual(result.lines.vertical ?? .nan, edge, accuracy: 0.0001)
            XCTAssertEqual(result.lines.horizontal, viewport.maxY)
        }
    }

    func testGuideSnapHasReleaseZoneAndAllowsFreeMovement() {
        let base = CGRect(x: 0.4, y: 0.3, width: 0.2, height: 0.4)
        let viewport = CGRect(x: 0, y: 0, width: 1, height: 1)
        let threshold = CGSize(width: 0.02, height: 0.02)
        let near = PoseGuidePlacement(offset: CGSize(width: 0.03, height: 0.1))
        let free = PoseGuideSnapping.snap(near, base: base, viewport: viewport, threshold: threshold)
        XCTAssertEqual(free.placement, near)
        XCTAssertNil(free.lines.vertical)
        let retained = PoseGuideSnapping.snap(near, base: base, viewport: viewport, threshold: threshold,
                                              retaining: .init(vertical: 0.5))
        XCTAssertEqual(retained.placement.applying(to: base).midX, 0.5, accuracy: 0.0001)
        let far = PoseGuidePlacement(offset: CGSize(width: 0.05, height: 0.1))
        let released = PoseGuideSnapping.snap(far, base: base, viewport: viewport, threshold: threshold,
                                              retaining: .init(vertical: 0.5))
        XCTAssertEqual(released.placement, far)
        XCTAssertNil(released.lines.vertical)
    }

    func testGuidePlacementMovesAndScalesOutlineWithoutChangingItsShape() throws {
        let points = [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.6, y: 0.2),
                      CGPoint(x: 0.6, y: 0.8), CGPoint(x: 0.3, y: 0.8)]
        let placement = PoseGuidePlacement(scale: 1.5, offset: CGSize(width: 0.1, height: -0.05))
        let bounds = try XCTUnwrap(FrameMapping.boundingBox(of: placement.applying(to: points)))
        XCTAssertEqual(bounds.midX, 0.55, accuracy: 0.0001)
        XCTAssertEqual(bounds.midY, 0.45, accuracy: 0.0001)
        XCTAssertEqual(bounds.width, 0.45, accuracy: 0.0001)
        XCTAssertEqual(bounds.height, 0.9, accuracy: 0.0001)
        let constrained = PoseGuidePlacement(scale: 99, offset: CGSize(width: 20, height: -20))
            .constrained(baseBounds: CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.6),
                         visibleBounds: CGRect(x: 0.2, y: 0, width: 0.6, height: 1))
        XCTAssertEqual(constrained.scale, 2.5)
        XCTAssertEqual(constrained.offset.width + 0.45, 0.8, accuracy: 0.0001)
        XCTAssertEqual(constrained.offset.height + 0.5, 0, accuracy: 0.0001)
    }

    func testGuideDragMappingAccountsForAspectFillCropping() {
        let size = CGSize(width: 393, height: 800)
        let point = CGPoint(x: 0.35, y: 0.6)
        let rendered = FrameMapping.viewPoint(point, frameAspect: 0.75, viewSize: size)
        let restored = FrameMapping.framePoint(rendered, frameAspect: 0.75, viewSize: size)
        XCTAssertEqual(restored.x, point.x, accuracy: 0.0001)
        XCTAssertEqual(restored.y, point.y, accuracy: 0.0001)
        let delta = FrameMapping.frameTranslation(CGSize(width: 60, height: -80), frameAspect: 0.75, viewSize: size)
        let moved = FrameMapping.viewPoint(CGPoint(x: point.x + delta.width, y: point.y + delta.height),
                                           frameAspect: 0.75, viewSize: size)
        XCTAssertEqual(moved.x - rendered.x, 60, accuracy: 0.0001)
        XCTAssertEqual(moved.y - rendered.y, -80, accuracy: 0.0001)
    }

    func testCoachFramingFollowsAdjustedGuide() throws {
        let outline = [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.6, y: 0.2),
                       CGPoint(x: 0.6, y: 0.8), CGPoint(x: 0.3, y: 0.8)]
        let placement = PoseGuidePlacement(scale: 0.8, offset: CGSize(width: 0.15, height: 0.04))
        let mapped = FrameMapping.mapOutline(outline, fromAspect: 0.75, intoAspect: 0.75)
        let live = placement.applying(to: mapped)
        let spec = ShotSpec(source: .fallback, subjectBox: CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.6),
                            silhouette: outline, imageAspect: 0.75)
        let pose = PoseSkeleton(points: [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.3, y: 0.25), .rightShoulder: CGPoint(x: 0.7, y: 0.25),
            .leftElbow: CGPoint(x: 0.2, y: 0.4), .rightElbow: CGPoint(x: 0.8, y: 0.4),
            .leftKnee: CGPoint(x: 0.4, y: 0.75), .rightKnee: CGPoint(x: 0.6, y: 0.75)
        ])
        let coach = LiveCoach(spec: spec, referencePose: pose, switchAfter: 1, guidePlacement: placement)
        let bounds = try XCTUnwrap(FrameMapping.boundingBox(of: live))
        XCTAssertEqual(coach.targetBox?.midX ?? 0, bounds.midX, accuracy: 0.0001)
        var reading = LiveReading()
        reading.subjectBox = bounds
        reading.pose = pose
        reading.silhouette = live
        reading.frameAspect = 0.75
        XCTAssertEqual(coach.update(reading: reading, pitchDegrees: 0, rollDegrees: 0).kind, .hold)
    }

    private let box = CGRect(x: 0.35, y: 0.1, width: 0.3, height: 0.8)
    private lazy var spec = ShotSpec(source: .pose3D, cameraHeightRatio: 0.3, distanceMeters: 2.0, pitchDegrees: 10,
                                     subjectYawDegrees: 0, subjectBox: box, subjectHeightMeters: 1.7, imageAspect: 0.75)

    func testLiveSubjectSelectionUsesReferencePositionInsteadOfFirstDetection() {
        let left = CGRect(x: 0.05, y: 0.15, width: 0.24, height: 0.65)
        let right = CGRect(x: 0.65, y: 0.15, width: 0.24, height: 0.65)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [left, right], targetX: 0.77, previousBox: nil), 1)
    }

    func testLiveSubjectSelectionStaysWithTrackedPerson() {
        let left = CGRect(x: 0.25, y: 0.15, width: 0.24, height: 0.65)
        let right = CGRect(x: 0.55, y: 0.15, width: 0.24, height: 0.65)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [left, right], targetX: 0.5,
                                                   previousBox: CGRect(x: 0.57, y: 0.15, width: 0.24, height: 0.65)), 1)
        XCTAssertNil(LiveSubjectSelector.select(boxes: [], targetX: 0.5, previousBox: nil))
    }

    private func reading(distance: Double = 2.0, box: CGRect? = CGRect(x: 0.35, y: 0.1, width: 0.3, height: 0.8)) -> LiveReading {
        LiveReading(distanceMeters: distance, subjectBox: box)
    }

    private func instruction(for reading: LiveReading, pitch: Double = 10, roll: Double = 0) -> CoachInstruction {
        LiveCoach(spec: spec).update(reading: reading, pitchDegrees: pitch, rollDegrees: roll)
    }

    func testStartsWithWhereToStandUntilSubjectAppears() {
        let start = LiveCoach(spec: spec).update(reading: nil, pitchDegrees: 0, rollDegrees: 0)
        XCTAssertEqual(start.kind, .findSubject)
        XCTAssertEqual(start.shootText, start.text)
        XCTAssertNotEqual(CoachInstruction.findSubject.shootText, CoachInstruction.lostSubject.shootText)
        XCTAssertEqual(start.text, "Phone at knee height, about 3 steps away")
        XCTAssertEqual(CoachInstruction.start(for: ShotSpec(source: .pose2D, distanceMeters: 0.8)).text, "Stand a step away")
        XCTAssertEqual(CoachInstruction.start(for: ShotSpec(source: .fallback)), .findSubject)
        XCTAssertEqual(CoachInstruction.stepBack(meters: 1.5).text, "Take about 2 steps back")
    }

    func testHoldsWhenEverythingMatches() {
        XCTAssertEqual(instruction(for: reading()).kind, .hold)
    }

    /// Someone standing in the middle of a 3:4 frame, in meters around the hips with Z toward the camera.
    /// `turned` is to their right and `above` is how much higher the camera is, both in degrees.
    private func person(turned: Double = 0, above: Double = 0, leftWrist: SIMD3<Double> = SIMD3(0.27, 0, 0), scale: Double = 0.45) throws -> Body3D {
        let joints: [SIMD3<Double>] = [
            SIMD3(0.18, 0.5, 0), SIMD3(-0.18, 0.5, 0), SIMD3(0.25, 0.25, 0), SIMD3(-0.25, 0.25, 0), leftWrist, SIMD3(-0.27, 0, 0),
            SIMD3(0.1, 0, 0), SIMD3(-0.1, 0, 0), SIMD3(0.1, -0.42, 0), SIMD3(-0.1, -0.42, 0), SIMD3(0.1, -0.85, 0), SIMD3(-0.1, -0.85, 0),
            SIMD3(0, 0.7, 0)
        ]
        let turn = simd_quatd(angle: -turned * .pi / 180, axis: SIMD3(0, 1, 0)), tip = simd_quatd(angle: above * .pi / 180, axis: SIMD3(1, 0, 0))
        let values = joints.map { tip.act(turn.act($0)) }.flatMap { [0.5 + $0.x * scale / 0.75, 0.5 - $0.y * scale, $0.z] }
        return try XCTUnwrap(Body3D(values: values + [scale]))
    }

    private func firstTip(from live: Body3D, toward reference: Body3D, quick: Body3D? = nil) -> CoachInstruction {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = reference
        target.quickBody = quick
        // Nothing from Vision's own joints, as when someone sits or turns away.
        return LiveCoach(spec: target).update(reading: LiveReading(frameAspect: 0.75, subjectBox: box, body: live), pitchDegrees: 0, rollDegrees: 0)
    }

    func testBodyAloneIsEnoughToMatch() throws {
        XCTAssertEqual(firstTip(from: try person(), toward: try person()).kind, .hold)
        XCTAssertEqual(firstTip(from: try person(turned: 60, above: 20), toward: try person(turned: 60, above: 20)).kind, .hold)
    }

    func testTurnAndCameraHeightComeFromTheBody() throws {
        XCTAssertEqual(firstTip(from: try person(), toward: try person(turned: 40)).kind, .subjectTurnRight)
        XCTAssertEqual(firstTip(from: try person(turned: 40), toward: try person()).kind, .subjectTurnLeft)
        XCTAssertEqual(firstTip(from: try person(), toward: try person(above: 30)).kind, .raisePhone)
        XCTAssertEqual(firstTip(from: try person(above: 30), toward: try person()).kind, .lowerPhone)
    }

    func testArmTipsKnowForwardFromOutwardWhicheverWayTheyFace() throws {
        let front = SIMD3(0.25, 0.3, 0.3), side = SIMD3(0.5, 0.35, 0)
        for turned in [0.0, 80, 180] {
            func tip(_ wrist: SIMD3<Double>) throws -> CoachInstruction {
                firstTip(from: try person(turned: turned), toward: try person(turned: turned, leftWrist: wrist))
            }
            XCTAssertEqual(try tip(front).correction, .leftWrist)
            XCTAssertEqual(try tip(SIMD3(0.27, 0.2, 0.45)).shootText, "Ask them to bring their left arm forward")
            XCTAssertEqual(try tip(SIMD3(0.6, 0.2, 0)).shootText, "Ask them to move their left arm out")
            XCTAssertEqual(try tip(SIMD3(0.27, 0.7, 0)).shootText, "Ask them to raise their left arm")
            XCTAssertEqual(try tip(side).correction, .leftWrist)
        }
    }

    func testADifferenceOnlyOneModelSeesIsNotATip() throws {
        let live = try person(), misread = try person(leftWrist: SIMD3(0.27, 0.2, 0.45))
        XCTAssertEqual(firstTip(from: live, toward: misread).kind, .adjustPose)
        XCTAssertEqual(firstTip(from: live, toward: misread, quick: live).kind, .hold)
    }

    func testDistanceIsRightEvenInAnotherPose() throws {
        // Arms down in the photo and one straight up live makes the outline taller, not the person closer.
        let tall = CGRect(x: 0.35, y: 0.02, width: 0.3, height: 0.88)
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = try person()
        func tip(scale: Double) throws -> CoachInstruction.Kind {
            let live = try person(leftWrist: SIMD3(0.27, 0.8, 0), scale: scale)
            return LiveCoach(spec: target).update(reading: LiveReading(frameAspect: 0.75, subjectBox: tall, body: live), pitchDegrees: 0, rollDegrees: 0).kind
        }
        XCTAssertEqual(try tip(scale: 0.45), .adjustPose)
        XCTAssertEqual(try tip(scale: 0.55), .stepBack)
    }

    func testAngleDifferenceWrapsAround() {
        XCTAssertEqual(LiveCoach.angleDifference(170, -170), -20, accuracy: 0.001)
        XCTAssertEqual(LiveCoach.angleDifference(-170, 170), 20, accuracy: 0.001)
    }

    func testUnknownReferencePitchDoesNotInventLevelTarget() {
        let reference = ShotSpec(source: .pose2D, distanceMeters: 2, subjectBox: box)
        let result = LiveCoach(spec: reference).update(reading: reading(), pitchDegrees: 15, rollDegrees: 0)
        XCTAssertEqual(result.kind, .hold)
    }

    func testMissingLiveDistanceDoesNotClaimMatch() {
        let reference = ShotSpec(source: .pose3D, distanceMeters: 2, subjectBox: box)
        let result = LiveCoach(spec: reference).update(reading: LiveReading(subjectBox: box),
                                                        pitchDegrees: 0, rollDegrees: 0)
        XCTAssertEqual(result.kind, .checkSetup)
    }

    private func lastInstruction(faceLight: [Double], reference: Double? = nil) -> CoachInstruction.Kind? {
        var target = spec
        target.faceLight = reference
        let coach = LiveCoach(spec: target, switchAfter: 1)
        for light in faceLight {
            var frame = reading()
            frame.faceLight = light
            for _ in 0..<12 { coach.update(reading: frame, pitchDegrees: 10, rollDegrees: 0) }
        }
        return coach.instruction?.kind
    }

    func testFaceShadowUsesAWideLimitOrTheSamePersonsBetterLight() {
        XCTAssertEqual(lastInstruction(faceLight: [-2.8]), .faceShadow)
        XCTAssertEqual(lastInstruction(faceLight: [-1.8]), .hold, "May be skin tone, not shadow")
        XCTAssertEqual(lastInstruction(faceLight: [0.9, -1.8]), .faceShadow)
        XCTAssertEqual(lastInstruction(faceLight: [-1.8, 0.9]), .hold)
        XCTAssertEqual(lastInstruction(faceLight: [-2.8], reference: -2.5), .hold, "Reference is a silhouette")
    }

    func testFaceLightReadsTheFaceAgainstTheScene() throws {
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        // Core Image measures from the bottom, so this patch is near the top of the photo.
        let dark = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 150, y: 300, width: 80, height: 80))
        let image = dark.composited(over: gray)
        let top = CGRect(x: 0.375, y: 0.05, width: 0.2, height: 0.2)
        XCTAssertLessThan(try XCTUnwrap(FaceLight.stops(in: image, faceBox: top)), -3)
        XCTAssertEqual(try XCTUnwrap(FaceLight.stops(in: image, faceBox: top.offsetBy(dx: 0, dy: 0.7))), 0, accuracy: 0.2)
    }

    func testCutOffSubjectIsCaughtEvenWhenCenteredAndTheRightSize() {
        func kind(live: CGRect, reference: CGRect) -> CoachInstruction.Kind {
            let coach = LiveCoach(spec: ShotSpec(source: .fallback, subjectBox: reference))
            return coach.update(reading: LiveReading(subjectBox: live), pitchDegrees: 0, rollDegrees: 0).kind
        }
        let full = CGRect(x: 0.35, y: 0.1, width: 0.3, height: 0.82)
        XCTAssertEqual(kind(live: CGRect(x: 0.35, y: 0.16, width: 0.3, height: 0.84), reference: full), .tiltDown)
        XCTAssertEqual(kind(live: CGRect(x: 0.35, y: 0, width: 0.3, height: 1), reference: full), .stepBack)
        XCTAssertEqual(kind(live: CGRect(x: 0.35, y: 0, width: 0.3, height: 0.88), reference: full), .tiltUp)
        let waistUp = CGRect(x: 0.35, y: 0.2, width: 0.3, height: 0.8)
        XCTAssertEqual(kind(live: waistUp, reference: waistUp), .hold)
    }

    func testTooCloseToAWaistUpReferenceSaysStepBack() {
        let joints: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.35), .leftShoulder: CGPoint(x: 0.6, y: 0.5), .rightShoulder: CGPoint(x: 0.4, y: 0.5),
            .leftHip: CGPoint(x: 0.57, y: 0.8), .rightHip: CGPoint(x: 0.43, y: 0.8)
        ]
        var reference = ShotSpec(source: .fallback, subjectBox: CGRect(x: 0.35, y: 0.25, width: 0.3, height: 0.75))
        reference.torsoJoints = joints
        // Zoomed in around the torso: hips leave the frame, so the box gets shorter as the person gets bigger.
        func kind(zoom: CGFloat, top: CGFloat) -> CoachInstruction.Kind {
            let center = CGPoint(x: 0.5, y: 0.59)
            let zoomed = joints.mapValues {
                CGPoint(x: center.x + ($0.x - center.x) * zoom, y: center.y + ($0.y - center.y) * zoom)
            }.filter { $0.value.y < 1 }
            let live = LiveReading(subjectBox: CGRect(x: 0.35, y: top, width: 0.3, height: 1 - top), torsoJoints: zoomed)
            return LiveCoach(spec: reference).update(reading: live, pitchDegrees: 0, rollDegrees: 0).kind
        }
        XCTAssertEqual(kind(zoom: 1.5, top: 0.4), .stepBack)
        XCTAssertEqual(kind(zoom: 0.7, top: 0.25), .stepCloser)
        XCTAssertEqual(kind(zoom: 1, top: 0.25), .hold)
    }

    func testAFaceAloneIsNotFramedAgainstABody() {
        let outline = [CGPoint(x: 0.35, y: 0.1), CGPoint(x: 0.65, y: 0.1), CGPoint(x: 0.65, y: 0.9), CGPoint(x: 0.35, y: 0.9)]
        let face = CGRect(x: 0.45, y: 0.15, width: 0.1, height: 0.1)
        func kind(faceOnly: Bool) -> CoachInstruction.Kind {
            LiveCoach(spec: ShotSpec(source: .fallback, silhouette: outline))
                .update(reading: LiveReading(subjectBox: face, isFaceOnly: faceOnly), pitchDegrees: 0, rollDegrees: 0).kind
        }
        XCTAssertEqual(kind(faceOnly: true), .checkSetup)
        XCTAssertEqual(kind(faceOnly: false), .stepCloser)
    }

    func testSceneLightTipComesLastAndGivesWayToTheShutter() {
        var target = spec
        target.light = PhotoLight(backgroundStops: -2, blownBackground: 0, faceSideStops: nil)
        func reading(stops: Double, blown: Double = 0, box: CGRect? = nil) -> LiveReading {
            var frame = self.reading()
            if let box { frame.subjectBox = box }
            frame.light = PhotoLight(backgroundStops: stops, blownBackground: blown, faceSideStops: nil)
            return frame
        }
        func first(_ frame: LiveReading) -> CoachInstruction {
            LiveCoach(spec: target, switchAfter: 1).update(reading: frame, pitchDegrees: 10, rollDegrees: 0)
        }
        XCTAssertEqual(first(reading(stops: -4)), .sceneTooDark)
        XCTAssertEqual(first(reading(stops: 0)), .sceneTooBright)
        XCTAssertEqual(first(reading(stops: -2, blown: 0.5)), .backgroundTooBright)
        XCTAssertEqual(first(reading(stops: -2.5)).kind, .hold)
        XCTAssertEqual(first(reading(stops: -4, box: CGRect(x: 0.05, y: 0.1, width: 0.3, height: 0.8))).kind, .panLeft)

        let coach = LiveCoach(spec: target, switchAfter: 1)
        let start = Date()
        func after(_ seconds: Double) -> CoachInstruction.Kind {
            coach.update(reading: reading(stops: -4), pitchDegrees: 10, rollDegrees: 0,
                         now: start.addingTimeInterval(seconds)).kind
        }
        XCTAssertEqual(after(0), .sceneLight)
        XCTAssertEqual(after(5), .sceneLight)
        XCTAssertEqual(after(7), .hold)
    }

    func testOutlineStaysWithTheFollowedPerson() {
        func square(_ x: CGFloat, _ size: CGFloat) -> [CGPoint] {
            [CGPoint(x: x, y: 0.1), CGPoint(x: x + size, y: 0.1), CGPoint(x: x + size, y: 0.1 + size), CGPoint(x: x, y: 0.1 + size)]
        }
        let subject = square(0.1, 0.2), passerby = square(0.4, 0.5)
        let joints = [CGPoint(x: 0.15, y: 0.15), CGPoint(x: 0.25, y: 0.25)]
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: passerby, people: [subject, passerby], joints: joints,
                                                        jointsAreSubject: true), subject)
    }

    func testLevelWhenRolled() {
        XCTAssertEqual(instruction(for: reading(), roll: 6).kind, .level)
    }

    func testPanLeftWhenSubjectSitsTooFarLeft() {
        let shifted = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.8)
        XCTAssertEqual(instruction(for: reading(box: shifted)).kind, .panLeft)
    }

    func testVerticalOffsetDoesNotClaimMatch() {
        let shifted = CGRect(x: 0.35, y: 0.2, width: 0.3, height: 0.8)
        let result = instruction(for: reading(box: shifted))
        XCTAssertEqual(result.kind, .tiltDown)
        XCTAssertEqual(result.text, "Aim the phone slightly down")
    }

    func testFineFramingStepsBackWhenSubjectLooksTooBig() {
        let bigger = CGRect(x: 0.3, y: 0.02, width: 0.4, height: 0.96)
        let result = instruction(for: reading(box: bigger))
        XCTAssertEqual(result.kind, .stepBack)
        XCTAssertEqual(result.text, "Step back a little")
    }

    func testFramingComesBeforeApproximateDistance() {
        let shifted = CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.8)
        let result = instruction(for: reading(distance: 3, box: shifted))
        XCTAssertEqual(result.kind, .panLeft)
    }

    func testOldReadingCannotKeepClaimingMatch() {
        let coach = LiveCoach(spec: spec, switchAfter: 1)
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(coach.update(reading: reading(), pitchDegrees: 10, rollDegrees: 0, now: start).kind, .hold)
        XCTAssertEqual(coach.update(reading: nil, pitchDegrees: 10, rollDegrees: 0,
                                    now: start.addingTimeInterval(2)).kind, .findSubject)
    }

    func testMissingLiveOutlineCannotClaimMatch() {
        let outline = [CGPoint(x: 0.35, y: 0.1), CGPoint(x: 0.65, y: 0.1),
                       CGPoint(x: 0.65, y: 0.9), CGPoint(x: 0.35, y: 0.9)]
        let reference = ShotSpec(source: .pose2D, subjectBox: box, silhouette: outline)
        let coach = LiveCoach(spec: reference)
        XCTAssertEqual(coach.update(reading: LiveReading(subjectBox: box),
                                    pitchDegrees: 0, rollDegrees: 0).kind, .checkSetup)
    }

    func testBystanderMissingSilhouetteFallsBackToJointCoaching() {
        let outline = [CGPoint(x: 0.35, y: 0.1), CGPoint(x: 0.65, y: 0.1),
                       CGPoint(x: 0.65, y: 0.9), CGPoint(x: 0.35, y: 0.9)]
        let referencePose = PoseSkeleton(points: [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.65, y: 0.25), .rightShoulder: CGPoint(x: 0.35, y: 0.25),
            .leftHip: CGPoint(x: 0.55, y: 0.55), .rightHip: CGPoint(x: 0.45, y: 0.55),
            .rightWrist: CGPoint(x: 0.2, y: 0.3), .leftKnee: CGPoint(x: 0.55, y: 0.75)
        ])
        let reference = ShotSpec(source: .pose2D, subjectBox: box, silhouette: outline, imageAspect: 0.75)
        let coach = LiveCoach(spec: reference, referencePose: referencePose, switchAfter: 1)

        var matching = LiveReading(frameAspect: 0.75, subjectBox: box, pose: referencePose)
        matching.silhouette = []
        XCTAssertEqual(coach.update(reading: matching, pitchDegrees: 0, rollDegrees: 0).kind, .hold)

        var loweredArmPoints = referencePose.points
        loweredArmPoints[.rightWrist] = CGPoint(x: 0.2, y: 0.75)
        var mismatched = LiveReading(frameAspect: 0.75, subjectBox: box, pose: PoseSkeleton(points: loweredArmPoints))
        mismatched.silhouette = []
        let result = coach.update(reading: mismatched, pitchDegrees: 0, rollDegrees: 0)
        XCTAssertEqual(result.kind, .adjustPose)
        XCTAssertEqual(result.text, "Raise your right arm")
    }

    func testFrameMappingGuardsZeroAndInvalidSizes() {
        let point = CGPoint(x: 120, y: 240)
        let translation = CGSize(width: 40, height: -20)
        XCTAssertEqual(FrameMapping.framePoint(point, frameAspect: 0.75, viewSize: .zero), .zero)
        XCTAssertEqual(FrameMapping.framePoint(point, frameAspect: 0, viewSize: CGSize(width: 393, height: 800)), .zero)
        XCTAssertEqual(FrameMapping.framePoint(point, frameAspect: -0.75, viewSize: CGSize(width: 393, height: 800)), .zero)
        XCTAssertEqual(FrameMapping.frameTranslation(translation, frameAspect: 0.75, viewSize: CGSize(width: 0, height: 800)), .zero)
        XCTAssertEqual(FrameMapping.frameTranslation(translation, frameAspect: 0, viewSize: CGSize(width: 393, height: 800)), .zero)
        XCTAssertEqual(FrameMapping.frameTranslation(translation, frameAspect: .nan, viewSize: CGSize(width: 393, height: 800)), .zero)
    }

    func testReferenceFramingUsesVisibleOutlineBounds() {
        let outline = [CGPoint(x: 0.2, y: 0.15), CGPoint(x: 0.8, y: 0.15),
                       CGPoint(x: 0.8, y: 0.85), CGPoint(x: 0.2, y: 0.85)]
        let reference = ShotSpec(source: .pose2D, subjectBox: box, silhouette: outline,
                                 imageAspect: 0.75)
        let coach = LiveCoach(spec: reference)
        XCTAssertEqual(coach.targetBox?.minX ?? -1, 0.2, accuracy: 0.001)
        XCTAssertEqual(coach.targetBox?.width ?? -1, 0.6, accuracy: 0.001)
    }

    func testInstructionNeedsSeveralFramesToChange() {
        let coach = LiveCoach(spec: spec)
        let start = Date()
        func kind(_ reading: LiveReading?, after seconds: Double) -> CoachInstruction.Kind {
            coach.update(reading: reading, pitchDegrees: 10, rollDegrees: 0, now: start.addingTimeInterval(seconds)).kind
        }
        XCTAssertEqual(kind(reading(), after: 0), .hold)
        // Missed frames keep the last reading until it is stale.
        for step in 1...5 { XCTAssertEqual(kind(reading(box: nil), after: Double(step) * 0.25), .hold) }
        XCTAssertEqual(kind(reading(box: nil), after: 1.6), .hold)
        XCTAssertEqual(kind(nil, after: 1.7), .hold)
        XCTAssertEqual(kind(nil, after: 1.8), .findSubject)
    }

    func testTipsDoNotFlickerAroundTheirLimit() {
        let coach = LiveCoach(spec: spec, switchAfter: 1)
        func kind(roll: Double) -> CoachInstruction.Kind {
            for _ in 0..<20 { coach.update(reading: reading(), pitchDegrees: 10, rollDegrees: roll) }
            return coach.instruction!.kind
        }
        XCTAssertEqual(kind(roll: 3.5), .hold)
        XCTAssertEqual(kind(roll: 4.5), .level)
        XCTAssertEqual(kind(roll: 3.5), .level)
        XCTAssertEqual(kind(roll: 2), .hold)
    }

    func testSmallTiltWaitsForFramingButLargeTiltDoesNot() {
        let offCenter = reading(box: CGRect(x: 0.05, y: 0.1, width: 0.3, height: 0.8))
        XCTAssertEqual(instruction(for: offCenter, roll: 6).kind, .panLeft)
        XCTAssertEqual(instruction(for: offCenter, roll: 15).kind, .level)
    }

    func testOneMissedJointDoesNotChangeTheScore() throws {
        let points: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.25), .leftShoulder: CGPoint(x: 0.4, y: 0.35), .rightShoulder: CGPoint(x: 0.6, y: 0.35),
            .leftElbow: CGPoint(x: 0.38, y: 0.5), .rightElbow: CGPoint(x: 0.64, y: 0.2), .leftWrist: CGPoint(x: 0.36, y: 0.62),
            .rightWrist: CGPoint(x: 0.66, y: 0.05), .leftHip: CGPoint(x: 0.44, y: 0.6), .rightHip: CGPoint(x: 0.56, y: 0.6),
            .leftAnkle: CGPoint(x: 0.44, y: 0.95), .rightAnkle: CGPoint(x: 0.56, y: 0.95)
        ]
        let full = try XCTUnwrap(PoseSkeleton.normalized(points))
        let missedHand = try XCTUnwrap(PoseSkeleton.normalized(points.filter { $0.key != .rightWrist }))
        XCTAssertEqual(PoseMatcher.compare(reference: missedHand, live: full)?.score, 100)
    }

    func testStepBackGivesUpAgainstAWall() throws {
        let coach = LiveCoach(spec: spec, switchAfter: 1)
        let target = try XCTUnwrap(coach.targetBox)
        let start = Date()
        func kind(scale: CGFloat, after seconds: Double) -> CoachInstruction.Kind {
            let near = CGRect(x: target.midX - 0.15, y: target.midY - target.height * scale / 2, width: 0.3, height: target.height * scale)
            return coach.update(reading: reading(box: near), pitchDegrees: 10, rollDegrees: 0, now: start.addingTimeInterval(seconds)).kind
        }
        for second in 0...7 { XCTAssertEqual(kind(scale: 1.2, after: Double(second)), .stepBack) }
        // Drifting sideways for a moment must not start the wait over.
        _ = coach.update(reading: nil, pitchDegrees: 10, rollDegrees: 90, now: start.addingTimeInterval(7.5))
        for second in 8...16 { _ = kind(scale: 1.2, after: Double(second)) }
        // Not a match, so it must not claim one.
        XCTAssertEqual(kind(scale: 1.2, after: 17), .checkSetup)
        coach.guidePlacement = PoseGuidePlacement(scale: 0.99)
        XCTAssertEqual(kind(scale: 1.2, after: 17.5), .stepBack)
    }

    func testMovingTheGuideKeepsTheSubject() {
        let coach = LiveCoach(spec: spec, switchAfter: 1)
        XCTAssertEqual(coach.update(reading: reading(), pitchDegrees: 10, rollDegrees: 0).kind, .hold)
        coach.guidePlacement = PoseGuidePlacement(offset: CGSize(width: 0.2, height: 0))
        XCTAssertEqual(coach.update(reading: nil, pitchDegrees: 10, rollDegrees: 0).kind, .panLeft)
    }

    func testSmallSubjectInsideTheGuideStepsCloserInsteadOfTilting() throws {
        let target = try XCTUnwrap(LiveCoach(spec: spec).targetBox)
        // Hand at the top of the guide, feet well above its bottom.
        let small = CGRect(x: target.midX - 0.1, y: target.minY, width: 0.2, height: target.height * 0.75)
        XCTAssertEqual(instruction(for: reading(box: small)).kind, .stepCloser)
        XCTAssertEqual(instruction(for: reading(box: small.offsetBy(dx: 0, dy: -target.minY + 0.02))).kind, .tiltUp)
        // Feet below the frame: the visible part is short, but they are not too far away.
        let cutOff = CGRect(x: target.midX - 0.1, y: 0.5, width: 0.2, height: 0.48)
        XCTAssertEqual(instruction(for: reading(box: cutOff)).kind, .tiltDown)
    }

    func testAFaceBesideTheSubjectIsNotTheirs() {
        // An arm raised on the right makes the box cover the wall on the left.
        let outline = [CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.6, y: 0.4), CGPoint(x: 0.6, y: 0.1), CGPoint(x: 0.65, y: 0.1),
                       CGPoint(x: 0.65, y: 0.95), CGPoint(x: 0.3, y: 0.95)]
        func belongs(x: CGFloat, y: CGFloat) -> Bool {
            FaceLight.belongs(CGRect(x: x - 0.05, y: y - 0.05, width: 0.1, height: 0.1), outline: outline,
                              personBox: CGRect(x: 0.3, y: 0.1, width: 0.35, height: 0.85))
        }
        XCTAssertFalse(belongs(x: 0.4, y: 0.2))
        XCTAssertTrue(belongs(x: 0.4, y: 0.5))
    }

    func testOutlineThatKeptTheHeadWinsATie() {
        func box(top: CGFloat) -> [CGPoint] {
            [CGPoint(x: 0.3, y: top), CGPoint(x: 0.7, y: top), CGPoint(x: 0.7, y: 0.9), CGPoint(x: 0.3, y: 0.9)]
        }
        XCTAssertEqual(ShotSpecEstimator.bestSilhouette(combined: box(top: 0.3), people: [box(top: 0.15)],
                                                        joints: [CGPoint(x: 0.5, y: 0.5)]), box(top: 0.15))
    }

    func testTallReferenceFillsLiveFrameHeight() {
        let mapped = FrameMapping.map(CGPoint(x: 1, y: 0), fromAspect: 0.5625, intoAspect: 0.75)
        XCTAssertEqual(mapped.x, 0.875, accuracy: 0.001)
        XCTAssertEqual(mapped.y, 0, accuracy: 0.001)
    }

    func testLandscapeReferenceShrinksInPortraitFrame() {
        let mapped = FrameMapping.map(CGPoint(x: 0.5, y: 0), fromAspect: 1.5, intoAspect: 0.75)
        XCTAssertEqual(mapped.y, 1.0 / 6.0, accuracy: 0.001)
    }

    func testTelephotoReferenceMapsToSmallerPhonePreviewTarget() {
        let mapped = FrameMapping.map(box, fromAspect: 0.75, intoAspect: 0.75, focalRatio: 0.5)
        XCTAssertEqual(mapped.midX, box.midX, accuracy: 0.001)
        XCTAssertEqual(mapped.height, box.height * 0.5, accuracy: 0.001)
    }

    func testViewPointUsesAspectFill() {
        let size = CGSize(width: 390, height: 844)
        let center = FrameMapping.viewPoint(CGPoint(x: 0.5, y: 0.5), frameAspect: 0.75, viewSize: size)
        let corner = FrameMapping.viewPoint(.zero, frameAspect: 0.75, viewSize: size)
        XCTAssertEqual(center.x, 195, accuracy: 0.01)
        XCTAssertEqual(center.y, 422, accuracy: 0.01)
        XCTAssertEqual(corner.x, -121.5, accuracy: 0.01)
        XCTAssertEqual(corner.y, 0, accuracy: 0.01)
    }

    /// A landscape reference with the subject sitting far left must still map to an on-screen guide.
    func testOffCenterLandscapeOutlineStaysInsideVisiblePreview() {
        let outline = [CGPoint(x: 0.04, y: 0.45), CGPoint(x: 0.22, y: 0.45),
                       CGPoint(x: 0.22, y: 0.95), CGPoint(x: 0.04, y: 0.95)]
        for focalRatio in [CGFloat(1), 2] {
            let mapped = FrameMapping.mapOutline(outline, fromAspect: 4.0 / 3.0, intoAspect: 0.75,
                                                 focalRatio: focalRatio)
            for point in mapped {
                XCTAssertTrue(FrameMapping.visibleRegion.insetBy(dx: -0.001, dy: -0.001).contains(point),
                              "\(point) is outside the visible preview at focal ratio \(focalRatio)")
            }
        }
        let viewSize = CGSize(width: 393, height: 852)
        let spec = ShotSpec(source: .pose2D, silhouette: outline, imageAspect: 4.0 / 3.0)
        for point in FrameMapping.cutout(for: spec, viewSize: viewSize) {
            XCTAssertTrue((0...viewSize.width).contains(point.x), "drawn x \(point.x) is off screen")
        }
    }
}
