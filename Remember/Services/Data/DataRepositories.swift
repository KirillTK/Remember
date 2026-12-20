import Foundation

// Repository seams for vocabulary and folders. They are synchronous and main-actor on
// purpose: the app is offline-first, local writes complete immediately, and any future
// synchronization happens elsewhere by uuid/id, updatedAt and deletedAt.

struct FolderRecord: Equatable, Hashable, Sendable {
    let id: UUID
    let name: String
    /// Set for an auto "Sets" folder (`WordFolder.catalogSetRawValue`); nil for a user folder.
    var catalogSet: CatalogSetKey? = nil
}

struct WorkspaceRecord: Equatable, Hashable, Sendable {
    let id: UUID
    let termCode: String
    let translationCode: String
    let sortOrder: Int
    var dailyMinutes: Int? = nil
    var catalogTopicIDs: [String] = []
}

/// The active workspace as the stores and repositories need it.
struct WorkspaceContext: Equatable, Sendable {
    let id: UUID
    let termCode: String
    let translationCode: String

    /// The workspace languages. Codes are validated when a workspace is created or pulled; an
    /// unsupported pair (not creatable) falls back to pl ← ru rather than crashing.
    var pair: LanguagePair {
        LanguagePair(termCode: termCode, translationCode: translationCode) ?? .polishRussian
    }

    /// Language code of the side that was entered.
    func code(of side: WordSide) -> String {
        side == .term ? termCode : translationCode
    }
}

enum RepositoryError: LocalizedError, Equatable {
    case missingIdentity
    case noWorkspace

    var errorDescription: String? {
        switch self {
        case .missingIdentity: String(localized: "Couldn’t identify the word. Restart the app.")
        case .noWorkspace: String(localized: "Choose a dictionary language")
        }
    }
}

struct WorkspaceEnsureResult: Equatable, Sendable {
    enum Outcome: Equatable, Sendable { case created, existing, restored }
    let id: UUID
    let outcome: Outcome
}

@MainActor
protocol WorkspaceRepository: AnyObject {
    /// Active workspaces in display order.
    func workspaces() throws -> [WorkspaceRecord]
    /// Adds the pair, or revives it after a delete; reports which of the three happened.
    /// A non-nil `catalogTopicIDs` is stored like `dailyMinutes` (insert, revive or a differing active row).
    func ensure(term: String, translation: String, dailyMinutes: Int?,
                catalogTopicIDs: [String]?) throws -> WorkspaceEnsureResult
    /// Sets (or clears) the daily new-word goal of every active row with the id.
    func setDailyMinutes(_ minutes: Int?, id: UUID) throws
    /// Sets the preferred catalog topics (`WordCategory.stableID`s; empty = all topics).
    func setCatalogTopics(_ ids: [String], id: UUID) throws
    /// Soft delete; refuses the last active workspace. Never touches words or folders.
    func delete(id: UUID) throws
    func reorder(ids: [UUID]) throws
}

extension WorkspaceRepository {
    func ensure(term: String, translation: String) throws -> WorkspaceEnsureResult {
        try ensure(term: term, translation: translation, dailyMinutes: nil, catalogTopicIDs: nil)
    }

    func ensure(term: String, translation: String, dailyMinutes: Int?) throws -> WorkspaceEnsureResult {
        try ensure(term: term, translation: translation, dailyMinutes: dailyMinutes, catalogTopicIDs: nil)
    }
}

@MainActor
protocol FolderRepository: AnyObject {
    /// Active folders of the workspace in display order.
    func folders(in workspaceID: UUID) throws -> [FolderRecord]
    func createFolder(name: String, workspaceID: UUID) throws -> UUID
    func renameFolder(id: UUID, name: String) throws
    func reorderFolders(ids: [UUID], workspaceID: UUID) throws
    /// Soft delete. Never deletes words.
    func deleteFolder(id: UUID) throws
}

/// What a scan-chip toggle did: whether the word is now included, and whether a `Word` row was inserted.
struct ScanToggleResult: Equatable {
    let included: Bool
    let insertedWord: Bool
}

@MainActor
protocol VocabularyRepository: AnyObject {
    /// True when a `Word` row was inserted (false: merged into an existing word).
    @discardableResult
    func addWord(_ entry: WordEntry, category: WordCategory?, folderID: UUID?,
                 workspace: WorkspaceContext) throws -> Bool
    func toggleScannedWord(_ entry: WordEntry, category: WordCategory, folderID: UUID?,
                           workspace: WorkspaceContext) throws -> ScanToggleResult
    func changeCategory(_ category: WordCategory, entry: WordEntry, workspace: WorkspaceContext) throws
    /// Imports a shared folder as a new user folder; see `FolderImportStore`.
    func importFolder(_ folder: SharedFolder, workspace: WorkspaceContext) throws -> FolderImportResult
    /// Creates (or adopts) the word of a catalog entry in its auto set folder; see `CatalogWordStore`.
    func addCatalogWord(_ entry: CatalogEntry, known: Bool, workspace: WorkspaceContext) throws -> CatalogAddResult
    func setCategory(_ category: WordCategory, wordID: UUID) throws
    /// Soft delete.
    func deleteWord(id: UUID) throws
    func setMembership(wordID: UUID, folderID: UUID, included: Bool) throws
    func removeFromAllFolders(wordID: UUID) throws
    func ensureIdentity(for word: Word) throws -> UUID
}
