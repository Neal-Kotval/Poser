import simd
import XCTest
@testable import Poser

final class PeelTests: XCTestCase {
    private func peel() -> Peel {
        Peel(edge: [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 1)], stuck: CGRect(x: 100, y: 100, width: 200, height: 400),
             home: CGRect(x: 50, y: 50, width: 250, height: 500), photo: CGRect(x: 0, y: 0, width: 400, height: 600))
    }

    func testOnlyPeopleWithAClearGapCanBePeeledAlone() {
        func person(_ x: CGFloat, _ width: CGFloat) -> Sticker {
            Sticker(image: UIImage(), frame: CGRect(x: x, y: 100, width: width, height: 800), source: CGSize(width: 1000, height: 1400))
        }
        XCTAssertEqual(person(200, 200).gap(to: person(450, 200))?.frame.midX, 425)
        XCTAssertNil(person(200, 200).gap(to: person(405, 200)), "side by side, touching")
        XCTAssertNil(person(200, 300).gap(to: person(350, 300)), "hugging")
    }

    private func run(_ peel: inout Peel, _ seconds: Float) {
        for _ in 0..<Int(seconds * 240) { peel.step(1 / 240) }
    }

    func testSmallMovementsLeaveThePeelAtRest() {
        var peel = peel()
        for drag in [Peel.Point(12, 0), .init(9, 9), .init(0, -15)] {
            peel.drag = drag
            run(&peel, 0.5)
            XCTAssertEqual(peel.pull, Peel.restPull)
            XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
        }
        peel.letGo(predicted: .init(0, -600))
        run(&peel, 1)
        XCTAssertFalse(peel.isOff)
    }

    func testTheLooseCornerIsWhereItCurlsAndNudgingNeverPeelsIt() {
        var peel = peel()
        XCTAssertEqual(peel.corner, CGPoint(x: 300, y: 500))
        run(&peel, 1.5)
        peel.nudge()
        run(&peel, 0.08)
        XCTAssertGreaterThan(peel.travel, Peel.rest + 20)
        run(&peel, 1.5)
        XCTAssertFalse(peel.isOff)
        XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
    }

    func testAShortPullSticksBackDown() {
        var peel = peel()
        run(&peel, 1.5)
        XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
        peel.drag = .init(-30, -60)
        run(&peel, 0.3)
        XCTAssertGreaterThan(peel.travel, 80)
        peel.letGo(predicted: .init(-32, -64))
        run(&peel, 1.5)
        XCTAssertFalse(peel.isOff)
        XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
    }

    func testAnActivePeelIgnoresSmallAdjustmentsButStillTurns() {
        var peel = peel()
        peel.drag = .init(-100, 0)
        run(&peel, 1)
        let direction = peel.pull
        let travel = peel.travel

        for drag in [Peel.Point(-102, 3), .init(-97, -5), .init(-104, 6)] {
            peel.drag = drag
            run(&peel, 0.3)
            XCTAssertEqual(simd_distance(peel.pull, direction), 0, accuracy: 0.001)
            XCTAssertEqual(peel.travel, travel, accuracy: 0.01)
        }

        peel.drag = .init(-105, -60)
        run(&peel, 0.4)
        XCTAssertLessThan(peel.pull.y, direction.y - 0.1)
    }

    func testAWobbleEarlyInThePullBarelyTurnsIt() {
        var peel = peel()
        peel.drag = Peel.restPull * 40
        run(&peel, 0.4)
        let direction = peel.pull
        peel.drag = Peel.restPull * 40 + .init(14, -10)
        run(&peel, 0.4)
        XCTAssertGreaterThan(simd_dot(peel.pull, direction), 0.99)
    }

    func testThePeelFollowsTheFingerWithoutSteps() {
        var peel = peel()
        peel.drag = Peel.restPull * 120
        run(&peel, 1)
        var last = peel.travel
        for length in stride(from: Float(120), through: 200, by: 1) {
            peel.drag = Peel.restPull * length
            run(&peel, 1 / 60)
            XCTAssertLessThan(peel.travel - last, 1.6)
            last = peel.travel
        }
        XCTAssertGreaterThan(last, 190)
    }

    func testAQuickFlickDoesNotPeelIt() {
        var peel = peel()
        run(&peel, 1)
        peel.drag = Peel.restPull * 70
        run(&peel, 0.1)
        peel.letGo(predicted: Peel.restPull * 700)
        run(&peel, 2)
        XCTAssertFalse(peel.isOff)
        XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
    }

    func testALongPullComesOffAndLandsFlat() {
        var peel = peel()
        peel.drag = .init(-150, -260)
        run(&peel, 0.3)
        peel.letGo(predicted: .init(-150, -260))
        run(&peel, 3)
        XCTAssertTrue(peel.isOff)
        XCTAssertTrue(peel.isSettled)
        let look = peel.look(in: CGSize(width: 400, height: 800), tilt: .zero)
        XCTAssertEqual(look.radius, 0)
        XCTAssertEqual(look.size.x, 250, accuracy: 1)
    }

    func testAFullPeelWaitsForRelease() {
        var peel = peel()
        let drag = Peel.Point(-450, -650)
        peel.drag = drag
        run(&peel, 1)
        XCTAssertEqual(peel.progress, 1)
        XCTAssertFalse(peel.isOff)

        peel.letGo(predicted: drag)
        run(&peel, 3)
        XCTAssertTrue(peel.isSettled)
    }

    func testAssistedPeelFinishesWithoutADrag() {
        var peel = peel()
        peel.pullOff()
        run(&peel, 3)
        XCTAssertTrue(peel.isSettled)
    }

    func testPushingBackLaysTheCornerFlatInsteadOfPeelingAnotherSide() {
        for drag in [Peel.Point(0, 45), .init(40, 0), .init(0, 300), .init(200, 0), -Peel.restPull * 300] {
            var peel = peel()
            run(&peel, 1.5)
            peel.drag = drag
            for _ in 0..<120 {
                peel.step(1 / 240)
                XCTAssertLessThan(peel.travel, Peel.rest + 5)
                XCTAssertLessThan(peel.pull.y, 0)
            }
            peel.letGo(predicted: drag * 3)
            run(&peel, 2)
            XCTAssertFalse(peel.isOff)
            XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
            XCTAssertGreaterThan(simd_dot(peel.pull, Peel.restPull), 0.999)
        }
    }

    func testReversingMidPeelStaysOnTheSameCorner() {
        var peel = peel()
        peel.drag = Peel.restPull * 180
        run(&peel, 0.5)
        var last = peel.travel
        for length in stride(from: Float(180), through: -60, by: -4) {
            peel.drag = Peel.restPull * length + .init(6, 0)
            run(&peel, 1 / 60)
            XCTAssertGreaterThan(simd_dot(peel.pull, Peel.restPull), 0.9)
            XCTAssertLessThanOrEqual(peel.travel, last + 0.5)
            last = peel.travel
        }
        XCTAssertLessThan(last, Peel.rest)
    }

    func testTheHeldCornerStaysUnderTheFinger() {
        for drag in [Peel.Point(-200, 0), .init(0, -300), .init(-150, -260)] {
            var peel = peel()
            peel.drag = drag
            run(&peel, 0.6)
            let held = Peel.restPull * Peel.rest + drag * (1 - 20 / simd_length(drag))
            XCTAssertLessThan(simd_distance(peel.pull * peel.travel, held), 12)
        }
    }
}
