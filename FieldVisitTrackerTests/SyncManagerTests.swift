import Foundation
import XCTest
@testable import FieldVisitTrackerCore

final class SyncManagerTests: XCTestCase {
    func testSuccessMarksVisitSynced() async throws {
        let clock = TestSyncClock()
        let repository = TestVisitRepository(clock: clock)
        let api = TestVisitAPI()
        let manager = SyncManager(repository: repository, api: api, clock: clock)
        await manager.syncNow()
        let visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(visits.first?.syncStatus, .synced)
        XCTAssertEqual(visits.first?.retryCount, 0)
        await manager.stop()
    }

    func testRetryableFailurePersistsScheduleAndRetriesWhenDue() async throws {
        let clock = TestSyncClock()
        let repository = TestVisitRepository(clock: clock)
        let api = TestVisitAPI(errors: [.network(.notConnectedToInternet)])
        let manager = SyncManager(repository: repository, api: api, clock: clock)
        await manager.syncNow()
        var visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(visits.first?.syncStatus, .failed)
        XCTAssertEqual(visits.first?.retryCount, 1)
        XCTAssertEqual(visits.first?.nextRetryAt, clock.now().addingTimeInterval(2))

        await manager.syncNow()
        let beforeDue = await api.callCount
        XCTAssertEqual(beforeDue, 1)
        clock.advance(by: 2)
        await manager.syncNow()
        visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(visits.first?.syncStatus, .synced)
        XCTAssertNil(visits.first?.nextRetryAt)
        let afterDue = await api.callCount
        XCTAssertEqual(afterDue, 2)
        await manager.stop()
    }

    func testPermanentFailurePreservesVisitWithoutRetry() async throws {
        let clock = TestSyncClock()
        let repository = TestVisitRepository(clock: clock)
        let api = TestVisitAPI(errors: [.httpStatus(400)])
        let manager = SyncManager(repository: repository, api: api, clock: clock)
        await manager.syncNow()
        clock.advance(by: 1_000)
        await manager.syncNow()
        let visits = try await repository.fetchTodayVisits()
        let calls = await api.callCount
        XCTAssertEqual(visits.first?.syncStatus, .failed)
        XCTAssertNil(visits.first?.nextRetryAt)
        XCTAssertEqual(calls, 1)
        await manager.stop()
    }

    func testConcurrentRequestsDoNotSubmitTwice() async throws {
        let clock = TestSyncClock()
        let repository = TestVisitRepository(clock: clock)
        let api = TestVisitAPI(delay: .milliseconds(100))
        let manager = SyncManager(repository: repository, api: api, clock: clock)
        let worker = Task { await manager.syncNow() }
        try await waitForCall(api)
        await manager.requestSync()
        await manager.requestSync()
        await worker.value
        let calls = await api.callCount
        XCTAssertEqual(calls, 1)
        await manager.stop()
    }

    func testCancellationLeavesVisitPending() async throws {
        let clock = TestSyncClock()
        let repository = TestVisitRepository(clock: clock)
        let api = TestVisitAPI(delay: .seconds(60))
        let manager = SyncManager(repository: repository, api: api, clock: clock)
        let worker = Task { await manager.syncNow() }
        try await waitForCall(api)
        await manager.stop()
        await worker.value
        let visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(visits.first?.syncStatus, .pending)
        XCTAssertEqual(visits.first?.retryCount, 0)
    }

    func testTimerRetriesAutomatically() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(errors: [.httpStatus(503)])
        let manager = SyncManager(repository: repository, api: api,
                                  retryPolicy: RetryPolicy(initialDelay: 0.03, maximumDelay: 0.1))
        await manager.syncNow()
        for _ in 0..<100 {
            let visits = try await repository.fetchTodayVisits()
            if visits.first?.syncStatus == .synced { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let visits = try await repository.fetchTodayVisits()
        let calls = await api.callCount
        XCTAssertEqual(visits.first?.syncStatus, .synced)
        XCTAssertEqual(calls, 2)
        await manager.stop()
    }

    func testBackoffIsCapped() {
        let policy = RetryPolicy(initialDelay: 2, maximumDelay: 10)
        XCTAssertEqual((1...5).map { policy.delay(afterFailure: $0) }, [2, 4, 8, 10, 10])
        XCTAssertEqual(policy.delay(afterFailure: Int.max), 10)
    }

    private func waitForCall(_ api: TestVisitAPI) async throws {
        for _ in 0..<200 {
            if await api.callCount > 0 { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }
}

final class TestSyncClock: SyncClock, @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date.now

    func now() -> Date { lock.withLock { date } }
    func advance(by seconds: TimeInterval) { lock.withLock { date.addTimeInterval(seconds) } }
    func sleep(until date: Date) async throws { try await Task.sleep(for: .seconds(3600)) }
}

actor TestVisitRepository: VisitRepository {
    private let clock: any SyncClock
    private var visits: [Visit]

    init(clock: any SyncClock) {
        self.clock = clock
        visits = [Visit(shopName: "Test Shop", outcome: .completed)]
    }

    func saveVisit(shopName: String, outcome: VisitOutcome, notes: String) async throws -> VisitSnapshot {
        let visit = Visit(shopName: shopName, outcome: outcome, notes: notes)
        visits.append(visit)
        return VisitSnapshot(visit: visit)
    }

    func fetchTodayVisits() async throws -> [VisitSnapshot] { visits.map { VisitSnapshot(visit: $0) } }

    func fetchPendingVisits() async throws -> [VisitSnapshot] {
        let now = clock.now()
        return visits.filter {
            $0.syncStatus == .pending || ($0.syncStatus == .failed && $0.nextRetryAt.map { $0 <= now } == true)
        }.map { VisitSnapshot(visit: $0) }
    }

    func nextRetryDate() async throws -> Date? { visits.compactMap(\.nextRetryAt).min() }

    func updateSyncStatus(id: UUID, status: SyncStatus, nextRetryAt: Date?) async throws {
        guard let visit = visits.first(where: { $0.id == id }) else {
            throw VisitRepositoryError.visitNotFound(id)
        }
        switch status {
        case .pending: visit.markPending()
        case .synced: visit.markSynced()
        case .failed: visit.markFailed(nextRetryAt: nextRetryAt)
        }
    }
}

actor TestVisitAPI: VisitAPIProviding {
    private var errors: [VisitAPIError]
    private let delay: Duration
    private(set) var callCount = 0

    init(errors: [VisitAPIError] = [], delay: Duration = .zero) {
        self.errors = errors
        self.delay = delay
    }

    func submit(_ visit: VisitSnapshot) async throws -> VisitReceipt {
        callCount += 1
        try await Task.sleep(for: delay)
        if !errors.isEmpty { throw errors.removeFirst() }
        return VisitReceipt(id: visit.id)
    }
}
