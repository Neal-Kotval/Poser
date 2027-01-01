import NaturalLanguage
import XCTest
import UIKit
@testable import Poser

final class ReferenceSearchTests: XCTestCase {
    func testEveryReferenceHasSceneLabels() {
        let missing = ReferenceCatalog.items.map(\.assetName).filter { ReferenceSearch.referenceLabels[$0] == nil }
        XCTAssertEqual(missing, [], "Rerun Tools/ReferenceLibrary/scene_labels.swift")
    }

    @MainActor func testDupeDrinkReferencesAreSearchableAndCredited() {
        let references = ReferenceSearch.poses(matching: "with a drink")
            .filter { $0.assetName.hasPrefix("dupe-") }

        XCTAssertFalse(references.isEmpty)
        for reference in references {
            XCTAssertTrue(reference.holdsDrink)
            XCTAssertEqual(reference.source?.host, "dupephotos.com")
            XCTAssertFalse(reference.credit.isEmpty)
        }
    }

    @MainActor func testSemanticSearchFindsVisualDetailsAndSynonyms() {
        let sunset = ReferenceSearch.poses(matching: "sunset")
        XCTAssertFalse(sunset.isEmpty)

        let bench = ReferenceSearch.poses(matching: "sitting on a bench")
        XCTAssertFalse(bench.isEmpty)
        XCTAssertTrue(bench.prefix(5).allSatisfy { $0.pose == "sitting" })

        let night = ReferenceSearch.poses(matching: "night street")
        XCTAssertFalse(night.isEmpty)
        XCTAssertTrue(night.prefix(3).allSatisfy { $0.setting == "street" || $0.setting == "wall" || $0.setting == "waterfront" })

        let graffiti = ReferenceSearch.poses(matching: "graffiti")
        XCTAssertTrue(graffiti.prefix(3).contains { $0.assetName == "dupe-651901f1-18fa-4c48-94ff-673fbd1e82dc" })

        if NLEmbedding.wordEmbedding(for: .english) != nil {
            let latte = ReferenceSearch.poses(matching: "holding a latte")
            XCTAssertFalse(latte.isEmpty)
            XCTAssertTrue(latte.prefix(3).allSatisfy { $0.setting == "cafe" }, latte.prefix(3).map(\.assetName).joined(separator: ", "))

            let sea = ReferenceSearch.poses(matching: "by the sea")
            XCTAssertFalse(sea.isEmpty)
            XCTAssertTrue(sea.prefix(3).allSatisfy { $0.setting == "beach" || $0.setting == "waterfront" })
        }

        XCTAssertTrue(ReferenceSearch.poses(matching: "zzzrandomgibberish").isEmpty)
    }

