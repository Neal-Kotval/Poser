import XCTest
import UIKit
@testable import Poser

final class ReferenceSearchTests: XCTestCase {
    func testEveryReferenceHasSceneLabels() {
        let missing = ReferenceCatalog.items.map(\.assetName).filter { ReferenceSearch.referenceLabels[$0] == nil }
        XCTAssertEqual(missing, [], "Rerun Tools/ReferenceLibrary/scene_labels.swift")
    }

    func testKindOfPlaceDecidesSimilarity() {
        let beach = SceneLabels(["beach": 0.9, "ocean": 0.8, "sky": 0.7])
        let otherBeach = SceneLabels(["beach": 0.6, "sand": 0.5, "sky": 0.2])
        let street = SceneLabels(["street": 0.9, "car": 0.6, "sky": 0.7])
        XCTAssertGreaterThan(beach.similarity(to: otherBeach), beach.similarity(to: street))
        XCTAssertEqual(beach.similarity(to: beach), 1, accuracy: 0.001)
        XCTAssertEqual(beach.similarity(to: SceneLabels([:])), 0)
    }

    func testAScanOfAReferenceFindsThatReferenceFirst() async throws {
        let reference = try XCTUnwrap(ReferenceCatalog.items.first)
        let matches = await ReferenceSearch.sceneMatches(for: try XCTUnwrap(reference.preview), inspiration: [], limit: 12)
        XCTAssertEqual(matches.count, 12)
        XCTAssertEqual(matches.first?.id, reference.id)
    }

    func testSavedInspirationIsRankedWithTheReferences() async throws {
        let scan = try XCTUnwrap(ReferenceCatalog.items.last?.preview)
        let saved = SceneCandidate(id: UUID(), image: scan)
        let matches = await ReferenceSearch.sceneMatches(for: scan, inspiration: [saved], limit: 3)
        XCTAssertTrue(matches.prefix(2).contains { $0.id == saved.id })
    }

    func testCatalogAssetLookupByID() throws {
        let first = try XCTUnwrap(ReferenceCatalog.items.first)
        XCTAssertEqual(ReferenceCatalog.asset(id: first.id)?.assetName, first.assetName)
        XCTAssertNil(ReferenceCatalog.asset(id: UUID()))
    }

    private func person(_ id: Int, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> ImportInspection.Person {
        ImportInspection.Person(id: id, box: CGRect(x: x, y: y, width: width, height: height), topHalf: false)
    }

    func testImportIgnoresSomeoneFoundTwice() {
        let friend = person(0, 0.2, 0.12, 0.65, 0.88), again = person(1, 0.48, 0.13, 0.5, 0.42)
        XCTAssertEqual(ImportInspection.withoutStrays([friend, again], cutOut: [0]).map(\.id), [0])
    }

    func testImportIgnoresSmallBystanderWithoutCutout() {
        let friend = person(0, 0.2, 0.1, 0.4, 0.9), passerby = person(1, 0.9, 0.3, 0.1, 0.3)
        XCTAssertEqual(ImportInspection.withoutStrays([friend, passerby], cutOut: [0]).map(\.id), [0])
    }

    func testImportKeepsRealGroups() {
        let left = person(0, 0.1, 0.1, 0.35, 0.85), right = person(1, 0.5, 0.12, 0.35, 0.83)
        XCTAssertEqual(ImportInspection.withoutStrays([left, right], cutOut: [0, 1]).count, 2)
        XCTAssertEqual(ImportInspection.withoutStrays([left, right], cutOut: [0]).count, 2)
        XCTAssertEqual(ImportInspection.withoutStrays([left, right], cutOut: []).count, 2)
    }

    func testImportNeedsTwoDetectorsToAgreeOnAPerson() {
        let body = CGRect(x: 0.3, y: 0.2, width: 0.3, height: 0.6), around = CGRect(x: 0.25, y: 0.15, width: 0.4, height: 0.7)
        let face = CGRect(x: 0.4, y: 0.2, width: 0.08, height: 0.08), elsewhere = CGRect(x: 0.8, y: 0.2, width: 0.15, height: 0.6)
        func agreed(whole: [CGRect] = [], bodies: [CGRect] = [], faces: [CGRect] = [], labeled: Bool = false) -> [CGRect] {
            ImportInspection.agreed(whole: whole, upper: [], bodies: bodies, faces: faces, labeled: labeled)
        }
        XCTAssertEqual(agreed(whole: [around], bodies: [body]), [around], "one person, not two")
        XCTAssertEqual(agreed(bodies: [body], faces: [face]), [body])
        XCTAssertEqual(agreed(whole: [around], labeled: true), [around], "from behind, with no joints")
        XCTAssertEqual(agreed(bodies: [body]), [], "a dog has joints too")
        XCTAssertEqual(agreed(whole: [elsewhere], bodies: [body]), [], "two mistakes in different places")
        XCTAssertEqual(agreed(labeled: true), [])
        let hugging = body.offsetBy(dx: 0.12, dy: 0)
        XCTAssertEqual(agreed(whole: [body, hugging], bodies: [body]).count, 2, "two people hugging")
    }

    func testTouchingPeopleKeepTheirOwnLimbs() throws {
        func standing(at x: Double, reaching wrist: Double) throws -> Body3D {
            let points = [(x + 0.05, 0.3), (x - 0.05, 0.3), (x + 0.06, 0.42), ((x + wrist) / 2, 0.4), (x + 0.06, 0.52), (wrist, 0.5),
                          (x + 0.03, 0.55), (x - 0.03, 0.55), (x + 0.03, 0.72), (x - 0.03, 0.72), (x + 0.03, 0.9), (x - 0.03, 0.9), (x, 0.2)]
            return try XCTUnwrap(Body3D(values: points.flatMap { [$0.0, $0.1, 0] } + [0.45]))
        }
        let friend = try standing(at: 0.3, reaching: 0.24), reaching = try standing(at: 0.7, reaching: 0.4)
        let hand = CGPoint(x: 0.42, y: 0.49), foot = CGPoint(x: 0.33, y: 0.88)
        XCTAssertLessThan(reaching.distance(to: hand, aspect: 0.75), friend.distance(to: hand, aspect: 0.75), "a hand next to a friend's hip")
        XCTAssertLessThan(friend.distance(to: foot, aspect: 0.75), 0, "inside the shin")
        XCTAssertGreaterThan(reaching.distance(to: foot, aspect: 0.75), 0.3)
    }

    @MainActor
    func testPhotoWithoutAModelGoesBackToReview() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InspirationStore(folder: folder)
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let item = try store.add(photo, source: .photoLibrary)
        try store.setNeedsReview(true, for: item)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(InspirationStore(folder: folder).pending.map(\.id), [item.id])
        XCTAssertEqual(try store.setNeedsReview(false, for: item)?.id, item.id)
        XCTAssertEqual(store.items.map(\.id), [item.id])
    }
}
