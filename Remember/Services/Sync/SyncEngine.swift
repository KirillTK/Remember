import Foundation

enum SyncEngineError: Error, Equatable {
    /// `run` was asked to sync an account the local data is not linked to.
    case notLinked
    /// The server returned a row of another account: the whole response is untrustworthy.
    case untrustedResponse
}

struct SyncReport: Equatable, Sendable {
    /// Rows a pull inserted, updated, soft-deleted or adopted.
    var pulled = 0
    /// Rows the server acknowledged.
    var pushed = 0
    /// Skipped rows per reason name (no ids, no text).
    var skipped: [String: Int] = [:]
    var workspacesChanged = false
    var foldersChanged = false
    var membershipsChanged = false
    var studyDaysChanged = false
    var vocabularyChanged = false
}

/// One sync cycle: pull workspaces, folders, words and memberships (the foreign-key order), then
/// push them in the same order (plan S5-S9, S14). Foundation and SwiftData only; the transport is `SyncRemote`. No logging
/// and no UI: `SyncStore` owns triggers, status and logs.
@MainActor
final class SyncEngine {
    static let pageSize = 500
    static let pushBatchSize = 200
    /// Bump when this build can read rows an older build skipped: cursors and held ids reset.
    static let capabilityVersion = 2
    static let overlapMillis: Int64 = 60_000

    struct RowVersion: Hashable {
        let id: UUID
        let modifiedAt: Date
    }

    private let remote: any SyncRemote
    private let local: SwiftDataSyncStore
    private let state: any SyncStateRepository
    private let now: () -> Date

    /// Rows the server permanently rejected this session; not retried until edited or relaunch.
    private(set) var rejected: Set<RowVersion> = []
    /// Called once per cycle, right before the first pulled rows are applied to SwiftData.
    /// `SyncStore` uses it to silence achievement banners for unlocks caused by pulled words.
    var willApplyPulledRows: (() -> Void)?
    /// Called once per cycle, after the workspace pull finished (the phase-4 gate input).
    var onWorkspacesPulled: (() -> Void)?
    private var announcedPull = false

    init(remote: any SyncRemote, local: SwiftDataSyncStore, state: any SyncStateRepository,
         now: @escaping () -> Date = { .now }) {
        self.remote = remote
        self.local = local
        self.state = state
        self.now = now
    }

    var linkedAccountID: UUID? { state.load().linkedAccountID }

    /// Links local data to `accountID`: per-row state is reset and the cursors are cleared.
    /// `importing`: the user chose «Import», so live guest workspaces survive an account tombstone for one cycle.
    func link(to accountID: UUID, importing: Bool = false) throws {
        let guest = try local.prepareLink()
        try state.save(SyncState(linkedAccountID: accountID, capabilityVersion: Self.capabilityVersion,
                                 linkedAt: now(), importedWorkspaceIDs: importing ? guest : []))
    }

    func localSummary() throws -> (activeWords: Int, fullySynced: Bool) {
        let summary = try local.localSummary()
        return (summary.activeWords, summary.fullySynced && state.load().linkedAccountID != nil)
    }

    /// Replaces all local data and links to `accountID` with a fresh state. False: unsynced rows and not allowed.
    func replaceLocal(linkingTo accountID: UUID, allowingUnsynced: Bool) throws -> Bool {
        guard try local.replaceAllLocalData(allowingUnsynced: allowingUnsynced) else { return false }
        try state.save(SyncState(linkedAccountID: accountID, capabilityVersion: Self.capabilityVersion,
                                 linkedAt: now()))
        return true
    }

