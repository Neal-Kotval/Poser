import XCTest
@testable import Poser

@MainActor
final class ProfileStoreTests: XCTestCase {
    func testDefaultProfilePersistsNameChange() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = UserProfileStore(folder: folder)
        XCTAssertEqual(store.profile.displayName, "Photographer")
        XCTAssertEqual(store.initials, "P")

        store.updateDisplayName("  Aarush Mathad  ")
        XCTAssertEqual(store.profile.displayName, "Aarush Mathad")
        XCTAssertEqual(store.initials, "AM")

        let reopened = UserProfileStore(folder: folder)
        XCTAssertEqual(reopened.profile.displayName, "Aarush Mathad")
        XCTAssertEqual(reopened.initials, "AM")
    }

    func testAvatarRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = UserProfileStore(folder: folder)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }
        try store.updateAvatar(image)

        let reopened = UserProfileStore(folder: folder)
        XCTAssertNotNil(reopened.avatarImage)
        XCTAssertEqual(reopened.profile.avatarFilename, "avatar.jpg")
    }

    func testStickerAvatarAndNameSurviveReopeningAndCanBeCleared() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = UserProfileStore(folder: folder)

        try store.edit(name: "  Sam\nLee  ", avatar: sampleImage(), sticker: true)
        let reopened = UserProfileStore(folder: folder)
        XCTAssertEqual(reopened.profile.displayName, "Sam Lee")
        XCTAssertEqual(reopened.profile.avatarFilename, "avatar.png")
        XCTAssertNotNil(reopened.avatarImage)

        try reopened.clearProfile()
        XCTAssertEqual(UserProfileStore(folder: folder).profile, .default)
        XCTAssertNil(reopened.avatarImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testShotsShowOneBestTakePerPosePerCalendarDay() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder)
        let image = sampleImage()
        let firstPose = UUID()
        let secondPose = UUID()
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 100_000))
        let nextDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))

        let first = try store.add(photo: image, reference: image, matchScore: 41, referenceID: firstPose, createdAt: start)
        let second = try store.add(photo: image, reference: image, matchScore: 99, referenceID: secondPose, createdAt: start.addingTimeInterval(3599))
        let returnTake = try store.add(photo: image, reference: image, matchScore: 83, referenceID: firstPose, createdAt: nextDay.addingTimeInterval(-15))
        let later = try store.add(photo: image, reference: image, referenceID: firstPose, createdAt: nextDay.addingTimeInterval(15))

        let outings = store.outings
        XCTAssertEqual(outings.map(\.id), [later.id, first.id])
        let outing = try XCTUnwrap(outings.last)
        XCTAssertEqual(outing.poses.map(\.id), [firstPose, secondPose])
        XCTAssertEqual(outing.poses[0].takes.map(\.id), [first.id, returnTake.id])
        XCTAssertEqual(outing.poses.map(\.best.id), [returnTake.id, second.id])
        XCTAssertEqual(outings.first?.poses.map(\.best.id), [later.id])
        try store.pickBest(returnTake)
        try store.pickBest(first)
        XCTAssertEqual(store.outings.last?.poses[0].best.id, first.id)
        XCTAssertEqual(store.outings.last?.poses[0].takes.filter { $0.isBest == true }.map(\.id), [first.id])
    }

    func testBestPickAndUndoRestoreOrderAndFilesAcrossReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder)
        let image = sampleImage()
        let pose = UUID()
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 100_000))
        let nextDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        let first = try store.add(photo: image, reference: image, matchScore: 41, referenceID: pose, createdAt: start)
        let second = try store.add(photo: image, reference: image, matchScore: 90, referenceID: pose, createdAt: start.addingTimeInterval(10))
        let otherOuting = try store.add(photo: image, reference: image, matchScore: 30, referenceID: pose, createdAt: nextDay)
        try store.pickBest(otherOuting)
        try store.pickBest(first)

        let reopened = ShootStore(folder: folder)
        XCTAssertEqual(reopened.outings.flatMap(\.poses).map(\.best.id), [otherOuting.id, first.id])
        XCTAssertEqual(reopened.outings.last?.poses.first?.closest?.id, second.id)
        try reopened.delete([first.id])
        XCTAssertEqual(reopened.outings.last?.poses.first?.best.id, second.id)
        XCTAssertNotNil(reopened.photo(for: first))
        try reopened.pickBest(second)

        try reopened.undoDeletion()
        let restored = ShootStore(folder: folder)
        XCTAssertEqual(restored.shots.map(\.id), [otherOuting.id, second.id, first.id])
        XCTAssertEqual(restored.outings.flatMap(\.poses).map(\.best.id), [otherOuting.id, first.id])
        XCTAssertEqual(restored.outings.last?.poses.first?.takes.filter { $0.isBest == true }.map(\.id), [first.id])
        XCTAssertNotNil(restored.reference(for: first))

        try restored.delete([first.id, second.id])
        let committed = ShootStore(folder: folder)
        XCTAssertEqual(committed.shots.map(\.id), [otherOuting.id])
        XCTAssertNil(committed.photo(for: first))
        XCTAssertNil(committed.reference(for: second))
    }

    func testStickersArePlacedByHandAndFollowTheirPhoto() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder)
        let first = try store.add(photo: sampleImage(), reference: sampleImage())
        let second = try store.add(photo: sampleImage(), reference: sampleImage())
        XCTAssertTrue(store.placed.isEmpty)

        let spot = StickerPlacement(x: 90, y: 130, width: 100, height: 200, angle: 4)
        try store.place(first.id, at: spot)
        try store.place(second.id, at: spot)
        try store.place(first.id, at: spot)
        XCTAssertEqual(ShootStore(folder: folder).placed.map(\.id), [second.id, first.id])

        try store.delete([first.id])
        XCTAssertEqual(store.placed.map(\.id), [second.id])
        try store.undoDeletion()
        XCTAssertEqual(store.placed.map(\.id), [second.id, first.id])
        try store.place(first.id, at: nil)
        XCTAssertEqual(store.placed.map(\.id), [second.id])
        XCTAssertEqual(store.shots.count, 2)
    }

    func testShotsSavedBeforeStickersCouldBePlacedStillOpen() throws {
        let old = #"{"id":"\#(UUID().uuidString)","createdAt":0,"photoFilename":"a","referenceFilename":"b"}"#
        XCTAssertNil(try JSONDecoder().decode(CompletedShot.self, from: Data(old.utf8)).placement)
    }

    func testOnlyAPickIsCalledBest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder)
        let pose = UUID()
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(43200)
        func badges() throws -> [ShotPose.Badge?] {
            let shown = try XCTUnwrap(store.outings.first?.poses.first)
            return shown.takes.map(shown.badge)
        }
        let first = try store.add(photo: sampleImage(), reference: sampleImage(), referenceID: pose, createdAt: noon)
        _ = try store.add(photo: sampleImage(), reference: sampleImage(), referenceID: pose, createdAt: noon.addingTimeInterval(5))
        XCTAssertEqual(try badges(), [nil, nil])
        _ = try store.add(photo: sampleImage(), reference: sampleImage(), matchScore: 80, referenceID: pose, createdAt: noon.addingTimeInterval(9))
        XCTAssertEqual(try badges(), [nil, nil, .closest])
        try store.pickBest(first)
        XCTAssertEqual(try badges(), [.best, nil, nil])
        try store.delete([first.id])
        XCTAssertEqual(try badges(), [nil, .closest])
        try store.undoDeletion()
        XCTAssertEqual(try badges(), [.best, nil, nil])
    }

    func testExportsKeepEveryPixelAndGoWithTheirShot() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ShootStore(folder: folder)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 3200), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2400, height: 3200))
        }
        let shot = try store.add(photo: large, reference: sampleImage())
        await store.keepOriginal(large, for: shot)?.value
        let file = store.exportURL(for: shot)
        XCTAssertEqual(UIImage(contentsOfFile: file.path)?.size, large.size)
        XCTAssertEqual(store.photo(for: shot)?.size, CGSize(width: 1350, height: 1800))
        try store.delete([shot.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        store.finishDeletion()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        let small = try store.add(photo: sampleImage(), reference: sampleImage())
        XCTAssertEqual(store.exportURL(for: small), store.photoURL(for: small))
    }

    func testDeletingEverythingMentionsPhotosWaitingForReview() {
        XCTAssertTrue(DeletionSummary.text(shots: 1, saved: 0, pending: 1).hasPrefix("This removes 1 shot, 1 photo that needs a look, your name"))
        XCTAssertTrue(DeletionSummary.text(shots: 2, saved: 1, pending: 0).hasPrefix("This removes 2 shots, 1 saved pose, your name"))
    }

    func testNewStickersFindOpenSpotsAndStayOnThePage() {
        var placed: [StickerPlacement] = []
        for _ in 0..<7 { placed.append(.open(for: CGSize(width: 300, height: 600), among: placed)) }
        XCTAssertEqual(placed.prefix(3).map(\.x), [76, 195, 314])
        for (index, one) in placed.enumerated() {
            for other in placed.dropFirst(index + 1) {
                let shared = one.frame.intersection(other.frame)
                XCTAssertLessThan(shared.isNull ? 0 : shared.width * shared.height, one.width * one.height * 0.3)
            }
        }
        let lost = StickerPlacement(x: -300, y: -300, width: 100, height: 200, angle: 0).onPage()
        XCTAssertTrue(lost.frame.intersects(CGRect(x: 0, y: 0, width: StickerPlacement.pageWidth, height: 400)))
    }

    private func sampleImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 32)).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 32))
        }
    }

    func testCorruptJSONBackedUpOnStoreInit() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let corrupt = Data("{corrupt json".utf8)

        let profileDir = root.appendingPathComponent("profile", isDirectory: true)
        try fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
        try corrupt.write(to: profileDir.appendingPathComponent("profile.json"))
        let profileStore = UserProfileStore(folder: profileDir)
        XCTAssertEqual(profileStore.profile, .default)
        let profileBackups = try fm.contentsOfDirectory(atPath: profileDir.path).filter { $0.hasPrefix("profile.corrupt.") }
        XCTAssertEqual(profileBackups.count, 1)
        XCTAssertEqual(try Data(contentsOf: profileDir.appendingPathComponent(profileBackups[0])), corrupt)

        let inspDir = root.appendingPathComponent("inspiration", isDirectory: true)
        try fm.createDirectory(at: inspDir, withIntermediateDirectories: true)
        try corrupt.write(to: inspDir.appendingPathComponent("library.json"))
        let inspStore = InspirationStore(folder: inspDir)
        XCTAssertTrue(inspStore.items.isEmpty)
        let inspBackups = try fm.contentsOfDirectory(atPath: inspDir.path).filter { $0.hasPrefix("library.corrupt.") }
        XCTAssertEqual(inspBackups.count, 1)

        let shootDir = root.appendingPathComponent("shoots", isDirectory: true)
        try fm.createDirectory(at: shootDir, withIntermediateDirectories: true)
        try corrupt.write(to: shootDir.appendingPathComponent("shots.json"))
        let shootStore = ShootStore(folder: shootDir)
        XCTAssertTrue(shootStore.shots.isEmpty)
        let shootBackups = try fm.contentsOfDirectory(atPath: shootDir.path).filter { $0.hasPrefix("shots.corrupt.") }
        XCTAssertEqual(shootBackups.count, 1)
    }

    func testInspirationBulkRemoveContinuesPastSingleFileFailure() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }

        let failingFM = FailingRemoveFileManager()
        let store = InspirationStore(folder: folder, fileManager: failingFM)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let original = try XCTUnwrap(image.pngData())
        let first = try store.add(image, source: .photoLibrary, originalData: original)
        let second = try store.add(image, source: .photoLibrary, originalData: original)

        // Delete one original early to exercise .fileNoSuchFile, and fail removal on the second's jpg.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("\(first.id.uuidString).original"))
        failingFM.blockedFilename = second.filename

        try store.remove(ids: [first.id, second.id])

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(first.filename).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(second.id.uuidString).original").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(second.filename).path))
    }
}

