import UIKit
import Vision

/// How well the app reads two people who touch, on photos it has never seen. People marked where every arm is by hand.
/// Every photo goes through the app's own import and camera reading.
@main
struct DuoEvaluation {
    struct Photo: Decodable {
        let photo: String
        /// x and y in the photo, and 1 when something covers it, 2 when it can be seen or 3 when we marked it because COCO missed it.
        let people: [[String: [Double]]]
    }

    struct Arm {
        let touches: Bool
        let isDrawn: Bool
        let meters: CGFloat
        /// Whether the hand is drawn in front, for a hand that can be seen on the other person.
        let isInFront: Bool?
        /// Off by more than a hand's length.
        var isWrong: Bool { !isDrawn || meters > 0.2 || isInFront == false }
    }

    static func main() async throws {
        let photos = try JSONDecoder().decode([Photo].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let folder = URL(fileURLWithPath: CommandLine.arguments[2])
        // Spots where the two overlap, as x, y, and 0 when the one on the left is in front there or 1 for the right.
        let depth = try JSONDecoder().decode([String: [[Double]]].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("depth.json")))
        try checkLibrary(URL(fileURLWithPath: CommandLine.arguments[3]), depth)
        var inFront = 0, spots = 0
        var arms: [Arm] = [], unread: [String] = [], wrong: [String] = [], checked = 0
        for item in photos {
            let name = String(item.photo.split(separator: "/")[1])
            guard let image = UIImage(contentsOfFile: folder.appendingPathComponent("photos/\(name).jpg").path) else { throw CocoaError(.fileNoSuchFile) }
            let found = try await ImportInspection.inspect(image, includeStickers: true)
            guard let pair = found.pair(of: found.suggested),
                  let together = await found.together(Array(found.suggested)),
                  let read = await PoseReadings.read(PoseChoice(id: UUID(), image: together.photo, pair: pair)).value,
                  let left = read.shotSpec.body, let right = read.partner?.body else { unread.append(name); print("\(name)  not read as two people"); continue }
            let bodies = [left, right], aspect = image.size.width / image.size.height
            let labels = matched(item.people, to: bodies, aspect: aspect)
            let results = zip(bodies.indices, labels).flatMap { check(bodies, $0, labels: $1, other: labels[1 - $0], aspect: aspect) }
            arms += results.map(\.arm)
            inFront += rightlyInFront(bodies, depth[name] ?? [], aspect: aspect)
            spots += depth[name]?.count ?? 0
            checked += 1
            let bad = results.filter(\.arm.isWrong)
            if !bad.isEmpty { wrong.append(name) }
            print("\(name)  \(results.count - bad.count) of \(results.count) arms right" + bad.map { "  \($0.name) \(reason($0.arm))" }.joined())
            try draw(image, bodies, labels, isWrong: !bad.isEmpty).write(to: folder.appendingPathComponent("drawings/\(name).jpg"))
        }
        func share(_ part: [Arm], _ matches: (Arm) -> Bool) -> String { "\(part.count(where: matches)) of \(part.count)" }
        print("\nread as two people: \(checked) of \(photos.count)")
        print("photos with an arm wrong: \(wrong.count) of \(checked)")
        print("right person in front where they overlap: \(inFront) of \(spots) spots")
        for (title, part) in [("arms touching the other person", arms.filter(\.touches)), ("other arms", arms.filter { !$0.touches })] {
            let drawn = part.filter(\.isDrawn).map(\.meters).sorted()
            print("\(title): \(share(part) { $0.isWrong }) wrong (\(share(part) { !$0.isDrawn }) missing, \(share(part) { $0.isDrawn && $0.meters > 0.2 }) over 20 cm off, "
                  + "\(share(part.filter { $0.isInFront != nil }) { $0.isInFront == false }) behind instead of in front), median \(drawn.isEmpty ? 0 : Int(drawn[drawn.count / 2] * 100)) cm off")
        }
    }

    private static func rightlyInFront(_ bodies: [Body3D], _ spots: [[Double]], aspect: CGFloat) -> Int {
        let scene = PoseBody.scene(bodies.map { $0.moved { CGPoint(x: $0.x * 1000 * aspect, y: $0.y * 1000) } })
        return spots.count { spot in
            let place = CGPoint(x: spot[0] * 1000 * aspect, y: spot[1] * 1000)
            return (scene[0].front(at: place) ?? -.infinity) < (scene[1].front(at: place) ?? -.infinity) ? spot[2] == 1 : spot[2] == 0
        }
    }