    func run(ownerID: UUID) async throws -> SyncReport {
        var current = state.load()
        guard current.linkedAccountID == ownerID else { throw SyncEngineError.notLinked }
        announcedPull = false
        // The link this cycle started under: a cycle that outlives its link (sign-out, another
        // account, a re-link) must never write over the newer one.
        let link = current
        if current.capabilityVersion < Self.capabilityVersion {
            current.capabilityVersion = Self.capabilityVersion
            current.workspacesCursor = nil
            current.foldersCursor = nil
            current.wordsCursor = nil
            current.membershipsCursor = nil
            current.studyDaysCursor = nil
            current.heldIDs = []
            try persist(current, startedUnder: link)
        }
        var report = SyncReport()
        try await pullWorkspaces(ownerID: ownerID, state: &current, link: link, report: &report)
        onWorkspacesPulled?()
        try await pullFolders(ownerID: ownerID, state: &current, link: link, report: &report)
        try await pullWords(ownerID: ownerID, state: &current, link: link, report: &report)
        try await pullMemberships(ownerID: ownerID, state: &current, link: link, report: &report)
        try await pullStudyDays(ownerID: ownerID, state: &current, link: link, report: &report)
        let known = try await local.pushPreparation()
        try await pushWorkspaces(ownerID: ownerID, state: current, report: &report)
        try await pushFolders(ownerID: ownerID, state: current, known: known, report: &report)
        try await pushWords(ownerID: ownerID, state: current, known: known, report: &report)
        try await pushMemberships(ownerID: ownerID, state: current, known: known, report: &report)
        try await pushStudyDays(ownerID: ownerID, state: &current, report: &report)
        try await pushReviewLogs(ownerID: ownerID, report: &report)
        current.lastSyncedAt = now()
        current.importedWorkspaceIDs = []
        try persist(current, startedUnder: link)
        return report
    }

    /// Saves only what the cycle owns (capability, cursors, held ids, last sync time) onto the
    /// freshly loaded state, and refuses (as a cancellation) if the link changed meanwhile.
    private func persist(_ owned: SyncState, startedUnder link: SyncState) throws {
        try Task.checkCancellation()
        var fresh = state.load()
        guard fresh.linkedAccountID == link.linkedAccountID, fresh.linkedAt == link.linkedAt else {
            throw CancellationError()
        }
        fresh.capabilityVersion = owned.capabilityVersion
        fresh.workspacesCursor = owned.workspacesCursor
        fresh.foldersCursor = owned.foldersCursor
        fresh.wordsCursor = owned.wordsCursor
        fresh.membershipsCursor = owned.membershipsCursor
        fresh.studyDaysCursor = owned.studyDaysCursor
        fresh.lastSyncedAt = owned.lastSyncedAt
        fresh.heldIDs = owned.heldIDs
        fresh.importedWorkspaceIDs = owned.importedWorkspaceIDs
        try state.save(fresh)
    }

    private func announcePullOnce() {
        guard !announcedPull else { return }
        announcedPull = true
        willApplyPulledRows?()
    }

    // MARK: Pull

