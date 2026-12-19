import Foundation

/// Catalog files are domain data (see Resources/Catalog) and never localized. The format is strict:
/// unknown keys, levels, topics, parts of speech and duplicate ids are errors.
enum CatalogError: Error, Equatable {
    case unknownKey(String)
    case invalidValue(String)
    case duplicateID(String)
    case unsupportedVersion(Int)
    case languageMismatch(String)
    case missingFile(String)
}

/// Decoded catalog files before they are joined for a language pair.
struct CatalogBundle: Equatable, Sendable {
    struct Concept: Equatable, Sendable {
        let id: String
        let level: CatalogLevel
        let topic: WordCategory
        let partOfSpeech: PartOfSpeech
        let rank: Int
    }

    struct Term: Equatable, Sendable {
        let term: String
        let example: String?
    }

    struct Gloss: Equatable, Sendable {
        let gloss: String
        let example: String?
    }

    var concepts: [String: Concept] = [:]
    /// language code -> concept id -> term
    var terms: [String: [String: Term]] = [:]
    /// language code -> concept id -> gloss
    var glosses: [String: [String: Gloss]] = [:]

    static let empty = CatalogBundle()
}

enum CatalogLoader {
    static let version = 1
    static let maxTextLength = 500
    static let termLanguages: Set<String> = ["pl", "de", "en", "es"]
    static let glossLanguages: Set<String> = ["ru", "uk", "en"]
    static let conceptsFileName = "catalog-concepts"

    static func termsFileName(_ language: String) -> String { "catalog-terms-\(language)" }
    static func glossesFileName(_ language: String) -> String { "catalog-glosses-\(language)" }

    // MARK: Decoding

    /// Decodes and validates every file. `terms` and `glosses` are keyed by the language of the
    /// file name; the `language` field inside must match it.
    static func decode(concepts: Data, terms: [String: Data], glosses: [String: Data]) throws -> CatalogBundle {
        var bundle = CatalogBundle()
        let conceptsFile = try decoder.decode(ConceptsFile.self, from: concepts)
        guard conceptsFile.version == version else { throw CatalogError.unsupportedVersion(conceptsFile.version) }
        for dto in conceptsFile.concepts {
            guard isValidID(dto.id) else { throw CatalogError.invalidValue("concept id \(dto.id)") }
            guard bundle.concepts[dto.id] == nil else { throw CatalogError.duplicateID(dto.id) }
            guard let level = CatalogLevel(rawValue: dto.level) else {
                throw CatalogError.invalidValue("level \(dto.level)")
            }
            guard let topic = WordCategory(stableID: dto.topic) else {
                throw CatalogError.invalidValue("topic \(dto.topic)")
            }
            guard let pos = PartOfSpeech(rawValue: dto.pos) else { throw CatalogError.invalidValue("pos \(dto.pos)") }
            guard dto.rank > 0 else { throw CatalogError.invalidValue("rank \(dto.rank)") }
            bundle.concepts[dto.id] = .init(id: dto.id, level: level, topic: topic, partOfSpeech: pos, rank: dto.rank)
        }
        for (language, data) in terms {
            let file = try decoder.decode(TermsFile.self, from: data)
            try check(file.version, file.language, expected: language, allowed: termLanguages)
            var entries: [String: CatalogBundle.Term] = [:]
            for entry in file.entries {
                guard isValidID(entry.id) else { throw CatalogError.invalidValue("term id \(entry.id)") }
                guard entries[entry.id] == nil else { throw CatalogError.duplicateID(entry.id) }
                entries[entry.id] = .init(term: try text(entry.term), example: try optionalText(entry.example))
            }
            bundle.terms[language] = entries
        }
        for (language, data) in glosses {
            let file = try decoder.decode(GlossesFile.self, from: data)
            try check(file.version, file.language, expected: language, allowed: glossLanguages)
            var entries: [String: CatalogBundle.Gloss] = [:]
            for entry in file.entries {
                guard isValidID(entry.id) else { throw CatalogError.invalidValue("gloss id \(entry.id)") }
                guard entries[entry.id] == nil else { throw CatalogError.duplicateID(entry.id) }
                entries[entry.id] = .init(gloss: try text(entry.gloss), example: try optionalText(entry.example))
            }
            bundle.glosses[language] = entries
        }
        return bundle
    }

    private static func check(_ version: Int, _ language: String, expected: String, allowed: Set<String>) throws {
        guard version == Self.version else { throw CatalogError.unsupportedVersion(version) }
        guard language == expected, allowed.contains(language) else { throw CatalogError.languageMismatch(language) }
    }

    private static func text(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= maxTextLength else {
            throw CatalogError.invalidValue("text")
        }
        return trimmed
    }

    private static func optionalText(_ value: String?) throws -> String? {
        try value.map(text)
    }

