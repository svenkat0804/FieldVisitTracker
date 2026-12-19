import Foundation

struct RetryPolicy: Sendable {
    let initialDelay: TimeInterval
    let maximumDelay: TimeInterval

    init(initialDelay: TimeInterval = 2, maximumDelay: TimeInterval = 300) {
        precondition(initialDelay > 0 && maximumDelay >= initialDelay)
        self.initialDelay = initialDelay
        self.maximumDelay = maximumDelay
    }

    func delay(afterFailure failureCount: Int) -> TimeInterval {
        let exponent = min(max(failureCount, 1), 31) - 1
        return min(maximumDelay, initialDelay * pow(2, Double(exponent)))
    }
}

protocol SyncClock: Sendable {
    func now() -> Date
    func sleep(until date: Date) async throws
}

struct SystemSyncClock: SyncClock {
    func now() -> Date { .now }

    func sleep(until date: Date) async throws {
        try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
    }
}
