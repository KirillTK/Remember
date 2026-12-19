import Foundation
import SwiftData

/// What `CatalogWordStore.add` did.
struct CatalogAddResult: Equatable, Sendable {
    let wordID: UUID
    /// Permanent after the save; flashcard sessions key queue items by it (the uuid can be rekeyed by sync).
    let modelID: PersistentIdentifier
    /// A set folder was inserted or revived, or a membership was added: the folder list must reload.
    let folderChanged: Bool
    /// A `Word` row was inserted (false: already there or adopted an existing word).
    var insertedWord = false
}

/// Turns a catalog entry the user met into a real `Word` in its auto set folder. Like `ScanWordStore`
/// it writes through its own context, with one save and a rollback on failure. Never deletes a row.
@MainActor
enum CatalogWordStore {
    static func add(_ entry: CatalogEntry, known: Bool, workspace: WorkspaceContext,
                    container: ModelContainer, now: Date = .now) throws -> CatalogAddResult {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let all = try context.fetch(FetchDescriptor<Word>())
        let active = all.filter { $0.isActive && $0.effectiveWorkspaceID == workspace.id }

        // 1. Already there: idempotent, nothing changes.
        if let existing = active.first(where: { $0.catalogEntryID == entry.id }) {
            guard let uuid = existing.uuid else { throw RepositoryError.missingIdentity }
            return CatalogAddResult(wordID: uuid, modelID: existing.persistentModelID, folderChanged: false)
        }

        let wordEntry = WordEntry(term: entry.term, translation: entry.gloss, enteredSide: .term)
        let word: Word
        var inserted = false
        if let match = active.first(where: { $0.matches(wordEntry) }) {
            // 2. A race with a manual word of the same text: adopt it and leave its schedule alone.
            word = match
            if word.catalogEntryID == nil {
                word.catalogEntryID = entry.id
                word.updatedAt = now
            }
        } else {
            // 3. A new word.
            word = Word(entry: wordEntry, pair: workspace.pair, workspaceID: workspace.id, createdAt: now,
                        category: entry.topic)
            word.catalogEntryID = entry.id
            inserted = true
            if known {
                SRSEngine.knownState(now: now).write(to: word)
                KnowledgeProgressService.markKnown(word)
            }
            context.insert(word)
        }
        guard let uuid = word.uuid else {
            context.rollback()
            throw RepositoryError.missingIdentity
        }

        // 4. The set folder at its deterministic id: reuse, revive or insert.
        var folderChanged = false
        let folderID = CatalogFolderID.make(workspaceID: workspace.id, set: entry.set)
        let folders = try context.fetch(FetchDescriptor<WordFolder>())
        if let folder = folders.first(where: { $0.id == folderID }) {
            // A row with the derived id is a set folder: repair a cleared key, revive a tombstone.
            if folder.catalogSetRawValue != entry.set.rawValue || !folder.isActive {
                folder.catalogSetRawValue = entry.set.rawValue
                folder.deletedAt = nil
                folder.updatedAt = now
                folderChanged = true
            }
        } else {
            let folder = WordFolder(name: entry.set.rawValue)
            folder.id = folderID
            folder.workspaceID = workspace.id
            folder.catalogSetRawValue = entry.set.rawValue
            folder.createdAt = now
            folder.updatedAt = now
            folder.sortOrder = 0
            context.insert(folder)
            folderChanged = true
        }

        // 5. The membership.
        var undo = FolderStore.MembershipUndo()
        FolderStore.setMembership(wordID: uuid, folderID: folderID, workspaceID: workspace.id, included: true,
                                  among: try context.fetch(FetchDescriptor<FolderMembership>()),
                                  context: context, now: now, undo: &undo)
        if !undo.isEmpty { folderChanged = true }

        // 6. Save.
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return CatalogAddResult(wordID: uuid, modelID: word.persistentModelID, folderChanged: folderChanged,
                                 insertedWord: inserted)
    }
}