private final class FailingRemoveFileManager: FileManager {
    var blockedFilename: String?

    override func removeItem(at URL: URL) throws {
        if URL.lastPathComponent == blockedFilename {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.removeItem(at: URL)
    }
}

final class ProfileInsightsTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = ISO8601DateFormatter().date(from: "2026-11-14T18:00:00Z")!

    private func shot(daysAgo: Int, score: Int?, reference: UUID? = UUID()) -> CompletedShot {
        CompletedShot(id: UUID(), createdAt: now.addingTimeInterval(Double(-daysAgo) * 86_400),
                      photoFilename: "p", referenceFilename: "r", matchScore: score, referenceID: reference)
    }

    func testStreakCountsConsecutiveDaysEndingToday() {
        let shots = [shot(daysAgo: 0, score: 70), shot(daysAgo: 1, score: 72), shot(daysAgo: 2, score: 75),
                     shot(daysAgo: 5, score: 60)]
        let insights = ProfileInsights(shots: shots, savedPoses: 0, now: now, calendar: calendar)
        XCTAssertEqual(insights.currentStreak, 3)
        XCTAssertEqual(insights.longestStreak, 3)
    }

    func testStreakSurvivesUntilEndOfNextDay() {
        let insights = ProfileInsights(shots: [shot(daysAgo: 1, score: 70), shot(daysAgo: 2, score: 70)],
                                       savedPoses: 0, now: now, calendar: calendar)
        XCTAssertEqual(insights.currentStreak, 2)
    }

