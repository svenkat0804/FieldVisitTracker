import SwiftData

/// The composition root for the application's shared dependencies.
struct AppDependencies: Sendable {
    let modelContainer: ModelContainer
    let visitRepository: any VisitRepository
    let visitAPI: any VisitAPIProviding
    let syncManager: SyncManager
    let networkMonitor: any NetworkMonitoring
    let networkSync: NetworkSyncCoordinator

    init(modelContainer: ModelContainer, visitRepository: any VisitRepository, visitAPI: any VisitAPIProviding,
         networkMonitor: any NetworkMonitoring = LiveNetworkMonitor()) {
        self.modelContainer = modelContainer
        self.visitRepository = visitRepository
        self.visitAPI = visitAPI
        let syncManager = SyncManager(repository: visitRepository, api: visitAPI)
        self.syncManager = syncManager
        self.networkMonitor = networkMonitor
        self.networkSync = NetworkSyncCoordinator(monitor: networkMonitor, syncManager: syncManager)
    }

    static func live() async throws -> AppDependencies {
        try await Task.detached {
            let container = try AppModelContainer.make()
            let repository = SwiftDataVisitRepository(modelContainer: container)
            let api = VisitAPIClient(endpoint: MockVisitURLProtocol.endpoint, session: MockVisitURLProtocol.makeSession())
            return AppDependencies(modelContainer: container, visitRepository: repository, visitAPI: api)
        }.value
    }
}
