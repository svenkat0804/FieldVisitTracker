import Foundation
import Network

actor LiveNetworkMonitor: NetworkMonitoring {
    private var monitor: NWPathMonitor?
    private var continuation: AsyncStream<NetworkState>.Continuation?
    private var generation: UUID?
    private let queue = DispatchQueue(label: "FieldVisitTracker.NetworkMonitor")

    func start() -> AsyncStream<NetworkState> {
        // The coordinator owns one subscription at a time.
        stop()
        let id = UUID()
        let (stream, continuation) = AsyncStream<NetworkState>.makeStream()
        let monitor = NWPathMonitor()
        generation = id
        self.monitor = monitor
        self.continuation = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.stopIfCurrent(id) }
        }
        monitor.pathUpdateHandler = { path in
            continuation.yield(path.status == .satisfied ? .online : .offline)
        }
        monitor.start(queue: queue)
        SyncLog.live.event("Network monitor started")
        return stream
    }

    func stop() {
        generation = nil
        monitor?.pathUpdateHandler = nil
        monitor?.cancel()
        monitor = nil
        continuation?.finish()
        continuation = nil
    }

    private func stopIfCurrent(_ id: UUID) {
        guard generation == id else { return }
        stop()
    }
}
