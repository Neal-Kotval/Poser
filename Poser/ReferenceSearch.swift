import CoreImage.CIFilterBuiltins
import Foundation
import NaturalLanguage
import UIKit
import Vision

/// Matches a scene scan against the bundled references and saved inspiration, on device.
enum ReferenceSearch {
    struct PoseCategory: Identifiable {
        let title: String
        let aliases: [String]
        let pins: [String]

        var id: String { title }

        var references: [ReferenceAsset] {
            let featured = pins.compactMap { ReferenceCatalog.byPin[$0] }
            let featuredIDs = Set(featured.map(\.id))
            let pose = title.lowercased()
            let others = ReferenceCatalog.items.filter {
                ($0.pose == pose || (title == "With a drink" && $0.holdsDrink)) && !featuredIDs.contains($0.id)
            }
            return featured + others
        }
    }

    static let poseCategories = [
        PoseCategory(title: "Sitting", aliases: ["seated", "sit"], pins: ["801f1360-4a22-4004-b4aa-8edebcf911c2", "50d5b10a-df5e-4fb6-bd88-88b615f962e8"]),
        PoseCategory(title: "Standing", aliases: ["stand"], pins: ["d88e406b-d596-44f3-99c0-dbcf7c8017fc"]),
        PoseCategory(title: "Leaning", aliases: ["lean"], pins: ["3961"]),
        PoseCategory(title: "Facing away", aliases: ["back to camera", "from behind", "looking away"],
                     pins: ["1991", "3666", "9425", "9226", "0794", "0f22be64-3685-48ae-bdbf-38acbe7447d4", "9ef32161-f6ae-4c85-bf6a-46aeecc58f93",
                           "b9edb1b4-bdee-4ce6-b74d-91bda8142d15", "3fd6e457-1a9d-48d5-a1fe-42ecb069f941", "92fc25e4-5177-474f-9911-3c5b023a6f94",
                           "157d8144-57e3-4d62-861a-7617b176e086", "a6217493-dda9-4a2e-a60f-7e70c5996a9f", "98cec46e-1340-44ac-b5c6-d260c80f37d3",
                           "4d1f0217-7bf8-40b0-b0dc-867fbe304c54", "e237e3ee-85bb-43fe-8b44-afb8340f9aef", "120468fe-80bb-4afd-9d15-e2ee9e4e9771",
                           "38ac5b03-c290-4b18-827b-54ef94cddc62", "071837c5-7f7f-415b-b19d-65df97e90f30", "305db066-7da9-4ee1-8647-822dffe09cb7", "80c6d6b4-a374-4a74-8961-002ff75d8890",
                           "c41ff877-9bff-4931-add1-db54d4521303", "c9993671-0df3-42cb-9327-3e9bd60cb27c", "d19e083e-9be4-4f55-a4be-22aaec821802"]),
        PoseCategory(title: "With a drink", aliases: ["holding a coffee", "coffee", "cup", "drinking"], pins: []),
        PoseCategory(title: "Arms up", aliases: ["raised arm", "arms raised", "hand up"],
                     pins: ["1091", "8548", "3889", "44a217ce-a352-4f8c-8e72-ae25ef68ca56", "4aa1befa-1509-4e14-97c3-b24587109975",
                           "51d8fcb0-8e0a-45ca-bf18-8016a2678d9d", "8c5956dd-9807-4aa5-82be-30b1be10f1e4", "fb7200d6-5fb8-422d-8861-56e40c37fd86",
                           "87ee36bb-4a42-4257-bac7-e7b5ec6d637c",
                           "54d6f9a8-3831-4d7d-9ade-c888ce667092", "d91fc9a3-a2f9-4094-9392-9cb6c292ee02", "d63d986c-5f27-45fb-b894-b9636e5c8c8e"])
    ]

    enum SearchMatch: Identifiable {
        case reference(ReferenceAsset)
        case imported(InspirationItem)
        case shared(SharedPose)

        var id: UUID {
            switch self {
            case .reference(let asset): asset.id
            case .imported(let item): item.id
            case .shared(let pose): pose.id
            }
        }
    }

    @MainActor private static var last: (terms: [Substring], poses: [ReferenceAsset]) = ([], [])
    @MainActor private static var lastAll: (key: String, matches: [SearchMatch]) = ("", [])

    /// Keeps the last answer, because the page asks again every time a card scrolls into view.
    @MainActor static func poses(matching query: String) -> [ReferenceAsset] {
        let terms = ReferenceCatalog.searchTerms(query)
        if terms != last.terms { last = (terms, find(terms, query: query)) }
        return last.poses
    }

    @MainActor static func search(_ query: String, imported: [InspirationItem], shared: [SharedPose],
                                  sharedLabels: [UUID: [String: Double]] = [:]) -> [SearchMatch] {
        let terms = ReferenceCatalog.searchTerms(query)
        guard !terms.isEmpty else { return [] }
        let key = [
            terms.joined(separator: " "),
            imported.map { "\($0.id.uuidString):\($0.sceneLabels?.count ?? -1)" }.joined(separator: ","),
            shared.map { "\($0.id.uuidString):\(sharedLabels[$0.id]?.count ?? -1)" }.joined(separator: ",")
        ].joined(separator: "|")
        if key == lastAll.key { return lastAll.matches }
        let matches = findAll(terms, query: query, imported: imported, shared: shared, sharedLabels: sharedLabels)
        lastAll = (key, matches)
        return matches
    }

