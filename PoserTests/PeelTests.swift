import simd
import XCTest
@testable import Poser

final class PeelTests: XCTestCase {
    private func peel() -> Peel {
        Peel(edge: [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 1)], stuck: CGRect(x: 100, y: 100, width: 200, height: 400),
             home: CGRect(x: 50, y: 50, width: 250, height: 500), photo: CGRect(x: 0, y: 0, width: 400, height: 600))
    }

    private func run(_ peel: inout Peel, _ seconds: Float) {
        for _ in 0..<Int(seconds * 240) { peel.step(1 / 240) }
    }

    func testAShortPullSticksBackDown() {
        var peel = peel()
        run(&peel, 1.5)
        XCTAssertEqual(peel.travel, Peel.rest, accuracy: 1)
        peel.drag = .init(-30, -60)
        run(&peel, 0.3)
        XCTAssertGreaterThan(peel.travel, 90)
        peel.letGo(predicted: .init(-32, -64))
        run(&peel, 1.5)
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

    func testItPeelsFromAnySide() {
        for drag in [Peel.Point(200, 0), .init(0, 330), .init(-200, 0), .init(120, 250)] {
            var peel = peel()
            peel.drag = drag
            run(&peel, 0.4)
            XCTAssertGreaterThan(simd_dot(peel.pull, simd_normalize(drag)), 0.95)
            XCTAssertGreaterThan(peel.progress, 0.4)
        }
    }
}
