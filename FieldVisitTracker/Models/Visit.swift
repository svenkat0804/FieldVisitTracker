import Foundation
import SwiftData

@Model
final class Visit {
    @Attribute(.unique) private(set) var id: UUID
    var shopName: String
    var outcome: VisitOutcome
    var notes: String
    private(set) var createdAt: Date
    private(set) var syncStatus: SyncStatus
    private(set) var retryCount: Int
    private(set) var nextRetryAt: Date?

    init(
        id: UUID = UUID(),
        shopName: String,
        outcome: VisitOutcome,
        notes: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.shopName = shopName
        self.outcome = outcome
        self.notes = notes
        self.createdAt = createdAt
        self.syncStatus = .pending
        self.retryCount = 0
        self.nextRetryAt = nil
    }

    func markSynced() {
        syncStatus = .synced
        nextRetryAt = nil
    }

    func markPending() {
        syncStatus = .pending
        nextRetryAt = nil
    }

    func markFailed(nextRetryAt: Date?) {
        syncStatus = .failed
        retryCount += 1
        self.nextRetryAt = nextRetryAt
    }
}
