import XCTest
import UIKit
@testable import Poser

final class ReferenceSearchTests: XCTestCase {
    func testChairAndTableScanSurfacesIndoorIdeas() async throws {
        let reference = try XCTUnwrap(ReferenceCatalog.items.first {
            $0.assetName == "pin-1101552390110841312"
        })
        let original = try XCTUnwrap(reference.image?.cgImage)
        let furniture = try XCTUnwrap(original.cropping(to: CGRect(x: 545, y: 400, width: 190, height: 500)))
        let matches = await ReferenceSearch.sceneMatches(
            for: UIImage(cgImage: furniture), inspiration: [], limit: 12,
            preferredSettings: SceneIntent.settings(for: ["furniture", "table", "interior_room", "window"])
        )
        let settings = matches.prefix(8).compactMap { match in
            ReferenceCatalog.items.first(where: { $0.id == match.id })?.setting
        }
        let relevant = settings.filter { $0 == "cafe" || $0 == "window" }.count
        XCTAssertGreaterThanOrEqual(relevant, 6, "Top settings: \(settings)")
    }

    func testChairLabelsChooseCafeAndWindowWithoutMistakingSeatingForSea() {
        let settings = SceneIntent.settings(for: ["chair", "furniture", "interior_room", "seating"])
        XCTAssertEqual(settings["cafe"], 1)
        XCTAssertNotNil(settings["window"])
        XCTAssertNil(settings["beach"])
    }

    func testCatalogAssetLookupByID() throws {
        let first = try XCTUnwrap(ReferenceCatalog.items.first)
        XCTAssertEqual(ReferenceCatalog.asset(id: first.id)?.assetName, first.assetName)
        XCTAssertNil(ReferenceCatalog.asset(id: UUID()))
    }
}
