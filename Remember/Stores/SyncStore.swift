import Foundation
import Observation

/// Owns sync triggers, status and linking for the signed-in account. The engine does the work;
/// this store decides when to run it, keeps one cycle at a time, and refreshes dependent stores.
/// Local SwiftData stays the source of truth: a failed cycle only changes the status line.
@MainActor
@Observable
final class SyncStore {
    enum Status: Equatable {
        /// No transport (previews, unit-test host).
        case unavailable
        case signedOut
        case idle
        case syncing
        case synced(Date)
        case failed
        /// The local data is linked to another account: nothing is uploaded until the user confirms.
        case accountMismatch
    }

    /// Why a cycle started; logged by name.
    enum Trigger: String {
        case link, account, change, foreground, manual, leaving, followUp = "follow_up", sessionEnd = "session_end"
    }

    /// Local words the signed-in account does not own: the root popup asks what to do with them.
    struct LinkChoice: Equatable {
        let words: Int
        let fromOtherAccount: Bool
        let fullySynced: Bool
    }

    private(set) var status: Status
    private(set) var linkChoice: LinkChoice?
    /// View-bound alert flags (`LinkChoicePrompt`).
    var isPresentingLinkChoice = false
    var isConfirmingDiscard = false
    /// True once a cycle finished its workspace pull; reset when the account changes (the phase-4
    /// gate waits for it).
    private(set) var workspacePullFinished = false

    @ObservationIgnored private let engine: SyncEngine?
    @ObservationIgnored private let state: any SyncStateRepository
    @ObservationIgnored private let workspaces: WorkspaceStore
    @ObservationIgnored private let folders: FolderLibraryStore
    @ObservationIgnored private let achievements: AchievementStore?
    @ObservationIgnored private let studyHistory: StudyHistoryStore?
    @ObservationIgnored private let logger: any AppLogging
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let foregroundInterval: TimeInterval
    @ObservationIgnored private let now: () -> Date

    @ObservationIgnored private var account: AuthAccount?
    @ObservationIgnored private var cycleTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var needsFollowUp = false
    /// Practice, game and guided screens on screen: change-triggered cycles wait for the last to end.
    @ObservationIgnored private var activeSessions: Set<UUID> = []
    @ObservationIgnored private var changedDuringSession = false
    @ObservationIgnored private var lastStart: Date?
    @ObservationIgnored private var lastFailure: String?
    /// Set while an account deletion request runs: no cycle starts, a running one is cancelled.
    @ObservationIgnored private var isSuspendedForAccountDeletion = false
    /// Called after each successful cycle. Only UI-test wiring sets it (scripted server changes).
    @ObservationIgnored var onCycleSucceeded: (() -> Void)?

    init(engine: SyncEngine?, state: any SyncStateRepository, workspaces: WorkspaceStore,
         folders: FolderLibraryStore, achievements: AchievementStore?, logger: (any AppLogging)?, debounce: Duration = .seconds(5),
         foregroundInterval: TimeInterval = 30, now: @escaping () -> Date = Date.init,
         studyHistory: StudyHistoryStore? = nil) {
        self.engine = engine
        self.state = state
        self.workspaces = workspaces
        self.folders = folders
        self.achievements = achievements
        self.studyHistory = studyHistory
        self.logger = logger ?? NoopAppLogger()
        self.debounce = debounce
        self.foregroundInterval = foregroundInterval
        self.now = now
        status = engine == nil ? .unavailable : .signedOut
        // Before the first pulled page is saved: the tracker's re-sync must not announce it.
        engine?.willApplyPulledRows = { [weak self] in self?.achievements?.beginQuietUnlocks() }
        engine?.onWorkspacesPulled = { [weak self] in
            // Pulled workspaces are saved by now: load them before the gate leaves its waiting state.
            try? self?.workspaces.load()
            self?.workspacePullFinished = true
        }
    }

    var isSyncing: Bool { status == .syncing }