    /// Who is in front in the library's own duo photos.
    private static func checkLibrary(_ library: URL, _ depth: [String: [[Double]]]) throws {
        struct Person: Decodable { let name: String, body: [Double] }
        let people = try JSONDecoder().decode([String: [Person]].self, from: Data(contentsOf: library.appendingPathComponent("people.json")))
        var right = 0, all = 0
        for (name, spots) in depth {
            guard let pair = people[name]?.sorted(by: { $0.body[36] < $1.body[36] }), let photo = UIImage(contentsOfFile: library.appendingPathComponent("images/\(name).jpg").path)?.uprightCIImage else { continue }
            let bodies = pair.compactMap { Body3D(values: $0.body) }, alone = pair.compactMap { UIImage(contentsOfFile: library.appendingPathComponent("alone/\($0.name).jpg").path) }
            let aspect = photo.extent.width / photo.extent.height
            let hands = HandReader.hands(of: bodies, aspect: aspect, closely: true, using: VNImageRequestHandler(ciImage: photo))
            let found = rightlyInFront(Body3D.sideBySide(bodies, alone: alone, hands: hands), spots, aspect: aspect)
            if found < spots.count { print("\(name)  \(found) of \(spots.count) spots with the right person in front") }
            right += found
            all += spots.count
        }
        print("library, right person in front where they overlap: \(right) of \(all) spots\n")
    }

    private static func point(_ label: [Double]) -> CGPoint { CGPoint(x: label[0], y: label[1]) }

    /// The labels in the order of the bodies.
    private static func matched(_ people: [[String: [Double]]], to bodies: [Body3D], aspect: CGFloat) -> [[String: [Double]]] {
        func miss(_ order: [[String: [Double]]]) -> CGFloat {
            zip(bodies, order).reduce(0) { sum, next in
                sum + [PoseJoint.leftShoulder, .rightShoulder].reduce(0) { sum, joint in
                    guard let label = next.1[joint.rawValue], let place = next.0.points[joint] else { return sum }
                    return sum + hypot((place.x - label[0]) * aspect, place.y - label[1])
                }
            }
        }
        return miss(people) <= miss(people.reversed()) ? people : people.reversed()
    }

    /// Every arm whose hand can be seen in the photo.
    private static func check(_ bodies: [Body3D], _ side: Int, labels: [String: [Double]], other: [String: [Double]], aspect: CGFloat) -> [(name: String, arm: Arm)] {
        let scene = PoseBody.scene(bodies.map { $0.moved { CGPoint(x: $0.x * 1000 * aspect, y: $0.y * 1000) } })
        return [(PoseJoint.leftShoulder, PoseJoint.leftWrist), (.rightShoulder, .rightWrist)].compactMap { root, wrist in
            guard let label = labels[wrist.rawValue], label[2] >= 2 else { return nil }
            let place = bodies[side].points[wrist]!, spot = CGPoint(x: place.x * 1000 * aspect, y: place.y * 1000)
            let isDrawn = bodies[side].limbShown?[root] ?? 2 >= 1.5
            let meters = hypot((place.x - label[0]) * aspect, place.y - label[1]) / bodies[side].pointsPerMeter
            let touches = bodies[1 - side].distance(to: point(label), aspect: aspect) < 0.05
            var isInFront: Bool?
            if touches, isDrawn, meters <= 0.2, let own = scene[side].front(at: spot), let theirs = scene[1 - side].front(at: spot) { isInFront = own > theirs }
            return ("\(side == 0 ? "blue" : "pink") \(wrist.rawValue)", Arm(touches: touches, isDrawn: isDrawn, meters: meters, isInFront: isInFront))
        }
    }

    private static func reason(_ arm: Arm) -> String {
        !arm.isDrawn ? "missing" : arm.isInFront == false ? "behind" : "\(Int(arm.meters * 100)) cm off"
    }

    /// The photo with the labels, and the figures as the camera draws them.
    private static func draw(_ image: UIImage, _ bodies: [Body3D], _ labels: [[String: [Double]]], isWrong: Bool) -> Data {
        let size = CGSize(width: 480 * image.size.width / image.size.height, height: 480), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size.width * 2, height: size.height), format: format).jpegData(withCompressionQuality: 0.85) { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            for (color, person) in zip([UIColor.cyan, .magenta], labels) {
                for arm in [["leftShoulder", "leftElbow", "leftWrist"], ["rightShoulder", "rightElbow", "rightWrist"]] {
                    let path = UIBezierPath()
                    for spot in arm.compactMap({ person[$0] }).map(point) {
                        let place = CGPoint(x: spot.x * size.width, y: spot.y * size.height)
                        if path.isEmpty { path.move(to: place) } else { path.addLine(to: place) }
                    }
                    path.lineWidth = 3
                    color.setStroke()
                    path.stroke()
                }
            }
            image.draw(in: CGRect(origin: CGPoint(x: size.width, y: 0), size: size), blendMode: .normal, alpha: 0.4)
            let placed = bodies.map { $0.moved { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
            if let figure = PoseBodyRenderer.shared?.render(placed, pink: [1], in: size, scale: 1) {
                UIImage(cgImage: figure.image).draw(in: figure.frame.offsetBy(dx: size.width, dy: 0))
            }
            (isWrong ? UIColor.red : .green).setFill()
            context.fill(CGRect(x: size.width - 4, y: 0, width: 8, height: size.height))
        }
    }
}