    @MainActor func testUnifiedSearchIncludesImportedAndSharedPoses() {
        let dogImport = InspirationItem(id: UUID(), title: "Reference 1", source: "Photo library", createdAt: .now,
                                        filename: "dog.jpg", sceneLabels: ["dog": 0.92, "snow": 0.81])
        let cafeShared = SharedPose(id: UUID(), author: "author-1", username: "mia", place: "cafe", createdAt: .now)
        let sunsetShared = SharedPose(id: UUID(), author: "author-2", username: nil, place: "water", createdAt: .now)
        let sharedLabels: [UUID: [String: Double]] = [
            cafeShared.id: ["coffee": 0.78, "cup": 0.84],
            sunsetShared.id: ["sunset_sunrise": 0.91, "ocean": 0.85]
        ]

        let dogHits = ReferenceSearch.search("dog", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
        XCTAssertEqual(dogHits.first?.id, dogImport.id)

        let byUser = ReferenceSearch.search("@mia", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
        XCTAssertEqual(byUser.map(\.id), [cafeShared.id])

        let byPlace = ReferenceSearch.search("Café", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
        XCTAssertEqual(byPlace.first?.id, cafeShared.id)

        let sunsetHits = ReferenceSearch.search("sunset", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
        XCTAssertTrue(sunsetHits.contains { $0.id == sunsetShared.id })

        if NLEmbedding.wordEmbedding(for: .english) != nil {
            let puppyHits = ReferenceSearch.search("puppy", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
            XCTAssertEqual(puppyHits.first?.id, dogImport.id)

            let latteHits = ReferenceSearch.search("latte", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels)
            XCTAssertTrue(latteHits.contains { $0.id == cafeShared.id })
        }

        XCTAssertTrue(ReferenceSearch.search("zzzrandomgibberish", imported: [dogImport], shared: [cafeShared, sunsetShared], sharedLabels: sharedLabels).isEmpty)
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

    /// A noisy photo on a flat app screen with a line of text above and below it.
    private func screen(_ size: CGSize = CGSize(width: 390, height: 844), photo: CGRect, corner: CGFloat = 0, dark: Bool = false) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            (dark ? UIColor.black : .white).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for y in [photo.minY - 40, photo.maxY + 20] {
                ("friend caption" as NSString).draw(at: CGPoint(x: 16, y: y), withAttributes: [.foregroundColor: UIColor.gray])
            }
            UIBezierPath(roundedRect: photo, cornerRadius: corner).addClip()
            for x in stride(from: photo.minX, to: photo.maxX, by: 10) {
                for y in stride(from: photo.minY, to: photo.maxY, by: 10) {
                    UIColor(hue: (x * 7 + y * 3).truncatingRemainder(dividingBy: 100) / 100, saturation: 0.5, brightness: 0.6, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 10, height: 10))
                }
            }
        }
    }

    func testSharedPhotosWaitInOrder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(SharedPhotos.waiting(in: folder), [], "Nothing was ever shared")
        for byte in UInt8(0)..<3 { try SharedPhotos.add(Data([byte]), to: folder) }
        XCTAssertEqual(try SharedPhotos.waiting(in: folder).map { try Data(contentsOf: $0) }, [Data([0]), Data([1]), Data([2])])
        XCTAssertNotNil(SharedPhotos.folder, "The app can't open the folder the share menu writes to")
    }

    func testLinksAreFoundInWhatAppsShare() {
        XCTAssertEqual(SharedPhotos.page(in: Data("https://pin.it/5RssiRohH".utf8))?.host(), "pin.it")
        for text in ["http://example.com/1", "file:///photo.jpg", "poser-share://import", "hello", ""] {
            XCTAssertNil(SharedPhotos.page(in: Data(text.utf8)), text)
        }
        XCTAssertEqual(SharedPhotos.page(in: "穿搭分享 http://xhslink.com/a/Bc1，复制本条信息")?.scheme, "https")
        XCTAssertEqual(SharedPhotos.page(in: "Take a look! 📌 https://pin.it/5RssiRohH ")?.absoluteString, "https://pin.it/5RssiRohH")
        XCTAssertNil(SharedPhotos.page(in: "write to me@example.com or call 404 555 0100"))
    }

    func testAppsThatHidePhotosAreKnown() throws {
        for (link, app) in ["https://www.instagram.com/p/1": "Instagram", "https://vm.tiktok.com/1": "TikTok", "https://v.lemon8-app.com/1": "Lemon8"] {
            XCTAssertEqual(SharedPhotos.appHidingPhotos(try XCTUnwrap(URL(string: link))), app)
        }
        for link in ["https://notinstagram.com/p/1", "https://pin.it/1", "https://tiktok.com.example.com/1"] {
            XCTAssertNil(SharedPhotos.appHidingPhotos(try XCTUnwrap(URL(string: link))), link)
        }
    }

    func testScreenshotIsCroppedToItsPhoto() throws {
        let post = CGRect(x: 0, y: 150, width: 390, height: 480), pin = CGRect(x: 8, y: 110, width: 374, height: 500)
        for (photo, corner, dark) in [(post, 0, false), (post, 0, true), (pin, 24, false), (pin, 24, true)] as [(CGRect, CGFloat, Bool)] {
            let found = try XCTUnwrap(Screenshot.photo(in: screen(photo: photo, corner: corner, dark: dark)))
            XCTAssertEqual(CGFloat(found.width), photo.width * 3, accuracy: 66)
            XCTAssertEqual(CGFloat(found.height), photo.height * 3, accuracy: 66)
            XCTAssertLessThanOrEqual(CGFloat(found.height), photo.height * 3)
        }
    }

    func testOtherPhotosAreNotCropped() throws {
        let whole = CGRect(x: 0, y: 0, width: 390, height: 844)
        XCTAssertNil(try Screenshot.photo(in: screen(photo: whole)), "Already fills the screen")
        let framed = try screen(CGSize(width: 390, height: 520), photo: CGRect(x: 0, y: 60, width: 390, height: 400))
        XCTAssertNil(Screenshot.photo(in: framed), "Not the shape of a phone screen")
        XCTAssertNil(Screenshot.photo(in: Data()))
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

    @MainActor
    func testPhotosBeingReadKeepTheirPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InspirationStore(folder: folder)
        let added = try (0..<3).map { shade in
            let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image {
                UIColor(white: CGFloat(shade) / 3, alpha: 1).setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            return try store.add(photo, source: .photoLibrary, needsReview: true)
        }
        let order = store.items(including: added.map(\.id)).map(\.id)
        XCTAssertEqual(order, added.reversed().map(\.id), "newest first")
        try store.setNeedsReview(false, for: added[2], sceneLabels: ["cafe": 1])
        XCTAssertEqual(store.items(including: [added[1].id, added[0].id]).map(\.id), order)
        XCTAssertEqual(store.items.map(\.id), [added[2].id])
        XCTAssertEqual(store.items.first?.sceneLabels, ["cafe": 1])
    }
}