    private static func directReferences(_ terms: [Substring], query: String) -> [ReferenceAsset] {
        let labeled = poseCategories.filter { category in
            ([category.title] + category.aliases).contains { name in
                let label = ReferenceCatalog.searchTerms(name)
                return terms.allSatisfy { term in label.contains { $0.hasPrefix(term) } }
            }
        }.flatMap(\.references)
        var seen = Set<UUID>()
        return (labeled + ReferenceCatalog.items(matching: nil, query: query)).filter { seen.insert($0.id).inserted }
    }

    private static func find(_ terms: [Substring], query: String) -> [ReferenceAsset] {
        guard !terms.isEmpty else { return [] }
        let direct = directReferences(terms, query: query)
        return direct.isEmpty ? semantic.search(terms) : direct
    }

    private static func findAll(_ terms: [Substring], query: String, imported: [InspirationItem],
                                shared: [SharedPose], sharedLabels: [UUID: [String: Double]]) -> [SearchMatch] {
        let directRefs = directReferences(terms, query: query)
        let directShared = shared.filter { matchesSharedDirectly($0, terms: terms) }
        let dynamicImported = imported.map { item in
            SemanticIndex.DynamicItem(match: .imported(item), labels: item.sceneLabels ?? [:], extra: [])
        }
        let dynamicShared = shared.map { pose in
            let title = SharedPlace.title(pose.place)
            let settings = Array(ReferenceCatalog.placeSettings[title] ?? [pose.place])
            return SemanticIndex.DynamicItem(match: .shared(pose), labels: sharedLabels[pose.id] ?? [:], extra: [title] + settings)
        }

        if !directRefs.isEmpty {
            let extraDynamic = semantic.searchDynamic(terms, items: dynamicImported + dynamicShared)
            var seen = Set<UUID>()
            let combined = directShared.map(SearchMatch.shared) + extraDynamic + directRefs.map(SearchMatch.reference)
            return combined.filter { seen.insert($0.id).inserted }
        }

        let ranked = semantic.searchAll(terms, dynamic: dynamicImported + dynamicShared)
        var seen = Set<UUID>()
        return (directShared.map(SearchMatch.shared) + ranked).filter { seen.insert($0.id).inserted }
    }

    private static func matchesSharedDirectly(_ pose: SharedPose, terms: [Substring]) -> Bool {
        let placeTitle = SharedPlace.title(pose.place)
        let placeWords = ReferenceCatalog.searchTerms(placeTitle)
            + (ReferenceCatalog.placeSettings[placeTitle] ?? []).flatMap(ReferenceCatalog.searchTerms)
        let userWords = pose.username.map(ReferenceCatalog.searchTerms) ?? []
        let allWords = placeWords + userWords
        return terms.allSatisfy { term in
            allWords.contains { $0 == term || (term.count > 2 && $0.hasPrefix(term)) }
                || (term.count > 2 && "steps".hasPrefix(term) && pose.place == "street")
        }
    }

    nonisolated static func classify(_ data: Data) -> [String: Double] {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(data: data).perform([request])
        return extractLabels(from: request)
    }

    nonisolated static func classify(_ image: UIImage) -> [String: Double] {
        guard let cgImage = image.cgImage else { return [:] }
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cgImage: cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation)).perform([request])
        return extractLabels(from: request)
    }

    nonisolated static func extractLabels(from request: VNClassifyImageRequest) -> [String: Double] {
        Dictionary(
            (request.results ?? [])
                .filter { $0.confidence >= 0.12 }
                .map { ($0.identifier, (Double($0.confidence) * 1000).rounded() / 1000) },
            uniquingKeysWith: max
        )
    }

    static func warmSearch() { _ = semantic }

    private static let rawSceneLabels: [String: [String: Double]] = {
        guard let url = Bundle.main.url(forResource: "scene-labels", withExtension: "json", subdirectory: "PinterestLibrary"),
              let data = try? Data(contentsOf: url),
              let labels = try? JSONDecoder().decode([String: [String: Double]].self, from: data) else { return [:] }
        return labels
    }()

    /// Labels for every bundled reference, made ahead of time by Tools/ReferenceLibrary/scene_labels.swift.
    static let referenceLabels: [String: SceneLabels] = rawSceneLabels.mapValues(SceneLabels.init)

    private static let semantic = SemanticIndex(items: ReferenceCatalog.items, labels: rawSceneLabels, categories: poseCategories)

    static func sceneMatches(for image: UIImage, inspiration: [SceneCandidate], limit: Int = 24) async -> [SceneMatch] {
        guard limit > 0 else { return [] }
        let ranking = Task.detached(priority: .userInitiated) {
            let matcher = SceneMatcher(scene: image)
            var matches: [SceneMatch] = []
            for reference in ReferenceCatalog.items {
                if Task.isCancelled { return [SceneMatch]() }
                let match = autoreleasepool {
                    reference.preview.map {
                        matcher.match(SceneCandidate(id: reference.id, image: $0),
                                      labels: referenceLabels[reference.assetName])
                    }
                }
                if let match { matches.append(match) }
            }
            for candidate in inspiration {
                if Task.isCancelled { return [] }
                matches.append(autoreleasepool { matcher.match(candidate) })
            }
            return Array(matches.sorted {
                $0.score == $1.score ? $0.id.uuidString < $1.id.uuidString : $0.score > $1.score
            }.prefix(limit))
        }
        return await withTaskCancellationHandler {
            await ranking.value
        } onCancel: {
            ranking.cancel()
        }
    }
}

