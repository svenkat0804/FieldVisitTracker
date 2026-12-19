import Foundation

/// Connects connectivity changes to synchronization without exposing Network APIs to the UI.
actor NetworkSyncCoordinator: VisitSynchronizing {
    private let monitor: any NetworkMonitoring
    private let syncManager: SyncManager
    private let log: SyncLog
    private var monitoring: Task<Void, Never>?
    private var wantsMonitoring = false
    private var lifecycleRevision = 0
    private(set) var state: NetworkState = .unknown

    init(monitor: any NetworkMonitoring, syncManager: SyncManager, log: SyncLog = .live) {
        self.monitor = monitor
        self.syncManager = syncManager
        self.log = log
    }

    func start() {
        wantsMonitoring = true
        guard monitoring == nil else { return }
        monitoring = Task { await self.run() }
    }

    /// Scene notifications can arrive through tasks in a different order.
    func setActive(_ active: Bool, revision: Int) async {
        guard revision > lifecycleRevision else { return }
        lifecycleRevision = revision
        if active {
            start()
        } else {
            await stop()
        }
    }

    func stop() async {
        wantsMonitoring = false
        let current = monitoring
        current?.cancel()
        await current?.value
    }

    func requestSync() async {
        guard wantsMonitoring, state == .online else { return }
        await syncManager.requestSync()
    }

    func updates() async -> AsyncStream<Void> {
        await syncManager.updates()
    }

    func activity() async -> SyncActivity {
        let visitID = await syncManager.syncingVisitID
        return SyncActivity(network: state, syncingVisitID: visitID)
    }

    private func run() async {
        let states = await monitor.start()
        for await newState in states {
            guard !Task.isCancelled else { break }
            guard newState != state else { continue }
            state = newState
            switch newState {
            case .offline: log.event("Network changed to Offline")
            case .online: log.event("Network changed to Online")
            case .unknown: log.event("Network state unknown")
            }
            await syncManager.publishUpdate()
            switch newState {
            case .online:
                await syncManager.requestSync()
            case .offline, .unknown:
                await syncManager.stop()
            }
        }

        await monitor.stop()
        await syncManager.stop()
        state = .unknown
        await syncManager.publishUpdate()
        monitoring = nil
        // A foreground transition may have arrived while cleanup was suspended.
        if wantsMonitoring && Task.isCancelled {
            start()
        } else {
            wantsMonitoring = false
        }
    }
}
