import Foundation
import UIKit

struct CompletedShot: Codable, Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    let photoFilename: String
    let referenceFilename: String
    /// Pose or outline match at capture time. Nil for shots saved before scores were stored.
    var matchScore: Int?
    /// Which reference was recreated, so distinct poses can be counted.
    var referenceID: UUID?
    var isBest: Bool?
    /// Where its sticker is on the profile. Nil until it is peeled and stuck there.
    var placement: StickerPlacement?
    /// The two people it copies, from left to right. Nil when it is one person.
    var pair: [Body3D]?
    /// Which of the two the sticker is of, or both.
    var peeled: Int?
    /// The board it was shot from.
    var board: UUID?
    var isDuo: Bool { pair != nil }
    var poseID: UUID { referenceID ?? id }
}

struct ShotPose: Identifiable {
    let id: UUID
    let takes: [CompletedShot]
    var closest: CompletedShot? {
        takes.filter { $0.matchScore != nil }.max { ($0.matchScore ?? 0) < ($1.matchScore ?? 0) }
    }
    /// The cover. It may only be the app's guess, so anything called best has to check `isBest`.
    var best: CompletedShot { takes.first { $0.isBest == true } ?? closest ?? takes[0] }

    enum Badge { case best, closest }

    func badge(for shot: CompletedShot) -> Badge? {
        if shot.isBest == true { return .best }
        return takes.count > 1 && !takes.contains { $0.isBest == true } && closest?.id == shot.id ? .closest : nil
    }
}

struct ShotOuting: Identifiable {
    let shots: [CompletedShot]
    let poses: [ShotPose]
    var id: UUID { shots[0].id }
    var date: Date { shots[0].createdAt }

    init(shots: [CompletedShot]) {
        self.shots = shots
        let groups = Dictionary(grouping: shots, by: \.poseID)
        poses = shots.compactMap { shot in
            guard let takes = groups[shot.poseID], takes.first?.id == shot.id else { return nil }
            return ShotPose(id: shot.poseID, takes: takes)
        }
    }

    static func group(_ shots: [CompletedShot]) -> [ShotOuting] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: shots) { calendar.startOfDay(for: $0.createdAt) }
        return groups.values.map { takes in
            ShotOuting(shots: takes.sorted { $0.createdAt < $1.createdAt })
        }
        .sorted { $0.date > $1.date }
    }
}

@MainActor
final class ShootStore: ObservableObject {
    @Published private(set) var shots: [CompletedShot] = []

    private static let workingSize: CGFloat = 1800
    private var folder: URL
    private var indexURL: URL { folder.appendingPathComponent("shots.json") }

    init(folder: URL) {
        self.folder = folder
        open(folder)
    }

    /// Shows the shots kept in another folder. Finish any deletion first, because it can't be undone from here.
    func open(_ folder: URL) {
        self.folder = folder
        deletion = []
        scoringAttempted = []
        thumbnails.removeAllObjects()
        let decoded = StorePersistence.decodeOrBackup([CompletedShot].self, from: indexURL)
        shots = decoded ?? []
        if decoded != nil { finishDeletion() }
        LockedFiles.protect(folder)
    }

    #if DEBUG
    func seedDemo() {
        guard shots.isEmpty else { return }
        let samples = Array(ReferenceCatalog.feedItems.lazy.filter { $0.preview != nil }.prefix(11))
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        for (day, indices) in [[0, 0, 1, 1, 1], [2, 2, 3], [4, 4, 4, 4, 4, 4], [5, 6, 7], [8, 9, 10]].enumerated() {
            let previousDay = calendar.date(byAdding: .day, value: -max(1, day - 1), to: today) ?? today
            let start = day == 0 ? Date().addingTimeInterval(-Double(indices.count * 20))
                : previousDay.addingTimeInterval(day == 2 ? 36000 : 54000)
            for (offset, index) in indices.enumerated() where samples.indices.contains(index) {
                let item = samples[index]
                guard let image = item.image ?? item.preview else { continue }
                let variation = indices.prefix(offset).filter { $0 == index }.count
                _ = try? add(photo: demoTake(image, variation: variation), reference: image, matchScore: 90 - variation,
                             referenceID: item.id, createdAt: start.addingTimeInterval(Double(offset * 20)))
            }
        }
    }

