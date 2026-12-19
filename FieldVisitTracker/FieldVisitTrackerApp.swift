import Combine
import SwiftData
import SwiftUI
import UIKit

@main
struct FieldVisitTrackerApp: App {
    @State private var dependencies: Result<AppDependencies, Error>?
    @State private var isStarting = false
    @State private var lifecycleRevision = 0

    var body: some Scene {
        WindowGroup {
            AppRootView(dependencies: dependencies, onMonitoringChange: updateMonitoring)
                .task { await start() }
        }
    }

    @MainActor
    private func start() async {
        guard dependencies == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        do {
            dependencies = .success(try await AppDependencies.live())
        } catch {
            dependencies = .failure(error)
        }
    }

    @MainActor
    private func updateMonitoring(_ active: Bool) {
        guard case .success(let dependencies) = dependencies else { return }
        lifecycleRevision += 1
        let revision = lifecycleRevision
        SyncLog.live.event(active ? "Scene active" : "Scene background")
        Task { await dependencies.networkSync.setActive(active, revision: revision) }
    }
}

private struct AppRootView: View {
    let dependencies: Result<AppDependencies, Error>?
    let onMonitoringChange: @MainActor (Bool) -> Void

    var body: some View {
        Group {
            switch dependencies {
            case .success(let dependencies):
                TodayVisitsView(repository: dependencies.visitRepository, sync: dependencies.networkSync)
                    .modelContainer(dependencies.modelContainer)
                    .onAppear {
                        switch UIApplication.shared.applicationState {
                        case .active: onMonitoringChange(true)
                        case .background: onMonitoringChange(false)
                        default: break // didBecomeActive follows the inactive launch state.
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                        onMonitoringChange(true)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                        onMonitoringChange(false)
                    }
            case .failure(let error):
                ContentUnavailableView {
                    Label("Unable to open visits", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                }
            case nil:
                ProgressView("Opening visits")
            }
        }
    }
}