    /// A transport exists (false for previews and the unit-test host).
    var isAvailable: Bool { status != .unavailable }
    /// The signed-in account is linked to this iPhone's data, so a cycle runs (or ran) for it.
    var isLinkedToCurrentAccount: Bool {
        switch status {
        case .idle, .syncing, .synced, .failed: account != nil
        case .unavailable, .signedOut, .accountMismatch: false
        }
    }
    var canSyncNow: Bool { canRun && status != .syncing }
    var statusText: String { Self.text(for: status) }

    // MARK: Entry points

    func accountDidChange(_ account: AuthAccount?) {
        self.account = account
        workspacePullFinished = false
        cancelRunning()
        guard engine != nil else {
            status = .unavailable
            return
        }
        clearLinkChoice()
        guard let account, let engine else {
            status = .signedOut
            return
        }
        let current = state.load()
        let mismatch = current.linkedAccountID.map { $0 != account.userID } ?? false
        if mismatch || current.linkedAccountID == nil {
            let summary: (activeWords: Int, fullySynced: Bool)
            do { summary = try engine.localSummary() } catch {
                fail(error, trigger: .link)
                return
            }
            if summary.activeWords > 0 {
                status = .accountMismatch
                linkChoice = LinkChoice(words: summary.activeWords, fromOtherAccount: mismatch,
                                        fullySynced: summary.fullySynced)
                isPresentingLinkChoice = true
                logger.log(.syncLinkChoice, [.reason: .name(mismatch ? "other" : "guest")])
                return
            }
            if mismatch {
                // Another account's leftovers (tombstones, folders, logs) must not reach this account: no active word to lose.
                replace(allowingUnsynced: true)
                return
            }
            status = .idle
            do {
                try engine.link(to: account.userID)
                logger.log(.syncLinked, [.relink: .bool(false)])
            } catch {
                fail(error, trigger: .link)
                return
            }
            startCycle(.link)
        } else {
            status = current.lastSyncedAt.map(Status.synced) ?? .idle
            startCycle(.account)
        }
    }

    /// Account deletion starts: cancel the running cycle and start none until `finishAccountDeletion`.
    func suspendForAccountDeletion() {
        isSuspendedForAccountDeletion = true
        let wasSyncing = status == .syncing
        cancelRunning()
        // The cancelled cycle no longer updates the status (its generation changed).
        if wasSyncing { status = restingStatus() }
    }

    /// Account deletion ended. Deleted: forget the link and every cursor, so the next sign-in (any
    /// account) links like a first sign-in and uploads the local words. Not deleted: resume for the
    /// account. Local words, folders and memberships are never touched.
    func finishAccountDeletion(deleted: Bool) {
        isSuspendedForAccountDeletion = false
        if deleted {
            cancelRunning()
            // Encoding an empty state cannot fail.
            try? state.save(SyncState())
            account = nil
            clearLinkChoice()
            workspacePullFinished = false
            lastFailure = nil
            status = engine == nil ? .unavailable : .signedOut
        } else if let account {
            accountDidChange(account)
        }
    }

    /// From the mismatch block, after the user confirmed: links this iPhone's data to the
    /// current account (clean rows follow the account's version) and syncs.
    func confirmLinkToCurrentAccount() {
        guard status == .accountMismatch, let engine, let account else { return }
        do {
            try engine.link(to: account.userID, importing: true)
            logger.log(.syncLinked, [.relink: .bool(linkChoice?.fromOtherAccount ?? true)])
        } catch {
            fail(error, trigger: .link)
            return
        }
        clearLinkChoice()
        status = .idle
        startCycle(.link)
    }

    /// "Don't import": replaces the local data with the account's. Unsynced rows need a second confirmation.
    func declineImport() {
        guard status == .accountMismatch, let linkChoice else { return }
        if linkChoice.fullySynced { replace(allowingUnsynced: false) } else { presentDiscardConfirmation() }
    }

    func confirmDiscard() {
        guard status == .accountMismatch else { return }
        replace(allowingUnsynced: true)
    }

