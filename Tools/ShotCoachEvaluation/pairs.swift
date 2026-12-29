import UIKit

/// Another take of the same shot: closer, off center, darker, tilted 2 degrees, at half the resolution.
func retake(_ image: UIImage) -> UIImage? {
    let size = CGSize(width: (image.size.width / 2).rounded(), height: (image.size.height / 2).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    let taken = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
        let context = renderer.cgContext
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: 2 * .pi / 180)
        context.scaleBy(x: 1.07, y: 1.07)
        image.draw(in: CGRect(x: -size.width * 0.515, y: -size.height * 0.49, width: size.width, height: size.height))
        context.setFillColor(UIColor(white: 0, alpha: 0.25).cgColor)
        context.fill(CGRect(x: -size.width, y: -size.height, width: size.width * 2, height: size.height * 2))
    }
    return taken.jpegData(compressionQuality: 0.6).flatMap(UIImage.init(data:))
}

/// Compares the pose matcher with the exact library bodies: each photo against a retake of itself, and against the
/// four photos with the closest poses. "flat" is the matcher that only uses Vision's joints.
func comparePairs(_ photos: [URL], bodies: [String: [Double]]) async {
    struct Look {
        let shape: BodyShape?, pose: PoseSkeleton?, doubt: [PoseJoint: Double]
        init(_ reading: LiveReading) {
            shape = reading.body.map { BodyShape($0, aspect: reading.frameAspect ?? 0.75, hands: reading.hands ?? [:]) }
            pose = reading.pose
            doubt = Dictionary(uniqueKeysWithValues: Body3D.joints.filter { reading.joints[$0] == nil }.map { ($0, CoachTolerances().unseenDegrees) })
        }
    }
    struct Photo { let exact: BodyShape, first: Look, again: Look }
    func look(_ url: URL) -> Photo? {
        guard let image = load(url), let body = bodies[url.deletingPathExtension().lastPathComponent].flatMap(Body3D.init(values:)),
              let first = liveReading(image), let other = retake(image),
              let again = liveReading(other, target: first.subjectBox ?? LiveSubjectSelector.anywhere) else { return nil }
        let aspect = image.size.width / image.size.height
        // Vision may have followed someone else in the photo.
        if let live = first.body, live.miss(body.points, aspect: aspect) >= 0.3 { return nil }
        return Photo(exact: BodyShape(body, aspect: aspect, hands: first.hands ?? [:]), first: Look(first), again: Look(again))
    }
    var found: [Photo] = []
    await withTaskGroup(of: Photo?.self) { group in
        for (index, url) in photos.enumerated() {
            if index >= 6, let photo = await group.next() ?? nil { found.append(photo) }
            group.addTask { autoreleasepool { look(url) } }
        }
        for await photo in group { if let photo { found.append(photo) } }
    }

    func share(_ values: [Bool]) -> String {
        values.isEmpty ? "none" : "\(Int((100 * Double(values.filter { $0 }.count) / Double(values.count)).rounded()))% of \(values.count)"
    }
    let pairs = found.indices.flatMap { index in
        found.indices.filter { $0 != index }
            .compactMap { other in PoseMatcher.compare(references: [found[index].exact], live: found[other].exact).map { (index, other, $0) } }
            .sorted { $0.2.score > $1.2.score }.prefix(4)
    }
    let matchers: [(String, (Photo, Look) -> PoseMatch?)] = [
        ("flat", { PoseMatcher.compare(reference: $0.first.pose, live: $1.pose) }),
        ("3D", { photo, live in
            live.shape.flatMap { PoseMatcher.compare(references: [photo.exact, photo.first.shape].compactMap { $0 }, live: $0, doubt: live.doubt) }
        })
    ]
    /// Whether the coach would ask for a change. Flat poses only have a score.
    func hasTip(_ match: PoseMatch, isFlat: Bool) -> Bool {
        let limits = CoachTolerances()
        if isFlat { return match.score < limits.poseScore }
        return abs(match.turnDegrees) > limits.yawDegrees || abs(match.riseDegrees) > limits.riseDegrees
            || match.fixes.contains { $0.handGap > 1 || $0.degrees > ($0.joint == nil ? limits.leanDegrees : limits.limbDegrees) }
    }
    print("\(found.count) photos, \(pairs.count) pairs")
    for (name, compare) in matchers {
        let same = found.map { compare($0, $0.again) }
        let given = pairs.compactMap { index, other, exact in compare(found[index], found[other].first).map { (exact: exact, tip: $0) } }
        // The worst limb of each tip, and whether the exact body says that doing what it asks for helps.
        let named = given.compactMap { pair -> Bool? in
            guard let fix = pair.tip.fixes.filter({ $0.joint != nil }).max(by: { $0.degrees < $1.degrees }), fix.degrees > CoachTolerances().limbDegrees,
                  let gain = pair.exact.fixes.first(where: { $0.joint == fix.joint })?.gains[fix.best] else { return nil }
            return gain > 0
        }
        print("""
        \(name)
            read: \(share(same.map { $0 != nil }))
            pose tip on a retake: \(share(same.compactMap { $0 }.map { hasTip($0, isFlat: name == "flat") }))
            pose tip on another photo of the same pose: \(share(given.filter { $0.exact.score >= 85 }.map { hasTip($0.tip, isFlat: name == "flat") }))
            clearly different pose called fine: \(share(given.filter { $0.exact.score < 60 }.map { !hasTip($0.tip, isFlat: name == "flat") }))
            following a limb tip helps: \(share(named))
        """)
    }
}
