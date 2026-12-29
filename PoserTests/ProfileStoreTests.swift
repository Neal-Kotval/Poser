import XCTest
@testable import Poser

@MainActor
final class ProfileStoreTests: XCTestCase {
    func testALockedFileIsLeftWhereItIs() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("list.json")
        try JSONEncoder().encode(["a"]).write(to: file, options: .lockedWithPhone)
        // The simulator doesn't lock files, so take away permission to get the same error.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertNil(StorePersistence.decodeOrBackup([String].self, from: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(StorePersistence.decodeOrBackup([String].self, from: file), ["a"])
    }

    func testLockingOlderFilesKeepsTheirContents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("old.jpg")
        try Data("photo".utf8).write(to: file)
        await LockedFiles.protect(folder).value
        XCTAssertEqual(try Data(contentsOf: file), Data("photo".utf8))
        #if !targetEnvironment(simulator)
        XCTAssertEqual(try file.resourceValues(forKeys: [.fileProtectionKey]).fileProtection, .completeUnlessOpen)
        #endif
    }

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
        try store.edit(name: "Sam", picture: .photo(image), look: AvatarLook())

        let reopened = UserProfileStore(folder: folder)
        XCTAssertNotNil(reopened.avatarImage)
        XCTAssertEqual(reopened.profile.avatarFilename, "avatar.jpg")
    }

    func testStickerAvatarAndNameSurviveReopeningAndCanBeCleared() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = UserProfileStore(folder: folder)

        let look = AvatarLook(place: AvatarPlace(x: 0.1, y: -0.2, width: 2, angle: 12), tint: .yellow, shot: UUID())
        try store.edit(name: "  Sam\nLee  ", picture: .sticker(sampleImage()), look: look)
        let reopened = UserProfileStore(folder: folder)
        XCTAssertEqual(reopened.profile.displayName, "Sam Lee")
        XCTAssertEqual(reopened.profile.avatarFilename, "avatar.png")
        XCTAssertNotNil(reopened.avatarImage)

        XCTAssertEqual(reopened.profile.look, look)

        try reopened.edit(name: "Sam", picture: .initials, look: AvatarLook(tint: .pink))
        XCTAssertNil(UserProfileStore(folder: folder).avatarImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("avatar.png").path))

        try reopened.clearProfile()
        XCTAssertEqual(UserProfileStore(folder: folder).profile, .default)
        XCTAssertNil(reopened.avatarImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testProfilesSavedBeforePicturesCouldMoveStillOpen() throws {
        let old = Data(#"{"displayName":"Sam","avatarFilename":"avatar.jpg"}"#.utf8)
        let profile = try JSONDecoder().decode(UserProfile.self, from: old)
        XCTAssertEqual(profile.displayName, "Sam")
        XCTAssertNil(profile.look)
    }

    func testAPhotoAlwaysCoversItsCircle() {
        for image in [CGSize(width: 300, height: 400), CGSize(width: 400, height: 300)] {
            var place = AvatarPlace.filling(image, sticker: false)
            for (move, zoom) in [(CGSize(width: 3, height: 3), 2.0), (CGSize(width: -9, height: -9), 1), (.zero, 0.01)] {
                place = place.adjusted(move: move, zoom: zoom, turn: 20, image, sticker: false)
                let height = place.width * image.height / image.width
                XCTAssertLessThanOrEqual(place.x - place.width / 2, -0.4999)
                XCTAssertGreaterThanOrEqual(place.x + place.width / 2, 0.4999)
                XCTAssertLessThanOrEqual(place.y - height / 2, -0.4999)
                XCTAssertGreaterThanOrEqual(place.y + height / 2, 0.4999)
                XCTAssertEqual(place.angle, 0)
            }
        }
    }

    func testAStickersEdgeIsTheSameWidthAtEverySize() async throws {
        // A black square person, 500 wide, with the edge the cutout saves.
        let saved: CGFloat = 8, side = 500 + (saved + 3) * 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { page in
            UIColor.white.setFill()
            page.fill(CGRect(x: 3, y: 3, width: side - 6, height: side - 6))
            UIColor.black.setFill()
            page.fill(CGRect(x: 3 + saved, y: 3 + saved, width: 500, height: 500))
        }
        for width: CGFloat in [80, 200, 600] {
            let made = await StickerEdge.draw(image, width: width)
            let drawn = try XCTUnwrap(made), art = try XCTUnwrap(drawn.image.cgImage)
            var row = [UInt8](repeating: 0, count: art.width * 4)
            let context = CGContext(data: &row, width: art.width, height: 1, bitsPerComponent: 8, bytesPerRow: art.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(art, in: CGRect(x: 0, y: -art.height / 2, width: art.width, height: art.height))
            let white = (0..<art.width / 2).filter { row[$0 * 4] > 127 }.count
            XCTAssertEqual(CGFloat(white) * (width + drawn.room * 2) / CGFloat(art.width), StickerEdge.width, accuracy: 0.5, "\(width)")
        }
    }

    func testSideBySideIsASquareWithBothPhotosAndTheLogo() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        func photo(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900), format: format).image { color.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 900)) }
        }
        let halves = (SideBySide.Half(photo: photo(.red), sticker: nil), SideBySide.Half(photo: photo(.green), sticker: nil))
        let page = SideBySide(pose: halves.0, shot: halves.1, paper: .plain)
        let made = await page.picture(in: .light), night = await page.picture(in: .dark)
        let art = try XCTUnwrap(made?.cgImage), dark = try XCTUnwrap(night?.cgImage)
        XCTAssertEqual(CGSize(width: art.width, height: art.height), CGSize(width: 1080, height: 1080))
        func color(_ x: Int, _ y: Int, of art: CGImage) -> [Int] {
            var pixel = [UInt8](repeating: 0, count: 4)
            CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(art, in: CGRect(x: -x, y: y - art.height + 1, width: art.width, height: art.height))
            return pixel.prefix(3).map { Int($0) }
        }
        XCTAssertGreaterThan(color(288, 480, of: art)[0], 200)
        XCTAssertLessThan(color(288, 480, of: art)[1], 80)
        XCTAssertGreaterThan(color(792, 480, of: art)[1], 200)
        XCTAssertGreaterThan(color(20, 20, of: art).min() ?? 0, 250, "the page around them")
        XCTAssertLessThan(color(750, 990, of: art).max() ?? 255, 60, "the P of the logo")
        XCTAssertLessThan(color(20, 20, of: dark).max() ?? 255, 40, "dark like the app")
        XCTAssertGreaterThan(color(750, 990, of: dark).min() ?? 0, 230)
    }

    func testAStickerShowsTheWholeHeadAndReachesTheBottom() {
        let image = CGSize(width: 400, height: 1000), tall = 2.5
        let faces: [CGRect] = [CGRect(x: 0.6, y: 0.05, width: 0.2, height: 0.08), CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.6)]
        for face in faces {
            let place = AvatarPlace.framing(face: face, body: nil, in: image, sticker: true)
            XCTAssertTrue(place.popsOut(image))
            XCTAssertEqual(place.x + (face.midX - 0.5) * place.width, 0, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(place.y + place.width * tall / 2, 0.4999)
        }
        XCTAssertEqual(AvatarPlace.framing(face: faces[0], body: nil, in: image, sticker: true).width * tall * 0.08, 0.32, accuracy: 0.001)
        XCTAssertEqual(AvatarPlace.framing(face: nil, body: nil, in: image, sticker: true), .filling(image, sticker: true))
    }

    func testAWidePoseShrinksUntilItsArmsFitTheCircle() {
        // A head with both arms straight out just under it, over a narrow body.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: 600)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { page in
            UIColor.black.setFill()
            page.fill(CGRect(x: 160, y: 0, width: 80, height: 600))
            page.fill(CGRect(x: 0, y: 120, width: 400, height: 40))
        }
        let outline = StickerOutline.points(of: image)
        XCTAssertEqual(outline.first?.x ?? 0, 0.4, accuracy: 0.02)
        let wide = AvatarPlace(x: 0, y: 1.2 * 1.5 / 2 - 0.62, width: 1.2)
        XCTAssertTrue(wide.popsOut(size))
        XCTAssertFalse(wide.popsOut(size, outline: outline))
        let fitted = wide.fittingSides(size, outline: outline)
        XCTAssertTrue(fitted.popsOut(size, outline: outline))
        XCTAssertGreaterThan(fitted.width, 0.95)
        XCTAssertEqual(fitted.y - fitted.width * 1.5 / 2, -0.62, accuracy: 0.001)
    }

    func testAPhotoCentersTheFace() {
        let image = CGSize(width: 1000, height: 1000)
        let place = AvatarPlace.framing(face: CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1), body: nil, in: image, sticker: false)
        XCTAssertEqual(place.width * 0.1, 0.36, accuracy: 0.001)
        XCTAssertEqual(place.x + (0.45 - 0.5) * place.width, 0, accuracy: 0.001)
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
        var page = PageDraft(store.placed, paper: .plain)
        for id in [first.id, second.id, first.id] {
            if page.places[id] == nil { page.places[id] = spot }
            page.select(id)
        }
        try store.arrange(page.places)
        XCTAssertEqual(ShootStore(folder: folder).placed.map(\.id), [second.id, first.id])

        try store.delete([first.id])
        XCTAssertEqual(store.placed.map(\.id), [second.id])
        try store.undoDeletion()
        XCTAssertEqual(store.placed.map(\.id), [second.id, first.id])
        page = PageDraft(store.placed, paper: .plain)
        page.select(first.id)
        page.removeSelected()
        XCTAssertEqual(store.placed.count, 2)
        try store.arrange(page.places)
        XCTAssertEqual(store.placed.map(\.id), [second.id])
        XCTAssertEqual(store.shots.count, 2)
    }

    func testTheCardShowsTheWholeStickerInItsPhoto() {
        let slot = CGSize(width: 150, height: 200), source = CGSize(width: 900, height: 1200)
        for frame in [CGRect(x: 256, y: 425, width: 411, height: 791), CGRect(x: 20, y: 30, width: 90, height: 260), CGRect(x: 0, y: 0, width: 900, height: 1200)] {
            let (photo, sticker) = StickerCard.spots(Sticker(image: UIImage(), frame: frame, source: source), in: slot)
            XCTAssertTrue(photo.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: .zero, size: slot)), "no gaps")
            XCTAssertTrue(CGRect(origin: .zero, size: slot).insetBy(dx: -4, dy: -4).contains(sticker), "only the white edge may pass the photo: \(sticker)")
        }
    }

    func testArrangingMovesOnlyTheStickerThatWasTouched() {
        let low = UUID(), high = UUID()
        var page = PageDraft([], paper: .plain)
        page.places = [low: StickerPlacement(x: 100, y: 200, width: 100, height: 300, angle: 90, order: 1),
                       high: StickerPlacement(x: 200, y: 200, width: 100, height: 100, angle: 0, order: 2)]
        func hit(_ x: CGFloat, _ y: CGFloat) -> UUID? {
            StickerPlacement.hit(CGPoint(x: x, y: y), among: page.places.map { ($0.key, $0.value) })
        }
        XCTAssertEqual(hit(200, 200), high)
        XCTAssertEqual(hit(-20, 200), low, "turned on its side")
        XCTAssertNil(hit(100, 320))

        let before = page.places[high]
        page.select(low)
        page.adjust(CGSize(width: 40, height: 10), 100, 5)
        XCTAssertEqual(page.places[high], before)
        XCTAssertEqual(page.places[low]?.center, CGPoint(x: 140, y: 210))
        XCTAssertEqual(page.places[low]?.height ?? 0, StickerPlacement.sides.upperBound, accuracy: 0.01)
        XCTAssertEqual(hit(200, 200), low, "touched last, so on top")
    }

    func testTheTrashCatchesOnlyAFingerThatReachesIt() {
        var bin = StickerBin(center: CGPoint(x: 195, y: 700))
        for (y, holding) in [(600.0, false), (628, false), (650, true), (628, true), (600, false), (628, false)] {
            bin.follow(CGPoint(x: 195, y: y))
            XCTAssertEqual(bin.isHolding, holding, "at \(y)")
        }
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

    func testThePaperIsRememberedAndOldProfilesArePlain() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"displayName":"Sam"}"#.utf8).write(to: folder.appendingPathComponent("profile.json"))
        let store = UserProfileStore(folder: folder)
        XCTAssertEqual(store.paper, .plain)
        try store.use(.kraft)
        store.updateDisplayName("Lee")
        let reopened = UserProfileStore(folder: folder)
        XCTAssertEqual(reopened.paper, .kraft)
        XCTAssertEqual(reopened.profile.displayName, "Lee")
        try reopened.clearProfile()
        XCTAssertEqual(reopened.paper, .plain)
    }

    func testNewStickersFindOpenSpotsAndStayOnThePage() {
        var placed: [StickerPlacement] = []
        for _ in 0..<7 { placed.append(.open(for: CGSize(width: 300, height: 600), among: placed)) }
        XCTAssertEqual(placed.prefix(2).map(\.x), [108.5, 281.5])
        XCTAssertEqual(placed.map(\.height), [340, 340, 340, 290, 290, 290, 240], "big until the page fills up")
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