private struct SemanticIndex {
    struct DynamicItem {
        let match: ReferenceSearch.SearchMatch
        let labels: [String: Double]
        let extra: [String]
    }

    private struct Entry {
        let asset: ReferenceAsset
        let tags: [(word: String, weight: Double)]
    }

    private struct PreparedTerm {
        let raw: String
        let lemma: String
        let vector: [Double]?
        let vocabScores: [String: Double]
    }

    private static let ignoredLabels: Set<String> = [
        "people", "adult", "teen", "child", "structure", "land", "conveyance", "portal",
        "material", "liquid", "water_body", "container", "luggage", "machine", "utensil",
        "wood_processed", "wood_natural", "optical_equipment", "consumer_electronics",
        "clothing", "footwear", "headgear", "textile", "furniture", "plant", "vegetation",
        "recreation", "sport", "art", "decoration", "outdoor", "daytime", "path", "document"
    ]
    private static let ignoredParts: Set<String> = ["other", "real", "single"]
    private static let stopWords: Set<String> = [
        "a", "an", "the", "in", "on", "at", "by", "with", "of", "for", "to", "from",
        "near", "next", "my", "me", "pose", "poses", "photo", "photos", "pic", "picture", "shot"
    ]

    private let entries: [Entry]
    private let vocab: [String]
    private let vectors: [String: [Double]]
    private let embedding: NLEmbedding?

    init(items: [ReferenceAsset], labels: [String: [String: Double]], categories: [ReferenceSearch.PoseCategory]) {
        let embedding = NLEmbedding.wordEmbedding(for: .english)
        let tagger = NLTagger(tagSchemes: [.lemma])
        var lemmas: [String: String] = [:]
        func lemmatize(_ word: String) -> String {
            if let cached = lemmas[word] { return cached }
            tagger.string = word
            let value = tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased() ?? word
            lemmas[word] = value
            return value
        }

        var categoryWords: [UUID: [String]] = [:]
        for category in categories {
            let words = ([category.title] + category.aliases)
                .flatMap { ReferenceCatalog.searchTerms($0).map(String.init) }
                .filter { !Self.stopWords.contains($0) }
            for asset in category.references {
                categoryWords[asset.id, default: []] += words
            }
        }

        var seenVocab = Set<String>()
        entries = items.map { asset in
            let extra = [asset.setting, asset.pose].compactMap { $0 } + (categoryWords[asset.id] ?? [])
            let tags = Self.buildTags(labels: labels[asset.assetName] ?? [:], extra: extra, lemmatize: lemmatize)
            for (word, _) in tags { seenVocab.insert(word) }
            return Entry(asset: asset, tags: tags)
        }

        vocab = Array(seenVocab)
        self.embedding = embedding
        var normalized: [String: [Double]] = [:]
        if let embedding {
            for word in seenVocab {
                if let vector = embedding.vector(for: word) {
                    normalized[word] = Self.normalize(vector)
                }
            }
        }
        vectors = normalized
    }

    func search(_ rawTerms: [Substring]) -> [ReferenceAsset] {
        let prepared = prepare(rawTerms).filter { !$0.vocabScores.isEmpty }
        guard !prepared.isEmpty else { return [] }
        var hits: [(index: Int, asset: ReferenceAsset, matched: Int, score: Double)] = []
        for (index, entry) in entries.enumerated() {
            let (matched, total) = scoreIndexed(entry.tags, against: prepared)
            if matched > 0 { hits.append((index, entry.asset, matched, total)) }
        }
        return rank(hits, totalTerms: prepared.count).map(\.asset)
    }

    func searchDynamic(_ rawTerms: [Substring], items: [DynamicItem]) -> [ReferenceSearch.SearchMatch] {
        guard !items.isEmpty else { return [] }
        let prepared = prepare(rawTerms)
        guard !prepared.isEmpty else { return [] }
        var extraVectors: [String: [Double]] = [:]
        let tagger = NLTagger(tagSchemes: [.lemma])
        var hits: [(index: Int, match: ReferenceSearch.SearchMatch, matched: Int, score: Double)] = []
        for (index, item) in items.enumerated() {
            let tags = Self.buildTags(labels: item.labels, extra: item.extra) { Self.lemmatize($0, with: tagger) }
            let (matched, total) = scoreDynamic(tags, against: prepared, extraVectors: &extraVectors)
            if matched > 0 { hits.append((index, item.match, matched, total)) }
        }
        let activeCount = max(1, prepared.filter { term in
            !term.vocabScores.isEmpty || hits.contains { $0.matched > 0 }
        }.count)
        let strict = hits.filter { $0.matched == prepared.count }
        let chosen = strict.isEmpty ? hits.filter { $0.score >= 0.45 && $0.matched >= min(activeCount, 1) } : strict
        return chosen.sorted {
            if $0.matched != $1.matched { return $0.matched > $1.matched }
            if abs($0.score - $1.score) > 0.01 { return $0.score > $1.score }
            return $0.index < $1.index
        }.map(\.match)
    }

