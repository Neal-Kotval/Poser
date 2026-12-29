import XCTest
@testable import Poser

final class ShotRowsTests: XCTestCase {
    func testShortDaysShareAShelfInOrder() {
        func shelves(_ days: [Int], sharing: Bool = true) -> [[Int]] { ShotRows.shelves(days, sharing: sharing) { $0 } }
        XCTAssertEqual(shelves([2, 1, 5, 3, 1, 1, 2]), [[2, 1], [5], [3], [1, 1], [2]])
        XCTAssertEqual(shelves([1, 1, 1, 1]), [[1, 1, 1], [1]])
        XCTAssertEqual(shelves([1, 4, 1]), [[1], [4], [1]])
        XCTAssertEqual(shelves([1, 1], sharing: false), [[1], [1]])
        XCTAssertTrue(shelves([]).isEmpty)
    }

    func testEveryPhotoOnAShelfIsTheSameSize() {
        for width in [280, 320, 335, 353, 362, 390, 400, 610] as [CGFloat] {
            let shelves = [[1], [2], [3], [7], [1, 1], [1, 2], [2, 1], [1, 1, 1]].map { ShotRows.shelf($0, width: width) }
            let photos = shelves.flatMap { $0.flatMap { $0 } }
            XCTAssertTrue(photos.allSatisfy { [$0.minX, $0.minY, $0.width, $0.height].allSatisfy { $0 == $0.rounded() } && $0.maxX <= width })
            XCTAssertEqual(Set(photos.map(\.height)).count, 1)
            XCTAssertLessThanOrEqual(photos.map(\.width).max()! - photos.map(\.width).min()!, 7)
            for shelf in shelves[2...3] + shelves[5...] { XCTAssertEqual(shelf.joined().map(\.maxX).max(), width) }
            for shelf in shelves { for (a, b) in zip(shelf, shelf.dropFirst()) { XCTAssertEqual(b[0].minX - a.last!.maxX, 10, accuracy: 1) } }
        }
    }

    func testTakesSitTwoAcrossAtOneSize() {
        for width in [335, 353, 362, 400] as [CGFloat] {
            let sizes = (1...5).flatMap { ShotRows.shelf([$0], width: width, across: 2, between: 2)[0] }
            XCTAssertEqual(Set(sizes.map(\.height)).count, 1)
            XCTAssertLessThanOrEqual(sizes.map(\.width).max()! - sizes.map(\.width).min()!, 1)
            let three = ShotRows.shelf([3], width: width, across: 2, between: 2)[0]
            XCTAssertEqual(three[1].maxX, width)
            XCTAssertEqual(three[1].minX - three[0].maxX, 2)
            XCTAssertEqual(three[2].origin, CGPoint(x: 0, y: three[0].maxY + 2))
        }
    }

    func testOnlyATouchAfterTheHoldClosesIt() {
        var hold = CardHold()
        XCTAssertFalse(hold.closes(5))
        hold.press(UUID(), at: 10)
        XCTAssertFalse(hold.closes(9.8))
        XCTAssertTrue(hold.closes(12))
        hold.release()
        XCTAssertFalse(hold.closes(12))
    }

    func testTheHandOverComesBackAfterAnHourAway() {
        let now = Date.now
        func ago(_ seconds: Double) -> Bool { HomeView.startsNewShoot(after: now.timeIntervalSince1970 - seconds, now: now) }
        XCTAssertTrue(HomeView.startsNewShoot(after: 0, now: now), "never shot before")
        XCTAssertFalse(ago(0))
        XCTAssertFalse(ago(3599))
        XCTAssertTrue(ago(3600))
        XCTAssertTrue(ago(-60), "a clock set back must not hide it for longer")
    }
}
