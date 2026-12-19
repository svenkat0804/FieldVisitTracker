import Foundation

/// A value that can safely cross the repository's actor boundary.
struct VisitSnapshot: Identifiable, Equatable, Sendable {
    let id: UUID
    let shopName: String
    let outcome: VisitOutcome
    let notes: String
    let createdAt: Date
    let syncStatus: SyncStatus
    let retryCount: Int
    let nextRetryAt: Date?

    init(visit: Visit) {
        id = visit.id
        shopName = visit.shopName
        outcome = visit.outcome
        notes = visit.notes
        createdAt = visit.createdAt
        syncStatus = visit.syncStatus
        retryCount = visit.retryCount
        nextRetryAt = visit.nextRetryAt
    }
}
