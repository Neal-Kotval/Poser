import XCTest
import UIKit
@testable import Poser

final class MatchingTests: XCTestCase {
    func testPersonalPhotosAreSpacedAcrossEachPlace() {
        for settings in ReferenceCatalog.placeSettings.values {
            let ranked = ReferenceCatalog.items.filter { !$0.isDuo && settings.contains($0.setting ?? "") }
            let mixed = ReferenceCatalog.spacingPersonalPhotos(ranked)
            XCTAssertEqual(mixed.count, ranked.count)
            for personal in [true, false] {
                let group = { (photo: ReferenceAsset) in photo.assetName.hasPrefix("own-") == personal }
                XCTAssertEqual(mixed.filter(group).map(\.id), ranked.filter(group).map(\.id))
            }
            let positions = mixed.indices.filter { mixed[$0].assetName.hasPrefix("own-") }
            guard !positions.isEmpty else { continue }
            let interval = Double(mixed.count) / Double(positions.count)
            for (i, position) in positions.enumerated() {
                XCTAssertEqual(Double(position) + 0.5, (Double(i) + 0.5) * interval, accuracy: 0.501)
            }
        }
    }

    func testHiddenPhotosStayAvailableByIDButLeaveSuggestions() {
        let hidden = ReferenceCatalog.hidden
        let saved = ReferenceCatalog.everything.filter { hidden.contains($0.assetName) }
        XCTAssertEqual(Set(saved.map(\.assetName)), hidden)
        for photo in saved {
            XCTAssertEqual(ReferenceCatalog.asset(id: photo.id)?.assetName, photo.assetName)
            XCTAssertNil(ReferenceCatalog.byPin[photo.pin])
        }
        XCTAssertTrue(hidden.isDisjoint(with: ReferenceCatalog.feedItems.map(\.assetName)))
        XCTAssertTrue(hidden.isDisjoint(with: ReferenceSearch.poseCategories.flatMap(\.references).map(\.assetName)))
    }

    @MainActor func testImportedCutoutIsSavedWithItsPhoto() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func picture(_ width: CGFloat, _ height: CGFloat) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { $0.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        }
        let photo = picture(200, 300)
        let item = try InspirationStore(folder: folder).add(photo, source: .photoLibrary)
        XCTAssertNil(ImportedStickers.sticker(for: photo))
        ImportedStickers.save(Sticker(image: picture(50, 150), frame: CGRect(x: 20, y: 30, width: 50, height: 150),
                                      source: CGSize(width: 200, height: 300)), for: photo)
        let file = try XCTUnwrap(ImportedStickers.file(for: photo))
        ImportedStickers.forget(file)

        let reopened = InspirationStore(folder: folder)
        let loaded = try XCTUnwrap(reopened.image(for: item))
        let sticker = try XCTUnwrap(ImportedStickers.sticker(for: loaded))
        XCTAssertEqual(sticker.frame.minX / sticker.source.width, 0.1, accuracy: 0.001)
        XCTAssertEqual(sticker.frame.height / sticker.source.height, 0.5, accuracy: 0.001)