    /// `-PoserAddDuoShot dupe-…` saves that library photo as a duo shot next to the real ones, to try peeling without a shoot.
    func addDemoDuo(_ name: String) {
        guard let item = ReferenceCatalog.everything.first(where: { $0.assetName == name }),
              let image = item.image ?? item.preview, let pair = item.pair else { return }
        _ = try? add(photo: image, reference: image, referenceID: item.id, pair: pair)
    }

    private func demoTake(_ reference: UIImage, variation: Int) -> UIImage {
        guard variation > 0 else { return reference }
        let factor = 1 + CGFloat(variation) * 0.045
        let canvas = reference.size
        let width = canvas.width * factor
        let height = canvas.height * factor
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            let horizontalCrop = (width - canvas.width) * (variation.isMultiple(of: 2) ? 0.35 : 0.65)
            reference.draw(in: CGRect(x: -horizontalCrop, y: (canvas.height - height) * 0.55,
                                      width: width, height: height))
        }
    }
    #endif

    /// What was shot of a pose from this board. Older takes of the same pose don't count.
    func takes(of pose: UUID, on board: UUID) -> ShotPose? {
        let everyone = BoardShoot.everyone(in: pose)
        let takes = shots.filter { $0.board == board && everyone.contains($0.poseID) }
        return takes.isEmpty ? nil : ShotPose(id: pose, takes: takes)
    }

    var outings: [ShotOuting] { ShotOuting.group(shots) }

    func pickBest(_ shot: CompletedShot, selected: Bool = true) throws {
        guard let outing = outings.first(where: { $0.shots.contains { $0.id == shot.id } }) else { return }
        let ids = Set(outing.shots.filter { $0.poseID == shot.poseID }.map(\.id))
        var updated = shots
        for i in updated.indices where ids.contains(updated[i].id) {
            updated[i].isBest = selected && updated[i].id == shot.id
        }
        try persist(updated)
    }

    /// Stickers on the profile, in the order they were stuck down.
    var placed: [CompletedShot] {
        shots.filter { $0.placement != nil }.sorted { ($0.placement?.order ?? 0) < ($1.placement?.order ?? 0) }
    }

    /// Saves the whole page at once. Anything not on it goes back to being just a photo.
    func arrange(_ page: [UUID: StickerPlacement]) throws {
        var updated = shots
        for i in updated.indices { updated[i].placement = page[updated[i].id] }
        try persist(updated)
    }

    private func persist(_ updated: [CompletedShot]) throws {
        try JSONEncoder().encode(updated).write(to: indexURL, options: .lockedWithPhone)
        shots = updated
    }

    @discardableResult
    func add(photo: UIImage, reference: UIImage, matchScore: Int? = nil,
             referenceID: UUID? = nil, createdAt: Date = Date(), pair: [Body3D]? = nil, board: UUID? = nil) throws -> CompletedShot {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let id = UUID()
        let photoFilename = "\(id.uuidString)-photo.jpg"
        let referenceFilename = "\(id.uuidString)-reference.jpg"
        let photoURL = folder.appendingPathComponent(photoFilename)
        let referenceURL = folder.appendingPathComponent(referenceFilename)
        do {
            try jpeg(photo).write(to: photoURL, options: .lockedWithPhone)
            try jpeg(reference).write(to: referenceURL, options: .lockedWithPhone)
            let shot = CompletedShot(id: id, createdAt: createdAt, photoFilename: photoFilename,
                                     referenceFilename: referenceFilename, matchScore: matchScore,
                                     referenceID: referenceID, pair: pair, board: board)
            let updated = ([shot] + shots).sorted { $0.createdAt > $1.createdAt }
            try persist(updated)
            keepOriginal(photo, for: shot)
            return shot
        } catch {
            try? FileManager.default.removeItem(at: photoURL)
            try? FileManager.default.removeItem(at: referenceURL)
            throw error
        }
    }

    private func originalURL(for shot: CompletedShot) -> URL { folder.appendingPathComponent("\(shot.id.uuidString)-original.jpg") }

    /// The app works with the smaller copy. This one is only for sharing and saving, and is written off the main thread.
    @discardableResult
    func keepOriginal(_ photo: UIImage, for shot: CompletedShot) -> Task<Void, Never>? {
        guard max(photo.size.width, photo.size.height) * photo.scale > Self.workingSize else { return nil }
        let url = originalURL(for: shot), home = folder
        return Task {
            await Task.detached(priority: .userInitiated) {
                try? photo.jpegData(compressionQuality: 0.92)?.write(to: url, options: .lockedWithPhone)
            }.value
            if folder == home, !shots.contains(where: { $0.id == shot.id }), !deletion.contains(where: { $0.element.id == shot.id }) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// The best copy there is. Shots taken before originals were kept only have the smaller one.
    func exportURL(for shot: CompletedShot) -> URL {
        let original = originalURL(for: shot)
        return FileManager.default.fileExists(atPath: original.path) ? original : photoURL(for: shot)
    }

    func remove(_ shot: CompletedShot) throws {
        try delete([shot.id])
        finishDeletion()
    }

    private var pendingURL: URL { folder.appendingPathComponent("deleted.json") }
    private var deletion: [(offset: Int, element: CompletedShot)] = []

    func delete(_ ids: Set<UUID>) throws {
        let removed = shots.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty else { return }
        let previous = StorePersistence.decodeOrBackup([CompletedShot].self, from: pendingURL) ?? []
        try JSONEncoder().encode(previous + removed.map(\.element)).write(to: pendingURL, options: .lockedWithPhone)
        try persist(shots.filter { !ids.contains($0.id) })
        deletion = removed
    }

    func undoDeletion() throws {
        guard !deletion.isEmpty else { return }
        var restored = shots
        for (index, shot) in deletion { restored.insert(shot, at: min(index, restored.count)) }
        let restoredPicks = Set(deletion.compactMap { $0.element.isBest == true ? $0.element.id : nil })
        if !restoredPicks.isEmpty {
            let competing = Set(ShotOuting.group(restored).flatMap(\.poses).flatMap { pose in
                guard pose.takes.contains(where: { restoredPicks.contains($0.id) }) else { return [UUID]() }
                return pose.takes.filter { $0.isBest == true && !restoredPicks.contains($0.id) }.map(\.id)
            })
            for index in restored.indices where competing.contains(restored[index].id) {
                restored[index].isBest = false
            }
        }
        try persist(restored.sorted { $0.createdAt > $1.createdAt })
        finishDeletion()
    }

    func finishDeletion() {
        deletion = []
        guard let removed = StorePersistence.decodeOrBackup([CompletedShot].self, from: pendingURL) else { return }
        let retained = Set(shots.map(\.id))
        for shot in removed where !retained.contains(shot.id) {
            for filename in [shot.photoFilename, shot.referenceFilename] where filename == "\(shot.id.uuidString)-photo.jpg" || filename == "\(shot.id.uuidString)-reference.jpg" {
                thumbnails.removeObject(forKey: filename as NSString)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(filename))
            }
            try? FileManager.default.removeItem(at: originalURL(for: shot))
        }
        try? FileManager.default.removeItem(at: pendingURL)
    }

    func clearShots() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
        shots = []
        deletion = []
        scoringAttempted = []
        thumbnails.removeAllObjects()
    }

    func storageSize() -> Int64 {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files ?? []).reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private var scoringAttempted: Set<UUID> = []

    /// Scores shots saved without a match %: older shots, and ones saved before scoring finished.
    /// Each shot is tried once per launch so photos with no visible pose aren't re-analyzed forever.
    func scoreMissingMatches() async {
        for shot in shots where shot.matchScore == nil && !scoringAttempted.contains(shot.id) {
            scoringAttempted.insert(shot.id)
            guard let photo = photo(for: shot), let reference = ReferenceCatalog.asset(id: shot.poseID)?.alone ?? reference(for: shot),
                  let score = if let pair = shot.pair { await Self.matchScore(pair: pair, in: reference, shot: photo) }
                    else { await Self.matchScore(reference: reference, shot: photo) } else { continue }
            try? update(shot.id) { $0.matchScore = score }
        }
    }

    static func matchScore(reference: UIImage, shot: UIImage) async -> Int? {
        guard let target = try? await AnalysisService.analyze(reference),
              let live = try? await AnalysisService.analyze(shot) else { return nil }
        if let wanted = target.shotSpec.body, let body = live.shotSpec.body,
           let match = PoseMatcher.compare(references: [BodyShape(wanted, aspect: target.shotSpec.imageAspect)],
                                           live: BodyShape(body, aspect: live.shotSpec.imageAspect)) {
            return match.score
        }
        return PoseMatcher.compare(reference: target.poseSkeleton, live: live.poseSkeleton)?.score
    }

    /// As good as the one who is further off, because the photo needs both.
    static func matchScore(pair: [Body3D], in reference: UIImage, shot: UIImage) async -> Int? {
        guard let found = try? await ImportInspection.inspect(shot, includeStickers: false),
              let live = found.pair(of: Set(found.people.sorted { $0.size > $1.size }.prefix(2).map(\.id))) else { return nil }
        let scores = zip(pair, live).compactMap { wanted, body in
            PoseMatcher.compare(references: [BodyShape(wanted, aspect: reference.size.width / reference.size.height)],
                                live: BodyShape(body, aspect: found.photo.size.width / found.photo.size.height))?.score
        }
        return scores.count == 2 ? scores.min() : nil
    }

    func peel(_ person: Int?, of shot: CompletedShot) throws { try update(shot.id) { $0.peeled = person } }

    private func update(_ shotID: UUID, _ change: (inout CompletedShot) -> Void) throws {
        guard let index = shots.firstIndex(where: { $0.id == shotID }) else { return }
        var updated = shots
        change(&updated[index])
        try persist(updated)
    }

    var bestMatch: Int? { shots.compactMap(\.matchScore).max() }

    private let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    /// Grid-sized images, decoded once and cached; full-size files are only read for detail and sharing.
    func photoThumbnail(for shot: CompletedShot) -> UIImage? { thumbnail(shot.photoFilename) }
    func referenceThumbnail(for shot: CompletedShot) -> UIImage? { thumbnail(shot.referenceFilename) }

    private func thumbnail(_ filename: String) -> UIImage? {
        if let cached = thumbnails.object(forKey: filename as NSString) { return cached }
        guard let full = UIImage(contentsOfFile: folder.appendingPathComponent(filename).path) else { return nil }
        let longest = max(full.size.width, full.size.height, 1)
        let scale = min(1, 480 / longest)
        let image = full.preparingThumbnail(of: CGSize(width: full.size.width * scale,
                                                       height: full.size.height * scale)) ?? full
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        thumbnails.setObject(image, forKey: filename as NSString, cost: cost)
        return image
    }

    func photoURL(for shot: CompletedShot) -> URL { folder.appendingPathComponent(shot.photoFilename) }

    /// The same photo, but for its sticker. `StickerRenderer` reads who it is of from the end.
    func stickerURL(for shot: CompletedShot) -> URL {
        let url = photoURL(for: shot)
        return shot.peeled.flatMap { StickerRenderer.side($0, of: url) } ?? url
    }

    func photo(for shot: CompletedShot) -> UIImage? {
        UIImage(contentsOfFile: photoURL(for: shot).path)
    }

    func reference(for shot: CompletedShot) -> UIImage? {
        UIImage(contentsOfFile: folder.appendingPathComponent(shot.referenceFilename).path)
    }

    private func jpeg(_ image: UIImage) throws -> Data {
        guard let data = image.resizedJPEGData(maxDimension: Self.workingSize, quality: 0.84) else {
            throw InspirationStoreError.imageEncodingFailed
        }
        return data
    }
}