    func searchAll(_ rawTerms: [Substring], dynamic: [DynamicItem]) -> [ReferenceSearch.SearchMatch] {
        let prepared = prepare(rawTerms)
        guard !prepared.isEmpty else { return [] }
        var extraVectors: [String: [Double]] = [:]
        let tagger = NLTagger(tagSchemes: [.lemma])

        var hits: [(index: Int, match: ReferenceSearch.SearchMatch, matched: Int, score: Double)] = []
        var activeTermIndices = Set<Int>()
        for (termIndex, term) in prepared.enumerated() where !term.vocabScores.isEmpty {
            activeTermIndices.insert(termIndex)
        }

        for (index, item) in dynamic.enumerated() {
            let tags = Self.buildTags(labels: item.labels, extra: item.extra) { Self.lemmatize($0, with: tagger) }
            var total = 0.0
            var matched = 0
            for (termIndex, term) in prepared.enumerated() {
                let best = bestScore(for: term, in: tags, extraVectors: &extraVectors)
                if best >= 0.28 {
                    matched += 1
                    total += best
                    activeTermIndices.insert(termIndex)
                }
            }
            if matched > 0 { hits.append((index, item.match, matched, total)) }
        }

        let indexedTerms = prepared.filter { !$0.vocabScores.isEmpty }
        if !indexedTerms.isEmpty {
            let offset = dynamic.count
            for (index, entry) in entries.enumerated() {
                let (matched, total) = scoreIndexed(entry.tags, against: indexedTerms)
                if matched > 0 { hits.append((offset + index, .reference(entry.asset), matched, total)) }
            }
        }

        guard !activeTermIndices.isEmpty else { return [] }
        let strict = hits.filter { $0.matched == activeTermIndices.count }
        let chosen = strict.isEmpty ? hits.filter { $0.score >= 0.45 } : strict
        return chosen.sorted {
            if $0.matched != $1.matched { return $0.matched > $1.matched }
            if abs($0.score - $1.score) > 0.01 { return $0.score > $1.score }
            return $0.index < $1.index
        }.map(\.match)
    }

    private func prepare(_ rawTerms: [Substring]) -> [PreparedTerm] {
        let raw = rawTerms.map(String.init)
        let filtered = raw.filter { !Self.stopWords.contains($0) }
        let terms = filtered.isEmpty ? raw : filtered
        let tagger = NLTagger(tagSchemes: [.lemma])
        return terms.map { term in
            let lemma = Self.lemmatize(term, with: tagger)
            let queryVector = (embedding?.vector(for: term) ?? embedding?.vector(for: lemma)).map(Self.normalize)
            var scores: [String: Double] = [:]
            for word in vocab {
                if let similarity = wordSimilarity(term: term, lemma: lemma, queryVector: queryVector, word: word, wordVector: vectors[word]) {
                    scores[word] = similarity
                }
            }
            return PreparedTerm(raw: term, lemma: lemma, vector: queryVector, vocabScores: scores)
        }
    }

    private func scoreIndexed(_ tags: [(word: String, weight: Double)], against terms: [PreparedTerm]) -> (Int, Double) {
        var total = 0.0
        var matched = 0
        for term in terms {
            var best = 0.0
            for (word, weight) in tags {
                if let similarity = term.vocabScores[word] {
                    best = max(best, similarity * (0.35 + 0.65 * weight))
                }
            }
            if best >= 0.28 {
                matched += 1
                total += best
            }
        }
        return (matched, total)
    }

    private func scoreDynamic(_ tags: [(word: String, weight: Double)], against terms: [PreparedTerm],
                              extraVectors: inout [String: [Double]]) -> (Int, Double) {
        var total = 0.0
        var matched = 0
        for term in terms {
            let best = bestScore(for: term, in: tags, extraVectors: &extraVectors)
            if best >= 0.28 {
                matched += 1
                total += best
            }
        }
        return (matched, total)
    }

    private func bestScore(for term: PreparedTerm, in tags: [(word: String, weight: Double)],
                           extraVectors: inout [String: [Double]]) -> Double {
        var best = 0.0
        for (word, weight) in tags {
            let similarity: Double?
            if let known = term.vocabScores[word] {
                similarity = known
            } else {
                let wordVector: [Double]?
                if let cached = vectors[word] ?? extraVectors[word] {
                    wordVector = cached
                } else if let vector = embedding?.vector(for: word) {
                    let normalized = Self.normalize(vector)
                    extraVectors[word] = normalized
                    wordVector = normalized
                } else {
                    wordVector = nil
                }
                similarity = wordSimilarity(term: term.raw, lemma: term.lemma, queryVector: term.vector, word: word, wordVector: wordVector)
            }
            if let similarity {
                best = max(best, similarity * (0.35 + 0.65 * weight))
            }
        }
        return best
    }

    private func wordSimilarity(term: String, lemma: String, queryVector: [Double]?, word: String, wordVector: [Double]?) -> Double? {
        if word == term || word == lemma { return 1 }
        if term.count >= 4 && (word.hasPrefix(term) || word.hasPrefix(lemma)) { return 0.9 }
        if let queryVector, let wordVector {
            let similarity = Self.dot(queryVector, wordVector)
            if similarity >= 0.56 {
                return 0.45 + (similarity - 0.56) / 0.44 * 0.45
            }
        }
        return nil
    }

    private func rank<T>(_ hits: [(index: Int, asset: T, matched: Int, score: Double)],
                         totalTerms: Int) -> [(index: Int, asset: T, matched: Int, score: Double)] {
        let strict = hits.filter { $0.matched == totalTerms }
        let chosen = strict.isEmpty ? hits.filter { $0.score >= 0.45 } : strict
        return chosen.sorted {
            if $0.matched != $1.matched { return $0.matched > $1.matched }
            if abs($0.score - $1.score) > 0.01 { return $0.score > $1.score }
            return $0.index < $1.index
        }
    }

