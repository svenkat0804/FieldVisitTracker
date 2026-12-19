import Foundation

protocol VisitSynchronizing: Sendable {
    func requestSync() async
    func updates() async -> AsyncStream<Void>
    func activity() async -> SyncActivity
}

/// Owns one worker and one retry timer. All coordination stays on this actor.
actor SyncManager {
    private let repository: any VisitRepository
    private let api: any VisitAPIProviding
    private let retryPolicy: RetryPolicy
    private let clock: any SyncClock
    private let log: SyncLog

    private var worker: Task<Void, Never>?
    private var retryTimer: Task<Void, Never>?
    private var needsAnotherPass = false
    private var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
    private(set) var syncingVisitID: UUID?
    private(set) var lastError: String?

    init(
        repository: any VisitRepository,
        api: any VisitAPIProviding,
        retryPolicy: RetryPolicy = RetryPolicy(),
        clock: any SyncClock = SystemSyncClock(),
        log: SyncLog = .live
    ) {
        self.repository = repository
        self.api = api
        self.retryPolicy = retryPolicy
        self.clock = clock
        self.log = log
    }

    func requestSync() {
        log.event("Sync requested")
        needsAnotherPass = true
        retryTimer?.cancel()
        retryTimer = nil
        guard worker == nil else { return }
        worker = Task { await self.runWorker() }
    }

    /// Waits for the current pass, useful for callers and deterministic tests.
    func syncNow() async {
        requestSync()
        let currentWorker = worker
        await currentWorker?.value
    }

    func stop() {
        needsAnotherPass = false
        worker?.cancel()
        retryTimer?.cancel()
        retryTimer = nil
    }

    func updates() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        return stream
    }

    private func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    func publishUpdate() {
        for observer in observers.values { observer.yield(()) }
    }

    private func runWorker() async {
        while !Task.isCancelled {
            needsAnotherPass = false
            lastError = nil
            var persistenceFailed = false
            do {
                let visits = try await repository.fetchPendingVisits()
                for visit in visits {
                    guard !Task.isCancelled else { break }
                    if await synchronize(visit) { persistenceFailed = true }
                }
            } catch {
                if !Task.isCancelled {
                    lastError = error.localizedDescription
                    persistenceFailed = true
                }
            }

            guard !Task.isCancelled else { break }
            if !needsAnotherPass {
                var nextDate: Date?
                if !persistenceFailed {
                    do {
                        nextDate = try await repository.nextRetryDate()
                    } catch {
                        lastError = error.localizedDescription
                        persistenceFailed = true
                    }
                }
                // A request may have arrived while the repository was suspended.
                if !needsAnotherPass && !Task.isCancelled {
                    if persistenceFailed {
                        nextDate = clock.now().addingTimeInterval(retryPolicy.delay(afterFailure: 1))
                    }
                    if let nextDate { scheduleRetry(at: nextDate) }
                }
            }
            if !needsAnotherPass { break }
        }

        worker = nil
        // A request made during cancellation must still be serviced.
        if needsAnotherPass { requestSync() }
    }

    /// Returns true when a local update failed and needs a later attempt.
    private func synchronize(_ visit: VisitSnapshot) async -> Bool {
        syncingVisitID = visit.id
        publishUpdate()
        defer {
            syncingVisitID = nil
            publishUpdate()
        }
        let status: SyncStatus
        var nextRetryAt: Date?
        do {
            _ = try await api.submit(visit)
            try Task.checkCancellation()
            log.event("Visit uploaded successfully")
            status = .synced
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return false }
            status = .failed
            let retryable = (error as? VisitAPIError)?.isRetryable ?? true
            if retryable {
                let delay = retryPolicy.delay(afterFailure: visit.retryCount + 1)
                nextRetryAt = clock.now().addingTimeInterval(delay)
            }
        }

        do {
            try Task.checkCancellation()
            try await repository.updateSyncStatus(id: visit.id, status: status, nextRetryAt: nextRetryAt)
            log.event(status == .synced ? "Visit status updated to Synced" : "Visit status updated to Failed")
            return false
        } catch {
            if !Task.isCancelled { lastError = error.localizedDescription }
            return !Task.isCancelled
        }
    }

    private func scheduleRetry(at date: Date) {
        let clock = self.clock
        retryTimer = Task {
            do {
                try await clock.sleep(until: date)
                try Task.checkCancellation()
                self.retryTimer = nil
                self.requestSync()
            } catch {
                // Cancellation replaces or stops the timer.
            }
        }
    }
}
