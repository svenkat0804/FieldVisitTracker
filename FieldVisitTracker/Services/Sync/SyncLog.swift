import OSLog

/// Lifecycle diagnostics contain no visit contents.
struct SyncLog: Sendable {
    private let write: @Sendable (String) -> Void

    init(_ write: @escaping @Sendable (String) -> Void) {
        self.write = write
    }

    func event(_ message: String) { write(message) }

    static let live = SyncLog { message in
        Logger(subsystem: "sampletest.FieldVisitTracker", category: "Sync")
            .debug("\(message, privacy: .public)")
    }
}