    private static func buildTags(labels: [String: Double], extra: [String],
                                  lemmatize: (String) -> String) -> [(word: String, weight: Double)] {
        var weights: [String: Double] = [:]
        func add(_ word: String, _ weight: Double) {
            weights[word] = max(weights[word] ?? 0, weight)
            let lemma = lemmatize(word)
            weights[lemma] = max(weights[lemma] ?? 0, weight)
        }
        for raw in extra {
            for word in ReferenceCatalog.searchTerms(raw).map(String.init) where !stopWords.contains(word) {
                add(word, 0.95)
            }
        }
        for (label, confidence) in labels where !ignoredLabels.contains(label) && confidence >= 0.12 {
            let boosted = sqrt(confidence)
            for part in label.split(separator: "_").map(String.init) where !ignoredParts.contains(part) {
                add(part, boosted)
            }
        }
        return weights.sorted { $0.value > $1.value }.prefix(24).map { ($0.key, $0.value) }
    }

    private static func lemmatize(_ word: String, with tagger: NLTagger) -> String {
        tagger.string = word
        return tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased() ?? word
    }

    private static func normalize(_ vector: [Double]) -> [Double] {
        let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        return length > 0 ? vector.map { $0 / length } : vector
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }
}

struct ImportInspection {
    struct Person: Identifiable {
        let id: Int
        let box: CGRect
        let topHalf: Bool
        var body: Body3D? = nil
        /// How big they are in the photo, sitting or standing.
        var size: CGFloat { body?.pointsPerMeter ?? box.height / 1.7 }
    }

    let photo: UIImage
    private(set) var people: [Person]
    let selections: [Int: UIImage]
    let stickers: [Int: Sticker]
    var sceneLabels: [String: Double] = [:]
    private(set) var usedCrop = false

    private typealias Found = (box: CGRect, topHalf: Bool, body: Body3D?)

    /// A library photo, where everyone was cut out ahead of time.
    static func library(_ people: [ReferenceAsset], in photo: UIImage) -> ImportInspection {
        var found: [Person] = [], stickers: [Int: Sticker] = [:]
        for (index, asset) in people.enumerated() {
            guard let sticker = asset.sticker, let body = asset.body else { continue }
            let box = sticker.frame.applying(CGAffineTransform(scaleX: 1 / sticker.source.width, y: 1 / sticker.source.height))
            found.append(Person(id: index, box: box, topHalf: hidesLegs(body, in: box)))
            stickers[index] = sticker
        }
        return ImportInspection(photo: photo, people: found, selections: [:], stickers: stickers)
    }

    private static func hidesLegs(_ body: Body3D, in box: CGRect) -> Bool {
        ![PoseJoint.leftKnee, .rightKnee].contains { body.visible[$0].map(box.contains) == true }
    }

    /// Just the photo when this is a screenshot of one.
    static func crop(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { Screenshot.photo(in: data).map { UIImage(cgImage: $0) } }.value
    }

    /// Someone's own photo. A screenshot is read by its crop, unless that leaves nobody to copy.
    static func inspect(_ image: UIImage, crop: UIImage?, includeStickers: Bool) async throws -> ImportInspection {
        if let crop, var found = try? await inspect(crop, includeStickers: includeStickers), !found.people.isEmpty {
            found.usedCrop = true
            return found
        }
        return try await inspect(image, includeStickers: includeStickers)
    }