    /// `^[a-z][a-z0-9_]*(\.[a-z0-9_]+){0,3}$`, at most 64 characters (also the server CHECK).
    static func isValidID(_ id: String) -> Bool {
        id.unicodeScalars.count <= 64
            && id.range(of: #"^[a-z][a-z0-9_]*(\.[a-z0-9_]+){0,3}\z"#, options: .regularExpression) != nil
    }

    private static let decoder = JSONDecoder()

    // MARK: Joining

    /// Concepts present in the concept list, the term file of `term` and the gloss file of
    /// `translation` (else its term file). nil when nothing joins. The example translation is kept only when the term
    /// file has an example.
    static func join(_ bundle: CatalogBundle, term: String, translation: String) -> PairCatalog? {
        guard let terms = bundle.terms[term] else { return nil }
        // pl/de have no gloss file; their term file is the gloss (identical shape, same ids).
        guard let glosses = bundle.glosses[translation]
                ?? bundle.terms[translation]?.mapValues({ CatalogBundle.Gloss(gloss: $0.term, example: $0.example) })
        else { return nil }
        var entries: [CatalogEntry] = []
        for (id, concept) in bundle.concepts {
            guard let termEntry = terms[id], let glossEntry = glosses[id] else { continue }
            entries.append(CatalogEntry(
                id: id, level: concept.level, topic: concept.topic, partOfSpeech: concept.partOfSpeech,
                rank: concept.rank, term: termEntry.term, example: termEntry.example, gloss: glossEntry.gloss,
                exampleTranslation: termEntry.example == nil ? nil : glossEntry.example))
        }
        guard !entries.isEmpty else { return nil }
        entries.sort {
            if $0.level != $1.level { return $0.level < $1.level }
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.id < $1.id
        }
        return PairCatalog(termCode: term, translationCode: translation, entries: entries)
    }
}

// MARK: - Strict DTOs

/// A coding key that accepts any string, to compare the keys of an object with the allowed ones.
private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private func rejectUnknownKeys(_ decoder: Decoder, allowed: Set<String>) throws {
    let container = try decoder.container(keyedBy: AnyKey.self)
    for key in container.allKeys where !allowed.contains(key.stringValue) {
        throw CatalogError.unknownKey(key.stringValue)
    }
}

private struct ConceptsFile: Decodable {
    struct Concept: Decodable {
        let id: String
        let level: String
        let topic: String
        let pos: String
        let rank: Int

        enum CodingKeys: String, CodingKey { case id, level, topic, pos, rank }
        init(from decoder: Decoder) throws {
            try rejectUnknownKeys(decoder, allowed: ["id", "level", "topic", "pos", "rank"])
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            level = try c.decode(String.self, forKey: .level)
            topic = try c.decode(String.self, forKey: .topic)
            pos = try c.decode(String.self, forKey: .pos)
            rank = try c.decode(Int.self, forKey: .rank)
        }
    }

    let version: Int
    let concepts: [Concept]

    enum CodingKeys: String, CodingKey { case version, concepts }
    init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: ["version", "concepts"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        concepts = try c.decode([Concept].self, forKey: .concepts)
    }
}

private struct TermsFile: Decodable {
    struct Entry: Decodable {
        let id: String
        let term: String
        let example: String?

        enum CodingKeys: String, CodingKey { case id, term, example }
        init(from decoder: Decoder) throws {
            try rejectUnknownKeys(decoder, allowed: ["id", "term", "example"])
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            term = try c.decode(String.self, forKey: .term)
            example = try c.decodeIfPresent(String.self, forKey: .example)
        }
    }

    let version: Int
    let language: String
    let entries: [Entry]

    enum CodingKeys: String, CodingKey { case version, language, entries }
    init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: ["version", "language", "entries"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        language = try c.decode(String.self, forKey: .language)
        entries = try c.decode([Entry].self, forKey: .entries)
    }
}

private struct GlossesFile: Decodable {
    struct Entry: Decodable {
        let id: String
        let gloss: String
        let example: String?

        enum CodingKeys: String, CodingKey { case id, gloss, example }
        init(from decoder: Decoder) throws {
            try rejectUnknownKeys(decoder, allowed: ["id", "gloss", "example"])
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            gloss = try c.decode(String.self, forKey: .gloss)
            example = try c.decodeIfPresent(String.self, forKey: .example)
        }
    }

    let version: Int
    let language: String
    let entries: [Entry]

    enum CodingKeys: String, CodingKey { case version, language, entries }
    init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, allowed: ["version", "language", "entries"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        language = try c.decode(String.self, forKey: .language)
        entries = try c.decode([Entry].self, forKey: .entries)
    }
}

// MARK: - Sources

/// Where the catalog comes from. Only the bundle exists now; a server catalog could be another source.
protocol CatalogSource {
    func load() throws -> CatalogBundle
}

/// The JSON files in the app bundle root (xcodegen flattens Resources/Catalog).
struct BundleCatalogSource: CatalogSource {
    var bundle: Bundle = .main

    func load() throws -> CatalogBundle {
        func data(_ name: String) throws -> Data? {
            guard let url = bundle.url(forResource: name, withExtension: "json") else { return nil }
            return try Data(contentsOf: url)
        }
        guard let concepts = try data(CatalogLoader.conceptsFileName) else {
            throw CatalogError.missingFile(CatalogLoader.conceptsFileName)
        }
        var terms: [String: Data] = [:]
        for language in CatalogLoader.termLanguages {
            if let file = try data(CatalogLoader.termsFileName(language)) { terms[language] = file }
        }
        var glosses: [String: Data] = [:]
        for language in CatalogLoader.glossLanguages {
            if let file = try data(CatalogLoader.glossesFileName(language)) { glosses[language] = file }
        }
        return try CatalogLoader.decode(concepts: concepts, terms: terms, glosses: glosses)
    }
}

/// A fixed in-memory catalog: empty for tests and `UITEST_CATALOG=none`.
struct StaticCatalogSource: CatalogSource {
    var bundle: CatalogBundle = .empty

    func load() throws -> CatalogBundle { bundle }
}
