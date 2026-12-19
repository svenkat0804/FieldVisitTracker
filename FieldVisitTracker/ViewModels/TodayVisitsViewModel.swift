import Combine
import Foundation

@MainActor
final class TodayVisitsViewModel: ObservableObject {
    @Published private(set) var visits: [VisitSnapshot] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var networkState: NetworkState = .unknown
    @Published private(set) var syncingVisitID: UUID?

    private let repository: any VisitRepository
    private let sync: any VisitSynchronizing
    private let log: SyncLog
    private var loadID = 0

    init(repository: any VisitRepository, sync: any VisitSynchronizing, log: SyncLog = .live) {
        self.repository = repository
        self.sync = sync
        self.log = log
    }

    func observeSyncUpdates() async {
        let updates = await sync.updates()
        await loadActivity()
        guard !Task.isCancelled else { return }
        await loadVisits()
        if !Task.isCancelled && errorMessage == nil { log.event("UI refreshed automatically") }
        for await _ in updates {
            guard !Task.isCancelled else { return }
            await loadActivity()
            await loadVisits()
            if !Task.isCancelled && errorMessage == nil { log.event("UI refreshed automatically") }
        }
    }

    private func loadActivity() async {
        let activity = await sync.activity()
        guard !Task.isCancelled else { return }
        networkState = activity.network
        syncingVisitID = activity.syncingVisitID
    }

    func loadVisits() async {
        loadID += 1
        let currentLoad = loadID
        isLoading = true
        errorMessage = nil
        defer {
            if currentLoad == loadID { isLoading = false }
        }

        do {
            let result = try await repository.fetchTodayVisits()
            guard currentLoad == loadID, !Task.isCancelled else { return }
            visits = result
        } catch is CancellationError {
            return
        } catch {
            guard currentLoad == loadID else { return }
            errorMessage = "Could not load visits. \(error.localizedDescription)"
        }
    }
}