    static func inspect(_ image: UIImage, includeStickers: Bool) async throws -> ImportInspection {
        try await Task.detached(priority: .userInitiated) {
            let normalized = image.resized(maxDimension: 1400)
            guard let pixels = normalized.cgImage else { throw InspirationStoreError.imageEncodingFailed }
            let handler = VNImageRequestHandler(cgImage: pixels)
            let (detected, sceneLabels) = try posed(in: pixels, using: handler)
            var people = detected.enumerated().map { Person(id: $0.offset, box: $0.element.box, topHalf: $0.element.topHalf, body: $0.element.body) }
            var selections: [Int: UIImage] = [:]
            var stickers: [Int: Sticker] = [:]
            if includeStickers, !people.isEmpty {
                let context = CIContext()
                let photo = CIImage(cgImage: pixels)
                let masks = PersonMasks.make(for: detected.map(\.body), size: photo.extent.size, using: handler, context: context)
                people = withoutStrays(people, cutOut: Set(masks.keys)).map { person in
                    Person(id: person.id, box: masks[person.id]?.box ?? person.box, topHalf: person.topHalf, body: person.body)
                }
                for person in people {
                    guard let mask = masks[person.id]?.image else { continue }
                    let bounds = photo.extent
                    let box = person.box
                    let subject = CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height,
                                         width: box.width * bounds.width, height: box.height * bounds.height)
                    if let made = StickerCutout.cut(subject, from: photo, mask: mask, context: context) {
                        stickers[person.id] = Sticker(image: UIImage(cgImage: made.image), frame: made.frame, source: bounds.size)
                    }
                    if people.count > 1 {
                        let background = CIImage(color: CIColor(red: Body3D.blank, green: Body3D.blank, blue: Body3D.blank)).cropped(to: bounds)
                        let alone = photo.applyingFilter("CIBlendWithMask", parameters: [
                            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
                        ])
                        if let output = context.createCGImage(alone, from: subject.integral) {
                            selections[person.id] = UIImage(cgImage: output)
                        }
                    }
                }
            }
            var result = ImportInspection(photo: normalized, people: people, selections: selections, stickers: stickers, sceneLabels: sceneLabels)
            let pair = people.indices.filter { result.suggested.contains(people[$0].id) }, cutouts = pair.compactMap { stickers[people[$0].id]?.cutout }
            if pair.count == 2 {
                let bodies = BodyReader.together(pair.compactMap { people[$0].body }, cutouts: cutouts, in: CIImage(cgImage: pixels))
                for (index, body) in zip(pair, bodies) { result.people[index].body = body }
            }
            return result
        }.value
    }

    /// Everyone whose pose can be copied. Vision says who is there and the 3D model says whether their pose is in the photo.
    private static func posed(in pixels: CGImage, using handler: VNImageRequestHandler) throws -> ([Found], [String: Double]) {
        let joints = VNDetectHumanBodyPoseRequest(), whole = VNDetectHumanRectanglesRequest(), upper = VNDetectHumanRectanglesRequest()
        let faces = VNDetectFaceRectanglesRequest(), labels = VNClassifyImageRequest()
        whole.upperBodyOnly = false
        upper.upperBodyOnly = true
        try handler.perform([joints])
        for request in [whole, upper, faces, labels] { VisionRunner.perform(request, on: handler) }
        func boxes(_ request: VNImageBasedRequest) -> [CGRect] {
            (request.results as? [VNDetectedObjectObservation] ?? []).map(\.boundingBox)
                .map { CGRect(x: $0.minX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }
        }
        let bodies = (joints.results ?? []).map(Pose2DReader.points).compactMap(Pose2DReader.box)
            .map { $0.insetBy(dx: -max(0.035, $0.width * 0.2), dy: -$0.height * 0.11).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let spotted = agreed(whole: boxes(whole), upper: boxes(upper), bodies: bodies, faces: boxes(faces),
                             labeled: (labels.results ?? []).contains { $0.identifier == "people" && $0.confidence >= 0.35 })
        let photo = CIImage(cgImage: pixels), aspect = photo.extent.width / photo.extent.height
        var found: [Found] = []
        func add(_ box: CGRect, cutout: BodyReader.Cutout? = nil, facing face: CGRect? = nil) {
            guard let body = BodyReader.read(photo, person: box, cutout: cutout) else {
                // Kept without a body, so the person is told the model failed and not that no one is there.
                if face == nil { found.append((box, false, nil)) }
                return
            }
            // The model draws a whole body even for a pair of legs, and then the head and shoulders end up outside the photo.
            let top = [body.head, body.points[.leftShoulder]!, body.points[.rightShoulder]!]
            guard top.filter(CGRect(x: 0, y: 0, width: 1, height: 1).contains).count >= 2, face?.contains(body.head) != false,
                  !found.contains(where: { $0.body?.isSamePerson(as: body, aspect: aspect) == true }) else { return }
            found.append((box, hidesLegs(body, in: box), body))
        }
        for box in spotted.sorted(by: { $0.height > $1.height }).prefix(6) { add(box) }
        // Two people holding each other can look like one, but then a face is left over. The outline says which of them to read.
        let taken = found.compactMap(\.body).compactMap { body in
            boxes(faces).filter { $0.contains(body.head) }
                .min { hypot($0.midX - body.head.x, $0.midY - body.head.y) < hypot($1.midX - body.head.x, $1.midY - body.head.y) }
        }
        for face in boxes(faces) where found.count < 6 && !taken.contains(face) {
            let middle = CGPoint(x: face.midX, y: face.midY)
            guard let spot = spotted.first(where: { $0.contains(middle) }),
                  let cutout = PersonMasks.cutout(at: middle, in: photo, using: handler) else { continue }
            add(CGRect(x: face.midX - face.width * 1.5, y: face.minY, width: face.width * 3, height: spot.maxY - face.minY),
                cutout: cutout, facing: face)
        }
        // By their build, since a hug can hide one of them from the chest down.
        func size(_ person: Found) -> CGFloat { person.body?.pointsPerMeter ?? person.box.height / 1.7 }
        let largest = found.map(size).max() ?? 0
        return (found.filter { size($0) >= largest * 0.5 }.sorted { $0.box.midX < $1.box.midX }, ReferenceSearch.extractLabels(from: labels))
    }

    /// Where at least two of Vision's detectors see a person. Each one alone is fooled by dogs, clocks or fire hydrants.
    static func agreed(whole: [CGRect], upper: [CGRect], bodies: [CGRect], faces: [CGRect], labeled: Bool) -> [CGRect] {
        func meets(_ a: CGRect, _ b: CGRect) -> Bool {
            let shared = a.intersection(b)
            return !shared.isNull && shared.width * shared.height > 0.3 * min(a.width * a.height, b.width * b.height)
        }
        var spots: [CGRect] = []
        // Overlapping boxes are one person seen by two detectors, but two people hugging when the same detector drew both.
        for boxes in [whole, upper, bodies] {
            spots += boxes.filter { box in !spots.contains { meets($0, box) } }
        }
        return spots.filter { spot in
            let seen = [whole + upper, bodies, faces].map { $0.contains { meets($0, spot) } } + [labeled]
            return seen.filter { $0 }.count >= 2
        }
    }

    /// Someone without a cutout of their own is usually a bystander at the edge, or the same person found twice.
    static func withoutStrays(_ people: [Person], cutOut: Set<Int>) -> [Person] {
        let found = people.filter { cutOut.contains($0.id) }
        guard let tallest = found.map(\.box.height).max() else { return people }
        return people.filter { person in
            if cutOut.contains(person.id) { return true }
            let area = person.box.width * person.box.height
            let covered = found.contains {
                let shared = $0.box.intersection(person.box)
                return !shared.isNull && shared.width * shared.height > area * 0.5
            }
            return !covered && person.box.height >= tallest * 0.5
        }
    }

    /// Two bodies to copy together, from left to right. Nil when one couldn't be read, or both ended up on the same person.
    func pair(of ids: Set<Int>) -> [Body3D]? {
        let bodies = people.filter { ids.contains($0.id) }.compactMap(\.body).sorted { $0.middle.x < $1.middle.x }
        guard bodies.count == 2, !bodies[0].isSamePerson(as: bodies[1], aspect: photo.size.width / photo.size.height) else { return nil }
        return bodies
    }

    /// Two of the people here as one sticker, and the photo without everyone else.
    func together(_ ids: [Int]) async -> (photo: UIImage, sticker: Sticker?)? {
        await Self.keep([people.indices.filter { ids.contains(people[$0].id) }], of: people.map(\.body), in: photo).first
    }

    /// Two people about as big as each other posed together. Someone much smaller is a passerby.
    var suggested: Set<Int> {
        let biggest = people.sorted { $0.size > $1.size }.prefix(2)
        guard let first = biggest.first, let second = biggest.last else { return [] }
        let both: Set = [first.id, second.id]
        if second.size > first.size * 0.6, pair(of: both) != nil { return both }
        return people.max { $0.box.width * $0.box.height < $1.box.width * $1.box.height }.map { [$0.id] } ?? []
    }

    /// The photo with only these people left in it, and one sticker of all of them. `bodies` is everyone, so people who touch come apart in the right place.
    static func keep(_ groups: [[Int]], of bodies: [Body3D?], in image: UIImage) async -> [(photo: UIImage, sticker: Sticker?)] {
        await Task.detached(priority: .userInitiated) {
            guard let pixels = image.resized(maxDimension: 1400).cgImage else { return [] }
            let photo = CIImage(cgImage: pixels), bounds = photo.extent, context = CIContext()
            let masks = PersonMasks.make(for: bodies, size: bounds.size, using: VNImageRequestHandler(cgImage: pixels), context: context)
            func place(_ box: CGRect) -> CGRect {
                CGRect(x: box.minX * bounds.width, y: (1 - box.maxY) * bounds.height, width: box.width * bounds.width, height: box.height * bounds.height)
            }
            return groups.compactMap { group in
                let found = group.compactMap { masks[$0] }
                // Someone who can't be cut out keeps the part of the photo they are in.
                let missing = group.filter { masks[$0] == nil }.compactMap { bodies[$0]?.box(aspect: bounds.width / bounds.height) }
                let shapes = found.map(\.image) + missing.map { CIImage(color: .white).cropped(to: place($0)).composited(over: CIImage(color: .black).cropped(to: bounds)) }
                guard let first = shapes.first else { return nil }
                var mask = shapes.dropFirst().reduce(first) { $1.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) }
                if group.count > 1 {
                    // Two masks never quite meet, and the sticker would get a white line where the people touch.
                    let gap = [kCIInputRadiusKey: 5]
                    mask = mask.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: gap)
                        .applyingFilter("CIMorphologyMinimum", parameters: gap).cropped(to: bounds)
                }
                let gray = CIImage(color: CIColor(red: Body3D.blank, green: Body3D.blank, blue: Body3D.blank)).cropped(to: bounds)
                let alone = photo.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: gray, kCIInputMaskImageKey: mask])
                guard let kept = context.createCGImage(alone, from: bounds) else { return nil }
                let box = found.dropFirst().reduce(found.first?.box) { $0?.union($1.box) }
                let cut = missing.isEmpty ? box.flatMap { StickerCutout.cut(place($0), from: photo, mask: mask, context: context) } : nil
                return (UIImage(cgImage: kept), cut.map { Sticker(image: UIImage(cgImage: $0.image), frame: $0.frame, source: bounds.size) })
            }
        }.value
    }

    func image(for person: Person) -> UIImage {
        if let selected = selections[person.id] { return selected }
        guard people.count > 1, let pixels = photo.cgImage else { return photo }
        let width = CGFloat(pixels.width)
        let height = CGFloat(pixels.height)
        let bounds = CGRect(x: person.box.minX * width, y: person.box.minY * height,
                            width: person.box.width * width, height: person.box.height * height)
        return pixels.cropping(to: bounds.integral).map { UIImage(cgImage: $0) } ?? photo
    }
}

