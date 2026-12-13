import Foundation
import SwiftData

enum SyncKind: Sendable {
    case workspaces, folders, words, memberships, reviewLogs, studyDays
}

struct SyncApplyResult: Equatable, Sendable {
    var inserted = 0
    var updated = 0
    var softDeleted = 0
    var adopted = 0
    /// Set by `applyFolders` when it changed anything (the folder list must be reloaded).
    var foldersChanged = false

    var changedAnything: Bool { inserted + updated + softDeleted + adopted > 0 }
}

/// An outgoing row with the `lastModifiedAt` it was built from. An ack applies only if the row
/// still has that value, so an edit made during the request keeps the row dirty.
struct PendingRow<Payload: Sendable>: Sendable {
    let id: UUID
    let snapshot: Date
    let payload: Payload
}

extension PendingRow: Equatable where Payload: Equatable {}

/// Dirty rows ready to upload, plus the rows that failed outgoing validation (counted per
/// reason; they stay dirty).
struct PendingBatch<Payload: Sendable>: Sendable {
    var rows: [PendingRow<Payload>] = []
    var invalid: [String: Int] = [:]
}

/// A model with a modification time (every synced model except the append-only review log).
private protocol SyncRow: PersistentModel { var lastModifiedAt: Date { get } }
extension Workspace: SyncRow {}
extension WordFolder: SyncRow {}
extension Word: SyncRow {}
extension FolderMembership: SyncRow {}
extension StudyDay: SyncRow {}

/// Modification times of the rows a step fetched, read before the step changes them.
private struct SeenRows {
    var times: [PersistentIdentifier: Date] = [:]
    mutating func note<M: SyncRow>(_ rows: [M]) {
        for row in rows { times[row.persistentModelID] = row.lastModifiedAt }
    }
}