    func cancelDiscard() {
        isConfirmingDiscard = false
        // Deferred: an alert presented in the tick another one dismisses can be dropped.
        Task { @MainActor in
            if linkChoice != nil { isPresentingLinkChoice = true }
        }
    }

    private func presentDiscardConfirmation() {
        Task { @MainActor in
            if linkChoice != nil { isConfirmingDiscard = true }
        }
    }

    private func clearLinkChoice() {
        linkChoice = nil
        isPresentingLinkChoice = false
        isConfirmingDiscard = false
    }

    private func replace(allowingUnsynced: Bool) {
        guard let engine, let account else { return }
        do {
            guard try engine.replaceLocal(linkingTo: account.userID, allowingUnsynced: allowingUnsynced) else {
                // A row became unsynced since the summary: ask first.
                presentDiscardConfirmation()
                return
            }
        } catch {
            // Keep the choice open so the user is not stuck.
            if linkChoice == nil { fail(error, trigger: .link) } else {
                status = .accountMismatch
                isPresentingLinkChoice = true
            }
            return
        }
        logger.log(.syncReplaced, [.relink: .bool(allowingUnsynced)])
        clearLinkChoice()
        // Workspaces first: loading them re-points the folder store at the active workspace.
        try? workspaces.load()
        try? folders.load()
        if let studyHistory {
            studyHistory.reload()
            achievements?.reconcileStreak(with: studyHistory.studiedDays, silently: true, now: now())
        }
        status = .idle
        workspacePullFinished = false
        startCycle(.link)
    }

    /// A practice/game/guided screen appeared: local changes only mark sync pending until it ends.
    func sessionDidBegin(_ token: UUID) {
        activeSessions.insert(token)
        if debounceTask != nil {
            debounceTask?.cancel()
            debounceTask = nil
            changedDuringSession = true
        }
    }

    /// The last session ended with a pending change: one cycle starts now.
    func sessionDidEnd(_ token: UUID) {
        guard activeSessions.remove(token) != nil else { return }
        if activeSessions.isEmpty, changedDuringSession {
            changedDuringSession = false
            startCycle(.sessionEnd)
        }
    }

