#if DEBUG
import Foundation

/// Named shared-folder snapshots for UI tests (`UITEST_SHARED_FOLDER`): the app starts as if the link had
/// been opened. No network: `UITestFolderShareRemote` serves them.
enum UITestSharedFolder: String, CaseIterable, Sendable {
    /// pl ← ru, 3 words; "kot" already exists in `basicVocabulary`.
    case polishFolder
    /// de ← ru, 2 words; the pair is missing in `basicVocabulary`.
    case germanFolder
    /// A link whose snapshot does not exist.
    case missingFolder

    static let linkID = UUID(uuidString: "00000000-0000-4000-8000-0000000000C1")!

    var url: URL { ShareLinkURL.make(id: Self.linkID) }

    // l10n:data-begin
    var snapshot: SharedFolder? {
        switch self {
        case .polishFolder:
            SharedFolder(name: "Shared food", termCode: "pl", translationCode: "ru", words: [
                SharedWord(term: "kot", translation: "кот", side: .translation, topic: nil),
                SharedWord(term: "ser", translation: "сыр", side: .term, topic: .food),
                SharedWord(term: "ryba", translation: "рыба", side: .term, topic: .food),
            ])
        case .germanFolder:
            SharedFolder(name: "Lektion", termCode: "de", translationCode: "ru", words: [
                SharedWord(term: "das Haus", translation: "дом", side: .term, topic: .home),
                SharedWord(term: "lernen", translation: "учить", side: .term, topic: nil),
            ])
        case .missingFolder:
            nil
        }
    }
    // l10n:data-end
}

/// Network-free `FolderShareRemote`: publishing returns a fixed id, fetching serves the named snapshot.
@MainActor
final class UITestFolderShareRemote: FolderShareRemote {
    private let shared: UITestSharedFolder?

    init(shared: UITestSharedFolder?) {
        self.shared = shared
    }

    func publish(_ folder: SharedFolder) async throws -> UUID { UITestSharedFolder.linkID }

    func fetch(id: UUID) async throws -> SharedFolder {
        guard id == UITestSharedFolder.linkID, let folder = shared?.snapshot else { throw FolderShareError.notFound }
        return folder
    }
}
#endif
