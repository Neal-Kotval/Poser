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
}
