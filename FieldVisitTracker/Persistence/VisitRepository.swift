import Foundation

protocol VisitRepository: Sendable {
    func saveVisit(shopName: String, outcome: VisitOutcome, notes: String) async throws -> VisitSnapshot
    func fetchTodayVisits() async throws -> [VisitSnapshot]
    func fetchPendingVisits() async throws -> [VisitSnapshot]
    func nextRetryDate() async throws -> Date?
    func updateSyncStatus(id: UUID, status: SyncStatus, nextRetryAt: Date?) async throws
}

enum VisitRepositoryError: LocalizedError {
    case emptyShopName
    case visitNotFound(UUID)
    case invalidStatusTransition
    case persistence(operation: String, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .emptyShopName:
            return "Enter a shop name."
        case .visitNotFound:
            return "The visit could not be found."
        case .invalidStatusTransition:
            return "A synced visit cannot be changed back to an unsynced status."
        case .persistence(let operation, let underlying):
            return "Could not \(operation) visits. \(underlying.localizedDescription)"
        }
    }
}