/// Everything the Profile page derives from a person's shots: streaks, match trend, milestones.
struct ProfileInsights: Equatable {
    struct Milestone: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let progress: Int
        let goal: Int
        var isEarned: Bool { progress >= goal }
    }

    let shotCount: Int
    let bestMatch: Int?
    let posesTried: Int
    let currentStreak: Int
    let longestStreak: Int
    /// Scored shots, oldest first, at most the last 12.
    let recentScores: [Int]
    let milestones: [Milestone]

    init(shots: [CompletedShot], savedPoses: Int, now: Date = Date(), calendar: Calendar = .current) {
        shotCount = shots.count
        let scores = shots.compactMap(\.matchScore)
        bestMatch = scores.max()
        posesTried = Set(shots.compactMap(\.referenceID)).count + shots.filter { $0.referenceID == nil }.count

        let days = Set(shots.map { calendar.startOfDay(for: $0.createdAt) })
        let today = calendar.startOfDay(for: now)
        var cursor = days.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        var current = 0
        while days.contains(cursor) {
            current += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor)!
        }
        currentStreak = current

        var longest = 0, run = 0
        var previous: Date?
        for day in days.sorted() {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                run += 1
            } else {
                run = 1
            }
            longest = max(longest, run)
            previous = day
        }
        longestStreak = longest

        recentScores = Array(shots.sorted { $0.createdAt < $1.createdAt }.compactMap(\.matchScore).suffix(12))

        let dialedIn = scores.filter { $0 >= 85 }.count
        milestones = [
            Milestone(id: "first", title: "First shot", detail: "Finish a shot", symbol: "camera.fill",
                      progress: min(shots.count, 1), goal: 1),
            Milestone(id: "streak", title: "On a roll", detail: "Shoot 3 days in a row", symbol: "flame.fill",
                      progress: min(longest, 3), goal: 3),
            Milestone(id: "explorer", title: "Explorer", detail: "Try 5 different poses", symbol: "map.fill",
                      progress: min(posesTried, 5), goal: 5),
            Milestone(id: "sharp", title: "Sharp eye", detail: "Hit a 90% match", symbol: "scope",
                      progress: (scores.max() ?? 0) >= 90 ? 1 : 0, goal: 1),
            Milestone(id: "dialed", title: "Dialed in", detail: "Three shots at 85%+", symbol: "target",
                      progress: min(dialedIn, 3), goal: 3),
            Milestone(id: "curator", title: "Curator", detail: "Save 10 poses", symbol: "square.stack.fill",
                      progress: min(savedPoses, 10), goal: 10),
        ]
    }

    var averageScore: Int? {
        recentScores.isEmpty ? nil : Int((Double(recentScores.reduce(0, +)) / Double(recentScores.count)).rounded())
    }

    /// Compares the last three scored shots with the three before them.
    var trendDelta: Int? {
        guard recentScores.count >= 4 else { return nil }
        let latest = recentScores.suffix(3)
        let earlier = recentScores.dropLast(3).suffix(3)
        let mean: (ArraySlice<Int>) -> Double = { Double($0.reduce(0, +)) / Double($0.count) }
        return Int((mean(latest) - mean(earlier)).rounded())
    }

    var trendHeadline: String {
        if let delta = trendDelta {
            if delta > 0 { return "Up \(delta) points lately" }
            if delta < 0 { return "Down \(-delta) points lately" }
            return "Holding steady"
        }
        return averageScore.map { "Average \($0)%" } ?? ""
    }

    var earnedCount: Int { milestones.filter(\.isEarned).count }
}
