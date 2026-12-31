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
        let capture = CameraModel.crop(portrait, to: CGRect(x: 0.125, y: 0, width: 0.75, height: 1))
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
        live.body = try person()
        let mixed = LiveCoach(spec: target, referencePose: pose)
        XCTAssertEqual(mixed.update(reading: live, pitchDegrees: 0, rollDegrees: 0).correction, .leftWrist,
                       "A 3D live body must not silence a 2D reference")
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
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [left, right], targets: [CGRect(x: 0.65, y: 0.1, width: 0.24, height: 0.7)], previousBoxes: [nil]), [1])
    }

    func testSomeoneFarAwayInTheMiddleIsNotTheSubject() {
        let subject = CGRect(x: 0.62, y: 0.12, width: 0.28, height: 0.8), passerby = CGRect(x: 0.47, y: 0.4, width: 0.06, height: 0.15)
        let target = CGRect(x: 0.36, y: 0.1, width: 0.28, height: 0.82)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [passerby, subject], targets: [target], previousBoxes: [nil]), [1])
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [passerby, subject], targets: [LiveSubjectSelector.anywhere], previousBoxes: [nil]), [1])
    }

    func testTouchingSomeoneFollowsThem() {
        let left = CGRect(x: 0.1, y: 0.15, width: 0.24, height: 0.65), right = CGRect(x: 0.6, y: 0.15, width: 0.24, height: 0.65)
        func choice(_ tapped: CGPoint) -> Int? {
            LiveSubjectSelector.select(boxes: [left, right], targets: [left], previousBoxes: [left], tapped: tapped)[0]
        }
        XCTAssertEqual(choice(CGPoint(x: 0.7, y: 0.3)), 1)
        XCTAssertEqual(choice(CGPoint(x: 0.7, y: 0.11)), 1, "hair is above the joints")
        XCTAssertEqual(choice(CGPoint(x: 0.47, y: 0.05)), 0, "nobody there, so nothing changes")
    }

    private let pair = [CGRect(x: 0.3, y: 0.15, width: 0.18, height: 0.7), CGRect(x: 0.52, y: 0.15, width: 0.18, height: 0.7)]

    func testTwoPeopleStandLikeInThePhotoWhereverThePhonePoints() {
        let left = CGRect(x: 0.02, y: 0.3, width: 0.13, height: 0.5), right = CGRect(x: 0.17, y: 0.3, width: 0.13, height: 0.5)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [right, left], targets: pair, previousBoxes: [nil, nil]), [1, 0])
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [right], targets: pair, previousBoxes: [nil, nil]).compactMap { $0 }, [0])
    }

    func testAPasserbyDoesNotTakeAMissingPersonsPlace() {
        let far = CGRect(x: 0.55, y: 0.35, width: 0.07, height: 0.28), behind = CGRect(x: 0.72, y: 0.2, width: 0.14, height: 0.55)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [pair[0], far], targets: pair, previousBoxes: [nil, nil]), [0, nil], "too small next to the other one")
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [pair[0], behind], targets: pair, previousBoxes: pair), [0, nil], "nobody moves that far at once")
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [behind, pair[1], pair[0]], targets: pair, previousBoxes: pair), [2, 1])
    }

    func testAStrangerWhoStoodThereAllAlongIsNotThePersonWhoMoved() {
        let previous = CGRect(x: 0.4, y: 0.2, width: 0.1, height: 0.65), stranger = CGRect(x: 0.33, y: 0.25, width: 0.08, height: 0.45)
        func pick(_ boxes: [CGRect]) -> Int? {
            LiveSubjectSelector.select(boxes: boxes, targets: [LiveSubjectSelector.anywhere], previousBoxes: [previous], others: [stranger])[0]
        }
        XCTAssertNil(pick([stranger]), "Vision missed them for a moment")
        XCTAssertEqual(pick([stranger, previous.offsetBy(dx: 0.12, dy: 0)]), 1)
    }

    func testTouchingSomeoneBringsThemBackIntoThePair() {
        let stranger = CGRect(x: 0.75, y: 0.2, width: 0.14, height: 0.55), boxes = [pair[0], pair[1], stranger]
        XCTAssertEqual(LiveSubjectSelector.select(boxes: boxes, targets: pair, previousBoxes: [pair[0], stranger]), [0, 2])
        XCTAssertEqual(LiveSubjectSelector.select(boxes: boxes, targets: pair, previousBoxes: [pair[0], stranger], tapped: CGPoint(x: 0.6, y: 0.4)), [0, 1])
    }

    func testTwoPeopleWhoseFeetAreCutOffAreStillThereAtTheNextLook() throws {
        let one = try person()
        let people = [0.0, 0.3].map { right in one.moved { CGPoint(x: $0.x * 1.5 - 0.4 + right, y: $0.y * 1.5 - 0.1) } }
        let seen = try people.map { try XCTUnwrap(Pose2DReader.box($0.visible.merging([.nose: $0.head]) { $1 })) }
        XCTAssertGreaterThan(people[0].box(aspect: 0.75).maxY, 1.2)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: seen, targets: seen, previousBoxes: people.map { $0.boxInFrame(aspect: 0.75) }), [0, 1])
        XCTAssertEqual(LiveSubjectSelector.select(boxes: seen, targets: seen, previousBoxes: people.map { $0.box(aspect: 0.75) }), [nil, nil], "the feet the model made up are in the way")
    }

    func testTwoReadingsOfOnePersonAreNotAPair() throws {
        let one = try person(), other = one.moved { CGPoint(x: $0.x + one.pointsPerMeter * 0.3 / 0.75, y: $0.y) }
        XCTAssertTrue(one.isSamePerson(as: one.moved { CGPoint(x: $0.x + 0.01, y: $0.y) }, aspect: 0.75))
        let bigger = one.moved { CGPoint(x: one.head.x + ($0.x - one.head.x) * 1.8, y: one.head.y + ($0.y - one.head.y) * 1.8) }
        XCTAssertGreaterThan(one.miss(bigger, aspect: 0.75), 0.15)
        XCTAssertTrue(one.isSamePerson(as: bigger, aspect: 0.75), "two people never share a head")
        XCTAssertFalse(one.isSamePerson(as: other, aspect: 0.75), "side by side in a hug")
    }

    func testLiveSubjectSelectionStaysWithTrackedPerson() {
        let left = CGRect(x: 0.25, y: 0.15, width: 0.24, height: 0.65)
        let right = CGRect(x: 0.55, y: 0.15, width: 0.24, height: 0.65)
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [left, right], targets: [LiveSubjectSelector.anywhere],
                                                   previousBoxes: [CGRect(x: 0.57, y: 0.15, width: 0.24, height: 0.65)]), [1])
        XCTAssertEqual(LiveSubjectSelector.select(boxes: [], targets: [LiveSubjectSelector.anywhere], previousBoxes: [nil]), [nil])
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
    /// `leaning` tips only the upper body toward the camera. `turned` is to their right and `above` is how much higher the camera is, both in degrees.
    private func person(turned: Double = 0, above: Double = 0, leaning: Double = 0, leftElbow: SIMD3<Double> = SIMD3(0.25, 0.25, 0),
                        leftWrist: SIMD3<Double> = SIMD3(0.27, 0, 0), rightKnee: SIMD3<Double> = SIMD3(-0.1, -0.42, 0),
                        scale: Double = 0.45) throws -> Body3D {
        let joints: [SIMD3<Double>] = [
            SIMD3(0.18, 0.5, 0), SIMD3(-0.18, 0.5, 0), leftElbow, SIMD3(-0.25, 0.25, 0), leftWrist, SIMD3(-0.27, 0, 0),
            SIMD3(0.1, 0, 0), SIMD3(-0.1, 0, 0), SIMD3(0.1, -0.42, 0), rightKnee, SIMD3(0.1, -0.85, 0), SIMD3(-0.1, -0.85, 0),
            SIMD3(0, 0.7, 0)
        ]
        let turn = simd_quatd(angle: -turned * .pi / 180, axis: SIMD3(0, 1, 0)), tip = simd_quatd(angle: above * .pi / 180, axis: SIMD3(1, 0, 0))
        let lean = simd_quatd(angle: leaning * .pi / 180, axis: SIMD3(1, 0, 0))
        let values = joints.enumerated().map { tip.act(turn.act((6...11).contains($0) ? $1 : lean.act($1))) }.flatMap { [0.5 + $0.x * scale / 0.75, 0.5 - $0.y * scale, $0.z] }
        return try XCTUnwrap(Body3D(values: values + [scale]))
    }

    private func firstTip(from live: Body3D, toward reference: Body3D, quick: Body3D? = nil, pitch: Double? = nil) -> CoachInstruction {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = reference
        target.quickBody = quick
        // Nothing from Vision's own joints, as when someone sits or turns away.
        return LiveCoach(spec: target).update(reading: LiveReading(frameAspect: 0.75, subjectBox: box, body: live), pitchDegrees: pitch, rollDegrees: 0)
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

    func testLeaningIsNotCameraHeight() throws {
        let level = try person(), seenFromAbove = try person(above: 30)
        XCTAssertEqual(firstTip(from: seenFromAbove, toward: level, pitch: -30).shootText, "Lower the phone and tilt it up a little")
        XCTAssertEqual(firstTip(from: level, toward: seenFromAbove, pitch: 0).shootText, "Raise the phone and tilt it down a little")
        XCTAssertEqual(firstTip(from: try person(leaning: 30), toward: level, pitch: 0).shootText, "Ask them to lean back a little")
    }

    func testMovingThePhoneIsOneTipWhenItAlsoFixesTheFraming() throws {
        func moved(_ y: CGFloat) throws -> Body3D { try person().moved { CGPoint(x: $0.x, y: $0.y + y) } }
        let wanted = try person(above: 30)
        XCTAssertEqual(firstTip(from: try moved(-0.15), toward: wanted).shootText, "Raise the phone a little")
        XCTAssertEqual(firstTip(from: try moved(0.25), toward: wanted).kind, .tiltDown, "Raising it would push them further out")
    }

    func testArmTipsKnowForwardFromOutwardWhicheverWayTheyFace() throws {
        let front = SIMD3(0.25, 0.3, 0.3), side = SIMD3(0.5, 0.35, 0)
        for turned in [0.0, 80, 180] {
            func tip(elbow: SIMD3<Double> = SIMD3(0.25, 0.25, 0), _ wrist: SIMD3<Double>) throws -> CoachInstruction {
                firstTip(from: try person(turned: turned), toward: try person(turned: turned, leftElbow: elbow, leftWrist: wrist))
            }
            XCTAssertEqual(try tip(front).correction, .leftWrist)
            XCTAssertEqual(try tip(SIMD3(0.27, 0.2, 0.45)).shootText, "Ask them to bend their left arm")
            XCTAssertEqual(try tip(elbow: SIMD3(0.18, 0.42, 0.25), SIMD3(0.18, 0.34, 0.5)).shootText, "Ask them to bring their left arm forward")
            XCTAssertEqual(try tip(elbow: SIMD3(0.43, 0.4, 0), SIMD3(0.68, 0.3, 0)).shootText, "Ask them to move their left arm out")
            XCTAssertEqual(try tip(elbow: SIMD3(0.25, 0.75, 0), SIMD3(0.27, 1, 0)).shootText, "Ask them to raise their left hand above their head")
            XCTAssertEqual(try tip(elbow: SIMD3(0.3, 0.45, 0.1), SIMD3(0.12, 0.65, 0.1)).shootText, "Ask them to bring their left hand to their face or hair")
            XCTAssertEqual(try tip(side).correction, .leftWrist)
        }
    }

    func testAHandByTheHipIsNamedByWhatThePhotoShows() throws {
        let live = try person(leftElbow: SIMD3(0.4, 0.65, 0), leftWrist: SIMD3(0.6, 0.8, 0))
        let reference = try person(leftElbow: SIMD3(0.4, 0.3, -0.1), leftWrist: SIMD3(0.2, 0.12, 0))
        func tip(_ details: PhotoDetails?) -> String {
            let coach = bodyCoach(toward: reference)
            coach.details = details
            return coach.update(reading: reading(live), pitchDegrees: 0, rollDegrees: 0).shootText
        }
        XCTAssertEqual(tip(PhotoDetails(hands: .inPockets)), "Ask them to put their left hand in their pocket")
        XCTAssertEqual(tip(PhotoDetails(pockets: [.leftWrist])), "Ask them to put their left hand in their pocket")
        XCTAssertEqual(tip(PhotoDetails(hands: .inPockets, pockets: [.rightWrist])), "Ask them to bring their left hand to their hip")
        XCTAssertEqual(tip(nil), "Ask them to bring their left hand to their hip")
    }

    func testLibraryPhotosComeWithTheirDetails() {
        let known = ReferenceCatalog.items.filter { PhotoDetails.bundled[$0.assetName] != nil }
        XCTAssertGreaterThan(Double(known.count), Double(ReferenceCatalog.items.count) * 0.8)
    }

    func testMirrorTipsSpeakToWhoeverHoldsThePhone() {
        XCTAssertEqual(CoachInstruction.subjectTurn(degrees: 30).mirrorText, "Turn a little to your left")
        XCTAssertEqual(CoachInstruction.subjectTurn(degrees: 60, target: 0).mirrorText, "Face the mirror")
        XCTAssertEqual(CoachInstruction.place(.side, hand: .rightWrist, both: false, inPocket: false).mirrorText, "Relax your left arm by your side")
        XCTAssertEqual(CoachInstruction.panLeft.mirrorText, CoachInstruction.panLeft.shootText, "the phone itself isn't mirrored")
        XCTAssertEqual(CoachInstruction.stepBack(meters: nil).mirrorText, "Step back from the mirror")
        XCTAssertEqual(CoachInstruction.lostSubject.mirrorText, "Get yourself in the frame")
    }

    func testAnArmHiddenInThePhotoIsStillJudgedWhenItShowsLive() throws {
        func tip(photoShows: Set<PoseJoint>, seen: Set<PoseJoint>) throws -> CoachInstruction.Kind {
            // One model leaves the hidden arm down, and the live one guesses it is up.
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            let up = try person(leftElbow: SIMD3(0.4, 0.4, 0), leftWrist: SIMD3(0.45, 0.75, 0))
            target.body = try person()
            target.quickBody = up
            target.seenJoints = photoShows
            var live = reading(up)
            live.confirmed = seen
            return LiveCoach(spec: target).update(reading: live, pitchDegrees: nil, rollDegrees: 0).kind
        }
        let arm: Set<PoseJoint> = [.leftShoulder, .leftElbow, .leftWrist]
        XCTAssertEqual(try tip(photoShows: [.leftShoulder], seen: arm), .adjustPose)
        XCTAssertEqual(try tip(photoShows: [.leftShoulder], seen: [.leftShoulder]), .hold, "it may be a guess live as well")
        XCTAssertEqual(try tip(photoShows: arm, seen: arm), .detail, "the live model misreads it the same way, so a person has to look")
    }

    func testTipsNameWhatThePoseIsAbout() throws {
        func body(leftArm: [SIMD3<Double>]? = nil, legs: [SIMD3<Double>]? = nil, shift: Double = 0) throws -> Body3D {
            let arm = leftArm ?? [SIMD3(0.25, 0.25, 0), SIMD3(0.27, 0, 0)]
            let legs = legs ?? [SIMD3(0.1, -0.42, 0), SIMD3(-0.1, -0.42, 0), SIMD3(0.1, -0.85, 0), SIMD3(-0.1, -0.85, 0)]
            let joints = [SIMD3(0.18 + shift, 0.5, 0), SIMD3(-0.18 + shift, 0.5, 0), arm[0], SIMD3(-0.25 + shift, 0.25, 0), arm[1], SIMD3(-0.27 + shift, 0, 0),
                          SIMD3(0.1, 0, 0), SIMD3(-0.1, 0, 0)] + legs + [SIMD3(shift * 1.4, 0.7, 0)]
            return try XCTUnwrap(Body3D(values: joints.flatMap { [0.5 + $0.x * 0.45 / 0.75, 0.5 - $0.y * 0.45, $0.z] } + [0.45]))
        }
        func tip(_ reference: Body3D, _ touches: [PhotoDetails.Touch] = [], live: Body3D? = nil) throws -> String {
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            target.body = reference
            let coach = LiveCoach(spec: target)
            var details = PhotoDetails()
            details.touches = touches
            coach.details = details
            let tip = coach.update(reading: reading(try live ?? body()), pitchDegrees: nil, rollDegrees: 0)
            return tip.goal ?? tip.kind.rawValue
        }
        let railing = PhotoDetails.Touch(hand: .leftWrist, object: "a railing", isHeld: false)
        let out = try body(leftArm: [SIMD3(0.42, 0.42, 0), SIMD3(0.67, 0.35, 0)])
        XCTAssertEqual(try tip(out, [railing]), "Ask them to rest their left hand on a railing")
        XCTAssertFalse(try tip(out).contains("rest"), "nothing seen in the photo, so nothing is named")
        XCTAssertEqual(try tip(out, [railing], live: out), "hold")
        let crossed = try body(legs: [SIMD3(0.02, -0.42, 0.05), SIMD3(-0.02, -0.42, 0), SIMD3(-0.18, -0.83, 0.1), SIMD3(0.12, -0.85, 0)])
        XCTAssertEqual(try tip(crossed), "Ask them to cross their legs")
        XCTAssertEqual(try tip(crossed, live: crossed), "hold")
        let kicked = try body(legs: [SIMD3(0.1, -0.35, 0.22), SIMD3(-0.1, -0.42, 0), SIMD3(0.1, -0.5, -0.15), SIMD3(-0.1, -0.85, 0)])
        XCTAssertEqual(try tip(kicked), "Ask them to lift their left foot")
        let leaning = try body(leftArm: [SIMD3(0.36, 0.25, 0), SIMD3(0.36, 0, 0)], legs: [SIMD3(-0.08, -0.4, 0), SIMD3(-0.28, -0.4, 0), SIMD3(-0.25, -0.8, 0), SIMD3(-0.45, -0.8, 0)], shift: 0.12)
        XCTAssertEqual(try tip(leaning), "Ask them to lean on something")
        XCTAssertEqual(try tip(leaning, [PhotoDetails.Touch(hand: .rightWrist, object: "a wall", isHeld: false)]), "Ask them to lean on a wall")
        XCTAssertEqual(try tip(leaning, live: leaning), "hold")
        XCTAssertGreaterThan(abs(try XCTUnwrap(BodyShape(leaning, aspect: 0.75).sideLean)), 0.26)
        XCTAssertLessThan(abs(try XCTUnwrap(BodyShape(try body(), aspect: 0.75).sideLean)), 0.05)
        XCTAssertEqual(PhotoDetails.phrase(for: "Metal railing", isHeld: false, isLow: false), "a railing")
        XCTAssertNil(PhotoDetails.phrase(for: "grass", isHeld: false, isLow: false), "nobody standing rests a hand on the grass")
        XCTAssertNil(PhotoDetails.phrase(for: "cigarette", isHeld: true, isLow: false))
    }

    func testAPhotoGetsTheOneFixThatIsClearlyOff() throws {
        func spec(leftHand: SIMD3<Double> = SIMD3(0.27, 0, 0), elbow: SIMD3<Double> = SIMD3(0.25, 0.25, 0), lower: Double = 0, x: Double = 0.5) throws -> ShotSpec {
            let joints: [SIMD3<Double>] = [SIMD3(0.18, 0.5, 0), SIMD3(-0.18, 0.5, 0), elbow, SIMD3(-0.25, 0.25, 0), leftHand, SIMD3(-0.27, 0, 0), SIMD3(0.1, 0, 0), SIMD3(-0.1, 0, 0),
                          SIMD3(0.1, -0.42, 0), SIMD3(-0.1, -0.42, 0), SIMD3(0.1, -0.85, 0), SIMD3(-0.1, -0.85, 0), SIMD3(0, 0.7, 0)]
            var spec = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            spec.body = try XCTUnwrap(Body3D(values: joints.flatMap { [x + $0.x * 0.45 / 0.75, 0.5 + lower - $0.y * 0.45, $0.z] } + [0.45]))
            return spec
        }
        let down = try spec(), up = try spec(leftHand: SIMD3(0.3, 1, 0), elbow: SIMD3(0.35, 0.72, 0))
        XCTAssertEqual(TakeVerdict(photo: [up], take: [up], details: nil), .matches)
        guard case .fix(let fix) = TakeVerdict(photo: [up], take: [down], details: nil) else { return XCTFail("the arm is down") }
        XCTAssertEqual(fix.text, "Raise your left hand above your head")
        XCTAssertEqual(fix.limbs, [.leftArm])
        XCTAssertLessThan(try XCTUnwrap(fix.body.points[.leftWrist]).y, 0.15, "drawn where the hand should be")
        XCTAssertEqual(fix.body.points[.rightWrist], down.body?.points[.rightWrist])
        let own = try XCTUnwrap(down.body), there = BodyShape(fix.body, aspect: 0.75), chain = PoseBody.Part.leftArm.joints
        let wrists = try [0, 0.25, 0.5, 0.75, 1].map { try XCTUnwrap(own.bent(chain, like: there, aspect: 0.75, share: $0).points[.leftWrist]) }
        XCTAssertEqual(wrists[0].y, try XCTUnwrap(own.points[.leftWrist]).y, accuracy: 0.001, "the swing starts at their own hand")
        XCTAssertEqual(wrists[4].y, try XCTUnwrap(fix.body.points[.leftWrist]).y, accuracy: 0.001)
        XCTAssertEqual(wrists.map(\.y), wrists.map(\.y).sorted(by: >), "and only goes up")
        XCTAssertEqual(TakeVerdict(photo: [down], take: [try spec(lower: 0.45)], details: nil), .unclear, "the legs are cut off, so nothing says they match")
        XCTAssertEqual(TakeVerdict(photo: [down], take: [down], details: nil, isClose: false), .unclear, "nothing backs up the small model")
        var seen = down
        seen.seenJoints = Set(Body3D.joints)
        XCTAssertEqual(TakeVerdict(photo: [down], take: [seen], details: nil, isClose: false), .matches)
        XCTAssertEqual(TakeVerdict(photo: [down], take: [], details: nil), .unclear)

        let left = try spec(x: 0.25), right = try spec(x: 0.75), raised = try spec(leftHand: SIMD3(0.3, 1, 0), elbow: SIMD3(0.35, 0.72, 0), x: 0.75)
        guard case .fix(let theirs) = TakeVerdict(photo: [left, raised], take: [left, right], details: nil) else { return XCTFail("one of them is off") }
        XCTAssertEqual(theirs.person, 1)
        XCTAssertEqual(theirs.text, "On the right: raise your left hand above your head")
        XCTAssertEqual(CoachInstruction.subjectTurn(degrees: 60, target: 0).posingText, "Face the camera")
        XCTAssertEqual(CoachInstruction.subjectTurn(degrees: 30).posingText, "Turn a little to your right")
    }

    func testBothPeopleAreAsBigAndAsHighWhenCompared() throws {
        func body(scale: Double, x: Double, y: Double) throws -> Body3D {
            let joints: [SIMD2<Double>] = [SIMD2(0.18, 0.5), SIMD2(-0.18, 0.5), SIMD2(0.25, 0.25), SIMD2(-0.25, 0.25), SIMD2(0.27, 0), SIMD2(-0.27, 0), SIMD2(0.1, 0), SIMD2(-0.1, 0),
                                           SIMD2(0.1, -0.42), SIMD2(-0.1, -0.42), SIMD2(0.1, -0.85), SIMD2(-0.1, -0.85), SIMD2(0, 0.7)]
            return try XCTUnwrap(Body3D(values: joints.flatMap { [x + $0.x * scale / 0.75, y - $0.y * scale, 0] } + [scale]))
        }
        let photo = CGSize(width: 900, height: 1200), tile = CGSize(width: 194, height: 590)
        let bodies = [try body(scale: 0.3, x: 0.4, y: 0.55), try body(scale: 0.45, x: 0.55, y: 0.5)]
        let subjects = bodies.map { CompareSubject(size: photo, bodies: [$0]) }
        XCTAssertFalse(subjects[0].isWide(in: CGSize(width: 390, height: 590)))
        let places = CompareSubject.places(subjects, in: tile, top: 100)
        let shown = zip(bodies, places).map { body, place in body.moved { CGPoint(x: place.minX + $0.x * place.width, y: place.minY + $0.y * place.height) } }
        XCTAssertEqual(shown[0].pointsPerMeter, shown[1].pointsPerMeter, accuracy: 0.5)
        XCTAssertEqual(shown[0].middle.y, shown[1].middle.y, accuracy: 0.5)
        for place in places { XCTAssertTrue(place.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: .zero, size: tile)), "no empty edges") }
        XCTAssertEqual(CompareSubject.places([subjects[0], CompareSubject(size: photo, bodies: [])], in: tile, top: 100)[1].midX, tile.width / 2, accuracy: 0.01)
    }

    func testHeadTipsSayWhereToLook() {
        let away = FaceTurn(yaw: 160, pitch: 0)
        XCTAssertEqual(CoachInstruction.head(from: away, to: FaceTurn(yaw: 70, pitch: 0), looksAtCamera: nil, body: 160).goal, "Ask them to look back over their right shoulder")
        XCTAssertEqual(CoachInstruction.head(from: FaceTurn(yaw: -160, pitch: 0), to: FaceTurn(yaw: -70, pitch: 0), looksAtCamera: true, body: -160).goal, "Ask them to look back over their left shoulder")
        func text(from live: (Double, Double), to target: (Double, Double)) -> String {
            CoachInstruction.head(from: FaceTurn(yaw: live.0, pitch: live.1), to: FaceTurn(yaw: target.0, pitch: target.1), looksAtCamera: nil).shootText
        }
        XCTAssertEqual(text(from: (45, 0), to: (3, 0)), "Ask them to look at the camera")
        XCTAssertEqual(text(from: (0, 0), to: (40, 0)), "Ask them to turn their head a little to their left")
        XCTAssertEqual(text(from: (30, 0), to: (-30, 0)), "Ask them to turn their head to their right")
        XCTAssertEqual(text(from: (0, 0), to: (0, 40)), "Ask them to look down a little")
    }

    func testEarsShowWhereAHeadPointsWithoutAFace() throws {
        func looking(_ degrees: Double) throws -> Body3D {
            var body = try person()
            body.ears = SIMD3(Float(cos(degrees * .pi / 180)), 0, Float(-sin(degrees * .pi / 180))) * 0.15
            return body
        }
        XCTAssertEqual(try XCTUnwrap(BodyShape(looking(60), aspect: 0.75).headYawDegrees), 60, accuracy: 0.1)
        XCTAssertEqual(firstTip(from: try looking(0), toward: try looking(60)).shootText, "Ask them to turn their head to their left")
        XCTAssertEqual(firstTip(from: try looking(-60), toward: try looking(0)).shootText, "Ask them to look at the camera")
        XCTAssertEqual(firstTip(from: try looking(0), toward: try looking(170)).shootText, "Ask them to look away from you")
        XCTAssertEqual(firstTip(from: try looking(170), toward: try looking(-170)).kind, .hold)
    }

    func testLibraryHeadDirectionSurvivesACloseLook() throws {
        let body = try person()
        let values = body.libraryValues
        XCTAssertNil(try XCTUnwrap(Body3D(values: values)).ears)
        XCTAssertNil(Body3D(values: values + [0]))
        let reference = try XCTUnwrap(Body3D(values: values + [0, 0, -0.15]))
        XCTAssertEqual(reference.libraryValues, values + [0, 0, -0.15])
        var live = body
        live.ears = SIMD3(0.15, 0, 0)
        let frame = LiveReading(frameAspect: 0.75, subjectBox: box, body: live, closeBody: live, closeLook: 1)
        let tip = bodyCoach(toward: reference).update(reading: frame, pitchDegrees: nil, rollDegrees: 0)
        XCTAssertEqual(tip.shootText, "Ask them to turn their head to their left")
    }

    func testAStandingLegHasAStoppingPoint() throws {
        let reference = try person(), bent = try person(rightKnee: SIMD3(-0.1, -0.27, 0.35))
        XCTAssertEqual(firstTip(from: bent, toward: reference).shootText, "Ask them to put their right foot under their right hip")
        XCTAssertNil(BodyShape(bent, aspect: 0.75).footAnchor(.rightAnkle))
    }

    func testAFaceTowardTheCameraIsNotAHeadTurnedAway() throws {
        // A hand by the face pulls the ears around, so they say the same in both.
        var body = try person()
        body.ears = SIMD3(Float(cos(40 * Double.pi / 180)), 0, Float(-sin(40 * Double.pi / 180))) * 0.15
        func tip(photoFace: FaceTurn?, face: FaceTurn?, details: PhotoDetails? = nil) -> CoachInstruction {
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            target.body = body
            target.faceTurn = photoFace
            let coach = LiveCoach(spec: target)
            coach.details = details
            return coach.update(reading: LiveReading(frameAspect: 0.75, subjectBox: box, body: body, faceTurn: face), pitchDegrees: nil, rollDegrees: 0)
        }
        let front = FaceTurn(yaw: 10, pitch: 0)
        XCTAssertEqual(tip(photoFace: nil, face: front).shootText, "Ask them to turn their head to their left")
        XCTAssertEqual(tip(photoFace: nil, face: nil).kind, .hold)
        XCTAssertEqual(tip(photoFace: FaceTurn(yaw: 40, pitch: 0), face: front).kind, .hold, "the photo's face was there to compare")
        XCTAssertEqual(tip(photoFace: nil, face: front, details: PhotoDetails(looksAtCamera: true)).kind, .hold)
    }

    func testAnArmTheTwoModelsDisagreeOnGetsNoTip() throws {
        let reference = try person()
        let live = try person(leftWrist: SIMD3(0.1, 0.4, 0.15))
        let coach = bodyCoach(toward: reference)
        var frame = reading(live)
        XCTAssertTrue(live.disputed(by: live.points, aspect: 0.75).isEmpty)
        var seen = live.points
        seen[.leftWrist] = reference.points[.leftWrist]
        frame.disputed = live.disputed(by: seen, aspect: 0.75)
        XCTAssertEqual(frame.disputed, [.leftWrist])
        XCTAssertEqual(coach.update(reading: frame, pitchDegrees: 0, rollDegrees: 0).kind, .hold)
        XCTAssertNotEqual(bodyCoach(toward: reference).update(reading: reading(live), pitchDegrees: 0, rollDegrees: 0).kind, .hold)
    }

    func testAHandNextToItsPlaceIsThere() throws {
        let reference = BodyShape(try person(leftElbow: SIMD3(0.3, 0.45, 0.1), leftWrist: SIMD3(0.12, 0.65, 0.1)), aspect: 0.75)
        func fix(_ wrist: SIMD3<Double>) throws -> PoseFix? {
            let live = BodyShape(try person(leftElbow: SIMD3(0.3, 0.45, 0.1), leftWrist: wrist), aspect: 0.75)
            return PoseMatcher.fixes(references: [reference], live: live, doubt: [:]).first { $0.joint == .leftWrist }
        }
        let near = SIMD3(0.22, 0.6, 0.12)
        XCTAssertNotEqual(BodyShape(try person(leftElbow: SIMD3(0.3, 0.45, 0.1), leftWrist: near), aspect: 0.75).handSpot(isLeft: true), .aboveHead)
        XCTAssertEqual(try fix(near)?.isThere, true)
        XCTAssertEqual(try fix(SIMD3(0.5, 0.2, 0.1))?.isThere, false)
    }

    func testAKnownPhotoTiltSettlesTheCameraHeight() throws {
        let level = try person(), leaning = try person(leaning: 30)
        func tip(_ live: Body3D, photoPitch: Double, pitch: Double?) -> CoachInstruction {
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            target.body = level
            target.tilt = PhotoTilt(pitchDegrees: photoPitch, focalHeights: 0.87)
            return LiveCoach(spec: target).update(reading: reading(live), pitchDegrees: pitch, rollDegrees: 0)
        }
        XCTAssertEqual(tip(level, photoPitch: 0, pitch: 0).kind, .hold)
        // The body looks the same, but the phone knows it is held higher.
        XCTAssertEqual(tip(level, photoPitch: 0, pitch: -30).kind, .lowerPhone)
        XCTAssertEqual(tip(level, photoPitch: -30, pitch: 0).kind, .raisePhone)
        XCTAssertEqual(tip(leaning, photoPitch: 0, pitch: 0).shootText, "Ask them to lean back a little")
        XCTAssertEqual(tip(level, photoPitch: -30, pitch: nil).kind, .hold, "without a motion sensor only the bodies count")
    }

    func testStandingSomeoneUpIsOneTip() throws {
        let standing = try person()
        var values = Body3D.joints.flatMap { [Double(standing.points[$0]!.x), Double(standing.points[$0]!.y), Double(standing.depth[$0]!)] }
            + [Double(standing.head.x), Double(standing.head.y), Double(standing.headDepth), Double(standing.pointsPerMeter)]
        // Knees up at hip height and toward the camera, feet below them.
        for knee in [8, 9] { values[knee * 3 + 1] = 0.5; values[knee * 3 + 2] = 0.42 }
        for ankle in [10, 11] { values[ankle * 3 + 1] = 0.69; values[ankle * 3 + 2] = 0.42 }
        let sitting = try XCTUnwrap(Body3D(values: values))
        XCTAssertEqual(firstTip(from: sitting, toward: standing).shootText, "Ask them to stand up")
        XCTAssertEqual(firstTip(from: standing, toward: sitting).shootText, "Ask them to sit down")
        XCTAssertEqual(firstTip(from: sitting, toward: sitting).kind, .hold)
    }

    func testADifferenceOnlyOneModelSeesIsNotATip() throws {
        let live = try person(), misread = try person(leftWrist: SIMD3(0.27, 0.2, 0.45))
        XCTAssertEqual(firstTip(from: live, toward: misread).kind, .adjustPose)
        XCTAssertEqual(firstTip(from: live, toward: misread, quick: live).kind, .hold)
    }

    func testTheBigModelsReadingHoldsUntilTheyMove() throws {
        let still = try person(), moved = try person(leftWrist: SIMD3(0.27, 0.8, 0)), big = try person(leftWrist: SIMD3(0.6, 0.3, 0))
        var held = HeldBody(), clock = Date()
        func add(_ body: Body3D, after seconds: Double = 0.1) -> (isDue: Bool, reading: LiveReading) {
            clock += seconds
            var reading = LiveReading(frameAspect: 0.75, subjectBox: box, body: body)
            let isDue = held.add(to: &reading, now: clock)
            return (isDue, reading)
        }
        XCTAssertTrue(add(still).isDue)
        XCTAssertEqual(add(still).reading.awaitingLook, true)
        XCTAssertNil(add(still).reading.closeBody)
        held.hold(big, small: still, now: clock)
        // It follows them around the frame.
        let shifted = add(still.moved { CGPoint(x: $0.x + 0.1, y: $0.y) })
        XCTAssertFalse(shifted.isDue)
        XCTAssertEqual(try XCTUnwrap(shifted.reading.closeBody?.points[.leftWrist]).x, try XCTUnwrap(big.points[.leftWrist]).x + 0.1, accuracy: 0.001)
        // One jumpy frame isn't a move, three are.
        XCTAssertEqual(add(moved).reading.closeLook, 1)
        XCTAssertFalse(add(still).isDue)
        XCTAssertFalse(add(moved).isDue)
        XCTAssertFalse(add(moved).isDue)
        let after = add(moved)
        XCTAssertTrue(after.isDue)
        XCTAssertNil(after.reading.closeLook)
        XCTAssertEqual(after.reading.awaitingLook, true)
        XCTAssertNotNil(after.reading.closeBody)
        held.hold(big, small: moved, now: clock)
        XCTAssertEqual(add(moved).reading.closeLook, 2)
        for _ in 0..<4 { _ = add(moved, after: 1.2) }
        XCTAssertTrue(add(moved, after: 1).isDue)
        for _ in 0..<4 { _ = add(moved, after: 1.2) }
        let expired = add(moved)
        XCTAssertNil(expired.reading.closeBody)
        XCTAssertEqual(expired.reading.awaitingLook, false)
        XCTAssertNil(add(moved, after: 3).reading.closeBody)
    }

    func testTappingTheSamePersonKeepsTheBigModelsReading() throws {
        let body = try person()
        func moved(_ meters: CGFloat) -> LiveReading {
            reading(body.moved { CGPoint(x: $0.x + meters * body.pointsPerMeter / 0.75, y: $0.y) })
        }
        XCTAssertFalse(moved(0.05).isSomeoneElse(than: reading(body)))
        XCTAssertTrue(moved(0.4).isSomeoneElse(than: reading(body)), "someone right next to them")
        XCTAssertTrue(reading(body).isSomeoneElse(than: nil))
        XCTAssertTrue(LiveReading(frameAspect: 0.75, subjectBox: box).isSomeoneElse(than: reading(body)))
    }

    func testTwoThingsToDoAreOneTip() throws {
        func limb(_ text: String, _ joint: PoseJoint) -> CoachInstruction { var tip = CoachInstruction.adjustPose(text); tip.correction = joint; return tip }
        func text(_ first: CoachInstruction, _ second: CoachInstruction) -> String? {
            var tip = first
            tip.also = [second]
            return first.canJoin(second) ? tip.shootText : nil
        }
        let lower = limb("Lower your left arm", .leftWrist), hip = CoachInstruction.place(.hip, hand: .rightWrist, both: false, inPocket: false)
        XCTAssertEqual(text(lower, limb("Lower your right arm", .rightWrist)), "Ask them to lower both arms")
        XCTAssertEqual(text(lower, hip), "Ask them to lower their left arm and bring their right hand to their hip")
        XCTAssertEqual(text(.subjectTurn(degrees: 30), hip), "Ask them to turn a little to their right and bring their right hand to their hip")
        XCTAssertEqual(text(hip, .subjectTurn(degrees: 30)), text(.subjectTurn(degrees: 30), hip), "turning comes first")
        XCTAssertEqual(text(limb("Bring your left arm forward", .leftWrist), hip), "Ask them to bring their left arm forward and their right hand to their hip")
        XCTAssertNil(text(lower, limb("Bend your right leg", .rightAnkle)), "hard to do both at once")
        XCTAssertNil(text(.panLeft, hip), "that is for the person with the phone")
        XCTAssertNil(text(hip, hip))
        var tip = lower
        tip.also = [hip]
        XCTAssertEqual(tip.corrections, [.leftWrist, .rightWrist])
        XCTAssertEqual(tip.mirrorText, "Lower your right arm and bring your left hand to your hip")
    }

    func testAPairedTipOnlyGetsShorter() throws {
        let target = try person(), start = Date()
        let raisedArm = try person(leftElbow: SIMD3(0.45, 0.5, 0), leftWrist: SIMD3(0.7, 0.55, 0))
        let turnedToo = try person(turned: 40, leftElbow: SIMD3(0.45, 0.5, 0), leftWrist: SIMD3(0.7, 0.55, 0))
        func texts(_ bodies: Body3D...) -> [String] {
            let coach = bodyCoach(toward: target)
            return bodies.enumerated().map { index, body in
                var tip = CoachInstruction.checkSetup
                for step in 0..<15 { tip = coach.update(reading: reading(body), pitchDegrees: nil, rollDegrees: 0, now: start + Double(index) * 1.5 + Double(step) / 10) }
                return tip.shootText
            }
        }
        let arm = "relax their left arm by their side"
        XCTAssertEqual(texts(turnedToo, turnedToo, raisedArm, target), ["Ask them to face you and \(arm)", "Ask them to face you and \(arm)", "Ask them to \(arm)", CoachInstruction.hold.shootText])
        XCTAssertEqual(texts(raisedArm, turnedToo), ["Ask them to \(arm)", "Ask them to \(arm)"], "nobody should have to read a line twice")
    }

    func testASecondLookMustActuallyAgree() throws {
        let target = try person(), turned = try person(turned: 50)
        let coach = bodyCoach(toward: target)
        func update(_ body: Body3D?, _ look: Int?, waiting: Bool = false) -> CoachInstruction {
            let frame = LiveReading(frameAspect: 0.75, subjectBox: box, body: target, closeBody: body,
                                    closeLook: look, awaitingLook: waiting)
            return coach.update(reading: frame, pitchDegrees: nil, rollDegrees: 0)
        }
        XCTAssertEqual(update(nil, nil, waiting: true), .checking)
        XCTAssertEqual(update(target, 1), .checking)
        XCTAssertEqual(update(turned, 2).kind, .subjectTurnLeft, "A blend with the first look would hide this turn")
        XCTAssertNil(coach.matchedLook)
        XCTAssertEqual(update(target, 3), .checking, "Stop asking for a turn as soon as they get there")
        XCTAssertEqual(update(target, 3), .checking)
        XCTAssertEqual(update(target, 4), .hold)
        XCTAssertEqual(update(target, nil, waiting: true), .checking)
        XCTAssertEqual(update(target, 5), .checking)
        XCTAssertEqual(update(target, 6), .hold)
    }

    func testAReadingTwiceAsBigIsThrownOut() throws {
        let small = try person()
        func big(_ scale: CGFloat) -> Body3D { small.moved { CGPoint(x: 0.5 + ($0.x - 0.5) * scale, y: 0.2 + ($0.y - 0.2) * scale) } }
        XCTAssertTrue(HeldBody.agree(big(1.1), small, aspect: 0.75))
        XCTAssertFalse(HeldBody.agree(big(2.3), small, aspect: 0.75))
        XCTAssertFalse(HeldBody.agree(small, big(2.3), aspect: 0.75))
    }

    func testTheBigModelsReadingFollowsAClearTurn() throws {
        // The small model gets an arm wrong, and that must not come along.
        let raised = SIMD3(0.6, 0.3, 0), clock = Date()
        func facing(_ degrees: Double) -> SIMD3<Float> { SIMD3(Float(cos(degrees * .pi / 180)), 0, Float(-sin(degrees * .pi / 180))) }
        func held(turned: Double = 0, above: Double = 0, head: Double = 0) throws -> (shape: BodyShape, body: Body3D) {
            var held = HeldBody(), big = try person(leftWrist: raised), small = try person(), now = try person(turned: turned, above: above)
            (big.ears, small.ears, now.ears) = (facing(0), facing(0), facing(head))
            var reading = LiveReading(frameAspect: 0.75, subjectBox: box, body: small)
            _ = held.add(to: &reading, now: clock)
            held.hold(big, small: small, now: clock)
            reading.body = now.moved { CGPoint(x: $0.x + 0.1, y: $0.y) }
            _ = held.add(to: &reading, now: clock + 0.1)
            let body = try XCTUnwrap(reading.closeBody)
            return (BodyShape(body, aspect: 0.75), body)
        }
        func assertSame(_ shape: BodyShape, _ wanted: Body3D, _ message: String, line: UInt = #line) {
            let wanted = BodyShape(wanted, aspect: 0.75)
            for joint in Body3D.joints { XCTAssertLessThan(simd_distance(shape.joints[joint]!, wanted.joints[joint]!), 0.01, "\(message): \(joint)", line: line) }
        }
        let turned = try held(turned: 50)
        assertSame(turned.shape, try person(turned: 50, leftWrist: raised), "turned")
        XCTAssertEqual(turned.body.points[.leftHip]!.x, try person(turned: 50).points[.leftHip]!.x + 0.1, accuracy: 0.01, "still where they are")
        XCTAssertEqual(try XCTUnwrap(turned.shape.headYawDegrees), 0, accuracy: 1, "still looking at the camera")
        assertSame(try held(above: 25).shape, try person(above: 25, leftWrist: raised), "seen from higher up")
        assertSame(try held(turned: 8).shape, try person(leftWrist: raised), "the small model wobbles this much")
        XCTAssertEqual(try XCTUnwrap(try held(head: 40).shape.headYawDegrees), 40, accuracy: 1)
    }

    func testTheBigModelsReadingFollowsTheLimbTheyWereAskedToMove() throws {
        let down = try person(), up = try person(leftElbow: SIMD3(0.43, 0.5, 0), leftWrist: SIMD3(0.68, 0.5, 0)), clock = Date()
        var held = HeldBody()
        func wrist(_ body: Body3D, after seconds: Double) throws -> CGPoint {
            var frame = reading(body)
            _ = held.add(to: &frame, now: clock + seconds)
            return try XCTUnwrap(frame.closeBody?.points[.leftWrist])
        }
        var first = reading(down)
        _ = held.add(to: &first, now: clock)
        held.hold(down, small: down, now: clock)
        XCTAssertEqual(try wrist(up, after: 0.1).y, down.points[.leftWrist]!.y, accuracy: 0.001, "nobody asked for that arm")
        held.asked = [.leftWrist]
        let followed = try wrist(up, after: 0.2)
        XCTAssertEqual(followed.x, up.points[.leftWrist]!.x, accuracy: 0.02)
        XCTAssertEqual(followed.y, up.points[.leftWrist]!.y, accuracy: 0.02)
        held.asked = []
        XCTAssertEqual(try wrist(up, after: 0.3).y, followed.y, accuracy: 0.001, "the arm is still up once the tip is gone")
        held.hold(down, small: up, now: clock + 0.4)
        XCTAssertEqual(try wrist(down, after: 0.5).y, down.points[.leftWrist]!.y, accuracy: 0.001, "a new look starts over")
    }

    func testATipStaysLongEnoughToRead() throws {
        let armUp = try person(leftElbow: SIMD3(0.43, 0.5, 0), leftWrist: SIMD3(0.68, 0.5, 0)), coach = bodyCoach(toward: try person())
        func update(_ body: Body3D, at time: Double) -> CoachInstruction {
            coach.update(reading: reading(body), pitchDegrees: nil, rollDegrees: 0, now: Date(timeIntervalSince1970: 100 + time))
        }
        let tip = update(armUp, at: 0)
        XCTAssertEqual(tip.correction, .leftWrist)
        // Being far off center is more urgent, but not worth cutting off a tip nobody had time to read.
        let away = armUp.moved { CGPoint(x: $0.x - 0.2, y: $0.y) }
        for step in 1...13 { XCTAssertEqual(update(away, at: Double(step) / 10), tip) }
        var last = tip
        for step in 14...25 { last = update(away, at: Double(step) / 10) }
        XCTAssertEqual(last.kind, .panLeft)
        // One that no longer applies goes right away.
        let fixed = bodyCoach(toward: try person())
        _ = fixed.update(reading: reading(armUp), pitchDegrees: nil, rollDegrees: 0, now: Date(timeIntervalSince1970: 100))
        for step in 1...9 { last = fixed.update(reading: reading(try person()), pitchDegrees: nil, rollDegrees: 0, now: Date(timeIntervalSince1970: 100 + Double(step) / 10)) }
        XCTAssertEqual(last.kind, .hold)
    }

    func testTheBigModelJudgesThePoseAndHasToAgreeTwice() throws {
        let down = try person(), up = try person(leftWrist: SIMD3(0.27, 0.8, 0))
        func coach(quick: Body3D) -> LiveCoach {
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            (target.body, target.quickBody) = (up, quick)
            return LiveCoach(spec: target, switchAfter: 1)
        }
        func tip(_ coach: LiveCoach, close: Body3D?, look: Int?) -> CoachInstruction {
            coach.update(reading: LiveReading(frameAspect: 0.75, subjectBox: box, body: down, closeBody: close, closeLook: look), pitchDegrees: nil, rollDegrees: 0)
        }
        // The small model misses the raised arm in the photo too, so it can't tell that theirs is down.
        XCTAssertNil(tip(coach(quick: down), close: nil, look: nil).correction)
        XCTAssertEqual(tip(coach(quick: down), close: down, look: 1).correction, .leftWrist)

        let right = coach(quick: up)
        XCTAssertEqual(tip(right, close: nil, look: nil).correction, .leftWrist)
        let matching = coach(quick: up)
        XCTAssertNotEqual(tip(matching, close: up, look: nil).kind, .hold)
        XCTAssertNotEqual(tip(matching, close: up, look: 1).kind, .hold)
        XCTAssertNotEqual(tip(matching, close: up, look: 1).kind, .hold)
        XCTAssertEqual(matching.matchedLook, 1)
        XCTAssertEqual(tip(matching, close: up, look: 2).kind, .hold)
        // Once it matches, moving a little doesn't take it away.
        XCTAssertEqual(tip(matching, close: up, look: nil).kind, .hold)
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
        XCTAssertEqual(try tip(scale: 0.65), .stepBack)
    }

    private func bodyCoach(toward reference: Body3D) -> LiveCoach {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = reference
        return LiveCoach(spec: target, switchAfter: 1)
    }

    private func reading(_ body: Body3D?) -> LiveReading {
        LiveReading(frameAspect: 0.75, subjectBox: box, body: body)
    }

    func testTheCameraFramesTheShotBeforeAskingAnyoneToMove() throws {
        let reference = try person()
        func result(_ move: @escaping (CGPoint) -> CGPoint, framesItself: Bool = true, canEnlarge: Bool = true) -> (tip: CoachInstruction, coach: LiveCoach) {
            let coach = bodyCoach(toward: reference)
            coach.framesItself = framesItself
            coach.canEnlarge = canEnlarge
            var tip = CoachInstruction.checkSetup
            for step in 0..<30 {
                tip = coach.update(reading: reading(reference.moved(by: move)), pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: Double(step) / 10))
            }
            return (tip, coach)
        }
        let aside = { (point: CGPoint) in CGPoint(x: point.x + 0.09, y: point.y) }
        let smaller = { (point: CGPoint) in CGPoint(x: 0.5 + (point.x - 0.5) * 0.8, y: 0.5 + (point.y - 0.5) * 0.8) }
        XCTAssertEqual(result(aside, framesItself: false).tip.kind, .panRight)
        XCTAssertEqual(result(aside).tip.kind, .hold)
        XCTAssertEqual(result(smaller, framesItself: false).tip.kind, .stepCloser)
        XCTAssertEqual(result(smaller).tip.kind, .hold)
        XCTAssertEqual(result(smaller, canEnlarge: false).tip.kind, .stepCloser)
        // Farther than the lens can see around them: someone has to move, and the picture never shows past its edge.
        let far = result { CGPoint(x: $0.x + 0.3, y: $0.y) }
        XCTAssertEqual(far.tip.kind, .panRight)
        for coach in [result(aside).coach, result(smaller).coach, far.coach] {
            let part = coach.frame.source(of: coach.visibleRegion)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -0.001, dy: -0.001).contains(part), "\(part)")
        }
    }

    /// The same person from so close that only the head and shoulders are in the frame.
    private func portrait(turned: Double = 0) throws -> Body3D {
        try person(turned: turned).moved { CGPoint(x: 0.5 + ($0.x - 0.5) * 3.4, y: 0.4 + ($0.y - 0.2) * 3.4) }
    }

    func testPortraitsAreCoached() throws {
        XCTAssertTrue(BodyShape(try portrait(), aspect: 0.75).isPortrait)
        XCTAssertFalse(BodyShape(try person(), aspect: 0.75).isPortrait)
        XCTAssertEqual(firstTip(from: try portrait(), toward: try portrait()).kind, .hold)
        XCTAssertEqual(firstTip(from: try portrait(turned: 60), toward: try portrait()).shootText, firstTip(from: try person(turned: 60), toward: try person()).shootText)
        XCTAssertEqual(firstTip(from: try portrait().moved { CGPoint(x: $0.x + 0.12, y: $0.y) }, toward: try portrait()).kind, .panRight)
        let turned = PoseMatcher.compare(references: [BodyShape(try portrait(), aspect: 0.75)], live: BodyShape(try portrait(turned: 60), aspect: 0.75))
        XCTAssertLessThan(try XCTUnwrap(turned).score, 85, "one portrait is not every portrait")
    }

    /// The tip after holding still for `seconds`.
    private func tip(_ coach: LiveCoach, seconds: Double, _ reading: LiveReading) -> CoachInstruction {
        var tip = CoachInstruction.checkSetup
        for step in 0...Int(seconds * 10) {
            tip = coach.update(reading: reading, pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: Double(step) / 10))
        }
        return tip
    }

    private func wholeBodyCoach(toward reference: Body3D) -> LiveCoach {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = reference
        target.seenJoints = Set(Body3D.joints)
        let coach = LiveCoach(spec: target, switchAfter: 1)
        coach.framesItself = true
        return coach
    }

    /// Someone next to someone else, `x` from the middle. `ears` is where the head points, in degrees toward the right of the picture.
    private func one(at x: Double, turned: Double = 0, armUp: Bool = false, scale: Double = 0.3, ears: Double? = nil) throws -> Body3D {
        var body = try person(turned: turned, leftWrist: armUp ? SIMD3(0.27, 0.8, 0) : SIMD3(0.27, 0, 0), scale: scale)
        if let ears {
            let toLeftEar = SIMD3(cos(ears * .pi / 180), 0, -sin(ears * .pi / 180)) * 0.15
            body = try XCTUnwrap(Body3D(values: body.libraryValues.prefix(40) + [toLeftEar.x, toLeftEar.y, toLeftEar.z]))
        }
        return body.moved { CGPoint(x: $0.x + x, y: $0.y) }
    }

    private func duoCoach(_ bodies: [Body3D]) -> LiveCoach {
        LiveCoach(people: bodies.map { body in
            var spec = ShotSpec(source: .fallback, subjectBox: body.box(aspect: 0.75), imageAspect: 0.75)
            spec.body = body
            return spec
        }, switchAfter: 1)
    }

    /// The tip after both hold still for `seconds`. `close` is whether the big model looks at them.
    @discardableResult
    private func tip(_ coach: LiveCoach, _ bodies: [Body3D?], from start: Double = 0, seconds: Double = 0.5, close: Bool = true) -> CoachInstruction {
        var tip = CoachInstruction.checkSetup
        for step in 0...Int(seconds * 10) {
            let now = start + Double(step) / 10, readings = bodies.map { body in
                body.map { LiveReading(frameAspect: 0.75, subjectBox: $0.box(aspect: 0.75), body: $0, closeBody: close ? $0 : nil, closeLook: close ? Int(now * 10) : nil) } ?? LiveReading(frameAspect: 0.75)
            }
            tip = coach.update(readings: readings, pitchDegrees: nil, rollDegrees: 0, now: Date(timeIntervalSince1970: now))
        }
        return tip
    }

    func testTwoPeopleOnlyMatchTogether() throws {
        let left = try one(at: -0.17, armUp: true), right = try one(at: 0.17)
        // From left to right, whatever order the photo's people come in.
        let coach = duoCoach([right, left])
        XCTAssertEqual(tip(coach, [left, right]).kind, .hold)
        XCTAssertEqual(coach.sides.map(\.isMatched), [true, true])

        let raise = tip(coach, [try one(at: -0.17), right], from: 1)
        XCTAssertEqual(raise.who, .left)
        XCTAssertTrue(raise.shootText.hasPrefix("Ask the one on the left to ") && raise.shootText.contains(" this "), raise.shootText)
        XCTAssertFalse(raise.shootText.contains("their left"), "left and right only say who")
        XCTAssertEqual(coach.sides.map(\.isMatched), [false, true])
    }

    func testTwoPeopleNeedTheBigModelForAPose() throws {
        let left = try one(at: -0.17), right = try one(at: 0.17), coach = duoCoach([left, right])
        XCTAssertEqual(tip(coach, [left, right], seconds: 5, close: false).kind, .checkSetup)
        XCTAssertEqual(tip(coach, [try one(at: -0.17, armUp: true), right], from: 6, close: false).kind, .checkSetup)
        XCTAssertEqual(coach.sides.map(\.isMatched), [false, false])
        XCTAssertEqual(tip(coach, [try one(at: -0.3), try one(at: 0.3)], from: 7, close: false).shootText, "Ask them to stand closer together")
    }

    func testThePhoneComesBeforeTheSpaceAndTheSpaceBeforeThePose() throws {
        let photo = [try one(at: -0.17), try one(at: 0.17)]
        func first(_ left: Double, _ right: Double, scales: (Double, Double) = (0.3, 0.3)) throws -> CoachInstruction {
            tip(duoCoach(photo), [try one(at: left, armUp: true, scale: scales.0), try one(at: right, scale: scales.1)])
        }
        let aside = try first(-0.15, 0.4)
        XCTAssertEqual(aside.kind, .panRight)
        XCTAssertEqual(aside.who, .phone)
        XCTAssertEqual(try first(-0.29, 0.29).shootText, "Ask them to stand closer together")
        XCTAssertEqual(try first(-0.09, 0.09).shootText, "Ask them to leave more space between them")
        XCTAssertEqual(try first(-0.17, 0.17, scales: (0.34, 0.27)).shootText, "Ask the one on the left to step back")
        XCTAssertEqual(try first(-0.17, 0.17).who, .left)
    }

    func testOnePersonIsDoneBeforeTheOther() throws {
        let left = try one(at: -0.17), right = try one(at: 0.17), coach = duoCoach([left, right])
        let first = tip(coach, [try one(at: -0.17, turned: 50), try one(at: 0.17, armUp: true)])
        let other: CoachInstruction.Audience = first.who == .left ? .right : .left
        // Even once the other one is much further off.
        let worse = first.who == .left ? [try one(at: -0.17, turned: 40), try one(at: 0.17, turned: 80, armUp: true)] : [try one(at: -0.17, turned: 100), try one(at: 0.17, armUp: true)]
        XCTAssertEqual(tip(coach, worse, from: 1, seconds: 2).who, first.who)
        let done = first.who == .left ? [left, worse[1]] : [worse[0], right]
        XCTAssertEqual(tip(coach, done, from: 4, seconds: 2).who, other)
    }

    func testTheSameForBothIsOneTip() throws {
        let faceUs = tip(duoCoach([try one(at: -0.17), try one(at: 0.17)]), [try one(at: -0.17, turned: 80), try one(at: 0.17, turned: 80)])
        XCTAssertEqual(faceUs.who, .both)
        XCTAssertEqual(faceUs.shootText, "Ask them to face you")
        let looking = duoCoach([try one(at: -0.17, ears: 80), try one(at: 0.17, ears: -80)])
        XCTAssertEqual(tip(looking, [try one(at: -0.17, ears: 0), try one(at: 0.17, ears: 0)]).shootText, "Ask them to look at each other")
        XCTAssertEqual(tip(looking, [try one(at: -0.17, ears: 80), try one(at: 0.17, ears: 0)], from: 1, seconds: 2).shootText, "Ask the one on the right to look at the other person")
    }

    func testSomeoneMissingIsWaitedForAndThenAskedFor() throws {
        let left = try one(at: -0.17), right = try one(at: 0.17), coach = duoCoach([left, right])
        XCTAssertEqual(tip(coach, [nil, nil]).shootText, "Line them up with the two figures")
        XCTAssertEqual(tip(coach, [left, right], from: 1).kind, .hold)
        XCTAssertEqual(tip(coach, [left, nil], from: 1.6, seconds: 1).kind, .hold, "a missed frame isn't someone leaving")
        XCTAssertEqual(tip(coach, [left, nil], from: 2.7, seconds: 1).shootText, "Get them both in the frame")
        XCTAssertEqual(coach.sides.map(\.isMissing), [false, true])
    }

    func testPeopleWhoTradePlacesTradePoses() throws {
        let coach = duoCoach([try one(at: -0.17, armUp: true), try one(at: 0.17)])
        XCTAssertEqual(tip(coach, [try one(at: -0.17, armUp: true), try one(at: 0.17)]).kind, .hold)
        // The readings keep following the same people.
        let traded = tip(coach, [try one(at: 0.17, armUp: true), try one(at: -0.17)], from: 1, seconds: 1)
        XCTAssertNotEqual(traded.kind, .hold)
        XCTAssertNotNil(traded.correction)
        XCTAssertEqual(tip(coach, [try one(at: 0.17), try one(at: -0.17, armUp: true)], from: 3, seconds: 1).kind, .hold)
    }

    func testFeetThatTheFrameCutsOffAreNotAMatch() throws {
        let reference = try person().moved { CGPoint(x: $0.x, y: $0.y + 0.06) }
        XCTAssertEqual(tip(wholeBodyCoach(toward: reference), seconds: 3, reading(reference)).kind, .hold)
        // Everything else is where it belongs.
        let longLegs = reference.moved { CGPoint(x: $0.x, y: $0.y > 0.7 ? $0.y + 0.09 : $0.y) }
        XCTAssertNotEqual(tip(wholeBodyCoach(toward: reference), seconds: 3, reading(longLegs)).kind, .hold)
    }

    func testLongLegsAreNotAskedToComeCloser() throws {
        let reference = try person()
        // As tall as in the photo, but with a shorter torso.
        func live(legs: CGFloat) -> Body3D {
            let small = reference.moved { CGPoint(x: 0.5 + ($0.x - 0.5) * 0.8, y: 0.5 + ($0.y - 0.5) * 0.8) }
            return small.moved { CGPoint(x: $0.x, y: $0.y > 0.5 ? 0.5 + ($0.y - 0.5) * legs : $0.y) }
        }
        XCTAssertEqual(firstTip(from: live(legs: 1), toward: reference).kind, .stepCloser)
        XCTAssertNotEqual(firstTip(from: live(legs: 1.5), toward: reference).kind, .stepCloser)
        // A photo without feet says nothing about how tall they should be.
        let cropped = reference.moved { CGPoint(x: $0.x, y: $0.y + 0.2) }
        XCTAssertEqual(firstTip(from: live(legs: 1.5).moved { CGPoint(x: $0.x, y: $0.y + 0.2) }, toward: cropped).kind, .stepCloser)
    }

    func testLegsBehindSomethingAreNotAMatch() throws {
        let body = try person()
        XCTAssertEqual(body.hiddenAnkles { _ in true }, [])
        XCTAssertEqual(body.hiddenAnkles { $0.y < 0.7 }, [.leftAnkle, .rightAnkle])
        var covered = reading(body)
        covered.hiddenAnkles = [.leftAnkle, .rightAnkle]
        XCTAssertEqual(tip(wholeBodyCoach(toward: body), seconds: 1, covered).kind, .checkSetup, "one look can be wrong, but it isn't a match yet")
        let matched = wholeBodyCoach(toward: body)
        XCTAssertEqual(tip(matched, seconds: 1, reading(body)).kind, .hold)
        XCTAssertEqual(matched.update(reading: covered, pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: 1.1)).kind, .hold)
        XCTAssertEqual(tip(wholeBodyCoach(toward: body), seconds: 3, covered).shootText, "Ask them to move to where their legs show")
        XCTAssertEqual(tip(bodyCoach(toward: body), seconds: 3, covered).kind, .hold, "the photo doesn't show them either")
    }

    func testAHandIsPlacedByTheHandAndNotTheWrist() throws {
        let body = try person(leftElbow: SIMD3(0.3, 0.45, 0.1), leftWrist: SIMD3(0.12, 0.55, 0.1))
        func spot(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 0.5 + x * 0.45 / 0.75, y: 0.5 - y * 0.45) }
        func tip(photo: CGPoint, live: CGPoint?) -> CoachInstruction {
            var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
            target.body = body
            target.hands = [.leftWrist: photo]
            var frame = reading(body)
            frame.hands = live.map { [.leftWrist: $0] }
            return LiveCoach(spec: target, switchAfter: 1).update(reading: frame, pitchDegrees: 0, rollDegrees: 0)
        }
        let inHair = spot(0.18, 0.7), underChin = spot(0.02, 0.54)
        XCTAssertEqual(tip(photo: inHair, live: inHair).kind, .hold)
        XCTAssertEqual(tip(photo: inHair, live: nil).kind, .hold, "a hand Vision misses is not a wrong one")
        XCTAssertEqual(tip(photo: inHair, live: underChin).shootText, "Ask them to bring their left hand beside their head")
        XCTAssertEqual(tip(photo: underChin, live: inHair).shootText, "Ask them to bring their left hand to their chin")
    }

    func testAHandThePhotoShowsHasToShow() throws {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = try person()
        var covered = reading(try person())
        covered.hiddenHands = [.rightWrist]
        XCTAssertEqual(tip(LiveCoach(spec: target, switchAfter: 1), seconds: 3, covered).kind, .hold, "the photo doesn't show it either")
        target.hands = [.rightWrist: target.body!.points[.rightWrist]!]
        XCTAssertEqual(tip(LiveCoach(spec: target, switchAfter: 1), seconds: 1, covered).kind, .checkSetup, "one look can be wrong, but it isn't a match yet")
        XCTAssertEqual(tip(LiveCoach(spec: target, switchAfter: 1), seconds: 3, covered).shootText, "Ask them to show their right hand")
        let holding = LiveCoach(spec: target, switchAfter: 1)
        holding.details = PhotoDetails(touches: [.init(hand: .rightWrist, object: "a cup", isHeld: true)])
        XCTAssertEqual(tip(holding, seconds: 3, covered).shootText, "Ask them to hold a cup in their right hand")
    }

    func testAHandThatHoldsSomethingIsLookedAtBeforeAMatch() throws {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = try person()
        let hand = target.body!.points[.rightWrist]!
        target.hands = [.rightWrist: hand]
        var live = reading(try person())
        live.hands = [.rightWrist: hand]
        func coach(canLook: Bool = true) -> LiveCoach {
            let coach = LiveCoach(spec: target, switchAfter: 1)
            // The model sometimes gives the other hand the cup too. Only a hand that shows counts.
            coach.details = PhotoDetails(touches: [.init(hand: .leftWrist, object: "a cup", isHeld: true), .init(hand: .rightWrist, object: "a cup", isHeld: true)])
            coach.looksAtHands = canLook
            return coach
        }
        XCTAssertEqual(tip(coach(canLook: false), seconds: 1, live).kind, .hold)
        let slow = coach()
        XCTAssertEqual(tip(slow, seconds: 1, live).kind, .checkSetup, "nobody has looked yet")
        XCTAssertEqual(slow.handToCheck, .rightWrist)
        let wristOnly = coach()
        var partial = reading(try person())
        partial.confirmed = [.rightWrist]
        XCTAssertEqual(tip(wristOnly, seconds: 1, partial).kind, .checkSetup)
        XCTAssertEqual(wristOnly.handToCheck, .rightWrist)
        XCTAssertEqual(tip(wristOnly, seconds: 9, partial).kind, .hold)
        XCTAssertNil(wristOnly.handToCheck)
        XCTAssertNil(wristOnly.handIsEmpty)
        XCTAssertEqual(tip(coach(), seconds: 9, live).kind, .hold, "a look that never comes back can't keep the match away")
        let empty = coach()
        empty.handIsEmpty = true
        XCTAssertEqual(tip(empty, seconds: 1, live).shootText, "Ask them to hold a cup in their right hand")
        XCTAssertEqual(empty.handToCheck, .rightWrist, "it is looked at again until something is in it")
        empty.handIsEmpty = false
        XCTAssertEqual(empty.update(reading: live, pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: 1.1)).kind, .hold)
        XCTAssertNil(empty.handToCheck)
    }

    func testAPropNeedsAVisibleHandAtTheRightHeight() throws {
        let body = try person()
        let wrist = try XCTUnwrap(body.points[.rightWrist])
        var spec = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        spec.body = body
        spec.seenJoints = [.rightWrist]
        spec.hands = [.rightWrist: wrist]
        func instruction(_ hand: CGPoint?, hidden: Set<PoseJoint>? = nil) -> CoachInstruction {
            let coach = LiveCoach(spec: spec, switchAfter: 1)
            coach.details = PhotoDetails(touches: [.init(hand: .rightWrist, object: "a cup", isHeld: true)])
            var frame = reading(body)
            frame.hands = hand.map { [.rightWrist: $0] }
            frame.hiddenHands = hidden
            return tip(coach, seconds: 3, frame)
        }
        XCTAssertEqual(instruction(nil, hidden: [.rightWrist]).shootText, "Ask them to hold a cup in their right hand")
        XCTAssertEqual(instruction(wrist), .hold)
        XCTAssertEqual(instruction(CGPoint(x: wrist.x, y: wrist.y - 0.08)).shootText, "Ask them to lower their right hand holding a cup")
    }

    func testGivingUpOnAHiddenHandDoesNotSilenceTheArm() throws {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        target.body = try person()
        target.hands = [.leftWrist: target.body!.points[.leftWrist]!]
        let coach = LiveCoach(spec: target, switchAfter: 1)
        var covered = reading(try person())
        covered.hiddenHands = [.leftWrist]
        XCTAssertEqual(tip(coach, seconds: 30, covered).kind, .checkSetup, "asking any longer won't help")
        let raised = reading(try person(leftElbow: SIMD3(0.4, 0.6, 0), leftWrist: SIMD3(0.45, 0.85, 0)))
        var shown = CoachInstruction.checkSetup
        for step in 1...10 { shown = coach.update(reading: raised, pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: 30 + Double(step) / 10)) }
        XCTAssertEqual(shown.correction, .leftWrist, shown.shootText)

        let empty = LiveCoach(spec: target, switchAfter: 1)
        empty.details = PhotoDetails(touches: [.init(hand: .leftWrist, object: "a cup", isHeld: true)])
        empty.handIsEmpty = true
        XCTAssertEqual(tip(empty, seconds: 30, raised).kind, .checkSetup)
        empty.handIsEmpty = false
        for step in 1...10 { shown = empty.update(reading: raised, pitchDegrees: 0, rollDegrees: 0, now: Date(timeIntervalSince1970: 30 + Double(step) / 10)) }
        XCTAssertEqual(shown.kind, .adjustPose)
        XCTAssertFalse(shown.shootText.contains("cup"), shown.shootText)
    }

    func testAHandAtTheWrongHeightIsNotAMatch() throws {
        let photo = try person(leftElbow: SIMD3(0.35, 0.2, 0.05), leftWrist: SIMD3(0.2, 0.3, 0.2)), live = try person(leftElbow: SIMD3(0.35, 0.22, 0.05), leftWrist: SIMD3(0.24, 0.38, 0.17))
        func gap(_ rise: Double) -> Double? {
            let hand = photo.points[.leftWrist]!, higher = CGPoint(x: hand.x, y: hand.y - rise * 0.45)
            return PoseMatcher.fixes(references: [BodyShape(photo, aspect: 0.75, hands: [.leftWrist: hand])],
                                     live: BodyShape(live, aspect: 0.75, hands: [.leftWrist: higher]), doubt: [:]).first { $0.joint == .leftWrist }?.handGap
        }
        XCTAssertGreaterThan(try XCTUnwrap(gap(0.35)), 1)
        XCTAssertLessThan(try XCTUnwrap(gap(0.05)), 1)
    }

    func testALegOnlyThePhotosModelReadsIsAskedAboutOnce() throws {
        var target = ShotSpec(source: .fallback, subjectBox: box, imageAspect: 0.75)
        let down = try person()
        target.body = try person(rightKnee: SIMD3(-0.1, 0.25, 0.3))
        target.quickBody = down
        let coach = LiveCoach(spec: target, switchAfter: 1)
        XCTAssertEqual(tip(coach, seconds: 3, reading(down)).shootText, "Ask them to match their right leg to the photo")
        XCTAssertTrue(CoachInstruction.compare(.rightAnkle).kind.isMatch, "the shutter doesn't wait for it")
        XCTAssertEqual(tip(LiveCoach(spec: target, switchAfter: 1), seconds: 9, reading(down)).kind, .hold)
    }

    func testVisionsSwappedSidesAreTranslatedOnce() throws {
        let body = try person(leftWrist: SIMD3(0.5, 0.5, 0))
        let swapped = Dictionary(uniqueKeysWithValues: body.points.filter { $0.key != .rightWrist }.map { ($0.key.mirrored, $0.value) })
        XCTAssertNil(swapped[.leftWrist], "Vision calls the wrist it misses the left one")
        let named = body.matched(swapped, aspect: 0.75)
        XCTAssertEqual(named, body.points.filter { $0.key != .rightWrist })
        XCTAssertEqual(body.disputed(by: named, aspect: 0.75), [])
    }

    func testAShootReplaysToTheSameTips() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = ShootRecorder(folder: folder), coach = LiveCoach(spec: wholeBodyCoach(toward: try person()).spec)
        coach.framesItself = true
        recorder.write(.coach(spec: coach.spec, pose: nil, aspect: 0.75))
        var said: [String] = []
        for step in 0..<40 {
            let time = Date(timeIntervalSince1970: Double(step) / 10)
            let live = reading(step < 20 ? try person(turned: 60) : try person().moved { CGPoint(x: $0.x + 0.3, y: $0.y) })
            let tip = coach.update(reading: live, pitchDegrees: 3, rollDegrees: 1, now: time)
            said.append(tip.shootText)
            recorder.write(.frame(.init(time: time, reading: live, pitch: 3, roll: 1, zoom: coach.zoom, canZoomOut: coach.canZoomOut, canZoomIn: coach.canZoomIn,
                                        canBrighten: coach.canBrighten, canEnlarge: coach.canEnlarge, region: coach.visibleRegion, details: nil, tip: tip.shootText)))
        }
        recorder.finish()
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let replayed = try ShootRecorder.replay(Data(contentsOf: file))
        XCTAssertGreaterThan(Set(said).count, 1)
        XCTAssertEqual(replayed.map(\.then), said)
        XCTAssertEqual(replayed.map(\.now), said)
    }

    func testAnArmThatJumpsBetweenReadingsIsNotATip() throws {
        let coach = bodyCoach(toward: try person()), start = Date()
        let up = try person(leftWrist: SIMD3(0.45, 0.4, 0)), down = try person()
        var steady = CoachInstruction.Kind.hold
        for step in 0..<40 { coach.update(reading: reading(step % 2 == 0 ? up : down), pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval(Double(step) / 10)) }
        XCTAssertEqual(coach.instruction?.kind, .hold)
        for step in 40..<80 { steady = coach.update(reading: reading(up), pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval(Double(step) / 10)).kind }
        XCTAssertEqual(steady, .adjustPose)
    }

    func testAFrameWithoutABodyKeepsTheLastOne() throws {
        let coach = bodyCoach(toward: try person()), start = Date()
        coach.update(reading: reading(try person()), pitchDegrees: 0, rollDegrees: 0, now: start)
        XCTAssertEqual(coach.update(reading: reading(nil), pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval(0.1)).kind, .hold)
        XCTAssertNotNil(coach.poseMatch)
        coach.update(reading: nil, pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval(2))
        XCTAssertNil(coach.poseMatch)
    }

    func testZoomTakesOverWhenNobodyCanStepBack() throws {
        let coach = bodyCoach(toward: try person()), start = Date(), near = try person(scale: 0.6)
        func kind(from first: Int, to last: Int, _ body: Body3D) -> CoachInstruction.Kind {
            for step in first..<last { coach.update(reading: reading(body), pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval(Double(step) / 5)) }
            return coach.instruction!.kind
        }
        coach.canZoomOut = true
        XCTAssertEqual(kind(from: 0, to: 30, near), .stepBack)
        XCTAssertEqual(kind(from: 30, to: 50, near), .zoomOut)
        XCTAssertEqual(kind(from: 50, to: 70, try person()), .hold)
        XCTAssertEqual(kind(from: 70, to: 90, near), .stepBack, "Fixed once, so walking is worth asking for again")
    }

    func testAlmostTheOtherWayAroundStillTurns() throws {
        // One model reads a little more than half a turn and the other a little less.
        let tip = firstTip(from: try person(), toward: try person(turned: 175), quick: try person(turned: 185))
        XCTAssertTrue([.subjectTurnLeft, .subjectTurnRight].contains(tip.kind))
    }

    func testVisibleRegionFollowsTheViewfinder() {
        let tall = FrameMapping.visibleRegion(frameAspect: 0.75, viewSize: CGSize(width: 300, height: 500))
        XCTAssertEqual(tall.width, 0.8, accuracy: 0.001)
        XCTAssertEqual(tall.height, 1, accuracy: 0.001)
        let wide = FrameMapping.visibleRegion(frameAspect: 0.75, viewSize: CGSize(width: 400, height: 400))
        XCTAssertEqual(wide, CGRect(x: 0, y: 0.125, width: 1, height: 0.75))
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
        for second in 0...5 { XCTAssertEqual(after(Double(second)), .sceneLight) }
        XCTAssertEqual(after(7), .hold)
    }

    func testAFaceThatStaysDarkIsBrightenedWithTheCamera() {
        func kinds(canBrighten: Bool) -> [CoachInstruction.Kind] {
            let coach = LiveCoach(spec: spec, switchAfter: 1), start = Date()
            var dark = reading()
            dark.faceLight = -2.8
            coach.canBrighten = canBrighten
            return (0...14).reduce(into: []) { kinds, second in
                let kind = coach.update(reading: dark, pitchDegrees: 10, rollDegrees: 0, now: start.addingTimeInterval(Double(second))).kind
                if kinds.last != kind { kinds.append(kind) }
            }
        }
        XCTAssertEqual(kinds(canBrighten: true), [.faceShadow, .brightenFace, .hold])
        XCTAssertEqual(kinds(canBrighten: false), [.faceShadow, .hold], "Already brightened by hand")
    }

    func testZoomComesSoonerWhenTheyAreFarOff() throws {
        func secondsToZoom(scale: Double, canZoom: Bool = true) throws -> Double? {
            let coach = bodyCoach(toward: try person()), start = Date(), far = try person(scale: scale)
            coach.canZoomIn = canZoom
            return stride(from: 0, to: 12, by: 0.1).first { coach.update(reading: reading(far), pitchDegrees: 0, rollDegrees: 0, now: start.addingTimeInterval($0)).kind == .zoomIn }
        }
        let far = try XCTUnwrap(secondsToZoom(scale: 0.3)), near = try XCTUnwrap(secondsToZoom(scale: 0.36))
        XCTAssertLessThanOrEqual(far, 5)
        XCTAssertGreaterThan(near, 7)
        XCTAssertNil(try secondsToZoom(scale: 0.3, canZoom: false))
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
        var now = Date()
        func kind(roll: Double, readings: Int = 20) -> CoachInstruction.Kind {
            for _ in 0..<readings {
                now += 0.3
                coach.update(reading: reading(), pitchDegrees: 10, rollDegrees: roll, now: now)
            }
            return coach.instruction!.kind
        }
        XCTAssertEqual(kind(roll: 3.5), .hold)
        XCTAssertEqual(kind(roll: 4.5), .hold, "A photo that is ready stays ready through small slips")
        XCTAssertEqual(kind(roll: 5.5), .level)
        for roll in stride(from: 5.4, to: 3.5, by: -0.2) { _ = kind(roll: roll, readings: 1) }
        XCTAssertEqual(kind(roll: 3.5, readings: 5), .level)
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
        XCTAssertEqual(coach.instruction, .takeFew)
        coach.guidePlacement = PoseGuidePlacement(scale: 0.99)
        XCTAssertEqual(kind(scale: 1.2, after: 17.5), .stepBack)
    }

    func testAPoseThatWordsDontFixMovesOn() throws {
        let raised = try person(leftElbow: SIMD3(0.43, 0.5, 0), leftWrist: SIMD3(0.68, 0.5, 0)), coach = bodyCoach(toward: raised), start = Date()
        func tip(_ body: Body3D, from: Double, seconds: Double) -> CoachInstruction {
            var tip = CoachInstruction.checkSetup
            for step in 0..<Int(seconds * 10) { tip = coach.update(reading: reading(body), pitchDegrees: nil, rollDegrees: 0, now: start + from + Double(step) / 10) }
            return tip
        }
        let down = try person()
        XCTAssertEqual(tip(down, from: 0, seconds: 2).correction, .leftWrist)
        XCTAssertEqual(tip(down, from: 2, seconds: 40), .takeFew)
        coach.retry()
        XCTAssertEqual(tip(down, from: 42, seconds: 2).correction, .leftWrist, "a new round, so it gets another go")
        XCTAssertEqual(tip(raised, from: 44, seconds: 3), .hold)
    }

    func testARoundHasTwoPoseTipsAndThenItIsTimeToShoot() {
        var arm = CoachInstruction.adjustPose("Raise your left arm"), leg = CoachInstruction.adjustPose("Bend your left leg")
        (arm.correction, leg.correction) = (.leftWrist, .leftAnkle)
        let turn = CoachInstruction.subjectTurn(degrees: 60), start = Date()
        func play(_ round: inout ShootRound, _ tip: CoachInstruction, _ seconds: ClosedRange<Double>, isOff: Bool = true) -> CoachInstruction {
            stride(from: seconds.lowerBound, through: seconds.upperBound, by: 0.1).map { round.line(for: tip, isOff: { _ in isOff }, now: start + $0) }.last!
        }
        var round = ShootRound()
        XCTAssertEqual(play(&round, .findSubject, 0...9), .findSubject, "waiting for someone costs nothing")
        XCTAssertEqual(play(&round, .aimUp, 9...12), .aimUp)
        XCTAssertEqual(play(&round, turn, 12...12.5), turn, "too short to read, so it doesn't count")
        XCTAssertEqual(play(&round, arm, 12.6...15), arm)
        XCTAssertEqual(play(&round, leg, 15.1...17.5), leg)
        XCTAssertEqual(play(&round, arm, 17.6...18), arm, "still one of the two")
        XCTAssertEqual(play(&round, .lean(on: nil), 18.1...18.2), .takeFew)
        XCTAssertEqual(play(&round, .aimUp, 18.3...19), .takeFew, "no tips while shooting")
        XCTAssertEqual(play(&round, .lostSubject, 19.1...19.2), .lostSubject)
        XCTAssertEqual(play(&round, .hold, 19.3...19.4), .hold, "the ring still turns blue")
        XCTAssertEqual(play(&round, arm, 19.5...19.6), .takeFew)

        var stuck = ShootRound()
        XCTAssertEqual(play(&stuck, arm, 0...9), arm)
        XCTAssertEqual(play(&stuck, arm, 9.1...11), .takeFew)
        var phone = ShootRound()
        XCTAssertEqual(play(&phone, .aimUp, 0...19), .aimUp)
        XCTAssertEqual(play(&phone, .aimDown, 19.1...21), .takeFew)
    }

    func testGoingAgainStartsWithTheOneFix() {
        let hair = CoachInstruction.place(.face, hand: .rightWrist, both: false, inPocket: false), start = Date()
        func after(_ seconds: Double, _ tip: CoachInstruction, isOff: Bool) -> CoachInstruction {
            var round = ShootRound(fix: hair), line = round.line(for: .lostSubject, now: start - 5)
            XCTAssertTrue(line.isAgain, "shown while the phone changes hands")
            for step in 0...Int(seconds * 10) { line = round.line(for: tip, isOff: { _ in isOff }, now: start + Double(step) / 10) }
            return line
        }
        XCTAssertEqual(after(9, .aimUp, isOff: true).correction, .rightWrist)
        XCTAssertEqual(after(11, .subjectTurn(degrees: 60), isOff: true), .takeFew, "nothing else about the pose")
        XCTAssertTrue(after(1.5, .hold, isOff: false).isAgain, "long enough to read")
        XCTAssertEqual(after(3, .hold, isOff: false), .hold)
        XCTAssertEqual(after(3, .aimUp, isOff: false), .aimUp)

        func said(_ tip: CoachInstruction, isMirror: Bool = false) -> String {
            var tip = tip
            tip.isAgain = true
            return tip.line(isMirror: isMirror)
        }
        XCTAssertEqual(said(hair), "This time: right hand to their face or hair")
        XCTAssertEqual(said(hair, isMirror: true), "This time: left hand to your face or hair")
        XCTAssertEqual(said(.place(.hip, hand: .leftWrist, both: true, inPocket: true)), "This time: both hands in their pockets")
        XCTAssertEqual(said(.place(.crossed, hand: .leftWrist, both: true, inPocket: false)), "This time, ask them to cross their arms")
        XCTAssertEqual(said(.showLegs), "This time, ask them to move to where their legs show")
        var left = hair
        left.who = .left
        XCTAssertEqual(said(left), "This time, ask the one on the left to bring this hand to their face or hair")
    }

    func testTheFixIsOffUntilTheyDoIt() throws {
        let raised = try person(leftElbow: SIMD3(0.43, 0.5, 0), leftWrist: SIMD3(0.68, 0.5, 0)), coach = bodyCoach(toward: raised), start = Date()
        var arm = CoachInstruction.adjustPose("Raise your left arm")
        arm.correction = .leftWrist
        XCTAssertTrue(coach.isOff(arm), "nobody there yet")
        for step in 0..<20 { coach.update(reading: reading(try person()), pitchDegrees: nil, rollDegrees: 0, now: start + Double(step) / 10) }
        XCTAssertTrue(coach.isOff(arm))
        for step in 20..<50 { coach.update(reading: reading(raised), pitchDegrees: nil, rollDegrees: 0, now: start + Double(step) / 10) }
        XCTAssertFalse(coach.isOff(arm))
    }

    func testATipThatNeverHelpsGoesAwayEvenIfTheyKeepMoving() throws {
        func secondsOnScreen(_ degreesOff: (Double) -> Double) throws -> (tip: Double, last: CoachInstruction.Kind) {
            let coach = bodyCoach(toward: try person())
            var seconds = 0.0, kind = CoachInstruction.Kind.hold
            for step in 0..<300 {
                let time = Double(step) / 10
                kind = coach.update(reading: reading(try person(turned: degreesOff(time))), pitchDegrees: nil, rollDegrees: 0, now: Date(timeIntervalSince1970: time)).kind
                if kind == .subjectTurnLeft || kind == .subjectTurnRight { seconds += 0.1 }
            }
            return (seconds, kind)
        }
        let swaying = try secondsOnScreen { 45 + 15 * sin($0 * 1.3) }
        XCTAssertLessThan(swaying.tip, 13)
        XCTAssertEqual(swaying.last, .checkSetup, "still not a match")
        XCTAssertLessThan(try secondsOnScreen { $0.truncatingRemainder(dividingBy: 5) < 0.6 ? 5 : 45 }.tip, 13, "one lucky moment doesn't start it over")
        XCTAssertEqual(try secondsOnScreen { max(0, 90 - $0 * 6) }.last, .hold, "slow but getting there")
        XCTAssertEqual(try secondsOnScreen { $0 < 15 ? 45 : 20 }.last, .hold, "close enough after the tip gave up")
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
            XCTAssertTrue((-0.001...viewSize.width + 0.001).contains(point.x), "drawn x \(point.x) is off screen")
        }
    }
}