    func localDataChanged() {
        guard canRun else { return }
        if !activeSessions.isEmpty {
            changedDuringSession = true
            return
        }
        debounceTask?.cancel()
        debounceTask = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let self else { return }
            self.debounceTask = nil
            self.startCycle(.change)
        }
    }

    func sceneDidBecomeActive() {
        guard canRun else { return }
        // Background already flushed; a foreground mid-session starts nothing (AC-1).
        if !activeSessions.isEmpty { return }
        if let lastStart, now().timeIntervalSince(lastStart) < foregroundInterval { return }
        startCycle(.foreground)
    }

    func syncNow() {
        // The first link failed (a local save error): retry it with the same entry point.
        if status == .failed, let account, engine != nil, state.load().linkedAccountID == nil {
            accountDidChange(account)
            return
        }
        guard canRun else { return }
        startCycle(.manual)
    }

    /// Background and sign-out: waits for a running cycle, then runs one more (pull, then push).
    func syncBeforeLeaving() async {
        guard canRun else { return }
        debounceTask?.cancel()
        debounceTask = nil
        await withTaskCancellationHandler {
            if let running = cycleTask { await running.value }
            // Cancelled while waiting (sign-out timeout, background expiry): do not start a new cycle.
            guard !Task.isCancelled, canRun else { return }
            startCycle(.leaving)
            await cycleTask?.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.cycleTask?.cancel() }
        }
    }

    // MARK: Cycles

    private var canRun: Bool {
        guard !isSuspendedForAccountDeletion, engine != nil, let account else { return false }
        switch status {
        case .unavailable, .signedOut, .accountMismatch: return false
        default: break
        }
        return state.load().linkedAccountID == account.userID
    }

    private func cancelRunning() {
        debounceTask?.cancel()
        debounceTask = nil
        cycleTask?.cancel()
        cycleTask = nil
        needsFollowUp = false
        changedDuringSession = false
        generation += 1
    }

    private func startCycle(_ trigger: Trigger) {
        guard canRun else { return }
        lastStart = now()
        if cycleTask != nil {
            needsFollowUp = true
            return
        }
        let mine = generation
        cycleTask = Task { [weak self] in
            await self?.runLoop(trigger, generation: mine)
        }
    }

    private func runLoop(_ first: Trigger, generation mine: Int) async {
        var trigger = first
        repeat {
            needsFollowUp = false
            await runOnce(trigger, generation: mine)
            trigger = .followUp
        } while needsFollowUp && !Task.isCancelled && mine == generation
        if mine == generation { cycleTask = nil }
    }

    private func runOnce(_ trigger: Trigger, generation mine: Int) async {
        guard let engine, let account, mine == generation else { return }
        status = .syncing
        defer { achievements?.endQuietUnlocks(now: now()) }
        do {
            let started = ContinuousClock.now
            let report = try await engine.run(ownerID: account.userID)
            guard !Task.isCancelled, mine == generation else { return }
            succeeded(report, trigger: trigger,
                      durationMs: Int((ContinuousClock.now - started) / .milliseconds(1)))
        } catch {
            guard !Task.isCancelled, mine == generation, !AppLog.isCancellation(error) else {
                if mine == generation { status = restingStatus() }
                return
            }
            fail(error, trigger: trigger)
        }
    }

    private func restingStatus() -> Status {
        state.load().lastSyncedAt.map(Status.synced) ?? .idle
    }

    private func succeeded(_ report: SyncReport, trigger: Trigger, durationMs: Int) {
        status = .synced(state.load().lastSyncedAt ?? now())
        lastFailure = nil
        // Workspaces first: loading them re-points the folder store at the active workspace.
        if report.workspacesChanged { try? workspaces.load() }
        if report.foldersChanged || report.membershipsChanged { try? folders.load() }
        if report.studyDaysChanged, let studyHistory {
            studyHistory.reload()
            achievements?.reconcileStreak(with: studyHistory.studiedDays, silently: true, now: now())
        }
        if report.pulled > 0 || report.pushed > 0 || trigger == .link || trigger == .manual {
            logger.log(.syncCompleted, [.trigger: .name(trigger.rawValue), .pulled: .int(report.pulled),
                                        .pushed: .int(report.pushed),
                                        .durationMs: .int(durationMs)])
        }
        for (reason, count) in report.skipped.sorted(by: { $0.key < $1.key }) {
            logger.log(.syncRowsSkipped, [.reason: .name(reason), .count: .int(count)])
        }
        onCycleSucceeded?()
    }

    private func fail(_ error: Error, trigger: Trigger) {
        status = .failed
        let nsError = error as NSError
        let signature = "\(nsError.domain)#\(nsError.code)"
        guard signature != lastFailure else { return }
        lastFailure = signature
        logger.log(.syncFailed, error: error, [.trigger: .name(trigger.rawValue)])
    }

    // MARK: Copy

    static func text(for status: Status, now: Date = .now, calendar: Calendar = .autoupdatingCurrent,
                     locale: Locale = AppLocale.current) -> String {
        switch status {
        case .unavailable: String(localized: "Sync is unavailable")
        case .signedOut: String(localized: "Sign in to sync your dictionary")
        case .idle: String(localized: "Not synced yet")
        case .syncing: String(localized: "Syncing…")
        case .synced(let date):
            String(localized: "Synced: \(whenText(date, now: now, calendar: calendar, locale: locale))")
        case .failed: String(localized: "Couldn’t sync. We’ll try again later.")
        case .accountMismatch: String(localized: "Choose what to do with the words on this iPhone. Sync is paused.")
        }
    }

    /// "today, 12:14", "yesterday, 12:14" or "19 Nov, 12:14" (no year), in the UI language.
    static func whenText(_ date: Date, now: Date, calendar: Calendar, locale: Locale = AppLocale.current) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                                   calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "today, \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "yesterday, \(time)")
        }
        let day = date.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                                  timeZone: calendar.timeZone).day().month(.abbreviated))
        return "\(day), \(time)"
    }
}
