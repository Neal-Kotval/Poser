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

    func testEveryRowIsFilled() {
        XCTAssertEqual((1...8).map { ShotRows.split(Array(0..<$0)).map(\.count) },
                       [[1], [2], [3], [2, 2], [2, 3], [3, 3], [2, 2, 3], [2, 3, 3]])
        XCTAssertEqual(ShotRows.split(Array(0..<11)).flatMap { $0 }, Array(0..<11))
        XCTAssertTrue(ShotRows.split([Int]()).isEmpty)
    }

    func testTheBestTakeLeadsAndNoneAreLost() {
        struct Take: Identifiable { let id: Int }
        func rows(_ count: Int, best: Int) -> [[Int]] {
            let takes = (0..<count).map(Take.init)
            return ShotRows.led(by: takes[best], takes).map { $0.map(\.id) }
        }
        XCTAssertEqual(rows(1, best: 0), [[0]])
        XCTAssertEqual(rows(2, best: 1), [[0, 1]])
        XCTAssertEqual(rows(3, best: 1), [[1], [0, 2]])
        XCTAssertEqual(rows(6, best: 5), [[5], [0, 1], [2, 3, 4]])
    }

    func testPhotosAreWholePointsAndFillTheRow() {
        for width in [320, 353, 362, 390, 400] as [CGFloat] {
            for count in 1...7 {
                let rows = ShotRows.split(Array(0..<count)).map(\.count)
                let frames = ShotRows.frames(rows, width: width)
                XCTAssertEqual(frames.count, count)
                XCTAssertTrue(frames.allSatisfy { [$0.minX, $0.minY, $0.width, $0.height].allSatisfy { $0 == $0.rounded() } })
                XCTAssertEqual(frames.filter { $0.maxX == width }.count, rows.count)
                for (a, b) in zip(frames, frames.dropFirst()) where a.minY == b.minY { XCTAssertEqual(b.minX - a.maxX, 2) }
            }
        }
    }

    func testAWidePhotoKeepsThePersonInFrame() {
        XCTAssertEqual(ShotRows.top(person: 0.5...0.9, visible: 0.6), 1, accuracy: 0.001)
        XCTAssertEqual(ShotRows.top(person: 0.3...0.7, visible: 0.6), 0.5, accuracy: 0.001)
        XCTAssertEqual(ShotRows.top(person: 0.15...0.95, visible: 0.6), 0.25, accuracy: 0.001)
        XCTAssertEqual(ShotRows.top(person: 0...1, visible: 0.6), 0, accuracy: 0.001)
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
}
