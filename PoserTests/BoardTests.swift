import XCTest
@testable import Poser

@MainActor
final class BoardTests: XCTestCase {
    private let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 60)) }

    func testBoardsSavedByTheFirstVersionStillOpen() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "boards-\(UUID())"))
        let old = #"[{"id":"\#(UUID())","name":"Italy","poses":["ref-1"]},{"id":"\#(UUID())","name":"Beach","poses":[]}]"#
        defaults.set(Data(old.utf8), forKey: ReferenceLikeStore.boardsKey)
        let store = ReferenceLikeStore(defaults: defaults)
        XCTAssertEqual(store.boards.map(\.name), ["Italy", "Beach"])
        XCTAssertNil(store.boards[0].places)

        store.add(["ref-2"], to: store.boards[1].id)
        XCTAssertEqual(ReferenceLikeStore(defaults: defaults).boards.map(\.name), ["Beach", "Italy"], "the board used last comes first")
    }

    func testOnlyTakesFromTheBoardCheckAPoseOff() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder), pose = UUID(), italy = UUID()
        try store.add(photo: image, reference: image, referenceID: pose)
        try store.add(photo: image, reference: image, referenceID: pose, board: UUID())
        XCTAssertNil(store.takes(of: pose, on: italy))

        let shot = try store.add(photo: image, reference: image, referenceID: pose, board: italy)
        let reopened = ShootStore(folder: folder)
        XCTAssertEqual(reopened.takes(of: pose, on: italy)?.takes.map(\.id), [shot.id])
        XCTAssertNil(reopened.takes(of: UUID(), on: italy))
        try reopened.remove(shot)
        XCTAssertNil(reopened.takes(of: pose, on: italy), "deleting the take puts the pose back on the list")
    }

    func testAPhotoOfSeveralPeopleIsOnePose() throws {
        guard let photo = ReferenceCatalog.items.first(where: { $0.people.count > 1 }) else {
            throw XCTSkip("Every bundled photo with two people is a duo pose right now")
        }
        let other = try XCTUnwrap(photo.people.first { $0.id != photo.id })
        XCTAssertTrue(BoardShoot(id: UUID(), name: "", poses: [photo.id]).has(other.id))
        XCTAssertFalse(BoardShoot(id: UUID(), name: "", poses: [other.id]).has(photo.id))
    }

    func testSummaryAndDealing() {
        XCTAssertEqual([(1, 0), (6, 0), (6, 2), (6, 6), (1, 1)].map { BoardShoot.summary(poses: $0.0, shot: $0.1) },
                       ["1 pose", "6 poses", "6 poses, 2 shot", "6 poses, all shot", "1 pose, shot"])
        XCTAssertEqual(PoseWall.deal([[1, 4, 6], [2], [3, 5]]), [1, 2, 3, 4, 5, 6])
        XCTAssertEqual(PoseWall.deal([[Int]]()), [])
    }
}
