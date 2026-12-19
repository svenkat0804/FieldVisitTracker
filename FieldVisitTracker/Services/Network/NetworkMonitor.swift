import Foundation

enum NetworkState: Sendable, Equatable {
    case unknown
    case offline
    case online
}

struct SyncActivity: Sendable {
    let network: NetworkState
    let syncingVisitID: UUID?
}

protocol NetworkMonitoring: Sendable {
    func start() async -> AsyncStream<NetworkState>
    func stop() async
}
