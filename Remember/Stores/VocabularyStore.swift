import Foundation
import Observation

/// Single write entry point for vocabulary from views.
@MainActor
@Observable
final class VocabularyStore {
    @ObservationIgnored private let repository: any VocabularyRepository
    @ObservationIgnored private let logger: any AppLogging

    @ObservationIgnored private let changeSignal: LocalChangeSignal?
    /// The active workspace (set by the app wiring); writes that create or match words need it.
    @ObservationIgnored var workspace: WorkspaceContext?
    /// Called when a catalog word created or attached an auto set folder, so the folder list can
    /// reload (it otherwise reloads only on its own changes, a workspace switch and sync).
    @ObservationIgnored var onFoldersChanged: (() -> Void)?

    init(repository: any VocabularyRepository, logger: (any AppLogging)? = nil,
         changeSignal: LocalChangeSignal? = nil) {
        let logger = logger ?? NoopAppLogger()
        self.changeSignal = changeSignal
        self.repository = LoggingVocabularyRepository(repository, logger: logger)
        self.logger = logger
    }

    func add(_ entry: WordEntry, category: WordCategory? = nil, folderID: UUID? = nil,
             details: [LogKey: LogValue] = [:]) throws {
        let workspace = try requireWorkspace()
        let inserted = try repository.addWord(entry, category: category, folderID: folderID, workspace: workspace)
        changeSignal?.notify()
        logger.log(.wordAdded, addedProperties(entry, workspace: workspace, category: category,
                                               folderID: folderID, via: "manual")
            .merging([.newWord: .bool(inserted)]) { $1 }
            .merging(details) { $1 })
    }

    /// Creates the word of a catalog entry in its set folder; `known` saves it as learned.
    /// Logs only language, topic id and flags, never the term.
    @discardableResult
    func addCatalogWord(_ entry: CatalogEntry, known: Bool) throws -> CatalogAddResult {
        let workspace = try requireWorkspace()
        let result = try repository.addCatalogWord(entry, known: known, workspace: workspace)
        changeSignal?.notify()
        if result.folderChanged { onFoldersChanged?() }
        logger.log(.wordAdded, [.source: .name("catalog"), .language: .name(workspace.termCode),
                                .topic: .name(entry.topic.stableID), .inFolder: .bool(true),
                                .known: .bool(known), .newWord: .bool(result.insertedWord)])
        return result
    }

    @discardableResult
    func toggleScanned(_ entry: WordEntry, category: WordCategory, folderID: UUID? = nil) throws -> Bool {
        let workspace = try requireWorkspace()
        let result = try repository.toggleScannedWord(entry, category: category, folderID: folderID,
                                                      workspace: workspace)
        changeSignal?.notify()
        if result.included {
            logger.log(.wordAdded, addedProperties(entry, workspace: workspace, category: category,
                                                   folderID: folderID, via: "scan")
                .merging([.entryPoint: .name(EntryPoint.scanResult), .newWord: .bool(result.insertedWord)]) { $1 })
        } else {
            logger.log(.wordRemoved, [.source: .name("scan"), .inFolder: .bool(folderID != nil)])
        }
        return result.included
    }

    /// Imports a shared folder into the active workspace. Logs counts and languages, never names or words.
    @discardableResult
    func importFolder(_ folder: SharedFolder) throws -> FolderImportResult {
        let workspace = try requireWorkspace()
        let result = try repository.importFolder(folder, workspace: workspace)
        changeSignal?.notify()
        onFoldersChanged?()
        logger.log(.folderImported, [.count: .int(folder.words.count), .insertedCount: .int(result.insertedWords),
                                     .termLanguage: .name(workspace.termCode),
                                     .targetLanguage: .name(workspace.translationCode)])
        return result
    }

    func changeCategory(_ category: WordCategory, entry: WordEntry) throws {
        try repository.changeCategory(category, entry: entry, workspace: try requireWorkspace())
        changeSignal?.notify()
        logger.log(.wordCategoryChanged, [.topic: .name(category.stableID),
                                          .entryPoint: .name(EntryPoint.scanResult)])
    }

    func setCategory(_ category: WordCategory, for word: Word) throws {
        try repository.setCategory(category, wordID: identity(of: word))
        changeSignal?.notify()
        logger.log(.wordCategoryChanged, [.topic: .name(category.stableID),
                                          .entryPoint: .name(EntryPoint.dictionary)])
    }

    func deleteWord(_ word: Word) throws {
        try repository.deleteWord(id: identity(of: word))
        changeSignal?.notify()
        logger.log(.wordDeleted)
    }

    func setMembership(of word: Word, folderID: UUID, included: Bool) throws {
        try repository.setMembership(wordID: identity(of: word), folderID: folderID, included: included)
        changeSignal?.notify()
        logger.log(.wordFoldersChanged, [.included: .bool(included)])
    }

    func removeFromAllFolders(_ word: Word) throws {
        try repository.removeFromAllFolders(wordID: identity(of: word))
        changeSignal?.notify()
        logger.log(.wordFoldersChanged, [.included: .bool(false)])
    }

    /// Lazy retry: a word without a uuid gets one assigned before any write.
    private func identity(of word: Word) throws -> UUID {
        if let uuid = word.uuid { return uuid }
        return try repository.ensureIdentity(for: word)
    }

    private func requireWorkspace() throws -> WorkspaceContext {
        guard let workspace else { throw RepositoryError.noWorkspace }
        return workspace
    }

    /// Never logs the words themselves: only language, category id and folder presence.
    private func addedProperties(_ entry: WordEntry, workspace: WorkspaceContext, category: WordCategory?,
                                 folderID: UUID?, via channel: String) -> [LogKey: LogValue] {
        var properties: [LogKey: LogValue] = [
            .source: .name(channel),
            .language: .name(workspace.code(of: entry.enteredSide)),
            .inFolder: .bool(folderID != nil),
        ]
        if let category { properties[.topic] = .name(category.stableID) }
        return properties
    }
}