    private func pullWorkspaces(ownerID: UUID, state current: inout SyncState, link: SyncState,
                                report: inout SyncReport) async throws {
        var fetchFrom = current.workspacesCursor?.overlapping(by: Self.overlapMillis)
        while true {
            let page = try await remote.fetchWorkspaces(ownerID: ownerID, after: fetchFrom, limit: Self.pageSize)
            try Task.checkCancellation()
            let at = now()
            var valid: [ValidatedRemoteWorkspace] = []
            var skippedIDs: [UUID] = []
            for record in page {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    report.skipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                    skippedIDs.append(record.id)
                }
            }
            if !valid.isEmpty { announcePullOnce() }
            let result = try await local.applyWorkspaces(valid, linkedAt: current.linkedAt,
                                                       reviving: current.importedWorkspaceIDs)
            report.pulled += result.inserted + result.updated + result.softDeleted + result.adopted
            if result.changedAnything {
                report.workspacesChanged = true
                report.vocabularyChanged = true
            }
            hold(skippedIDs, applied: valid.map(\.id), in: &current)
            if let last = page.last {
                let cursor = SyncCursor(updatedAt: last.updatedAt, id: last.id)
                fetchFrom = cursor
                current.workspacesCursor = Self.later(current.workspacesCursor, cursor)
            }
            try persist(current, startedUnder: link)
            guard page.count >= Self.pageSize else { return }
            try Task.checkCancellation()
        }
    }

    private func pullFolders(ownerID: UUID, state current: inout SyncState, link: SyncState,
                             report: inout SyncReport) async throws {
        var fetchFrom = current.foldersCursor?.overlapping(by: Self.overlapMillis)
        let known = try await local.knownIDs()
        while true {
            let page = try await remote.fetchFolders(ownerID: ownerID, after: fetchFrom, limit: Self.pageSize)
            try Task.checkCancellation()
            let at = now()
            var valid: [ValidatedRemoteFolder] = []
            var skippedIDs: [UUID] = []
            for record in page {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    report.skipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                    skippedIDs.append(record.id)
                }
            }
            if !valid.isEmpty { announcePullOnce() }
            let result = try await local.applyFolders(valid, linkedAt: current.linkedAt)
            report.pulled += result.inserted + result.updated + result.softDeleted + result.adopted
            if result.foldersChanged {
                report.foldersChanged = true
                report.vocabularyChanged = true
            }
            hold(skippedIDs, applied: valid.map(\.id), in: &current)
            if let last = page.last {
                let cursor = SyncCursor(updatedAt: last.updatedAt, id: last.id)
                fetchFrom = cursor
                current.foldersCursor = Self.later(current.foldersCursor, cursor)
            }
            try persist(current, startedUnder: link)
            guard page.count >= Self.pageSize else { return }
            try Task.checkCancellation()
        }
    }

    private func pullWords(ownerID: UUID, state current: inout SyncState, link: SyncState,
                           report: inout SyncReport) async throws {
        var fetchFrom = current.wordsCursor?.overlapping(by: Self.overlapMillis)
        let known = try await local.knownIDs()
        while true {
            let page = try await remote.fetchWords(ownerID: ownerID, after: fetchFrom, limit: Self.pageSize)
            try Task.checkCancellation()
            let at = now()
            var valid: [ValidatedRemoteWord] = []
            var skippedIDs: [UUID] = []
            for record in page {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    report.skipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                    skippedIDs.append(record.id)
                }
            }
            if !valid.isEmpty { announcePullOnce() }
            let result = try await local.applyWords(valid, linkedAt: current.linkedAt)
            report.pulled += result.inserted + result.updated + result.softDeleted + result.adopted
            if result.changedAnything { report.vocabularyChanged = true }
            hold(skippedIDs, applied: valid.map(\.id), in: &current)
            if let last = page.last {
                let cursor = SyncCursor(updatedAt: last.updatedAt, id: last.id)
                fetchFrom = cursor
                current.wordsCursor = Self.later(current.wordsCursor, cursor)
            }
            try persist(current, startedUnder: link)
            guard page.count >= Self.pageSize else { return }
            try Task.checkCancellation()
        }
    }

    /// Memberships have no id: the cursor is `(updated_at, word_id, folder_id)`. A tombstone whose
    /// word or folder is unknown is skipped without holding (nothing to apply; it can never fill
    /// `heldIDs`); an active one is held by its `MembershipID`.
    private func pullMemberships(ownerID: UUID, state current: inout SyncState, link: SyncState,
                                 report: inout SyncReport) async throws {
        var fetchFrom = current.membershipsCursor?.overlapping(by: Self.overlapMillis)
        let known = try await local.knownIDs()
        while true {
            let page = try await remote.fetchMemberships(ownerID: ownerID, after: fetchFrom, limit: Self.pageSize)
            try Task.checkCancellation()
            let at = now()
            var valid: [ValidatedRemoteMembership] = []
            var held: [UUID] = []
            for record in page {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, known: known, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    if record.deletedAt != nil, error as? RemoteRecordError == .unknownReference {
                        report.skipped["orphan_tombstone", default: 0] += 1
                    } else {
                        report.skipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                        held.append(MembershipID.make(wordID: record.wordID, folderID: record.folderID))
                    }
                }
            }
            if !valid.isEmpty { announcePullOnce() }
            let result = try await local.applyMemberships(valid, linkedAt: current.linkedAt)
            report.pulled += result.inserted + result.updated + result.softDeleted + result.adopted
            if result.changedAnything {
                report.membershipsChanged = true
                report.vocabularyChanged = true
            }
            hold(held, applied: valid.map(\.id), in: &current)
            if let last = page.last {
                let cursor = SyncCursor(updatedAt: last.updatedAt, id: last.wordID, secondaryID: last.folderID)
                fetchFrom = cursor
                current.membershipsCursor = Self.later(current.membershipsCursor, cursor)
            }
            try persist(current, startedUnder: link)
            guard page.count >= Self.pageSize else { return }
            try Task.checkCancellation()
        }
    }

    /// Study days have no foreign keys and never change vocabulary: no `announcePullOnce`. Their ids are
    /// held like the other kinds' when a row is unreadable.
    private func pullStudyDays(ownerID: UUID, state current: inout SyncState, link: SyncState,
                               report: inout SyncReport) async throws {
        var fetchFrom = current.studyDaysCursor?.overlapping(by: Self.overlapMillis)
        while true {
            let page = try await remote.fetchStudyDays(ownerID: ownerID, after: fetchFrom, limit: Self.pageSize)
            try Task.checkCancellation()
            let at = now()
            var valid: [ValidatedRemoteStudyDay] = []
            var skippedIDs: [UUID] = []
            for record in page {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    report.skipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                    skippedIDs.append(record.id)
                }
            }
            let result = try await local.applyStudyDays(valid)
            report.pulled += result.inserted + result.updated + result.softDeleted + result.adopted
            if result.changedAnything { report.studyDaysChanged = true }
            hold(skippedIDs, applied: valid.map(\.id), in: &current)
            if let last = page.last {
                let cursor = SyncCursor(updatedAt: last.updatedAt, id: last.id)
                fetchFrom = cursor
                current.studyDaysCursor = Self.later(current.studyDaysCursor, cursor)
            }
            try persist(current, startedUnder: link)
            guard page.count >= Self.pageSize else { return }
            try Task.checkCancellation()
        }
    }

    /// Keyset order: `updated_at`, then `id`, then `secondaryID` (uuid text order equals Postgres' byte order).
    static func later(_ old: SyncCursor?, _ new: SyncCursor) -> SyncCursor {
        guard let old else { return new }
        if new.updatedAtMillis != old.updatedAtMillis {
            return new.updatedAtMillis > old.updatedAtMillis ? new : old
        }
        if new.id != old.id { return new.id.uuidString > old.id.uuidString ? new : old }
        // Equal millis and id: memberships fall through to the folder id (nil < any).
        guard let newSecondary = new.secondaryID else { return old }
        guard let oldSecondary = old.secondaryID else { return new }
        return newSecondary.uuidString > oldSecondary.uuidString ? new : old
    }

    private func hold(_ skipped: [UUID], applied: [UUID], in current: inout SyncState) {
        current.heldIDs.subtract(applied)
        for id in skipped where current.heldIDs.count < SyncState.maxHeldIDs {
            current.heldIDs.insert(id)
        }
    }

    // MARK: Push

    private func pushWorkspaces(ownerID: UUID, state current: SyncState, report: inout SyncReport) async throws {
        let batch = try await local.pendingWorkspaces(ownerID: ownerID, now: now(), excluding: current.heldIDs)
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        try await push(batch.rows, kind: .workspaces, report: &report) { [remote] rows in
            try await remote.upsertWorkspaces(rows)
        }
    }

    private func pushFolders(ownerID: UUID, state current: SyncState, known: KnownRemoteIDs,
                            report: inout SyncReport) async throws {
        let batch = try await local.pendingFolders(ownerID: ownerID, now: now(), excluding: current.heldIDs,
                                                known: known)
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        try await push(batch.rows, kind: .folders, report: &report) { [remote] rows in
            try await remote.upsertFolders(rows)
        }
    }

    private func pushWords(ownerID: UUID, state current: SyncState, known: KnownRemoteIDs,
                            report: inout SyncReport) async throws {
        let batch = try await local.pendingWords(ownerID: ownerID, now: now(), excluding: current.heldIDs,
                                              known: known)
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        try await push(batch.rows, kind: .words, report: &report) { [remote] rows in
            try await remote.upsertWords(rows)
        }
    }

    private func pushMemberships(ownerID: UUID, state current: SyncState, known: KnownRemoteIDs,
                            report: inout SyncReport) async throws {
        let batch = try await local.pendingMemberships(ownerID: ownerID, now: now(), excluding: current.heldIDs,
                                                 rejected: Set(rejected.map(\.id)), known: known)
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        try await push(batch.rows, kind: .memberships, report: &report) { [remote] rows in
            try await remote.upsertMemberships(rows).map {
                RemoteAck(id: MembershipID.make(wordID: $0.wordID, folderID: $0.folderID), updatedAt: $0.updatedAt)
            }
        }
    }

    /// The server merges each row with its own (plan done OR, counters max) and returns the result: the
    /// echo raises the local row to it before the ack stamps the row clean.
    private func pushStudyDays(ownerID: UUID, state current: inout SyncState, report: inout SyncReport) async throws {
        let batch = try await local.pendingStudyDays(ownerID: ownerID, now: now(), excluding: current.heldIDs)
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        var echoSkipped: [String: Int] = [:]
        var echoSkippedIDs: [UUID] = []
        var echoRaised = false
        try await push(batch.rows, kind: .studyDays, report: &report) { [remote, local, now] rows in
            let echoed = try await remote.upsertStudyDays(rows)
            let at = now()
            var valid: [ValidatedRemoteStudyDay] = []
            for record in echoed {
                do {
                    valid.append(try RemoteRecordValidator.validate(record, ownerID: ownerID, now: at))
                } catch RemoteRecordError.foreignOwner {
                    throw SyncEngineError.untrustedResponse
                } catch {
                    echoSkipped[SwiftDataSyncStore.reason(for: error), default: 0] += 1
                    echoSkippedIDs.append(record.id)
                }
            }
            if try await local.mergeStudyDayEcho(valid) { echoRaised = true }
            return valid.map { RemoteAck(id: $0.id, updatedAt: $0.updatedAt) }
        }
        for (reason, count) in echoSkipped { report.skipped[reason, default: 0] += count }
        if echoRaised { report.studyDaysChanged = true }
        hold(echoSkippedIDs, applied: [], in: &current)
    }

    /// The append-only review log goes last (push-only for now). The server ignores duplicates, so
    /// a success marks the whole batch uploaded.
    private func pushReviewLogs(ownerID: UUID, report: inout SyncReport) async throws {
        let batch = try await local.pendingReviewLogs(ownerID: ownerID, now: now())
        for (reason, count) in batch.invalid { report.skipped[reason, default: 0] += count }
        try await push(batch.rows, kind: .reviewLogs, report: &report) { [remote, now] rows in
            try await remote.insertReviewLogs(rows)
            let at = now()
            return rows.map { RemoteAck(id: $0.id, updatedAt: at) }
        }
    }

    private func push<Payload: Sendable>(_ pending: [PendingRow<Payload>], kind: SyncKind, report: inout SyncReport,
                                         send: ([Payload]) async throws -> [RemoteAck]) async throws {
        var rows: [PendingRow<Payload>] = []
        for row in pending {
            if rejected.contains(RowVersion(id: row.id, modifiedAt: row.snapshot)) {
                report.skipped["server_rejected", default: 0] += 1
            } else {
                rows.append(row)
            }
        }
        var start = 0
        while start < rows.count {
            try Task.checkCancellation()
            let chunk = Array(rows[start..<min(start + Self.pushBatchSize, rows.count)])
            start += chunk.count
            var acks: [RemoteAck] = []
            do {
                acks = try await send(chunk.map(\.payload))
            } catch SyncRemoteError.rejected {
                // One bad row must not block the others: retry row by row.
                for row in chunk {
                    if chunk.count > 1 {
                        do {
                            acks += try await send([row.payload])
                            continue
                        } catch SyncRemoteError.rejected {}
                    }
                    rejected.insert(RowVersion(id: row.id, modifiedAt: row.snapshot))
                    report.skipped["server_rejected", default: 0] += 1
                }
            }
            var snapshots: [UUID: Date] = [:]
            for row in chunk { snapshots[row.id] = row.snapshot }
            try await local.markPushed(acks, snapshots: snapshots, kind: kind)
            report.pushed += acks.count
        }
    }
}