    func testBrokenStreakIsZero() {
        let insights = ProfileInsights(shots: [shot(daysAgo: 3, score: 70)], savedPoses: 0, now: now, calendar: calendar)
        XCTAssertEqual(insights.currentStreak, 0)
        XCTAssertEqual(insights.longestStreak, 1)
    }

    func testTrendComparesLastThreeWithThreeBefore() {
        let scores = [60, 62, 64, 80, 82, 84]
        let shots = scores.enumerated().map { shot(daysAgo: 10 - $0.offset, score: $0.element) }
        let insights = ProfileInsights(shots: shots, savedPoses: 0, now: now, calendar: calendar)
        XCTAssertEqual(insights.recentScores, scores)
        XCTAssertEqual(insights.trendDelta, 20)
        XCTAssertEqual(insights.trendHeadline, "Up 20 points lately")
    }

    func testPosesTriedCountsDistinctReferencesAndMilestones() {
        let reference = UUID()
        let shots = [shot(daysAgo: 0, score: 92, reference: reference), shot(daysAgo: 0, score: 86, reference: reference),
                     shot(daysAgo: 0, score: nil, reference: nil)]
        let insights = ProfileInsights(shots: shots, savedPoses: 10, now: now, calendar: calendar)
        XCTAssertEqual(insights.posesTried, 2)
        XCTAssertEqual(insights.bestMatch, 92)
        let earned = Set(insights.milestones.filter(\.isEarned).map(\.id))
        XCTAssertEqual(earned, ["first", "sharp", "curator"])
    }

    func testShotsSavedWithOldLikesAndCommentsStillDecode() throws {
        let id = UUID().uuidString
        let json = #"[{"id":"\#(id)","createdAt":0,"photoFilename":"a.jpg","referenceFilename":"b.jpg","likedAt":0,"#
            + #""comments":[{"id":"\#(id)","author":"N","text":"hi","createdAt":0}]}]"#
        let shots = try JSONDecoder().decode([CompletedShot].self, from: Data(json.utf8))
        XCTAssertEqual(shots.map(\.photoFilename), ["a.jpg"])
    }
}