        try reopened.remove(item)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(ImportedStickers.sticker(for: loaded))
    }

    @MainActor func testAPoseIsOnlyReadOnce() async {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 160)).image { $0.fill(CGRect(x: 0, y: 0, width: 120, height: 160)) }
        let pose = PoseChoice(id: UUID(), image: image)
        let first = PoseReadings.read(pose)
        XCTAssertEqual(first, PoseReadings.read(pose))
        _ = await first.value
        XCTAssertEqual(first, PoseReadings.read(pose))
        XCTAssertNotEqual(first, PoseReadings.read(PoseChoice(id: UUID(), image: image)))
    }

    func testMultiplePlacesMatchEitherPlaceAndCombineWithPose() {
        let tags: Set<ReferenceTag> = [
            ReferenceTag(kind: .setting, value: "street"),
            ReferenceTag(kind: .setting, value: "beach"),
            ReferenceTag(kind: .pose, value: "walking")
        ]
        let expected = ReferenceCatalog.feedItems.filter {
            ["street", "beach"].contains($0.setting ?? "") && $0.pose == "walking"
        }
        let results = ReferenceCatalog.feed(matching: tags)
        XCTAssertFalse(results.isEmpty)
        XCTAssertEqual(results.map(\.id), expected.map(\.id))
        let onlyPlaces = tags.filter { $0.kind == .setting }
        XCTAssertGreaterThan(ReferenceCatalog.feed(matching: onlyPlaces).count, results.count)
    }

    func testMultiplePosesCombineWithPlacesAndSearch() {
        let tags: Set<ReferenceTag> = [
            ReferenceTag(kind: .pose, value: "walking"),
            ReferenceTag(kind: .pose, value: "standing")
        ]
        let expected = ReferenceCatalog.feedItems.filter { ["walking", "standing"].contains($0.pose ?? "") }
        XCTAssertEqual(ReferenceCatalog.feed(matching: tags).map(\.id), expected.map(\.id))
        let searched = ReferenceCatalog.feed(matching: tags, query: "STREET")
        XCTAssertFalse(searched.isEmpty)
        XCTAssertTrue(searched.allSatisfy { ["street", "wall", "window", "stairs"].contains($0.setting) && ["walking", "standing"].contains($0.pose ?? "") })
    }

    func testClearingMultipleFiltersRestoresStableFeedWithoutDuplicates() {
        let allTags = Set(ReferenceCatalog.tags)
        XCTAssertEqual(ReferenceCatalog.feed(matching: allTags).map(\.id), ReferenceCatalog.feedItems.map(\.id))
        XCTAssertEqual(ReferenceCatalog.feed(matching: Set<ReferenceTag>()).map(\.id), ReferenceCatalog.feedItems.map(\.id))
        XCTAssertTrue(ReferenceCatalog.feed(matching: [ReferenceTag(kind: .setting, value: "missing")]).isEmpty)
    }

    func testMixedFeedSpreadsCategoriesAndKeepsEveryReferenceExactlyOnce() {
        let feed = ReferenceCatalog.feedItems
        XCTAssertEqual(feed.count, ReferenceCatalog.items.count)
        XCTAssertEqual(Set(feed.map(\.id)), Set(ReferenceCatalog.items.map(\.id)))
        XCTAssertEqual(Set(feed.map(\.id)).count, feed.count)
        XCTAssertGreaterThanOrEqual(Set(feed.prefix(30).compactMap(\.setting)).count, 8)
        XCTAssertGreaterThanOrEqual(Set(feed.prefix(30).compactMap(\.pose)).count, 4)
        for (previous, next) in zip(feed.prefix(100), feed.dropFirst().prefix(99)) {
            XCTAssertNotEqual(previous.setting, next.setting)
            XCTAssertNotEqual(previous.pose, next.pose)
        }
    }

    func testMixedFeedFilteringRetainsStableOrderAndAllMatchingResults() {
        let tag = ReferenceTag(kind: .setting, value: "street")
        let results = ReferenceCatalog.feed(matching: tag, query: "walking")
        XCTAssertEqual(results.map(\.id), ReferenceCatalog.feedItems.filter {
            $0.setting == "street" && $0.pose == "walking"
        }.map(\.id))
        XCTAssertEqual(Set(results.map(\.id)), Set(ReferenceCatalog.items(matching: tag, query: "walking").map(\.id)))
        XCTAssertEqual(ReferenceCatalog.feed(matching: nil).map(\.id), ReferenceCatalog.feedItems.map(\.id))
        XCTAssertTrue(ReferenceCatalog.diversified([]).isEmpty)
    }

    @MainActor
    func testReferenceLikesPersistWithoutChangingOtherPostsAndCanBeUndone() throws {
        let suite = "poser-likes-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReferenceLikeStore(defaults: defaults)
        XCTAssertFalse(store.isLiked("pin-a"))

        store.toggle("pin-a")
        let reloaded = ReferenceLikeStore(defaults: defaults)
        XCTAssertTrue(reloaded.isLiked("pin-a"))
        XCTAssertFalse(reloaded.isLiked("pin-b"))

        reloaded.toggle("pin-a")
        XCTAssertFalse(ReferenceLikeStore(defaults: defaults).isLiked("pin-a"))
        reloaded.toggle("pin-b")
        XCTAssertEqual(ReferenceLikeStore(defaults: defaults).likedIDs, ["pin-b"])
    }

    func testHomeFeedLoadsInPagesOfTwoDozen() {
        XCTAssertEqual(HomeFeedPaging.nextCount(current: 0, total: 816), 24)
        XCTAssertEqual(HomeFeedPaging.nextCount(current: 24, total: 816), 48)
        XCTAssertEqual(HomeFeedPaging.nextCount(current: 804, total: 816), 816)
        XCTAssertEqual(HomeFeedPaging.nextCount(current: 24, total: 10), 10)
        XCTAssertEqual(HomeFeedPaging.loadDelay, .seconds(1))
        XCTAssertFalse(HomeFeedPaging.shouldLoadMore(contentHeight: 0, viewportHeight: 800,
                                                     remaining: 0, visibleCount: 24, total: 816))
        XCTAssertFalse(HomeFeedPaging.shouldLoadMore(contentHeight: 4000, viewportHeight: 800,
                                                     remaining: 2000, visibleCount: 24, total: 816))
        XCTAssertTrue(HomeFeedPaging.shouldLoadMore(contentHeight: 4000, viewportHeight: 800,
                                                    remaining: 400, visibleCount: 24, total: 816))
        XCTAssertFalse(HomeFeedPaging.shouldLoadMore(contentHeight: 4000, viewportHeight: 800,
                                                     remaining: 400, visibleCount: 816, total: 816))
    }

    func testFeedImagesUseOriginalResolutionInsteadOfSmallThumbnails() throws {
        for reference in [ReferenceCatalog.everything[0], ReferenceCatalog.everything[138], ReferenceCatalog.everything[276]] {
            let feed = try XCTUnwrap(reference.feedImage)
            let original = try XCTUnwrap(reference.image)
            let thumbnail = try XCTUnwrap(reference.preview)
            XCTAssertEqual(feed.size.width * feed.scale, original.size.width * original.scale)
            XCTAssertEqual(feed.size.height * feed.scale, original.size.height * original.scale)
            XCTAssertGreaterThan(max(feed.size.width, feed.size.height) * feed.scale,
                                 max(thumbnail.size.width, thumbnail.size.height) * thumbnail.scale)
        }
    }

    func testInteriorHorizontalScrollingCannotTurnPagesEvenWithALongDrag() {
        for x in [CGFloat(50), 196, 340] {
            XCTAssertFalse(HomePaging.allowsSwipe(start: CGPoint(x: x, y: 300),
                                                 translation: CGSize(width: -250, height: 0),
                                                 excluding: .null, viewportWidth: 393))
        }
    }

    func testPageNavigationRequiresInwardEdgeDragAndDeliberateDistance() {
        XCTAssertTrue(HomePaging.allowsSwipe(start: CGPoint(x: 385, y: 400),
                                            translation: CGSize(width: -140, height: 12),
                                            excluding: .null, viewportWidth: 393))
        XCTAssertTrue(HomePaging.allowsSwipe(start: CGPoint(x: 8, y: 400),
                                            translation: CGSize(width: 140, height: 12),
                                            excluding: .null, viewportWidth: 393))
        XCTAssertFalse(HomePaging.allowsSwipe(start: CGPoint(x: 8, y: 400),
                                             translation: CGSize(width: -140, height: 0),
                                             excluding: .null, viewportWidth: 393))
        XCTAssertNil(HomePaging.pageStep(translation: CGSize(width: -55, height: 0), viewportWidth: 393))
        XCTAssertNil(HomePaging.pageStep(translation: CGSize(width: -140, height: 100), viewportWidth: 393))
        XCTAssertEqual(HomePaging.pageStep(translation: CGSize(width: -140, height: 12), viewportWidth: 393), 1)
        XCTAssertEqual(HomePaging.pageStep(translation: CGSize(width: 140, height: 12), viewportWidth: 393), -1)
    }

    func testHorizontalControlHasProtectedMarginsEvenInsidePageSwipeEdge() {
        let control = CGRect(x: 24, y: 200, width: 345, height: 150)
        XCTAssertFalse(HomePaging.allowsSwipe(start: CGPoint(x: 382, y: 195),
                                             translation: CGSize(width: -200, height: 0),
                                             excluding: control, viewportWidth: 393))
    }

    func testReferenceSearchMatchesMultipleWordsRegardlessOfCaseAndSpacing() {
        let results = ReferenceCatalog.items(matching: nil, query: "  STREET   walking ")
        let expected = ReferenceCatalog.items.filter { ["street", "wall", "window", "stairs"].contains($0.setting) && $0.pose == "walking" }
        XCTAssertFalse(results.isEmpty)
        XCTAssertEqual(results.map(\.id), expected.map(\.id))
    }

    @MainActor func testSearchingForAPlaceFindsWhatItsFilterShows() {
        for (place, settings) in ReferenceCatalog.placeSettings {
            let shown = ReferenceCatalog.items.filter { settings.contains($0.setting ?? "") }
            XCTAssertFalse(shown.isEmpty, place)
            XCTAssertEqual(Set(ReferenceSearch.poses(matching: place).map(\.id)), Set(shown.map(\.id)), place)
        }
        let seated = ReferenceSearch.poses(matching: "steps sitting")
        XCTAssertFalse(seated.isEmpty)
        XCTAssertTrue(seated.allSatisfy { $0.setting == "stairs" && $0.pose == "sitting" })
    }

    func testReferenceSearchCombinesCategoryAndText() {
        let street = ReferenceTag(kind: .setting, value: "street")
        let results = ReferenceCatalog.items(matching: street, query: "walking")
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(results.allSatisfy { $0.setting == "street" && $0.pose == "walking" })
        XCTAssertTrue(ReferenceCatalog.items(matching: street, query: "beach").isEmpty)
    }

    func testReferenceSearchHandlesAccentsResetAndNoMatches() {
        XCTAssertEqual(ReferenceCatalog.items(matching: nil, query: "CAFÉ").map(\.id),
                       ReferenceCatalog.items.filter { $0.setting == "cafe" }.map(\.id))
        XCTAssertEqual(ReferenceCatalog.items(matching: nil, query: " \n ").map(\.id),
                       ReferenceCatalog.items.map(\.id))
        XCTAssertTrue(ReferenceCatalog.items(matching: nil, query: "zzznomatch").isEmpty)
    }

    func testFilterBarDragsNeverPageEvenWhenDraggedOutsideTheBar() {
        let bar = CGRect(x: 24, y: 220, width: 340, height: 44)
        for translation in [CGSize(width: -250, height: 5), CGSize(width: 250, height: 100)] {
            XCTAssertFalse(HomePaging.allowsSwipe(start: CGPoint(x: 100, y: 240),
                                                 translation: translation, excluding: bar))
        }
    }

    func testPageSwipeOutsideFiltersRequiresHorizontalMovement() {
        let bar = CGRect(x: 24, y: 220, width: 340, height: 44)
        XCTAssertTrue(HomePaging.allowsSwipe(start: CGPoint(x: 200, y: 400),
                                            translation: CGSize(width: -100, height: 10), excluding: bar))
        XCTAssertFalse(HomePaging.allowsSwipe(start: CGPoint(x: 200, y: 400),
                                             translation: CGSize(width: 10, height: -100), excluding: bar))
        XCTAssertTrue(HomePaging.allowsSwipe(start: CGPoint(x: 200, y: 240),
                                            translation: CGSize(width: 100, height: 0), excluding: .null))
    }

    func testReferenceTagsFilterBySettingAndPose() {
        XCTAssertFalse(ReferenceCatalog.tags.isEmpty)
        XCTAssertEqual(Set(ReferenceCatalog.tags.map(\.id)).count, ReferenceCatalog.tags.count)
        for tag in ReferenceCatalog.tags {
            let matches = ReferenceCatalog.items(matching: tag)
            XCTAssertFalse(matches.isEmpty, "Empty tag: \(tag.id)")
            let expected = ReferenceCatalog.items.filter {
                tag.kind == .setting ? $0.setting == tag.value : $0.pose == tag.value
            }
            XCTAssertEqual(matches.map(\.id), expected.map(\.id))
            XCTAssertLessThan(matches.count, ReferenceCatalog.items.count)
        }
    }

    func testAllReferenceTagRestoresOriginalFeedOrder() {
        _ = ReferenceCatalog.items(matching: ReferenceTag(kind: .setting, value: "street"))
        XCTAssertEqual(ReferenceCatalog.items(matching: nil).map(\.id), ReferenceCatalog.items.map(\.id))
        XCTAssertTrue(ReferenceCatalog.items(matching: ReferenceTag(kind: .pose, value: "missing")).isEmpty)
    }

    func testSceneMatcherPrefersSameSceneOverContrastingColor() {
        let scene = solidImage(.systemGreen)
        let matcher = SceneMatcher(scene: scene)
        let same = matcher.match(SceneCandidate(id: UUID(), image: scene)).score
        let contrasting = matcher.match(SceneCandidate(id: UUID(), image: solidImage(.systemPink))).score

        XCTAssertGreaterThan(same, contrasting)
        XCTAssertTrue([same, contrasting].allSatisfy { (0...1.0001).contains($0) })
    }

    func testBundledReferencesLoad() {
        func from(_ prefix: String) -> [ReferenceAsset] { ReferenceCatalog.everything.filter { $0.assetName.hasPrefix(prefix) } }
        let dupe = from("dupe-"), own = from("own-")
        XCTAssertFalse(dupe.isEmpty)
        XCTAssertFalse(own.isEmpty)
        XCTAssertEqual(dupe.count + own.count, ReferenceCatalog.everything.count, "every photo needs a known source")
        for photo in own + dupe {
            XCTAssertNotNil(photo.sticker, "Missing sticker for \(photo.assetName)")
            XCTAssertNotNil(photo.body, "Missing body for \(photo.assetName)")
            XCTAssertNotNil(ReferenceSearch.referenceLabels[photo.assetName], "Missing labels for \(photo.assetName)")
            XCTAssertNotNil(photo.image, "Missing photo for \(photo.assetName)")
            XCTAssertTrue(ReferenceCatalog.placeSettings.values.contains { $0.contains(photo.setting ?? "") }, "\(photo.assetName) isn't in any place")
        }
        XCTAssertEqual(ReferenceCatalog.items.filter { $0.sticker == nil }.map(\.assetName), [])
        for reference in ReferenceCatalog.everything { XCTAssertNotNil(reference.preview, "Missing preview for \(reference.assetName)") }
        for (photos, host, license) in [(own, nil, "Our own photo"),
                                        (dupe, "dupephotos.com", "Dupe Photos, used with written permission")] as [([ReferenceAsset], String?, String)] {
            for photo in photos {
                XCTAssertEqual(photo.source?.host, host, photo.assetName)
                XCTAssertEqual(photo.license, license, photo.assetName)
            }
        }
        for reference in [ReferenceCatalog.everything[0], ReferenceCatalog.everything[138], ReferenceCatalog.everything[276]] {
            XCTAssertNotNil(reference.image, "Missing full image for \(reference.assetName)")
            XCTAssertNotNil(reference.imageData, "Missing original bytes for \(reference.assetName)")
        }
    }

    func testBundledPairsAreReady() throws {
        let bundled = ReferenceCatalog.everything.filter(\.isDuo)
        XCTAssertEqual(Set(bundled.map(\.assetName)), Set(BundledPeople.photos.keys))
        let pairs = ReferenceCatalog.items.filter(\.isDuo)
        XCTAssertEqual(Set(pairs.map(\.assetName)), Set(BundledPeople.photos.keys).subtracting(ReferenceCatalog.hidden))
        XCTAssertTrue(ReferenceCatalog.hasDuo)
        for (place, settings) in ReferenceCatalog.placeSettings {
            XCTAssertTrue(pairs.contains { settings.contains($0.setting ?? "") }, "No duo pose for \(place)")
        }
        for photo in bundled {
            let pair = try XCTUnwrap(photo.pair, photo.assetName)
            XCTAssertLessThan(pair[0].head.x, pair[1].head.x, "left person first in \(photo.assetName)")
            XCTAssertEqual(photo.pairAlone?.count, 2, photo.assetName)
            XCTAssertTrue(photo.people.isEmpty, "a pair never asks who to copy")
        }
    }

    func testEveryoneInASharedPhotoCanBePicked() throws {
        let shared = BundledPeople.photos.keys.filter { BundledPeople.pairs[$0] == nil }
        try XCTSkipIf(shared.isEmpty, "Every bundled photo with two people is a duo pose right now")
        for name in shared {
            let photo = try XCTUnwrap(ReferenceCatalog.items.first { $0.assetName == name }), people = photo.people
            XCTAssertGreaterThan(people.count, 1)
            XCTAssertEqual(people.first?.id, photo.id, "the biggest person keeps the photo's own entry, so old saves still work")
            for person in people {
                XCTAssertNotNil(person.sticker)
                XCTAssertNotNil(person.body)
                XCTAssertNotNil(person.alone)
                XCTAssertEqual(person.image?.size, photo.image?.size)
            }
            XCTAssertEqual(ReferenceCatalog.items.filter { $0.sharedPhoto == name }.count, 0, "one card a photo")
            XCTAssertEqual(ReferenceCatalog.withEveryone([photo.id]), people.map(\.id))
            let found = ImportInspection.library(people, in: try XCTUnwrap(photo.image)).people
            XCTAssertEqual(found.map(\.id), Array(people.indices))
            XCTAssertLessThan(found[0].box.intersection(found[1].box).width, 0.1, "each box is around one person")
        }
        XCTAssertEqual(ReferenceCatalog.items.first { $0.sharedPhoto == nil && BundledPeople.photos[$0.assetName] == nil }?.people.count, 0)
    }

    func testSceneMatcherHonorsCameraImageOrientation() {
        let original = asymmetricImage()
        let rotated = UIImage(cgImage: original.cgImage!, scale: 1, orientation: .right)
        let upright = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { _ in
            rotated.draw(in: CGRect(x: 0, y: 0, width: 120, height: 120))
        }
        let matcher = SceneMatcher(scene: rotated)
        XCTAssertGreaterThan(matcher.match(SceneCandidate(id: UUID(), image: upright)).score,
                             matcher.match(SceneCandidate(id: UUID(), image: original)).score)
    }

    func testPoseMatcherGivesPerfectScoreToSameJoints() {
        let pose = fiveJointPose(rightWristY: 0.3)
        let result = PoseMatcher.compare(reference: pose, live: pose)

        XCTAssertEqual(result?.score, 100)
        XCTAssertEqual(result?.comparedJoints, 6)
        XCTAssertEqual(result?.cue, "Pose is close to the reference")
    }

    func testPoseMatcherTellsSubjectToRaiseLowRightArm() {
        let reference = fiveJointPose(rightWristY: 0.3)
        let live = fiveJointPose(rightWristY: 0.75)
        let result = PoseMatcher.compare(reference: reference, live: live)

        XCTAssertNotNil(result)
        XCTAssertLessThan(result!.score, 85)
        XCTAssertEqual(result?.cue, "Raise your right arm")
    }

    func testArmCuesAccountForCameraFacingAndBackFacingOrientation() {
        func skeleton(facingCamera: Bool, leftWristX: CGFloat, rightWristX: CGFloat) -> PoseSkeleton {
            PoseSkeleton(points: [
                .leftShoulder: CGPoint(x: facingCamera ? 0.65 : 0.35, y: 0.25),
                .rightShoulder: CGPoint(x: facingCamera ? 0.35 : 0.65, y: 0.25),
                .leftHip: CGPoint(x: 0.4, y: 0.55),
                .rightHip: CGPoint(x: 0.6, y: 0.55),
                .leftKnee: CGPoint(x: 0.42, y: 0.75),
                .leftWrist: CGPoint(x: leftWristX, y: 0.45),
                .rightWrist: CGPoint(x: rightWristX, y: 0.45)
            ])
        }

        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: true, leftWristX: 0.90, rightWristX: 0.25),
                                live: skeleton(facingCamera: true, leftWristX: 0.55, rightWristX: 0.25))?.cue,
            "Move your left arm outward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: true, leftWristX: 0.55, rightWristX: 0.25),
                                live: skeleton(facingCamera: true, leftWristX: 0.90, rightWristX: 0.25))?.cue,
            "Bring your left arm inward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: true, leftWristX: 0.75, rightWristX: 0.10),
                                live: skeleton(facingCamera: true, leftWristX: 0.75, rightWristX: 0.45))?.cue,
            "Move your right arm outward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: true, leftWristX: 0.75, rightWristX: 0.45),
                                live: skeleton(facingCamera: true, leftWristX: 0.75, rightWristX: 0.10))?.cue,
            "Bring your right arm inward"
        )

        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: false, leftWristX: 0.10, rightWristX: 0.75),
                                live: skeleton(facingCamera: false, leftWristX: 0.45, rightWristX: 0.75))?.cue,
            "Move your left arm outward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: false, leftWristX: 0.45, rightWristX: 0.75),
                                live: skeleton(facingCamera: false, leftWristX: 0.10, rightWristX: 0.75))?.cue,
            "Bring your left arm inward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: false, leftWristX: 0.25, rightWristX: 0.90),
                                live: skeleton(facingCamera: false, leftWristX: 0.25, rightWristX: 0.55))?.cue,
            "Move your right arm outward"
        )
        XCTAssertEqual(
            PoseMatcher.compare(reference: skeleton(facingCamera: false, leftWristX: 0.25, rightWristX: 0.55),
                                live: skeleton(facingCamera: false, leftWristX: 0.25, rightWristX: 0.90))?.cue,
            "Bring your right arm inward"
        )
    }

    func testPoseMatcherNeedsAtLeastFiveSharedJoints() {
        let reference = fiveJointPose(rightWristY: 0.3)
        let incomplete = PoseSkeleton(points: [
            .leftShoulder: CGPoint(x: 0.3, y: 0.2),
            .rightShoulder: CGPoint(x: 0.7, y: 0.2),
            .leftHip: CGPoint(x: 0.4, y: 0.6),
            .rightHip: CGPoint(x: 0.6, y: 0.6)
        ])
        XCTAssertNil(PoseMatcher.compare(reference: reference, live: incomplete))
    }

    func testJointOnlyScoreNeedsAnArmAndLeg() {
        let torsoOnly = PoseSkeleton(points: [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.3, y: 0.2), .rightShoulder: CGPoint(x: 0.7, y: 0.2),
            .leftHip: CGPoint(x: 0.4, y: 0.6), .rightHip: CGPoint(x: 0.6, y: 0.6)
        ])
        XCTAssertNil(PoseMatcher.compare(reference: torsoOnly, live: torsoOnly))

        let armOnly = fiveJointPose(rightWristY: 0.3)
        let noLeg = PoseSkeleton(points: armOnly.points.filter { $0.key != .leftKnee })
        XCTAssertNil(PoseMatcher.compare(reference: noLeg, live: noLeg))
    }

    private func standing(legs: Bool, leftWristY: CGFloat = 0.55) -> PoseSkeleton {
        var points: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.6, y: 0.22), .rightShoulder: CGPoint(x: 0.4, y: 0.22),
            .leftElbow: CGPoint(x: 0.66, y: 0.38), .rightElbow: CGPoint(x: 0.34, y: 0.38),
            .leftWrist: CGPoint(x: 0.68, y: leftWristY), .rightWrist: CGPoint(x: 0.32, y: 0.55),
            .leftHip: CGPoint(x: 0.56, y: 0.52), .rightHip: CGPoint(x: 0.44, y: 0.52)
        ]
        if legs {
            points[.leftAnkle] = CGPoint(x: 0.56, y: 0.95)
            points[.rightAnkle] = CGPoint(x: 0.44, y: 0.95)
        }
        return PoseSkeleton.normalized(points)!
    }

    func testWaistUpReferenceScoresAgainstAFullBody() throws {
        let same = try XCTUnwrap(PoseMatcher.compare(reference: standing(legs: false), live: standing(legs: true)))
        XCTAssertEqual(same.score, 100)
        let raised = try XCTUnwrap(PoseMatcher.compare(reference: standing(legs: false),
                                                       live: standing(legs: true, leftWristY: 0.15)))
        XCTAssertLessThan(raised.score, 85)
        XCTAssertEqual(raised.cue, "Lower your left arm")
        // Legs hidden behind something: compare the rest.
        XCTAssertEqual(PoseMatcher.compare(reference: standing(legs: true), live: standing(legs: false))?.score, 100)
    }

    func testShiftedArmAtTheSameAngleIsNotNamed() throws {
        let reference = standing(legs: true)
        var points = reference.points
        for joint in [PoseJoint.leftShoulder, .leftElbow, .leftWrist] {
            points[joint]!.y -= 0.14
        }
        let match = try XCTUnwrap(PoseMatcher.compare(reference: reference, live: PoseSkeleton(points: points)))
        XCTAssertFalse(match.cue.contains("arm"), match.cue)
    }

    func testBuildDoesNotChangeTheScoreButTurningAroundDoes() throws {
        let reference = standing(legs: true)
        let wider = PoseSkeleton(points: reference.points.mapValues { CGPoint(x: 0.5 + ($0.x - 0.5) * 1.25, y: $0.y) })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(PoseMatcher.compare(reference: reference, live: wider)).score, 95)
        let turned = PoseSkeleton(points: reference.points.mapValues { CGPoint(x: 1 - $0.x, y: $0.y) })
        XCTAssertEqual(PoseMatcher.compare(reference: reference, live: turned)?.cue, "Turn around like the reference")
    }

    func testLoweredArmIsCaughtWhenItsHandIsHidden() throws {
        var reference = standing(legs: true).points
        let shoulder = try XCTUnwrap(reference[.leftShoulder])
        // Raised toward the camera, so the upper arm looks too short to measure.
        reference[.leftElbow] = CGPoint(x: shoulder.x + 0.02, y: shoulder.y)
        reference[.leftWrist] = CGPoint(x: shoulder.x + 0.05, y: shoulder.y - 0.15)
        let live = PoseSkeleton(points: standing(legs: true).points.filter { $0.key != .leftWrist })
        let match = try XCTUnwrap(PoseMatcher.compare(reference: PoseSkeleton(points: reference), live: live))
        XCTAssertLessThan(match.score, 85)
        XCTAssertEqual(match.cue, "Raise your left arm")
    }

    func testSlightlyBentElbowIsFineButHandOnHipIsNot() throws {
        let reference = standing(legs: true)
        func score(elbow: CGPoint, wrist: CGPoint) throws -> Int {
            var points = reference.points
            points[.leftElbow] = points[.leftElbow].map { CGPoint(x: $0.x + elbow.x, y: $0.y + elbow.y) }
            points[.leftWrist] = points[.leftWrist].map { CGPoint(x: $0.x + wrist.x, y: $0.y + wrist.y) }
            return try XCTUnwrap(PoseMatcher.compare(reference: reference, live: PoseSkeleton(points: points))).score
        }
        XCTAssertGreaterThanOrEqual(try score(elbow: CGPoint(x: 0.01, y: 0), wrist: CGPoint(x: -0.06, y: -0.01)), 85)
        XCTAssertLessThan(try score(elbow: CGPoint(x: 0.08, y: -0.02), wrist: CGPoint(x: -0.1, y: -0.05)), 85)
    }

    func testLyingDownIsCalledADifferentPose() throws {
        let upright = standing(legs: true)
        let lying = try XCTUnwrap(PoseSkeleton.normalized(upright.points.mapValues { CGPoint(x: $0.y, y: $0.x) }))
        XCTAssertEqual(PoseMatcher.compare(reference: lying, live: upright)?.cue, "Lie back like the reference")
        XCTAssertEqual(PoseMatcher.compare(reference: upright, live: lying)?.cue, "Sit or stand up like the reference")
    }

    func testOutlineRejectsInvalidOrTinyContours() {
        let full = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1),
                    CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.1, y: 0.9)]
        let tiny = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.11, y: 0.1),
                    CGPoint(x: 0.11, y: 0.11), CGPoint(x: 0.1, y: 0.11)]
        let invalid = [CGPoint(x: CGFloat.nan, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)]
        XCTAssertNil(SilhouetteMatcher.frameOverlap(reference: full, live: tiny))
        XCTAssertNil(SilhouetteMatcher.frameOverlap(reference: full, live: invalid))
    }

    func testOutlineOverlapFollowsPosition() {
        let reference = [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.4, y: 0.1),
                         CGPoint(x: 0.4, y: 0.8), CGPoint(x: 0.1, y: 0.8)]
        let shifted = reference.map { CGPoint(x: $0.x + 0.4, y: $0.y) }

        XCTAssertEqual(SilhouetteMatcher.frameOverlap(reference: reference, live: shifted), 0)
        XCTAssertEqual(SilhouetteMatcher.frameOverlap(reference: reference, live: reference), 100)
    }

    @MainActor
    func testImportedInspirationPersistsAcrossStoreReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = InspirationStore(folder: folder)
        let saved = try store.add(solidImage(.systemGreen), source: .photoLibrary)
        let reopened = InspirationStore(folder: folder)

        XCTAssertEqual(reopened.items, [saved])
        XCTAssertNotNil(reopened.image(for: saved))
    }

    @MainActor
    func testDeletingImportedReferenceRemovesOriginalAndIndexEntry() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = solidImage(.systemGreen)
        let original = try XCTUnwrap(image.pngData())
        let store = InspirationStore(folder: folder)
        let item = try store.add(image, source: .photoLibrary, originalData: original)

        XCTAssertNotNil(store.image(for: item)) // Populate the carousel's cache before deletion.

        try store.remove(item)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNil(store.image(for: item))
        XCTAssertNil(store.originalData(for: item))
        XCTAssertTrue(InspirationStore(folder: folder).items.isEmpty)
    }

    @MainActor
    func testBulkDeletionPreservesUnselectedReferencesAndSurvivesReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = solidImage(.systemGreen)
        let original = try XCTUnwrap(image.pngData())
        let store = InspirationStore(folder: folder)
        let first = try store.add(image, source: .photoLibrary, originalData: original)
        let retained = try store.add(image, source: .photoLibrary, originalData: original)
        let last = try store.add(image, source: .photoLibrary, originalData: original)

        try store.remove(ids: [first.id, last.id, UUID()])

        let reopened = InspirationStore(folder: folder)
        XCTAssertEqual(reopened.items, [retained])
        XCTAssertNotNil(reopened.image(for: retained))
        XCTAssertEqual(reopened.originalData(for: retained), original)
        for deleted in [first, last] {
            XCTAssertNil(reopened.image(for: deleted))
            XCTAssertNil(reopened.originalData(for: deleted))
        }
        try store.remove(ids: [])
        try store.remove(ids: [first.id])
        XCTAssertEqual(store.items, [retained])
    }

    @MainActor
    func testBulkDeletionDoesNotRemovePhotosIfIndexCannotBeWritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = InspirationStore(folder: folder)
        let first = try store.add(solidImage(.systemGreen), source: .photoLibrary)
        let second = try store.add(solidImage(.systemBlue), source: .photoLibrary)
        let index = folder.appendingPathComponent("library.json")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)

        XCTAssertThrowsError(try store.remove(ids: [first.id, second.id]))
        XCTAssertEqual(store.items.map(\.id), [second.id, first.id])
        XCTAssertNotNil(store.image(for: first))
        XCTAssertNotNil(store.image(for: second))
    }

    @MainActor
    func testRemovingSeveralPhotosCanBeUndone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = solidImage(.systemGreen)
        let original = try XCTUnwrap(image.pngData())
        let store = InspirationStore(folder: folder)
        let first = try store.add(image, source: .photoLibrary, originalData: original)
        let kept = try store.add(image, source: .photoLibrary)
        let last = try store.add(image, source: .photoLibrary)

        let undo = try store.removeForUndo(ids: [first.id, last.id])
        XCTAssertEqual(store.items, [kept])
        XCTAssertNil(store.image(for: first))

        try undo()
        try undo()
        let reopened = InspirationStore(folder: folder)
        XCTAssertEqual(reopened.items.map(\.id), [last.id, kept.id, first.id])
        XCTAssertNotNil(reopened.image(for: last))
        XCTAssertEqual(reopened.originalData(for: first), original)

        let late = try reopened.removeForUndo(ids: [first.id])
        try reopened.clearSaved()
        try late()
        XCTAssertTrue(reopened.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "nothing removed is left behind")
    }

    func testErrorsSayWhatToDoNext() {
        XCTAssertEqual(CocoaError(.fileNoSuchFile).message(or: "Try again."), "Try again.")
        XCTAssertTrue(CocoaError(.fileWriteOutOfSpace).message(or: "Try again.").contains("storage"))
    }

    @MainActor
    func testOriginalReferenceDataSurvivesLibraryReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = solidImage(.systemGreen)
        let original = try XCTUnwrap(image.pngData())

        let saved = try InspirationStore(folder: folder).add(image, source: .photoLibrary, originalData: original)
        let reopened = InspirationStore(folder: folder)

        XCTAssertEqual(reopened.originalData(for: saved), original)
        XCTAssertNotNil(reopened.image(for: saved))
    }

    func test2DFramingDoesNotClaimLowCameraHeight() {
        let points: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.1),
            .leftShoulder: CGPoint(x: 0.4, y: 0.24), .rightShoulder: CGPoint(x: 0.6, y: 0.24),
            .leftHip: CGPoint(x: 0.44, y: 0.55), .rightHip: CGPoint(x: 0.56, y: 0.55),
            .leftAnkle: CGPoint(x: 0.44, y: 0.9), .rightAnkle: CGPoint(x: 0.56, y: 0.9)
        ]
        let estimate = ShotGeometryEstimator.estimate(points: points, recipe: ShotRecipe.presets[0])

        XCTAssertTrue(estimate.inferredFromPose)
        XCTAssertGreaterThan(estimate.distanceMeters, 1)
        XCTAssertLessThan(estimate.distanceMeters, 3)
        XCTAssertEqual(estimate.cameraHeightMeters, 1.5)
        XCTAssertEqual(estimate.heightLabel, "Camera height unknown")
    }

    func testCroppedPoseDoesNotInventCameraMeasurements() {
        let points: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.2),
            .leftShoulder: CGPoint(x: 0.4, y: 0.3), .rightShoulder: CGPoint(x: 0.6, y: 0.3),
            .leftHip: CGPoint(x: 0.43, y: 0.8), .rightHip: CGPoint(x: 0.57, y: 0.8)
        ]
        let estimate = ShotGeometryEstimator.estimate(points: points, recipe: ShotRecipe.presets[0])
        XCTAssertFalse(estimate.inferredFromPose)
        XCTAssertEqual(estimate.distanceLabel, "Move until framing matches")
        XCTAssertEqual(estimate.angleLabel, "Match background lines")
    }

    func testPoseNormalizationPreservesBodyProportionsAndMissingJoints() {
        let raw: [PoseJoint: CGPoint] = [
            .nose: CGPoint(x: 0.5, y: 0.1), .neck: CGPoint(x: 0.5, y: 0.2),
            .leftShoulder: CGPoint(x: 0.4, y: 0.25), .rightShoulder: CGPoint(x: 0.6, y: 0.25),
            .leftHip: CGPoint(x: 0.45, y: 0.6), .rightHip: CGPoint(x: 0.55, y: 0.6),
            .leftAnkle: CGPoint(x: 0.45, y: 0.9)
        ]
        let pose = PoseSkeleton.normalized(raw)
        XCTAssertNotNil(pose)
        XCTAssertNil(pose?[.rightAnkle])
        let shoulderWidth = pose![.rightShoulder]!.x - pose![.leftShoulder]!.x
        let bodyHeight = pose![.leftAnkle]!.y - pose![.nose]!.y
        XCTAssertEqual(shoulderWidth / bodyHeight, 0.25, accuracy: 0.001)
    }

    func testDiagramFillsMissingJointsWithoutChangingDetectedPose() {
        let detected = PoseSkeleton(points: [
            .nose: CGPoint(x: 0.52, y: 0.12),
            .leftShoulder: CGPoint(x: 0.38, y: 0.28),
            .rightShoulder: CGPoint(x: 0.62, y: 0.28),
            .leftHip: CGPoint(x: 0.44, y: 0.56),
            .rightHip: CGPoint(x: 0.58, y: 0.56),
            .leftKnee: CGPoint(x: 0.42, y: 0.75)
        ])

        let diagram = detected.displayingMissingJoints()

        XCTAssertEqual(diagram.points.count, PoseJoint.allCases.count)
        XCTAssertEqual(diagram[.nose], detected[.nose])
        XCTAssertEqual(diagram[.leftKnee], detected[.leftKnee])
        XCTAssertNil(detected[.leftWrist])
        XCTAssertNotNil(diagram[.leftWrist])
        XCTAssertNotNil(diagram[.rightAnkle])
    }

    func testDiagramContainsImplausibleWristWithoutChangingScoringPose() {
        let detected = PoseSkeleton(points: [
            .leftShoulder: CGPoint(x: 0.38, y: 0.28),
            .rightShoulder: CGPoint(x: 0.62, y: 0.28),
            .leftWrist: CGPoint(x: 1.4, y: -0.5)
        ])
        let diagram = detected.displayingMissingJoints()
        XCTAssertEqual(detected[.leftWrist], CGPoint(x: 1.4, y: -0.5))
        XCTAssertLessThan(diagram[.leftWrist]!.x, 0.8)
        XCTAssertGreaterThan(diagram[.leftWrist]!.y, 0)
    }

    func testSemanticIllustrationFillsOnlyMissingJoints() {
        let detected = PoseSkeleton(points: [
            .leftShoulder: CGPoint(x: 0.38, y: 0.28),
            .rightShoulder: CGPoint(x: 0.62, y: 0.28),
            .leftHip: CGPoint(x: 0.43, y: 0.55),
            .rightHip: CGPoint(x: 0.57, y: 0.55),
            .leftKnee: CGPoint(x: 0.42, y: 0.74),
            .leftAnkle: CGPoint(x: 0.40, y: 0.94)
        ])
        var illustrativePoints = PoseSkeleton.example(for: ShotRecipe.presets[1]).points
        illustrativePoints[.rightAnkle] = CGPoint(x: 0.72, y: 0.94)
        let diagram = detected.displayingMissingJoints(fallback: PoseSkeleton(points: illustrativePoints))

        XCTAssertEqual(diagram[.leftAnkle], detected[.leftAnkle])
        XCTAssertEqual(diagram[.rightAnkle], illustrativePoints[.rightAnkle])
        XCTAssertNil(detected[.rightAnkle])
    }

    @MainActor
    func testCompletedShotPersistsWithPhotoAndReference() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = ShootStore(folder: folder)
        let shot = try store.add(photo: solidImage(.systemGreen), reference: solidImage(.systemPink))
        let reopened = ShootStore(folder: folder)

        XCTAssertEqual(reopened.shots, [shot])
        XCTAssertNotNil(reopened.photo(for: shot))
        XCTAssertNotNil(reopened.reference(for: shot))
    }

    private func solidImage(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        }
    }

    @MainActor func testSimilarPosesComeFromEveryPlaceAndSkipTheLikedOnes() throws {
        let liked = try ["d88e406b-d596-44f3-99c0-dbcf7c8017fc", "50d5b10a-df5e-4fb6-bd88-88b615f962e8"].map { try XCTUnwrap(ReferenceCatalog.byPin[$0]) }
        let similar = ReferenceCatalog.similar(to: liked)
        XCTAssertFalse(similar.isEmpty)
        XCTAssertTrue(Set(similar.map(\.id)).isDisjoint(with: liked.map(\.id)))
        XCTAssertEqual(Set(similar.map(\.id)).count, similar.count)
        for (place, settings) in ReferenceCatalog.placeSettings {
            let here = similar.filter { settings.contains($0.setting ?? "") }
            XCTAssertLessThanOrEqual(here.count, 8, place)
        }
        XCTAssertTrue(ReferenceCatalog.similar(to: []).isEmpty)
    }

    private func asymmetricImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 60, y: 0, width: 60, height: 60))
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 60, width: 60, height: 60))
            UIColor.systemYellow.setFill()
            context.fill(CGRect(x: 60, y: 60, width: 60, height: 60))
        }
    }

    private func fiveJointPose(rightWristY: CGFloat) -> PoseSkeleton {
        PoseSkeleton(points: [
            .leftShoulder: CGPoint(x: 0.3, y: 0.2),
            .rightShoulder: CGPoint(x: 0.7, y: 0.2),
            .leftHip: CGPoint(x: 0.4, y: 0.6),
            .rightHip: CGPoint(x: 0.6, y: 0.6),
            .rightWrist: CGPoint(x: 0.8, y: rightWristY),
            .leftKnee: CGPoint(x: 0.42, y: 0.75)
        ])
    }
}
