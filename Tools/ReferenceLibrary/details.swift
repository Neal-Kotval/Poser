import UIKit

/// Reads what the body can't show in each library photo, such as a smile or a hand in a pocket, into details.json.
/// Photos already in the file are skipped, so it can be stopped and run again.
let library = URL(fileURLWithPath: CommandLine.arguments[1]), output = library.appending(path: "details.json")
let bodies = try JSONDecoder().decode([String: [Double]].self, from: Data(contentsOf: library.appending(path: "bodies.json")))
let people = try JSONDecoder().decode([String: [BundledPerson]].self, from: Data(contentsOf: library.appending(path: "people.json")))
struct BundledPerson: Decodable { let name: String; let body: [Double] }

var details = (try? JSONDecoder().decode([String: PhotoDetails].self, from: Data(contentsOf: output))) ?? [:]
let encoder = JSONEncoder()
encoder.outputFormatting = .sortedKeys
let shared = Dictionary(uniqueKeysWithValues: people.values.joined().map { ($0.name, $0.body) })
let names = Set(bodies.keys).union(shared.keys).subtracting(details.keys).sorted()
for (index, name) in names.enumerated() {
    // Everyone else is blanked out in photos of several people.
    let folder = shared[name] == nil ? "images" : "alone"
    if let image = UIImage(contentsOfFile: library.appending(path: "\(folder)/\(name).jpg").path) { 
        details[name] = await PhotoDetails.read(image, body: (shared[name] ?? bodies[name]).flatMap(Body3D.init(values:)))
    }
    if index % 25 == 0 || index == names.count - 1 {
        try encoder.encode(details).write(to: output)
        print("\(index + 1) of \(names.count), \(details.count) read")
    }
}
