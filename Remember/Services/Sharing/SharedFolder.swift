import Foundation

/// One word of a shared folder: texts, the side it was entered on and its topic. No ids, no study progress.
struct SharedWord: Equatable, Sendable {
    let term: String
    let translation: String
    let side: WordSide
    let topic: WordCategory?

    var entry: WordEntry { WordEntry(term: term, translation: translation, enteredSide: side) }
}

/// Immutable snapshot of a user folder that travels through a share link.
struct SharedFolder: Equatable, Sendable {
    let name: String
    let termCode: String
    let translationCode: String
    let words: [SharedWord]

    /// Snapshot of the active `words` of a folder (the caller passes the folder's words).
    static func make(name: String, workspace: WorkspaceContext, words: [Word]) -> SharedFolder {
        SharedFolder(name: name, termCode: workspace.termCode, translationCode: workspace.translationCode,
                     words: words.filter(\.isActive).map {
                         SharedWord(term: $0.term, translation: $0.translation,
                                    side: $0.enteredSide(in: workspace), topic: $0.category)
                     })
    }

    var pair: LanguagePair? { LanguagePair(termCode: termCode, translationCode: translationCode) }
}

enum FolderShareError: LocalizedError, Equatable {
    case notFound, network, signedOut, invalid

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "This folder link doesn’t work anymore.")
        case .network: String(localized: "Couldn’t load the folder. Check your connection.")
        case .signedOut: String(localized: "Sign in to open shared folders")
        case .invalid: String(localized: "This folder can’t be imported.")
        }
    }
}

@MainActor
protocol FolderShareRemote: AnyObject {
    /// Stores the snapshot and returns its share id.
    func publish(_ folder: SharedFolder) async throws -> UUID
    func fetch(id: UUID) async throws -> SharedFolder
}

/// `https://kirilltk.github.io/remember/folder/<uuid>` (universal link, see docs/universal-links).
enum ShareLinkURL {
    static let host = "kirilltk.github.io"
    private static let prefix = ["remember", "folder"]

    static func make(id: UUID) -> URL {
        URL(string: "https://\(host)/\(prefix.joined(separator: "/"))/\(id.uuidString.lowercased())")!
    }

    static func id(from url: URL) -> UUID? {
        guard url.scheme == "https", url.host == host, url.port == nil, url.query == nil, url.fragment == nil,
              url.user == nil else { return nil }
        var parts = url.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "" else { return nil }
        parts.removeFirst()
        if parts.last == "" { parts.removeLast() }
        guard parts.count == 3, Array(parts.prefix(2)) == prefix else { return nil }
        return UUID(uuidString: parts[2])
    }
}
