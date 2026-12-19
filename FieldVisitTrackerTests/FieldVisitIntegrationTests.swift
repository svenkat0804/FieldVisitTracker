import Foundation
import SwiftData
import XCTest
@testable import FieldVisitTrackerCore

final class FieldVisitIntegrationTests: XCTestCase {
    @MainActor
    func testOfflineSaveReopenReconnectAndRefreshViewModel() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("visits.store")
        await MockVisitAPIService.shared.configure(.init(delay: .zero))
        let session = MockVisitURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let api = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: session)

        let firstRepository = try await makeRepository(at: url)
        let firstMonitor = MockNetworkMonitor(initial: .offline)
        let firstManager = SyncManager(repository: firstRepository, api: api)
        let firstCoordinator = NetworkSyncCoordinator(monitor: firstMonitor, syncManager: firstManager)
        await firstCoordinator.start()
        try await waitUntil { await firstCoordinator.state == .offline }
        for name in ["North Shop", "South Shop", "West Shop"] {
            let form = AddVisitViewModel(repository: firstRepository, sync: firstCoordinator)
            form.shopName = name
            form.notes = "Saved offline"
            await form.save()
            XCTAssertTrue(form.didSave)
        }
        let beforeRestart = try await firstRepository.fetchTodayVisits()
        XCTAssertEqual(beforeRestart.count, 3)
        XCTAssertTrue(beforeRestart.allSatisfy { $0.syncStatus == .pending })
        await firstCoordinator.stop()

        let repository = try await makeRepository(at: url)
        let monitor = MockNetworkMonitor(initial: .offline)
        let manager = SyncManager(repository: repository, api: api)
        let coordinator = NetworkSyncCoordinator(monitor: monitor, syncManager: manager)
        let list = TodayVisitsViewModel(repository: repository, sync: coordinator)
        let observer = Task { await list.observeSyncUpdates() }
        await coordinator.start()
        do {
            try await waitUntil { await coordinator.state == .offline && list.visits.count == 3 }
            XCTAssertTrue(list.visits.allSatisfy { $0.syncStatus == .pending })
            await monitor.send(.online)
            try await waitUntil {
                list.visits.count == 3 && list.visits.allSatisfy { $0.syncStatus == .synced }
            }
            let storedCount = await MockVisitAPIService.shared.storedVisitCount()
            XCTAssertEqual(storedCount, 3)
            XCTAssertEqual(Set(list.visits.map(\.id)), Set(beforeRestart.map(\.id)))
        } catch {
            observer.cancel()
            await coordinator.stop()
            await observer.value
            throw error
        }
        observer.cancel()
        await coordinator.stop()
        await observer.value
        let reopened = try await makeRepository(at: url)
        let saved = try await reopened.fetchTodayVisits()
        XCTAssertEqual(saved.count, 3)
        XCTAssertTrue(saved.allSatisfy { $0.syncStatus == .synced })
    }

    @MainActor
    func testTimeoutAndServerErrorRetryThenSync() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try await makeRepository(at: directory.appendingPathComponent("visits.store"))
        _ = try await repository.saveVisit(shopName: "Retry Shop", outcome: .completed, notes: "Keep")
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [
            .networkError(.timedOut), .httpError(503)
        ]))
        let session = MockVisitURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let api = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: session)
        let manager = SyncManager(repository: repository, api: api,
                                  retryPolicy: RetryPolicy(initialDelay: 0.1, maximumDelay: 0.4))
        let coordinator = NetworkSyncCoordinator(monitor: MockNetworkMonitor(initial: .online), syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil {
                let visit = try await repository.fetchTodayVisits().first
                return visit?.retryCount == 2 && visit?.nextRetryAt != nil
            }
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let visit = try await repository.fetchTodayVisits().first
            XCTAssertEqual(visit?.retryCount, 2)
            XCTAssertEqual(visit?.notes, "Keep")
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testPermanentFailureRemainsOnDisk() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("visits.store")
        let repository = try await makeRepository(at: url)
        let original = try await repository.saveVisit(shopName: "Rejected Shop", outcome: .shopClosed, notes: "Keep")
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.httpError(400)]))
        let session = MockVisitURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let api = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: session)
        let manager = SyncManager(repository: repository, api: api)
        let coordinator = NetworkSyncCoordinator(monitor: MockNetworkMonitor(initial: .online), syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .failed }
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
        let reopened = try await makeRepository(at: url)
        let visit = try await reopened.fetchTodayVisits().first
        XCTAssertEqual(visit?.id, original.id)
        XCTAssertEqual(visit?.notes, "Keep")
        XCTAssertEqual(visit?.syncStatus, .failed)
        XCTAssertNil(visit?.nextRetryAt)
    }

    @MainActor
    func testLostResponseRetriesWithoutDuplicateServerRecord() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try await makeRepository(at: directory.appendingPathComponent("visits.store"))
        _ = try await repository.saveVisit(shopName: "Once Shop", outcome: .completed, notes: "")
        await MockVisitAPIService.shared.configure(.init(delay: .zero, responses: [.responseLost]))
        let session = MockVisitURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let api = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: session)
        let manager = SyncManager(repository: repository, api: api,
                                  retryPolicy: RetryPolicy(initialDelay: 0.05, maximumDelay: 0.2))
        let coordinator = NetworkSyncCoordinator(monitor: MockNetworkMonitor(initial: .online), syncManager: manager)
        await coordinator.start()
        do {
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
            let count = await MockVisitAPIService.shared.storedVisitCount()
            let visit = try await repository.fetchTodayVisits().first
            XCTAssertEqual(count, 1)
            XCTAssertEqual(visit?.retryCount, 1)
        } catch {
            await coordinator.stop()
            throw error
        }
        await coordinator.stop()
    }

    @MainActor
    func testBackgroundCancelsRequestAndForegroundResumes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try await makeRepository(at: directory.appendingPathComponent("visits.store"))
        _ = try await repository.saveVisit(shopName: "Resume Shop", outcome: .completed, notes: "")
        await MockVisitAPIService.shared.configure(.init(delay: .seconds(60)))
        let session = MockVisitURLProtocol.makeSession()
        defer { session.invalidateAndCancel() }
        let client = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: session)
        let api = ObservedVisitAPI(client: client)
        let manager = SyncManager(repository: repository, api: api)
        let coordinator = NetworkSyncCoordinator(monitor: MockNetworkMonitor(initial: .online), syncManager: manager)
        let list = TodayVisitsViewModel(repository: repository, sync: coordinator)
        let observer = Task { await list.observeSyncUpdates() }
        await coordinator.start()
        do {
            try await waitUntil { await api.started == 1 }
            try await waitUntil { list.syncingVisitID != nil }
            await coordinator.stop()
            try await waitUntil { await api.finished == 1 }
            try await waitUntil { list.syncingVisitID == nil }
            let interrupted = try await repository.fetchTodayVisits().first
            XCTAssertEqual(interrupted?.syncStatus, .pending)
            XCTAssertEqual(interrupted?.retryCount, 0)
            await MockVisitAPIService.shared.configure(.init(delay: .zero))
            await coordinator.start()
            try await waitUntil { try await repository.fetchTodayVisits().first?.syncStatus == .synced }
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

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor
    private func makeRepository(at url: URL) async throws -> SwiftDataVisitRepository {
        try await Task.detached {
            let schema = Schema([Visit.self])
            let configuration = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            return SwiftDataVisitRepository(modelContainer: container)
        }.value
    }

    @MainActor
    private func waitUntil(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<800 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }
}

private actor ObservedVisitAPI: VisitAPIProviding {
    let client: VisitAPIClient
    private(set) var started = 0
    private(set) var finished = 0

    init(client: VisitAPIClient) { self.client = client }

    func submit(_ visit: VisitSnapshot) async throws -> VisitReceipt {
        started += 1
        defer { finished += 1 }
        return try await client.submit(visit)
    }
}