extension Sticker {
    /// What the body model takes.
    var cutout: BodyReader.Cutout? {
        image.cgImage.map { .init(image: CIImage(cgImage: $0), frame: frame.applying(CGAffineTransform(scaleX: 1 / source.width, y: 1 / source.height))) }
    }
}

/// Cuts each person out on their own, even when they touch.
enum PersonMasks {
    private struct Labels {
        let width: Int, height: Int, values: [UInt8]

        init?(_ observation: VNInstanceMaskObservation?) {
            guard let mask = observation?.instanceMask, CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
                  CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
            guard let address = CVPixelBufferGetBaseAddress(mask) else { return nil }
            let columns = CVPixelBufferGetWidth(mask), stride = CVPixelBufferGetBytesPerRow(mask)
            width = columns
            height = CVPixelBufferGetHeight(mask)
            values = (0..<height).flatMap { UnsafeRawBufferPointer(start: address + $0 * stride, count: columns) }
        }

        subscript(point: CGPoint) -> Int {
            let x = min(width - 1, max(0, Int(point.x * CGFloat(width)))), y = min(height - 1, max(0, Int(point.y * CGFloat(height))))
            return Int(values[y * width + x])
        }

        /// The instance most of the body is on.
        func under(_ body: Body3D) -> Int? {
            let points = body.visible.values
            var votes: [Int: Int] = [:]
            for point in points where self[point] > 0 { votes[self[point], default: 0] += 1 }
            guard let best = votes.max(by: { $0.value < $1.value }), best.value * 2 >= points.count else { return nil }
            return best.key
        }
    }