/// The SwiftData side of sync. Each method uses one fresh context with an explicit save and a
/// rollback on failure (the ScanWordStore pattern), so a failed sync step never leaves a
/// partial change. Nothing here hard-deletes a word, folder or workspace.
actor SwiftDataSyncStore {
    static let relinkSentinel = RemoteMergePolicy.relinkSentinel
    /// Test counter: how many times an adoption index was built (once per `applyWords` call).
    static var adoptionIndexBuilds = 0

    private let container: ModelContainer
    private let now: () -> Date

    init(container: ModelContainer, now: @escaping () -> Date = { .now }) {
        self.container = container
        self.now = now
    }

    private nonisolated func makeContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    /// Test hook, called right before a step saves (nil in the app).
    var beforeSaveForTesting: (@Sendable () -> Void)?
    func setBeforeSaveForTesting(_ hook: (@Sendable () -> Void)?) { beforeSaveForTesting = hook }

    /// Saves a step. The step runs off the main actor, so a user edit can land between its fetch and
    /// its save: if a row it changes was edited meanwhile, nothing is saved and the cycle ends quietly
    /// (the edit stays dirty and the next trigger retries). `seen` holds the modification times read at fetch.
    private func commit(_ context: ModelContext, seen: SeenRows = SeenRows()) throws {
        beforeSaveForTesting?()
        let fresh = makeContext()
        for model in context.changedModelsArray {
            guard let before = seen.times[model.persistentModelID],
                  let row = fresh.model(for: model.persistentModelID) as? any SyncRow,
                  row.lastModifiedAt != before else { continue }
            context.rollback()
            throw CancellationError()
        }
        try save(context)
    }

    private nonisolated func save(_ context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            // A conflicting user save ends the cycle quietly. shortcut: an edit between the recheck and this save still loses the race.
            if (error as NSError).domain == NSCocoaErrorDomain, (error as NSError).code == 133020 {
                throw CancellationError()
            }
            throw error
        }
    }

    // MARK: Linking

    /// Resets per-row sync state for a new link. Clean, previously synced rows get the sentinel
    /// (the account's version wins unless the account lacks the row); every other row gets nil
    /// (real local changes: uploaded and merged by last write). Existing sentinels stay.
    /// Returns the ids of live, never-synced (guest) workspaces, for an «Import» link.
    @discardableResult
    nonisolated func prepareLink() throws -> Set<UUID> {
        let context = makeContext()
        var guestWorkspaceIDs: Set<UUID> = []
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) {
            if workspace.deletedAt == nil, workspace.serverUpdatedAt == nil { guestWorkspaceIDs.insert(workspace.id) }
            workspace.serverUpdatedAt = Self.linkedState(workspace.serverUpdatedAt, dirty: workspace.isSyncDirty)
        }
        for word in try context.fetch(FetchDescriptor<Word>()) {
            word.serverUpdatedAt = Self.linkedState(word.serverUpdatedAt, dirty: word.isSyncDirty)
        }
        for folder in try context.fetch(FetchDescriptor<WordFolder>()) {
            folder.serverUpdatedAt = Self.linkedState(folder.serverUpdatedAt, dirty: folder.isSyncDirty)
        }
        for membership in try context.fetch(FetchDescriptor<FolderMembership>()) {
            membership.serverUpdatedAt = Self.linkedState(membership.serverUpdatedAt, dirty: membership.isSyncDirty)
        }
        for day in try context.fetch(FetchDescriptor<StudyDay>()) {
            day.serverUpdatedAt = Self.linkedState(day.serverUpdatedAt, dirty: day.isSyncDirty)
        }
        // The log is append-only: every entry goes up again to the new account (duplicates ignored).
        for entry in try context.fetch(FetchDescriptor<ReviewLogEntry>()) { entry.uploadedAt = nil }
        try save(context)
        return guestWorkspaceIDs
    }

    /// Active words and whether every row is already on a server (stamped, not sentinel, not dirty;
    /// review logs uploaded). One context.
    nonisolated func localSummary() throws -> (activeWords: Int, fullySynced: Bool) {
        try summary(in: makeContext())
    }

    private nonisolated func summary(in context: ModelContext) throws -> (activeWords: Int, fullySynced: Bool) {
        let words = try context.fetch(FetchDescriptor<Word>())
        func clean(_ stamp: Date?, dirty: Bool) -> Bool {
            stamp != nil && stamp != Self.relinkSentinel && !dirty
        }
        var synced = try context.fetch(FetchDescriptor<Workspace>()).allSatisfy { clean($0.serverUpdatedAt, dirty: $0.isSyncDirty) }
        synced = try synced && context.fetch(FetchDescriptor<WordFolder>()).allSatisfy { clean($0.serverUpdatedAt, dirty: $0.isSyncDirty) }
        synced = synced && words.allSatisfy { clean($0.serverUpdatedAt, dirty: $0.isSyncDirty) }
        synced = try synced && context.fetch(FetchDescriptor<FolderMembership>()).allSatisfy { clean($0.serverUpdatedAt, dirty: $0.isSyncDirty) }
        synced = try synced && context.fetch(FetchDescriptor<StudyDay>()).allSatisfy { clean($0.serverUpdatedAt, dirty: $0.isSyncDirty) }
        synced = try synced && context.fetch(FetchDescriptor<ReviewLogEntry>()).allSatisfy { $0.uploadedAt != nil }
        return (words.filter(\.isActive).count, synced)
    }

    /// Hard-deletes every synced-model row (the "Don't import" choice). Refuses (false) when
    /// `allowingUnsynced` is off and a row is not on a server. Tombstones go too: they must not reach the new account.
    nonisolated func replaceAllLocalData(allowingUnsynced: Bool) throws -> Bool {
        // The check and the delete share one context, so an edit in between fails the save instead of being lost.
        let context = makeContext()
        if !allowingUnsynced, try !summary(in: context).fullySynced { return false }
        try context.delete(model: Workspace.self)
        try context.delete(model: WordFolder.self)
        try context.delete(model: Word.self)
        try context.delete(model: FolderMembership.self)
        try context.delete(model: StudyDay.self)
        try context.delete(model: ReviewLogEntry.self)
        try save(context)
        return true
    }

    private static func linkedState(_ current: Date?, dirty: Bool) -> Date? {
        guard let current else { return nil }
        if current == relinkSentinel { return relinkSentinel }
        return dirty ? nil : relinkSentinel
    }

    /// Ids of all local rows in any state, with the workspace each word/folder belongs to: the
    /// validator's known sets. Built per cycle after the preceding pull step finished.
    func knownIDs() throws -> KnownRemoteIDs {
        let context = makeContext()
        var known = KnownRemoteIDs()
        known.workspaceIDs = Set(try context.fetch(FetchDescriptor<Workspace>()).map(\.id))
        for word in try context.fetch(FetchDescriptor<Word>()) {
            if let id = word.uuid { known.words[id] = word.effectiveWorkspaceID }
        }
        for folder in try context.fetch(FetchDescriptor<WordFolder>()) {
            known.folders[folder.id] = folder.effectiveWorkspaceID
        }
        return known
    }

    // MARK: Fetch by id

    private static let idChunk = 500

    /// Words by uuid, in chunks under SQLite's variable limit.
    private func words(withIDs ids: Set<UUID>, in context: ModelContext) throws -> [Word] {
        let all = Array(ids)
        var found: [Word] = []
        for start in stride(from: 0, to: all.count, by: Self.idChunk) {
            let chunk: [UUID?] = all[start..<min(start + Self.idChunk, all.count)].map { $0 }
            found += try context.fetch(FetchDescriptor<Word>(predicate: #Predicate { chunk.contains($0.uuid) }))
        }
        return found
    }

    private func folders(withIDs ids: Set<UUID>, in context: ModelContext) throws -> [WordFolder] {
        let all = Array(ids)
        var found: [WordFolder] = []
        for start in stride(from: 0, to: all.count, by: Self.idChunk) {
            let chunk = Array(all[start..<min(start + Self.idChunk, all.count)])
            found += try context.fetch(FetchDescriptor<WordFolder>(predicate: #Predicate { chunk.contains($0.id) }))
        }
        return found
    }

    /// Memberships that may be dirty: a superset by predicate (a clean row has equal times), then exact.
    private func dirtyMemberships(in context: ModelContext) throws -> [FolderMembership] {
        try context.fetch(FetchDescriptor<FolderMembership>(predicate: #Predicate<FolderMembership> { (row: FolderMembership) -> Bool in
            row.serverUpdatedAt == nil || row.updatedAt == nil || row.serverUpdatedAt != row.updatedAt
        })).filter(\.isSyncDirty)
    }

    // MARK: Apply (pull)

    func applyWorkspaces(_ rows: [ValidatedRemoteWorkspace], linkedAt: Date? = nil,
                         reviving: Set<UUID> = []) throws -> SyncApplyResult {
        guard !rows.isEmpty else { return SyncApplyResult() }
        let context = makeContext()
        var seen = SeenRows()
        let workspaces = try context.fetch(FetchDescriptor<Workspace>())
        seen.note(workspaces)
        var byID: [UUID: Workspace] = [:]
        for workspace in workspaces where byID[workspace.id] == nil {
            byID[workspace.id] = workspace
        }
        var result = SyncApplyResult()
        for remote in rows {
            // The user chose Import: the live pair overrides the account's tombstone; the next push revives it.
            // shortcut: with duplicate rows per id only the live one is kept; dedupe rows if duplicates appear in practice
            if remote.deletedAt != nil, reviving.contains(remote.id),
               let live = workspaces.first(where: { $0.id == remote.id && $0.deletedAt == nil }) {
                live.updatedAt = now()
                continue
            }
            let local = byID[remote.id]
            switch RemoteMergePolicy.decide(local: local?.localRecordState(linkedAt: linkedAt), remote: remote) {
            case .insert, .insertTombstone:
                let workspace = Workspace(termLanguageCode: remote.termLanguage,
                                          translationLanguageCode: remote.translationLanguage,
                                          sortOrder: remote.sortOrder, createdAt: remote.createdAt,
                                          dailyMinutes: remote.dailyMinutes,
                                          catalogTopicIDs: remote.catalogTopicIDs)
                workspace.deletedAt = remote.deletedAt
                stamp(workspace, remote.updatedAt)
                context.insert(workspace)
                byID[remote.id] = workspace
                result.inserted += 1
            case .update:
                guard let workspace = local else { continue }
                workspace.sortOrder = remote.sortOrder
                workspace.dailyMinutes = remote.dailyMinutes
                workspace.catalogTopicIDs = remote.catalogTopicIDs
                workspace.deletedAt = remote.deletedAt
                stamp(workspace, remote.updatedAt)
                result.updated += 1
            case .softDelete(let at):
                guard let workspace = local else { continue }
                workspace.deletedAt = at
                stamp(workspace, remote.updatedAt)
                result.softDeleted += 1
            case .acknowledge:
                if let workspace = local { stamp(workspace, remote.updatedAt) }
            case .keepLocal:
                break
            }
        }
        try commit(context, seen: seen)
        return result
    }

    func applyFolders(_ rows: [ValidatedRemoteFolder], linkedAt: Date? = nil) throws -> SyncApplyResult {
        guard !rows.isEmpty else { return SyncApplyResult() }
        let context = makeContext()
        var seen = SeenRows()
        let folders = try context.fetch(FetchDescriptor<WordFolder>())
        seen.note(folders)
        var byID: [UUID: WordFolder] = [:]
        for folder in folders { byID[folder.id] = folder }
        var adoptable: [String: WordFolder] = [:]
        for folder in folders where folder.isActive && Self.isUnsynced(folder.serverUpdatedAt) {
            let key = Self.folderKey(workspaceID: folder.effectiveWorkspaceID, name: folder.name,
                                     catalogSet: folder.catalogSetRawValue)
            if adoptable[key] == nil { adoptable[key] = folder }
        }
        var memberships: [FolderMembership]?
        func loadMemberships() throws -> [FolderMembership] {
            if memberships == nil {
                let loaded = try context.fetch(FetchDescriptor<FolderMembership>())
                seen.note(loaded)
                memberships = loaded
            }
            return memberships ?? []
        }
        var result = SyncApplyResult()

        for remote in rows {
            let local = byID[remote.id]
            switch RemoteMergePolicy.decide(local: local?.localRecordState(linkedAt: linkedAt), remote: remote) {
            case .insert:
                let key = Self.folderKey(workspaceID: remote.workspaceID, name: remote.name,
                                         catalogSet: remote.catalogSet)
                if let adopted = adoptable.removeValue(forKey: key) {
                    let oldID = adopted.id
                    adopted.id = remote.id
                    adopted.name = remote.name
                    adopted.catalogSetRawValue = remote.catalogSet
                    adopted.workspaceID = remote.workspaceID
                    adopted.sortOrder = remote.sortOrder
                    adopted.deletedAt = nil
                    stamp(adopted, remote.updatedAt)
                    rekeyMemberships(folder: oldID, to: remote.id, in: try loadMemberships(), context: context)
                    byID[oldID] = nil
                    byID[remote.id] = adopted
                    result.adopted += 1
                } else {
                    let folder = WordFolder(name: remote.name)
                    folder.id = remote.id
                    folder.workspaceID = remote.workspaceID
                    folder.catalogSetRawValue = remote.catalogSet
                    folder.sortOrder = remote.sortOrder
                    folder.createdAt = remote.createdAt
                    folder.deletedAt = nil
                    stamp(folder, remote.updatedAt)
                    context.insert(folder)
                    byID[remote.id] = folder
                    result.inserted += 1
                }
            case .update:
                guard let folder = local else { continue }
                if remote.deletedAt != nil, !folder.isUserFolder, folder.isActive {
                    // A system folder is never deleted by a remote tombstone: the next push writes it back.
                    keepSetFolderActive(folder)
                    result.updated += 1
                    continue
                }
                folder.name = remote.name
                // A pull never clears the set key of a local row.
                if let set = remote.catalogSet { folder.catalogSetRawValue = set }
                folder.sortOrder = remote.sortOrder
                folder.deletedAt = remote.deletedAt
                stamp(folder, remote.updatedAt)
                if remote.deletedAt != nil { tombstone(folderID: remote.id, in: try loadMemberships()) }
                result.updated += 1
            case .softDelete(let at):
                guard let folder = local else { continue }
                if !folder.isUserFolder, folder.isActive {
                    keepSetFolderActive(folder)
                    result.softDeleted += 1
                    continue
                }
                folder.deletedAt = at
                stamp(folder, remote.updatedAt)
                tombstone(folderID: remote.id, in: try loadMemberships())
                result.softDeleted += 1
            case .acknowledge:
                if let folder = local { stamp(folder, remote.updatedAt) }
            case .insertTombstone, .keepLocal:
                break
            }
        }
        try commit(context, seen: seen)
        result.foldersChanged = result.changedAnything
        return result
    }

    func applyWords(_ rows: [ValidatedRemoteWord], linkedAt: Date? = nil) throws -> SyncApplyResult {
        guard !rows.isEmpty else { return SyncApplyResult() }
        let context = makeContext()
        var seen = SeenRows()
        // The rows' own words, plus the never-synced ones an insert may adopt.
        let sentinel = Self.relinkSentinel
        let unsynced = try context.fetch(FetchDescriptor<Word>(predicate: #Predicate<Word> { (word: Word) -> Bool in
            word.deletedAt == nil && (word.serverUpdatedAt == nil || word.serverUpdatedAt == sentinel)
        }))
        let named = try words(withIDs: Set(rows.map(\.id)), in: context)
        seen.note(unsynced)
        seen.note(named)
        var languages: [UUID: (term: String, translation: String)] = [:]
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) {
            languages[workspace.id] = (workspace.termLanguageCode, workspace.translationLanguageCode)
        }
        var byID: [UUID: Word] = [:]
        var adoptable: [String: Word] = [:]
        for word in named { if let id = word.uuid { byID[id] = word } }
        for word in unsynced {
            if let id = word.uuid { byID[id] = word }
            if word.isActive, Self.isUnsynced(word.serverUpdatedAt) {
                let key = Self.wordKey(workspaceID: word.effectiveWorkspaceID, pair: word.syncPairKey)
                if adoptable[key] == nil { adoptable[key] = word }
            }
        }
        Self.adoptionIndexBuilds += 1
        var memberships: [FolderMembership]?
        func loadMemberships() throws -> [FolderMembership] {
            if memberships == nil {
                let loaded = try context.fetch(FetchDescriptor<FolderMembership>())
                seen.note(loaded)
                memberships = loaded
            }
            return memberships ?? []
        }
        var result = SyncApplyResult()

        for remote in rows {
            let local = byID[remote.id]
            let pair = languages[remote.workspaceID] ?? (term: "pl", translation: "ru")
            switch RemoteMergePolicy.decide(local: local?.localRecordState(linkedAt: linkedAt), remote: remote) {
            case .insert:
                let key = Self.wordKey(workspaceID: remote.workspaceID, pair: Self.pairKey(remote, pair: pair))
                if let adopted = adoptable.removeValue(forKey: key) {
                    if let oldID = adopted.uuid {
                        rekeyMemberships(word: oldID, to: remote.id, in: try loadMemberships(), context: context)
                        try rekeyReviewLogs(word: oldID, to: remote.id, context: context)
                    }
                    apply(remote, to: adopted, pair: pair, keepsLocalCatalogLink: true)
                    adopted.uuid = remote.id
                    adopted.workspaceID = remote.workspaceID
                    markSynced(adopted, remote.updatedAt)
                    byID[remote.id] = adopted
                    result.adopted += 1
                } else {
                    let word = Word(entry: WordEntry(term: remote.term, translation: remote.translation,
                                                     enteredSide: remote.enteredSide),
                                    pair: LanguagePair(termCode: pair.term, translationCode: pair.translation)
                                        ?? .polishRussian,
                                    workspaceID: remote.workspaceID,
                                    createdAt: remote.createdAt, category: remote.category)
                    word.uuid = remote.id
                    apply(remote, to: word, pair: pair)
                    markSynced(word, remote.updatedAt)
                    context.insert(word)
                    byID[remote.id] = word
                    result.inserted += 1
                }
            case .update:
                guard let word = local else { continue }
                apply(remote, to: word, pair: pair)
                markSynced(word, remote.updatedAt)
                if remote.deletedAt != nil { tombstone(wordID: remote.id, in: try loadMemberships()) }
                result.updated += 1
            case .softDelete(let at):
                guard let word = local else { continue }
                word.deletedAt = at
                markSynced(word, remote.updatedAt)
                tombstone(wordID: remote.id, in: try loadMemberships())
                result.softDeleted += 1
            case .acknowledge:
                if let word = local { markSynced(word, remote.updatedAt) }
            case .insertTombstone, .keepLocal:
                break
            }
        }
        try commit(context, seen: seen)
        return result
    }

    func applyMemberships(_ rows: [ValidatedRemoteMembership], linkedAt: Date? = nil) throws -> SyncApplyResult {
        guard !rows.isEmpty else { return SyncApplyResult() }
        let context = makeContext()
        let ids = Array(Set(rows.map(\.id)))
        let found = try context.fetch(FetchDescriptor<FolderMembership>(predicate: #Predicate { ids.contains($0.id) }))
        var seen = SeenRows()
        seen.note(found)
        var byID: [UUID: FolderMembership] = [:]
        for membership in found where byID[membership.id] == nil {
            byID[membership.id] = membership
        }
        var result = SyncApplyResult()
        for remote in rows {
            let local = byID[remote.id]
            switch RemoteMergePolicy.decide(local: local?.localRecordState(linkedAt: linkedAt), remote: remote) {
            case .insert:
                let membership = FolderMembership(wordID: remote.wordID, folderID: remote.folderID,
                                                  workspaceID: remote.workspaceID, createdAt: remote.createdAt)
                membership.deletedAt = nil
                stamp(membership, remote.updatedAt)
                context.insert(membership)
                byID[remote.id] = membership
                result.inserted += 1
            case .update:
                guard let membership = local else { continue }
                membership.deletedAt = remote.deletedAt
                stamp(membership, remote.updatedAt)
                result.updated += 1
            case .softDelete(let at):
                guard let membership = local else { continue }
                membership.deletedAt = at
                stamp(membership, remote.updatedAt)
                result.softDeleted += 1
            case .acknowledge:
                if let membership = local { stamp(membership, remote.updatedAt) }
            case .insertTombstone, .keepLocal:
                break
            }
        }
        try commit(context, seen: seen)
        return result
    }

    /// Study days never go through `RemoteMergePolicy`: values always merge (plan done OR, counters max),
    /// so no side can lose a day. A row stays dirty (and pushes) while the merge holds more than the
    /// server's row. A remote tombstone or revival applies only to a clean (or re-link sentinel) row.
    func applyStudyDays(_ rows: [ValidatedRemoteStudyDay]) throws -> SyncApplyResult {
        guard !rows.isEmpty else { return SyncApplyResult() }
        let context = makeContext()
        var seen = SeenRows()
        let days = try context.fetch(FetchDescriptor<StudyDay>())
        seen.note(days)
        var byDay: [String: StudyDay] = [:]
        for row in days where byDay[row.day] == nil { byDay[row.day] = row }
        var result = SyncApplyResult()
        let at = now()
        for remote in rows {
            let name = remote.day.string
            guard let local = byDay[name] else {
                let row = StudyDay(day: name, values: remote.values, createdAt: remote.createdAt)
                row.deletedAt = remote.deletedAt
                stamp(row, remote.updatedAt)
                context.insert(row)
                byDay[name] = row
                result.inserted += 1
                continue
            }
            let clean = !local.isSyncDirty || local.serverUpdatedAt == Self.relinkSentinel
            let deletedAt = clean ? remote.deletedAt : local.deletedAt
            let merged = local.values.merged(with: remote.values)
            let changed = merged != local.values || deletedAt != local.deletedAt
            local.apply(merged)
            local.deletedAt = deletedAt
            local.createdAt = min(local.createdAt, remote.createdAt)
            if merged == remote.values, deletedAt == remote.deletedAt {
                stamp(local, remote.updatedAt)
            } else {
                local.updatedAt = at
            }
            if changed { result.updated += 1 }
        }
        try commit(context, seen: seen)
        return result
    }

    /// The server's merged rows echoed for a push: raises local values to them, without touching the
    /// timestamps (the ack that follows stamps the row clean if it was not edited meanwhile).
    @discardableResult
    func mergeStudyDayEcho(_ rows: [ValidatedRemoteStudyDay]) throws -> Bool {
        let context = makeContext()
        var seen = SeenRows()
        let days = try context.fetch(FetchDescriptor<StudyDay>())
        seen.note(days)
        var byDay: [String: StudyDay] = [:]
        for row in days where byDay[row.day] == nil { byDay[row.day] = row }
        var changed = false
        for remote in rows {
            guard let local = byDay[remote.day.string] else { continue }
            let merged = local.values.merged(with: remote.values)
            guard merged != local.values else { continue }
            local.apply(merged)
            changed = true
        }
        if changed { try commit(context, seen: seen) }
        return changed
    }

    private func stamp(_ day: StudyDay, _ serverTime: Date) {
        day.updatedAt = serverTime
        day.serverUpdatedAt = serverTime
    }

    private static func isUnsynced(_ serverUpdatedAt: Date?) -> Bool {
        serverUpdatedAt == nil || serverUpdatedAt == relinkSentinel
    }

    /// A set key is part of the key, so a user folder is never adopted as a set or the reverse.
    private static func folderKey(workspaceID: UUID, name: String, catalogSet: String?) -> String {
        workspaceID.uuidString + "\u{1F}" + (catalogSet ?? "") + "\u{1F}" + FolderStore.nameKey(name)
    }

    private static func wordKey(workspaceID: UUID, pair: String) -> String {
        workspaceID.uuidString + "\u{1F}" + pair
    }

    /// Normalized (polish = term, russian = translation) pair of the stored form, as `Word.syncPairKey`.
    private static func pairKey(_ remote: ValidatedRemoteWord, pair: (term: String, translation: String)) -> String {
        Word.normalizedText(LanguageCodes.storedForm(remote.term, language: pair.term)) + "\u{1F}"
            + Word.normalizedText(LanguageCodes.storedForm(remote.translation, language: pair.translation))
    }

    /// Remote content onto a local word (text keeps the per-language case rule).
    private func apply(_ remote: ValidatedRemoteWord, to word: Word, pair: (term: String, translation: String),
                       keepsLocalCatalogLink: Bool = false) {
        let now = self.now()
        // An adopted local word keeps its own catalog link when the server row has none.
        if remote.catalogEntryID != nil || !keepsLocalCatalogLink { word.catalogEntryID = remote.catalogEntryID }
        word.term = LanguageCodes.storedForm(remote.term, language: pair.term)
        word.translation = LanguageCodes.storedForm(remote.translation, language: pair.translation)
        word.categoryRawValue = remote.category.rawValue
        word.sourceLanguageCode = remote.enteredSide == .term ? pair.term : pair.translation
        word.deletedAt = remote.deletedAt
        word.easeFactor = remote.easeFactor
        word.intervalDays = remote.intervalDays
        word.repetitions = remote.repetitions
        word.dueDate = remote.dueDate
        word.lastReviewGradeRawValue = remote.lastReviewGrade?.rawValue
        word.knowledgeTier = remote.knowledgeTier
        word.consecutiveSoftMisses = remote.consecutiveSoftMisses
        word.lapseCount = remote.lapseCount
        // Tier and counter come from the same validated row, so they are consistent.
        word.gameTierQuarters = remote.gameTierQuarters
        word.gameTierBase = remote.gameTierBase
        // Clamp corrupt or foreign schedules like the launch normalizer. Callers mark the row
        // synced right after, so the clamp never makes it dirty.
        if let fixed = ScheduleNormalizer.normalized(SRSState(word: word), uuid: word.uuid, now: now) {
            fixed.write(to: word)
        }
        // The remote FSRS block, or one derived from the schedule just written (a row nobody has
        // reviewed since the FSRS migration); the derivation is the same on every device.
        var state = SRSState(word: word)
        state.memory = remote.fsrs ?? FSRSMigration.derive(from: state, now: now)
        state.writeFSRS(to: word)
    }

    private func markSynced(_ word: Word, _ serverTime: Date) {
        word.updatedAt = serverTime
        word.serverUpdatedAt = serverTime
    }

    /// A remote tombstone of an auto set folder is ignored: the row stays active and becomes dirty
    /// (`updatedAt = now`), so the next push writes `deleted_at = null` back. Memberships and words
    /// are untouched.
    private func keepSetFolderActive(_ folder: WordFolder) {
        folder.updatedAt = now()
    }

    private func stamp(_ folder: WordFolder, _ serverTime: Date) {
        folder.updatedAt = serverTime
        folder.serverUpdatedAt = serverTime
    }

    private func stamp(_ workspace: Workspace, _ serverTime: Date) {
        workspace.updatedAt = serverTime
        workspace.serverUpdatedAt = serverTime
    }

    private func stamp(_ membership: FolderMembership, _ serverTime: Date) {
        membership.updatedAt = serverTime
        membership.serverUpdatedAt = serverTime
    }

    /// A pulled folder tombstone tombstones the folder's active memberships, like a local
    /// `FolderStore.delete`; they become dirty and push. Words are never deleted.
    private func tombstone(folderID: UUID, in memberships: [FolderMembership]) {
        let stamp = now()
        for membership in memberships where membership.folderID == folderID && membership.isActive {
            membership.markDeleted(now: stamp)
        }
    }

    /// A pulled word tombstone tombstones the word's active memberships, mirroring folder deletion.
    private func tombstone(wordID: UUID, in memberships: [FolderMembership]) {
        let stamp = now()
        for membership in memberships where membership.wordID == wordID && membership.isActive {
            membership.markDeleted(now: stamp)
        }
    }

    /// Adoption re-keyed a folder: its memberships follow (new id, dirty).
    private func rekeyMemberships(folder oldID: UUID, to newID: UUID, in memberships: [FolderMembership],
                                  context: ModelContext) {
        guard oldID != newID else { return }
        rekey(memberships.filter { $0.folderID == oldID }, all: memberships, context: context) {
            ($0.wordID, newID)
        }
    }

    /// Adoption re-keyed a word: its memberships follow (new id, dirty).
    private func rekeyMemberships(word oldID: UUID, to newID: UUID, in memberships: [FolderMembership],
                                  context: ModelContext) {
        guard oldID != newID else { return }
        rekey(memberships.filter { $0.wordID == oldID }, all: memberships, context: context) {
            (newID, $0.folderID)
        }
    }

    /// Adoption re-keyed a word: its not yet uploaded log entries follow. Uploaded entries are
    /// immutable and keep the old id.
    private func rekeyReviewLogs(word oldID: UUID, to newID: UUID, context: ModelContext) throws {
        guard oldID != newID else { return }
        let pending = try context.fetch(FetchDescriptor<ReviewLogEntry>(
            predicate: #Predicate { $0.wordID == oldID && $0.uploadedAt == nil }))
        for entry in pending { entry.wordID = newID }
    }

    private func rekey(_ moving: [FolderMembership], all memberships: [FolderMembership], context: ModelContext,
                       target: (FolderMembership) -> (wordID: UUID, folderID: UUID)) {
        let stamp = now()
        var taken = Set(memberships.map(\.id))
        for membership in moving {
            let (wordID, folderID) = target(membership)
            let newID = MembershipID.make(wordID: wordID, folderID: folderID)
            taken.remove(membership.id)
            if taken.contains(newID) {
                // The target membership already exists: the duplicate row goes (membership rows only).
                context.delete(membership)
                continue
            }
            membership.wordID = wordID
            membership.folderID = folderID
            membership.id = newID
            membership.serverUpdatedAt = nil
            membership.updatedAt = stamp
            taken.insert(newID)
        }
    }

    // MARK: Push

    func pendingWorkspaces(ownerID: UUID, now: Date, excluding: Set<UUID>) throws -> PendingBatch<RemoteWorkspaceUpsert> {
        // The predicate is a superset of `isSyncDirty` (a clean row has equal times); the filter is exact.
        let workspaces = try makeContext().fetch(FetchDescriptor<Workspace>(predicate: #Predicate<Workspace> { (row: Workspace) -> Bool in
            row.serverUpdatedAt == nil || row.updatedAt == nil || row.serverUpdatedAt != row.updatedAt
        }))
            .filter { $0.isSyncDirty && !excluding.contains($0.id) }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        var batch = PendingBatch<RemoteWorkspaceUpsert>()
        for workspace in workspaces {
            let record = RemoteWorkspaceRecord(
                id: workspace.id, userID: ownerID, termLanguage: workspace.termLanguageCode,
                translationLanguage: workspace.translationLanguageCode, sortOrder: workspace.sortOrder,
                createdAt: workspace.createdAt, updatedAt: now, deletedAt: workspace.deletedAt,
                dailyMinutes: workspace.dailyMinutes, catalogTopics: workspace.catalogTopicIDs)
            do {
                let valid = try RemoteRecordValidator.validate(record, ownerID: ownerID, now: now)
                batch.rows.append(PendingRow(
                    id: workspace.id, snapshot: workspace.lastModifiedAt,
                    payload: RemoteWorkspaceUpsert(
                        id: valid.id, userID: ownerID, termLanguage: valid.termLanguage,
                        translationLanguage: valid.translationLanguage, sortOrder: valid.sortOrder,
                        createdAt: valid.createdAt, deletedAt: valid.deletedAt,
                        dailyMinutes: valid.dailyMinutes, catalogTopics: valid.catalogTopicIDs)))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    /// Known ids once per push phase: workspaces and folders in full, words only for the dirty
    /// memberships (the only rows that look words up). Backfills missing word uuids first.
    func pushPreparation() throws -> KnownRemoteIDs {
        let context = makeContext()
        // Duplicate-uuid repair stays at launch; only missing uuids are assigned per cycle.
        if try context.fetchCount(FetchDescriptor<Word>(predicate: #Predicate { $0.uuid == nil })) > 0 {
            _ = try WordIdentityBackfill.assignMissing(in: makeContext(), rollbackOnFailure: true)
        }
        var known = KnownRemoteIDs()
        known.workspaceIDs = Set(try context.fetch(FetchDescriptor<Workspace>()).map(\.id))
        for folder in try context.fetch(FetchDescriptor<WordFolder>()) {
            known.folders[folder.id] = folder.effectiveWorkspaceID
        }
        // shortcut: memberships dirtied after this point are skipped this cycle (unknown_reference) and retried next.
        let wordIDs = Set(try dirtyMemberships(in: context).map(\.wordID))
        for word in try words(withIDs: wordIDs, in: context) {
            if let id = word.uuid { known.words[id] = word.effectiveWorkspaceID }
        }
        return known
    }

    func pendingFolders(ownerID: UUID, now: Date, excluding: Set<UUID>,
                        known: KnownRemoteIDs? = nil) throws -> PendingBatch<RemoteFolderUpsert> {
        let context = makeContext()
        let known = try known ?? knownIDs()
        let folders = try context.fetch(FetchDescriptor<WordFolder>(predicate: #Predicate<WordFolder> { (row: WordFolder) -> Bool in
            row.serverUpdatedAt == nil || row.updatedAt == nil || row.serverUpdatedAt != row.updatedAt
        }))
            .filter { $0.isSyncDirty && !excluding.contains($0.id) }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        var batch = PendingBatch<RemoteFolderUpsert>()
        for folder in folders {
            let record = RemoteFolderRecord(id: folder.id, userID: ownerID, workspaceID: folder.effectiveWorkspaceID,
                                            name: folder.name, sortOrder: folder.sortOrder,
                                            createdAt: folder.createdAt, updatedAt: now, deletedAt: folder.deletedAt,
                                            catalogSet: folder.catalogSetRawValue)
            do {
                let valid = try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: now)
                batch.rows.append(PendingRow(
                    id: folder.id, snapshot: folder.lastModifiedAt,
                    payload: RemoteFolderUpsert(id: valid.id, userID: ownerID, workspaceID: valid.workspaceID,
                                                name: valid.name, sortOrder: valid.sortOrder,
                                                createdAt: valid.createdAt, deletedAt: valid.deletedAt,
                                                catalogSet: valid.catalogSet)))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    func pendingWords(ownerID: UUID, now: Date, excluding: Set<UUID>,
                      known: KnownRemoteIDs? = nil) throws -> PendingBatch<RemoteWordUpsert> {
        let context = makeContext()
        let known = try known ?? { () throws -> KnownRemoteIDs in
            _ = try WordIdentityBackfill.assignMissing(in: context, rollbackOnFailure: true)
            return try knownIDs()
        }()
        var languages: [UUID: WorkspaceContext] = [:]
        for workspace in try context.fetch(FetchDescriptor<Workspace>()) {
            languages[workspace.id] = WorkspaceContext(id: workspace.id, termCode: workspace.termLanguageCode,
                                                       translationCode: workspace.translationLanguageCode)
        }
        let words = try context.fetch(FetchDescriptor<Word>(predicate: #Predicate<Word> { (row: Word) -> Bool in
            row.serverUpdatedAt == nil || row.updatedAt == nil || row.serverUpdatedAt != row.updatedAt
        }))
            .filter { word in word.uuid.map { word.isSyncDirty && !excluding.contains($0) } ?? false }
            .sorted { ($0.createdAt, $0.uuid?.uuidString ?? "") < ($1.createdAt, $1.uuid?.uuidString ?? "") }
        let latestDue = now.addingTimeInterval(SRSEngine.maxIntervalDays * 86_400)
        var batch = PendingBatch<RemoteWordUpsert>()
        for word in words {
            guard let id = word.uuid else { continue }
            // Outgoing schedules are clamped on the wire only; the local row is untouched.
            let ease = word.easeFactor.isFinite ? word.easeFactor : 2.5
            let interval = word.intervalDays.isFinite ? word.intervalDays : 0
            let tierRange = KnowledgeProgressService.minimumTier...KnowledgeProgressService.maximumTier
            let gameTier = RemoteRecordValidator.validGameTier(quarters: word.gameTierQuarters,
                                                               base: word.gameTierBase)
            let memory = FSRSMigration.effective(SRSState(word: word), now: now)
            // An unknown side code pushes `term`.
            let side = languages[word.effectiveWorkspaceID].map { word.enteredSide(in: $0) } ?? .term
            let record = RemoteWordRecord(
                id: id, userID: ownerID, workspaceID: word.effectiveWorkspaceID, term: word.term,
                translation: word.translation, enteredSide: side.rawValue,
                category: word.category.stableID,
                createdAt: word.createdAt, updatedAt: now, deletedAt: word.deletedAt,
                easeFactor: min(SRSEngine.maxEaseFactor, max(SRSEngine.minEaseFactor, ease)),
                intervalDays: min(SRSEngine.maxIntervalDays, max(0, interval)),
                repetitions: max(0, word.repetitions),
                dueDate: min(word.dueDate, latestDue),
                lastReviewGrade: word.lastReviewGradeRawValue.flatMap { ReviewGrade(rawValue: $0)?.rawValue },
                knowledgeTier: word.knowledgeTier.flatMap { tierRange.contains($0) ? $0 : nil },
                consecutiveSoftMisses: max(0, word.consecutiveSoftMisses),
                lapseCount: max(0, word.lapseCount),
                gameTierQuarters: gameTier.0, gameTierBase: gameTier.1,
                fsrsState: memory.state, fsrsStability: memory.stability, fsrsDifficulty: memory.difficulty,
                fsrsLearningStep: memory.learningStep, fsrsLastReview: memory.lastReviewedAt,
                catalogEntryID: word.catalogEntryID)
            do {
                let valid = try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: now)
                batch.rows.append(PendingRow(
                    id: id, snapshot: word.lastModifiedAt,
                    payload: RemoteWordUpsert(
                        id: valid.id, userID: ownerID, workspaceID: valid.workspaceID, term: valid.term,
                        translation: valid.translation, enteredSide: valid.enteredSide.rawValue,
                        category: valid.category.stableID, createdAt: valid.createdAt,
                        deletedAt: valid.deletedAt, easeFactor: valid.easeFactor,
                        intervalDays: valid.intervalDays, repetitions: valid.repetitions, dueDate: valid.dueDate,
                        lastReviewGrade: valid.lastReviewGrade?.rawValue, knowledgeTier: valid.knowledgeTier,
                        consecutiveSoftMisses: valid.consecutiveSoftMisses, lapseCount: valid.lapseCount,
                        gameTierQuarters: valid.gameTierQuarters, gameTierBase: valid.gameTierBase,
                        fsrsState: record.fsrsState, fsrsStability: record.fsrsStability,
                        fsrsDifficulty: record.fsrsDifficulty, fsrsLearningStep: record.fsrsLearningStep ?? 0,
                        fsrsLastReview: record.fsrsLastReview, catalogEntryID: valid.catalogEntryID)))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    func pendingStudyDays(ownerID: UUID, now: Date, excluding: Set<UUID>) throws -> PendingBatch<RemoteStudyDayUpsert> {
        let days = try makeContext().fetch(FetchDescriptor<StudyDay>(predicate: #Predicate<StudyDay> { (row: StudyDay) -> Bool in
            row.serverUpdatedAt == nil || row.updatedAt == nil || row.serverUpdatedAt != row.updatedAt
        }))
            .filter { $0.isSyncDirty && !excluding.contains($0.id) }
            .sorted { ($0.day, $0.id.uuidString) < ($1.day, $1.id.uuidString) }
        var batch = PendingBatch<RemoteStudyDayUpsert>()
        for day in days {
            let record = RemoteStudyDayRecord(
                id: day.id, userID: ownerID, day: day.day, planDone: day.planDone, newWords: day.newWords,
                reviewedWords: day.reviewedWords, gamesFinished: day.gamesFinished, createdAt: day.createdAt,
                updatedAt: now, deletedAt: day.deletedAt)
            do {
                _ = try RemoteRecordValidator.validate(record, ownerID: ownerID, now: now)
                batch.rows.append(PendingRow(
                    id: day.id, snapshot: day.lastModifiedAt,
                    payload: RemoteStudyDayUpsert(
                        id: day.id, userID: ownerID, day: day.day, planDone: day.planDone, newWords: day.newWords,
                        reviewedWords: day.reviewedWords, gamesFinished: day.gamesFinished,
                        createdAt: day.createdAt, deletedAt: day.deletedAt)))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    /// Log entries not yet uploaded, oldest first. Invalid rows are counted and stay local.
    func pendingReviewLogs(ownerID: UUID, now: Date) throws -> PendingBatch<RemoteReviewLogInsert> {
        let entries = try makeContext().fetch(FetchDescriptor<ReviewLogEntry>(
            predicate: #Predicate { $0.uploadedAt == nil }))
            .sorted { ($0.reviewedAt, $0.id.uuidString) < ($1.reviewedAt, $1.id.uuidString) }
        var batch = PendingBatch<RemoteReviewLogInsert>()
        for entry in entries {
            let row = RemoteReviewLogInsert(
                id: entry.id, userID: ownerID, workspaceID: entry.workspaceID, wordID: entry.wordID,
                reviewedAt: entry.reviewedAt, rating: entry.ratingRawValue, mode: entry.modeRawValue,
                affectsSchedule: entry.affectsSchedule, elapsedDays: entry.elapsedDays,
                intervalDaysBefore: entry.intervalDaysBefore, intervalDaysAfter: entry.intervalDaysAfter,
                dueBefore: entry.dueBefore, dueAfter: entry.dueAfter, stateBefore: entry.stateBefore,
                stateAfter: entry.stateAfter, stabilityBefore: entry.stabilityBefore,
                stabilityAfter: entry.stabilityAfter, difficultyBefore: entry.difficultyBefore,
                difficultyAfter: entry.difficultyAfter, lastReviewedBefore: entry.lastReviewedAtBefore)
            do {
                try RemoteRecordValidator.validate(row, ownerID: ownerID, now: now)
                batch.rows.append(PendingRow(id: entry.id, snapshot: entry.reviewedAt, payload: row))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    /// Dirty memberships. A membership whose word or folder is held, rejected this session or not
    /// yet synced stays dirty and is not sent (the server's foreign key would reject it).
    func pendingMemberships(ownerID: UUID, now: Date, excluding: Set<UUID>, rejected: Set<UUID> = [],
                            known: KnownRemoteIDs? = nil) throws -> PendingBatch<RemoteMembershipUpsert> {
        let context = makeContext()
        let blocked = excluding.union(rejected)
        let dirty = try dirtyMemberships(in: context).filter {
            !blocked.contains($0.wordID) && !blocked.contains($0.folderID) && !blocked.contains($0.id)
        }
        guard !dirty.isEmpty else { return PendingBatch<RemoteMembershipUpsert>() }
        let known = try known ?? knownIDs()
        var syncedWords = Set<UUID>()
        for word in try words(withIDs: Set(dirty.map(\.wordID)), in: context) {
            if let id = word.uuid, !Self.isUnsynced(word.serverUpdatedAt) { syncedWords.insert(id) }
        }
        var syncedFolders = Set<UUID>()
        for folder in try folders(withIDs: Set(dirty.map(\.folderID)), in: context)
        where !Self.isUnsynced(folder.serverUpdatedAt) {
            syncedFolders.insert(folder.id)
        }
        let memberships = dirty
            .filter { syncedWords.contains($0.wordID) && syncedFolders.contains($0.folderID) }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        var batch = PendingBatch<RemoteMembershipUpsert>()
        for membership in memberships {
            let record = RemoteMembershipRecord(userID: ownerID, workspaceID: membership.workspaceID,
                                                wordID: membership.wordID, folderID: membership.folderID,
                                                createdAt: membership.createdAt, updatedAt: now,
                                                deletedAt: membership.deletedAt)
            do {
                let valid = try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: now)
                batch.rows.append(PendingRow(
                    id: membership.id, snapshot: membership.lastModifiedAt,
                    payload: RemoteMembershipUpsert(userID: ownerID, workspaceID: valid.workspaceID,
                                                    wordID: valid.wordID, folderID: valid.folderID,
                                                    createdAt: valid.createdAt, deletedAt: valid.deletedAt)))
            } catch {
                batch.invalid[Self.reason(for: error), default: 0] += 1
            }
        }
        return batch
    }

    /// Records server acks: only rows still equal to the snapshot take the server time.
    /// Memberships are keyed by `MembershipID`.
    func markPushed(_ acks: [RemoteAck], snapshots: [UUID: Date], kind: SyncKind) throws {
        guard !acks.isEmpty else { return }
        let context = makeContext()
        var seen = SeenRows()
        let ids = Set(acks.map(\.id))
        let idList = Array(ids)
        var changed = false
        switch kind {
        case .words:
            var byID: [UUID: Word] = [:]
            let words = try words(withIDs: ids, in: context)
            seen.note(words)
            for word in words {
                if let id = word.uuid { byID[id] = word }
            }
            for ack in acks {
                guard let word = byID[ack.id], let snapshot = snapshots[ack.id],
                      word.lastModifiedAt == snapshot else { continue }
                markSynced(word, ack.updatedAt)
                changed = true
            }
        case .folders:
            var byID: [UUID: WordFolder] = [:]
            let folders = try context.fetch(FetchDescriptor<WordFolder>())
            seen.note(folders)
            for folder in folders { byID[folder.id] = folder }
            for ack in acks {
                guard let folder = byID[ack.id], let snapshot = snapshots[ack.id],
                      folder.lastModifiedAt == snapshot else { continue }
                stamp(folder, ack.updatedAt)
                changed = true
            }
        case .workspaces:
            var byID: [UUID: Workspace] = [:]
            let workspaces = try context.fetch(FetchDescriptor<Workspace>())
            seen.note(workspaces)
            for workspace in workspaces { byID[workspace.id] = workspace }
            for ack in acks {
                guard let workspace = byID[ack.id], let snapshot = snapshots[ack.id],
                      workspace.lastModifiedAt == snapshot else { continue }
                stamp(workspace, ack.updatedAt)
                changed = true
            }
        case .reviewLogs:
            var byID: [UUID: ReviewLogEntry] = [:]
            let entries = try context.fetch(FetchDescriptor<ReviewLogEntry>(predicate: #Predicate { idList.contains($0.id) }))
            for entry in entries { byID[entry.id] = entry }
            for ack in acks {
                guard let entry = byID[ack.id], let snapshot = snapshots[ack.id],
                      entry.reviewedAt == snapshot else { continue }
                entry.uploadedAt = ack.updatedAt
                changed = true
            }
        case .studyDays:
            var byID: [UUID: StudyDay] = [:]
            let days = try context.fetch(FetchDescriptor<StudyDay>())
            seen.note(days)
            for day in days { byID[day.id] = day }
            for ack in acks {
                guard let day = byID[ack.id], let snapshot = snapshots[ack.id],
                      day.lastModifiedAt == snapshot else { continue }
                stamp(day, ack.updatedAt)
                changed = true
            }
        case .memberships:
            var byID: [UUID: FolderMembership] = [:]
            let memberships = try context.fetch(FetchDescriptor<FolderMembership>(predicate: #Predicate { idList.contains($0.id) }))
            seen.note(memberships)
            for membership in memberships { byID[membership.id] = membership }
            for ack in acks {
                guard let membership = byID[ack.id], let snapshot = snapshots[ack.id],
                      membership.lastModifiedAt == snapshot else { continue }
                stamp(membership, ack.updatedAt)
                changed = true
            }
        }
        if changed { try commit(context, seen: seen) }
    }

    static func reason(for error: Error) -> String {
        switch error as? RemoteRecordError {
        case .invalidID: "invalid_id"
        case .foreignOwner: "foreign_owner"
        case .invalidText: "invalid_text"
        case .invalidLanguage: "invalid_language"
        case .unsupportedLanguage: "unsupported_language"
        case .invalidCategory: "invalid_category"
        case .unsupportedCategory: "unsupported_category"
        case .invalidPlan: "invalid_plan"
        case .unknownWorkspace: "unknown_workspace"
        case .invalidSide: "invalid_side"
        case .unknownReference: "unknown_reference"
        case .invalidDate: "invalid_date"
        case .invalidSchedule: "invalid_schedule"
        case .invalidCatalogEntry: "catalog_entry"
        case nil: "invalid_row"
        }
    }
}
