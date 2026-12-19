import Foundation
import SwiftData

@ModelActor
actor SwiftDataVisitRepository: VisitRepository {
    func saveVisit(shopName: String, outcome: VisitOutcome, notes: String) async throws -> VisitSnapshot {
        let name = shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw VisitRepositoryError.emptyShopName }

        let visit = Visit(shopName: name, outcome: outcome, notes: notes)
        modelContext.insert(visit)
        try saveChanges(operation: "save")
        return VisitSnapshot(visit: visit)
    }

    func fetchTodayVisits() async throws -> [VisitSnapshot] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            return []
        }
        let descriptor = FetchDescriptor<Visit>(
            predicate: #Predicate { $0.createdAt >= start && $0.createdAt < end },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return try fetch(descriptor, operation: "fetch today's")
    }

    /// Includes pending visits and failed visits whose scheduled retry is due.
    func fetchPendingVisits() async throws -> [VisitSnapshot] {
        let now = Date.now
        let descriptor = FetchDescriptor<Visit>(sortBy: [SortDescriptor(\.createdAt)])
        return try fetch(descriptor, operation: "fetch pending").filter { visit in
            visit.syncStatus == .pending ||
                (visit.syncStatus == .failed && visit.nextRetryAt.map { $0 <= now } == true)
        }
    }

    func nextRetryDate() async throws -> Date? {
        let descriptor = FetchDescriptor<Visit>()
        return try fetch(descriptor, operation: "fetch retry dates")
            .filter { $0.syncStatus == .failed }
            .compactMap(\.nextRetryAt)
            .min()
    }

    func updateSyncStatus(id: UUID, status: SyncStatus, nextRetryAt: Date? = nil) async throws {
        let descriptor = FetchDescriptor<Visit>(predicate: #Predicate { $0.id == id })
        let visit: Visit
        do {
            guard let found = try modelContext.fetch(descriptor).first else {
                throw VisitRepositoryError.visitNotFound(id)
            }
            visit = found
        } catch let error as VisitRepositoryError {
            throw error
        } catch {
            throw VisitRepositoryError.persistence(operation: "fetch", underlying: error)
        }

        guard visit.syncStatus != .synced || status == .synced else {
            throw VisitRepositoryError.invalidStatusTransition
        }
        guard visit.syncStatus != status || status == .failed else { return }

        switch status {
        case .pending:
            visit.markPending()
        case .synced:
            visit.markSynced()
        case .failed:
            visit.markFailed(nextRetryAt: nextRetryAt)
        }
        try saveChanges(operation: "update")
    }

    private func fetch(_ descriptor: FetchDescriptor<Visit>, operation: String) throws -> [VisitSnapshot] {
        do {
            return try modelContext.fetch(descriptor).map { VisitSnapshot(visit: $0) }
        } catch {
            throw VisitRepositoryError.persistence(operation: operation, underlying: error)
        }
    }

    private func saveChanges(operation: String) throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw VisitRepositoryError.persistence(operation: operation, underlying: error)
        }
    }
}