    /// Whoever Vision sees there, on their own.
    static func cutout(at point: CGPoint, in photo: CIImage, using handler: VNImageRequestHandler) -> BodyReader.Cutout? {
        let persons = VNGeneratePersonInstanceMaskRequest()
        VisionRunner.perform(persons, on: handler)
        guard let found = persons.results?.first, let label = Labels(found)?[point], label > 0,
              let mask = try? found.generateScaledMaskForImage(forInstances: IndexSet(integer: label), from: handler) else { return nil }
        let alone = photo.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: photo.extent),
            kCIInputMaskImageKey: fitted(CIImage(cvPixelBuffer: mask), to: photo.extent)
        ])
        return BodyReader.Cutout(image: alone, frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// The lift has the crisp edges but keeps people who touch in one piece, so each part of it goes to the closest 3D body.
    /// Vision's own person masks settle close calls, and stand in for someone the lift missed.
    static func make(for bodies: [Body3D?], size: CGSize, using handler: VNImageRequestHandler,
                     context: CIContext) -> [Int: (image: CIImage, box: CGRect)] {
        let lift = VNGenerateForegroundInstanceMaskRequest(), persons = VNGeneratePersonInstanceMaskRequest()
        for request in [lift, persons] { VisionRunner.perform(request, on: handler) }
        let lifted = Labels(lift.results?.first), separate = Labels(persons.results?.first)
        let extent = CGRect(origin: .zero, size: size)
        let own = bodies.map { $0.flatMap { separate?.under($0) } }
        let pieces = bodies.map { $0.flatMap { lifted?.under($0) } }
        var made: [Int: (image: CIImage, box: CGRect)] = [:]
        for (index, body) in bodies.enumerated() {
            guard let body, let source = pieces[index] == nil ? persons.results?.first : lift.results?.first,
                  let label = pieces[index] ?? own[index],
                  let buffer = try? source.generateScaledMaskForImage(forInstances: IndexSet(integer: label), from: handler) else { continue }
            var mask = fitted(CIImage(cvPixelBuffer: buffer), to: extent)
            let others = bodies.indices.filter { $0 != index && pieces[index] != nil && pieces[$0] == pieces[index] }
            if !others.isEmpty {
                let rivals = others.map { (body: bodies[$0]!, label: own[$0]) }
                let share = territory(of: (body, own[index]), against: rivals, size: size, separate: separate)
                mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fitted(share, to: extent)])
            }
            if let box = bounds(of: mask, context: context) { made[index] = (mask, box) }
        }
        return made
    }

    /// White where this body is closer than everyone it shares a piece with.
    private static func territory(of person: (body: Body3D, label: Int?), against rivals: [(body: Body3D, label: Int?)],
                                  size: CGSize, separate: Labels?) -> CIImage {
        let scale = 320 / max(size.width, size.height)
        let width = max(1, Int(size.width * scale)), height = max(1, Int(size.height * scale))
        let aspect = size.width / size.height
        func cost(_ who: (body: Body3D, label: Int?), _ point: CGPoint, _ label: Int?) -> CGFloat {
            max(-0.03, who.body.distance(to: point, aspect: aspect)) - (who.label != nil && who.label == label ? 0.1 : 0)
        }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                let label = separate?[point]
                let mine = cost(person, point, label)
                if rivals.allSatisfy({ mine <= cost($0, point, label) }) { pixels[y * width + x] = 255 }
            }
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: width, size: CGSize(width: width, height: height), format: .L8, colorSpace: nil)
    }

    private static func fitted(_ image: CIImage, to extent: CGRect) -> CIImage {
        image.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: extent.width / image.extent.width, y: extent.height / image.extent.height))
            .cropped(to: extent)
    }

    private static func bounds(of mask: CIImage, context: CIContext) -> CGRect? {
        let scale = 320 / max(mask.extent.width, mask.extent.height)
        let width = max(1, Int(mask.extent.width * scale)), height = max(1, Int(mask.extent.height * scale))
        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(fitted(mask, to: CGRect(x: 0, y: 0, width: width, height: height)), toBitmap: &pixels, rowBytes: width,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .R8, colorSpace: nil)
        let filled = pixels.indices.filter { pixels[$0] > 127 }
        guard let top = filled.first, let bottom = filled.last else { return nil }
        let columns = filled.map { $0 % width }
        let left = columns.min()!, right = columns.max()!
        return CGRect(x: CGFloat(left) / CGFloat(width), y: CGFloat(top / width) / CGFloat(height),
                      width: CGFloat(right - left + 1) / CGFloat(width), height: CGFloat(bottom / width - top / width + 1) / CGFloat(height))
    }
}
