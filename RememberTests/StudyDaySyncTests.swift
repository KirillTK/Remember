import SwiftData
import XCTest
@testable import Remember

/// Study-day sync: the SwiftData side (apply, pending, markPushed, link) and the engine cycle against the
/// in-memory server. Merging is field-wise on both sides: plan done OR, counters max.
@MainActor
final class StudyDaySyncTests: XCTestCase {
    private typealias Kit = SyncTestKit
    private let t0 = SyncTestKit.t0
    private let owner = SyncTestKit.owner
    private let dayName = "2026-12-04"
    private let stamp = SyncTestKit.t0.addingTimeInterval(-3_600)

    private var container: ModelContainer!
    private var store: SwiftDataSyncStore!
    private var remote: InMemorySyncRemote!
    private var suites: [String] = []

    override func setUpWithError() throws {
        container = try Kit.makeContainer()
        store = SwiftDataSyncStore(container: container, now: { self.t0 })
        remote = InMemorySyncRemote(currentUserID: owner, clock: { self.t0 })
    }

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
    }

    // MARK: Helpers

    private func makeEngine() -> (SyncEngine, UserDefaultsSyncStateRepository) {
        let suite = "StudyDaySyncTests.\(UUID().uuidString)"
        suites.append(suite)
        let state = UserDefaultsSyncStateRepository(defaults: UserDefaults(suiteName: suite)!)
        return (SyncEngine(remote: remote, local: store, state: state, now: { self.t0 }), state)
    }

    private func values(planDone: Bool = false, new: Int = 0, reviewed: Int = 0, games: Int = 0) -> StudyDayValues {
        StudyDayValues(planDone: planDone, newWords: new, reviewedWords: reviewed, gamesFinished: games)
    }

    /// A local row: clean (synced at `stamp`) or dirty (never synced).
    @discardableResult
    private func insertLocal(_ day: String? = nil, _ values: StudyDayValues, clean: Bool = false,
                             deletedAt: Date? = nil) throws -> UUID {
        let context = ModelContext(container)
        let row = StudyDay(day: day ?? dayName, values: values, createdAt: stamp)
        row.deletedAt = deletedAt
        if clean { row.serverUpdatedAt = row.updatedAt }
        context.insert(row)
        try context.save()
        return row.id
    }

    @discardableResult
    private func insertLocal(_ values: StudyDayValues, clean: Bool = false, deletedAt: Date? = nil) throws -> UUID {
        try insertLocal(nil, values, clean: clean, deletedAt: deletedAt)
    }

    private func rows() throws -> [StudyDay] {
        try ModelContext(container).fetch(FetchDescriptor<StudyDay>())
    }

    private func local(_ day: String? = nil) throws -> StudyDay {
        try XCTUnwrap(rows().first { $0.day == (day ?? dayName) })
    }

    private func remoteRecord(_ day: String? = nil, _ values: StudyDayValues, updatedAt: Date? = nil,
                              deletedAt: Date? = nil, userID: UUID? = nil) -> RemoteStudyDayRecord {
        let name = day ?? dayName
        return RemoteStudyDayRecord(
            id: StudyDayID.make(day: name), userID: userID ?? owner, day: name, planDone: values.planDone,
            newWords: values.newWords, reviewedWords: values.reviewedWords, gamesFinished: values.gamesFinished,
            createdAt: stamp, updatedAt: updatedAt ?? stamp, deletedAt: deletedAt)
    }

    private func remoteRecord(_ values: StudyDayValues, updatedAt: Date? = nil, deletedAt: Date? = nil,
                              userID: UUID? = nil) -> RemoteStudyDayRecord {
        remoteRecord(nil, values, updatedAt: updatedAt, deletedAt: deletedAt, userID: userID)
    }

    private func validated(_ record: RemoteStudyDayRecord) throws -> ValidatedRemoteStudyDay {
        try RemoteRecordValidator.validate(record, ownerID: owner, now: t0)
    }

    // MARK: Apply (pull)

    func testPullInsertsACleanRow() async throws {
        let result = try await store.applyStudyDays([validated(remoteRecord(values(planDone: true, new: 3, reviewed: 2)))])
        XCTAssertEqual(result.inserted, 1)
        let row = try local()
        XCTAssertEqual(row.values, values(planDone: true, new: 3, reviewed: 2))
        XCTAssertFalse(row.isSyncDirty)
        XCTAssertEqual(row.serverUpdatedAt, stamp)
        XCTAssertEqual(row.id, StudyDayID.make(day: dayName))
    }

    func testApplyingTheSameRowTwiceChangesNothing() async throws {
        let remote = try validated(remoteRecord(values(new: 3)))
        _ = try await store.applyStudyDays([remote])
        let second = try await store.applyStudyDays([remote])
        XCTAssertFalse(second.changedAnything)
        XCTAssertEqual(try rows().count, 1)
        XCTAssertFalse(try local().isSyncDirty)
    }

    func testDirtyLocalPlanDoneSurvivesAPullOfFalseAndStaysDirtyToPush() async throws {
        try insertLocal(values(planDone: true, new: 1))
        _ = try await store.applyStudyDays([validated(remoteRecord(values(planDone: false, new: 4)))])
        let row = try local()
        XCTAssertEqual(row.values, values(planDone: true, new: 4))
        XCTAssertTrue(row.isSyncDirty, "the merge holds more than the server's row")
        let batch = try await store.pendingStudyDays(ownerID: owner, now: t0, excluding: [])
        XCTAssertEqual(batch.rows.count, 1)
        XCTAssertEqual(batch.rows.first?.payload.planDone, true)
        XCTAssertEqual(batch.rows.first?.payload.newWords, 4)
    }

    func testRemoteHigherCountersRaiseALocalCleanRowAndKeepItClean() async throws {
        try insertLocal(values(new: 1, reviewed: 1), clean: true)
        let result = try await store.applyStudyDays([validated(remoteRecord(values(planDone: true, new: 5, reviewed: 1),
                                                                    updatedAt: t0))])
        XCTAssertEqual(result.updated, 1)
        let row = try local()
        XCTAssertEqual(row.values, values(planDone: true, new: 5, reviewed: 1))
        XCTAssertFalse(row.isSyncDirty)
        XCTAssertEqual(row.serverUpdatedAt, t0)
    }

    func testRemoteTombstoneAppliesToACleanRowButNotToADirtyOne() async throws {
        try insertLocal("2026-12-04", values(new: 1), clean: true)
        try insertLocal("2026-12-03", values(new: 1))
        let deleted = t0
        _ = try await store.applyStudyDays([
            validated(remoteRecord("2026-12-04", values(new: 1), updatedAt: t0, deletedAt: deleted)),
            validated(remoteRecord("2026-12-03", values(new: 1), updatedAt: t0, deletedAt: deleted))])
        XCTAssertEqual(try local("2026-12-04").deletedAt, deleted)
        XCTAssertFalse(try local("2026-12-04").isSyncDirty)
        XCTAssertNil(try local("2026-12-03").deletedAt)
        XCTAssertTrue(try local("2026-12-03").isSyncDirty, "the edited day pushes and revives the server row")
    }

    // MARK: Push

    func testPendingBuildsTheBatchAndMarkPushedStampsOnlyUneditedRows() async throws {
        let id = try insertLocal(values(planDone: true, new: 2, reviewed: 1, games: 1))
        let batch = try await store.pendingStudyDays(ownerID: owner, now: t0, excluding: [])
        let row = try XCTUnwrap(batch.rows.first)
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(row.payload, RemoteStudyDayUpsert(id: id, userID: owner, day: dayName, planDone: true,
                                                         newWords: 2, reviewedWords: 1, gamesFinished: 1,
                                                         createdAt: stamp, deletedAt: nil))
        // Edited during the request: the ack must not make it clean.
        let context = ModelContext(container)
        let live = try XCTUnwrap(context.fetch(FetchDescriptor<StudyDay>()).first)
        live.newWords = 9
        live.updatedAt = t0.addingTimeInterval(5)
        try context.save()
        try await store.markPushed([RemoteAck(id: id, updatedAt: t0)], snapshots: [id: row.snapshot], kind: .studyDays)
        XCTAssertTrue(try local().isSyncDirty)

        let fresh = try await store.pendingStudyDays(ownerID: owner, now: t0, excluding: [])
        let freshRow = try XCTUnwrap(fresh.rows.first)
        try await store.markPushed([RemoteAck(id: id, updatedAt: t0)], snapshots: [id: freshRow.snapshot], kind: .studyDays)
        XCTAssertFalse(try local().isSyncDirty)
        let pendingDays = try await store.pendingStudyDays(ownerID: owner, now: t0, excluding: [])
        XCTAssertTrue(pendingDays.rows.isEmpty)
    }

    func testOutgoingRowsThatFailValidationStayLocalAndAreCounted() async throws {
        try insertLocal(values(new: 100_001))
        let batch = try await store.pendingStudyDays(ownerID: owner, now: t0, excluding: [])
        XCTAssertTrue(batch.rows.isEmpty)
        XCTAssertEqual(batch.invalid, ["invalid_plan": 1])
        XCTAssertTrue(try local().isSyncDirty)
    }

    func testPrepareLinkResetsCleanRowsToTheSentinelAndDirtyRowsToNil() throws {
        try insertLocal("2026-12-04", values(new: 1), clean: true)
        try insertLocal("2026-12-03", values(new: 1))
        try store.prepareLink()
        XCTAssertEqual(try local("2026-12-04").serverUpdatedAt, SwiftDataSyncStore.relinkSentinel)
        XCTAssertNil(try local("2026-12-03").serverUpdatedAt)
    }

    // MARK: Engine

    func testEnginePullsThenPushesAndPersistsTheCursor() async throws {
        remote.seed(studyDays: [remoteRecord("2026-12-01", values(planDone: true, new: 2))])
        try insertLocal("2026-12-04", values(new: 1, reviewed: 2))
        let (engine, state) = makeEngine()
        try engine.link(to: owner)
        let report = try await engine.run(ownerID: owner)
        XCTAssertTrue(report.studyDaysChanged)
        XCTAssertEqual(try local("2026-12-01").values, values(planDone: true, new: 2))
        XCTAssertFalse(try local("2026-12-04").isSyncDirty)
        XCTAssertEqual(remote.studyDay(DayKey(string: "2026-12-04")!, userID: owner)?.reviewedWords, 2)
        XCTAssertNotNil(state.load().studyDaysCursor)
        XCTAssertEqual(state.load().studyDaysCursor?.id, StudyDayID.make(day: "2026-12-01"))
    }

    func testPushOfLowerValuesEndsRaisedAndCleanFromTheServerEcho() async throws {
        try insertLocal(values(planDone: false, new: 1, reviewed: 1))
        // Another device wrote higher values between this cycle's pull and push.
        remote.onCall = { [self] name in
            guard name == "upsertStudyDays" else { return }
            remote.server.put(remoteRecord(values(planDone: true, new: 7, reviewed: 1)), at: t0)
        }
        let (engine, _) = makeEngine()
        try engine.link(to: owner)
        let report = try await engine.run(ownerID: owner)
        XCTAssertTrue(report.studyDaysChanged, "the echo raised local values")
        let row = try local()
        XCTAssertEqual(row.values, values(planDone: true, new: 7, reviewed: 1))
        XCTAssertFalse(row.isSyncDirty)
        let server = try XCTUnwrap(remote.studyDay(DayKey(string: dayName)!, userID: owner))
        XCTAssertTrue(server.planDone)
        XCTAssertEqual(server.newWords, 7)
    }

    func testAnInvalidEchoedRowIsCountedAndHeldNotApplied() async throws {
        try insertLocal(values(new: 1))
        remote.studyDayEchoTransform = { rows in
            rows.map { RemoteStudyDayRecord(id: $0.id, userID: $0.userID, day: $0.day, planDone: true,
                                            newWords: 200_000, reviewedWords: 0, gamesFinished: 0,
                                            createdAt: $0.createdAt, updatedAt: $0.updatedAt, deletedAt: nil) }
        }
        let (engine, state) = makeEngine()
        try engine.link(to: owner)
        let report = try await engine.run(ownerID: owner)
        XCTAssertEqual(report.skipped["invalid_plan"], 1)
        XCTAssertEqual(state.load().heldIDs, [StudyDayID.make(day: dayName)])
        XCTAssertEqual(try local().values, values(new: 1), "the invalid echo is never applied")
    }

    func testServerMergeKeepsPlanDoneWhenAnotherDevicePushesFalse() async throws {
        remote.seed(studyDays: [remoteRecord(values(planDone: true, new: 3))])
        try insertLocal(values(planDone: false, new: 1))
        let (engine, _) = makeEngine()
        try engine.link(to: owner)
        _ = try await engine.run(ownerID: owner)
        XCTAssertEqual(try local().values, values(planDone: true, new: 3))
        XCTAssertTrue(try XCTUnwrap(remote.studyDay(DayKey(string: dayName)!, userID: owner)).planDone)
    }

    func testStudyDaysAreSyncedAfterMembershipsAndBeforeReviewLogs() async throws {
        try insertLocal(values(new: 1))
        let word = Word(russian: "кот", polish: "kot", side: .term, createdAt: t0)
        let transition = SRSEngine.transition(.good, from: SRSState(word: word), now: t0)
        let context = ModelContext(container)
        context.insert(ReviewLogEntry(wordID: UUID(), workspaceID: WorkspaceID.legacy, mode: .flashcards,
                                      transition: transition, rating: .good, affectsSchedule: true,
                                      reviewedAt: t0.addingTimeInterval(-60)))
        try context.save()
        let (engine, _) = makeEngine()
        try engine.link(to: owner)
        _ = try await engine.run(ownerID: owner)
        let log = remote.callLog
        let fetchDays = try XCTUnwrap(log.firstIndex(of: "fetchStudyDays"))
        let fetchMemberships = try XCTUnwrap(log.firstIndex(of: "fetchMemberships"))
        let upsertDays = try XCTUnwrap(log.firstIndex(of: "upsertStudyDays"))
        let insertLogs = try XCTUnwrap(log.firstIndex(of: "insertReviewLogs"))
        XCTAssertGreaterThan(fetchDays, fetchMemberships)
        XCTAssertLessThan(fetchDays, upsertDays)
        XCTAssertLessThan(upsertDays, insertLogs)
    }

    func testInvalidPulledRowsAreSkippedAndCounted() async throws {
        var bad = remoteRecord("2026-12-02", values(new: 1))
        bad = RemoteStudyDayRecord(id: bad.id, userID: bad.userID, day: "2026-02-30", planDone: false, newWords: 1,
                                   reviewedWords: 0, gamesFinished: 0, createdAt: stamp, updatedAt: stamp,
                                   deletedAt: nil)
        remote.seed(studyDays: [bad, remoteRecord("2026-12-03", values(new: 2))])
        let (engine, _) = makeEngine()
        try engine.link(to: owner)
        let report = try await engine.run(ownerID: owner)
        XCTAssertEqual(report.skipped["invalid_date"], 1)
        XCTAssertEqual(try rows().map(\.day), ["2026-12-03"])
    }

    func testAnOldSyncStateWithoutTheStudyDaysCursorStillDecodes() throws {
        let json = #"{"linkedAccountID":"00000000-0000-4000-8000-0000000000E1","capabilityVersion":2}"#
        let state = try JSONDecoder().decode(SyncState.self, from: Data(json.utf8))
        XCTAssertNil(state.studyDaysCursor)
        XCTAssertEqual(state.capabilityVersion, 2)
    }

    // MARK: Validator

    func testValidatorRejectsForeignOwnerBadDateFutureDateWrongIDAndBadCounters() {
        func reject(_ record: RemoteStudyDayRecord, _ expected: RemoteRecordError, _ message: String) {
            XCTAssertThrowsError(try RemoteRecordValidator.validate(record, ownerID: owner, now: t0), message) {
                XCTAssertEqual($0 as? RemoteRecordError, expected, message)
            }
        }
        func record(day: String = "2026-12-04", id: UUID? = nil, user: UUID? = nil, new: Int = 1,
                    reviewed: Int = 1, games: Int = 0) -> RemoteStudyDayRecord {
            RemoteStudyDayRecord(id: id ?? StudyDayID.make(day: day), userID: user ?? owner, day: day,
                                 planDone: false, newWords: new, reviewedWords: reviewed, gamesFinished: games,
                                 createdAt: stamp, updatedAt: stamp, deletedAt: nil)
        }
        XCTAssertNoThrow(try RemoteRecordValidator.validate(record(), ownerID: owner, now: t0))
        reject(record(user: UUID()), .foreignOwner, "foreign owner")
        reject(record(day: "2026-02-30"), .invalidDate, "not a date")
        reject(record(day: "2019-12-31"), .invalidDate, "before 2020")
        reject(record(day: "2099-01-01"), .invalidDate, "far future")
        reject(record(id: UUID()), .invalidID, "id is not the day's id")
        reject(record(new: -1), .invalidPlan, "negative")
        reject(record(reviewed: 100_001), .invalidPlan, "huge reviewed")
        reject(record(games: 10_001), .invalidPlan, "huge games")
    }
}
