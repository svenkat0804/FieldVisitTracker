import Foundation
import SwiftData
import XCTest
@testable import FieldVisitTrackerCore

final class NetworkSyncCoordinatorTests: XCTestCase {
    func testOfflineVisitRemainsInDiskStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("visits.store")
        let repository = try makeRepository(at: url)
        let saved = try await repository.saveVisit(shopName: "Offline Shop", outcome: .completed, notes: "")
        let api = TestVisitAPI()
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        try await waitUntil { await coordinator.state == .offline }
        await coordinator.requestSync()
        await coordinator.stop()

        let reopened = try makeRepository(at: url)
        let visits = try await reopened.fetchTodayVisits()
        let calls = await api.callCount
        XCTAssertEqual(visits.first?.id, saved.id)
        XCTAssertEqual(visits.first?.syncStatus, .pending)
        XCTAssertEqual(calls, 0)
    }

    func testOfflineVisitsStayLocalUntilOnline() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI()
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .offline)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)

        await coordinator.start()
        try await waitUntil { await coordinator.state == .offline }
        _ = try await repository.saveVisit(shopName: "Second Shop", outcome: .completed, notes: "")
        await coordinator.requestSync()
        let offlineVisits = try await repository.fetchTodayVisits()
        let offlineCalls = await api.callCount
        XCTAssertEqual(offlineVisits.count, 2)
        XCTAssertTrue(offlineVisits.allSatisfy { $0.syncStatus == .pending })
        XCTAssertEqual(offlineCalls, 0)

        await monitor.send(.online)
        try await waitUntil {
            let visits = try? await repository.fetchTodayVisits()
            return visits?.count == 2 && visits?.allSatisfy { $0.syncStatus == .synced } == true
        }
        let onlineCalls = await api.callCount
        XCTAssertEqual(onlineCalls, 2)
        await coordinator.stop()
    }

    func testInitialOnlineAndRepeatedEventsDoNotDuplicateUploads() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(delay: .milliseconds(100))
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .online)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)

        await coordinator.start()
        await coordinator.start()
        try await waitUntil { await api.callCount == 1 }
        for _ in 0..<5 { await monitor.send(.online) }
        await coordinator.requestSync()
        try await waitUntil {
            (try? await repository.fetchTodayVisits().first?.syncStatus) == .synced
        }
        let calls = await api.callCount
        let starts = await monitor.startCount
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(starts, 1)
        await coordinator.stop()
    }

    func testStopCancelsMonitoringAndInFlightSync() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(delay: .seconds(60))
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .online)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        try await waitUntil { await api.callCount == 1 }
        await coordinator.stop()
        let state = await coordinator.state
        let stops = await monitor.stopCount
        let visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(state, .unknown)
        XCTAssertGreaterThanOrEqual(stops, 1)
        XCTAssertEqual(visits.first?.syncStatus, .pending)
        XCTAssertEqual(visits.first?.retryCount, 0)
        await monitor.send(.online)
        let calls = await api.callCount
        XCTAssertEqual(calls, 1)
    }

    func testOnlineDoesNotOverrideServerFailure() async throws {
        let repository = TestVisitRepository(clock: SystemSyncClock())
        let api = TestVisitAPI(errors: [.network(.cannotConnectToHost)])
        let manager = SyncManager(repository: repository, api: api)
        let monitor = MockNetworkMonitor(initial: .online)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        await coordinator.start()
        try await waitUntil {
            (try? await repository.fetchTodayVisits().first?.syncStatus) == .failed
        }
        let visits = try await repository.fetchTodayVisits()
        XCTAssertEqual(visits.count, 1)
        XCTAssertEqual(visits.first?.retryCount, 1)
        XCTAssertNotNil(visits.first?.nextRetryAt)
        await coordinator.stop()
    }

    private func waitUntil(_ condition: @escaping @Sendable () async -> Bool) async throws {
        for _ in 0..<400 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }

    private func makeRepository(at url: URL) throws -> SwiftDataVisitRepository {
        let schema = Schema([Visit.self])
        let configuration = ModelConfiguration(schema: schema, url: url)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return SwiftDataVisitRepository(modelContainer: container)
    }
}

actor MockNetworkMonitor: NetworkMonitoring {
    private let initial: NetworkState
    private var continuation: AsyncStream<NetworkState>.Continuation?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    init(initial: NetworkState) { self.initial = initial }

    func start() async -> AsyncStream<NetworkState> {
        startCount += 1
        let (stream, continuation) = AsyncStream<NetworkState>.makeStream()
        self.continuation = continuation
        continuation.yield(initial)
        return stream
    }

    func send(_ state: NetworkState) { continuation?.yield(state) }

    func stop() async {
        stopCount += 1
        continuation?.finish()
        continuation = nil
    }
}
