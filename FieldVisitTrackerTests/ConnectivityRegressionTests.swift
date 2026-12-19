import Foundation
import XCTest
@testable import FieldVisitTrackerCore

final class ConnectivityRegressionTests: XCTestCase {

    @MainActor
    func testReconnectAutomaticallyUpdatesUIAndLogsFlow() async throws {
        let trace = CapturedSyncLog()
        let log = SyncLog { trace.append($0) }
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(delay: .milliseconds(20))
        let manager = SyncManager(repository: repository, api: api, log: log)
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager, log: log)
        let list = TodayVisitsViewModel(repository: repository, sync: coordinator, log: log)
        let observer = Task { await list.observeSyncUpdates() }
        await coordinator.start()
        do {
            try await waitUntil { list.networkState == .offline && list.visits.count == 1 }
            XCTAssertEqual(list.visits.first?.syncStatus, .pending)
            await monitor.send(.online)
            try await waitUntil { list.networkState == .online && list.visits.first?.syncStatus == .synced }
            let events = trace.events
            for event in ["Network changed to Offline", "Network changed to Online", "Sync requested",
                          "Visit uploaded successfully", "Visit status updated to Synced", "UI refreshed automatically"] {
                XCTAssertTrue(events.contains(event), "Missing event: \(event)")
            }
            print("Connectivity regression trace:\n" + events.joined(separator: "\n"))
        } catch {
            observer.cancel()
            await coordinator.stop()
            await observer.value
            throw error
        }
        observer.cancel()
        await coordinator.stop()
        await observer.value
    }

    @MainActor
    func testReconnectSyncsWithoutAViewObserver() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI()
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil { await coordinator.state == .offline }
            await monitor.send(.online)
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let calls = await api.callCount
            XCTAssertEqual(calls, 1)
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testRepeatedOnlineEventsUploadOnce() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(delay: .milliseconds(100))
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil { await coordinator.state == .offline }
            for _ in 0..<10 { await monitor.send(.online) }
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let calls = await api.callCount
            XCTAssertEqual(calls, 1)
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testPendingBecomesSyncedAfterReconnect() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let manager = SyncManager(repository: repository, api: TestVisitAPI())
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil { await coordinator.state == .offline }
            let before = try await repository.fetchTodayVisits()
            XCTAssertEqual(before.first?.syncStatus, .pending)
            await monitor.send(.online)
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let after = try await repository.fetchTodayVisits()
            XCTAssertEqual(before.first?.id, after.first?.id)
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testForegroundRestartsMonitorAndUIObservation() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let manager = SyncManager(repository: repository, api: TestVisitAPI())
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        let list = TodayVisitsViewModel(repository: repository, sync: coordinator)
        let first = Task { await list.observeSyncUpdates() }
        await coordinator.start()
        do {
            try await waitUntil { await coordinator.state == .offline }
            first.cancel()
            await first.value
            await coordinator.stop()
            await coordinator.start()
            let second = Task { await list.observeSyncUpdates() }
            do {
                try await waitUntil {
                    let starts = await monitor.startCount
                    let state = await coordinator.state
                    return starts == 2 && state == .offline
                }
                await monitor.send(.online)
                try await waitUntil { await coordinator.state == .online && list.visits.first?.syncStatus == .synced }
            } catch {
                second.cancel()
                await second.value
                throw error
            }
            second.cancel()
            await second.value
        } catch {
            first.cancel()
            await coordinator.stop()
            await first.value
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testCancelledWorkerDoesNotLoseRestartRequest() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI()
        let manager = SyncManager(repository: repository, api: api)
        // These calls run in one actor turn, before the first worker can start.
        await manager.requestStopAndRequestForTest()
        do {
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let calls = await api.callCount
            XCTAssertEqual(calls, 1)
        } catch {
            await manager.stop()
            throw error
        }
        await manager.stop()
    }

    @MainActor
    func testStaleBackgroundEventCannotStopForegroundMonitoring() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let manager = SyncManager(repository: repository, api: TestVisitAPI())
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.setActive(true, revision: 3)
        do {
            try await waitUntil { await coordinator.state == .offline }
            await coordinator.setActive(false, revision: 2)
            await monitor.send(.online)
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    private func waitUntil(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<600 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }
}

private final class CapturedSyncLog: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    func append(_ message: String) { lock.withLock { messages.append(message) } }
    var events: [String] { lock.withLock { messages } }
}

private extension SyncManager {
    func requestStopAndRequestForTest() {
        requestSync()
        stop()
        requestSync()
    }
}
