import Combine
import SwiftUI
import UIKit

struct TodayVisitsView: View {
    @StateObject private var viewModel: TodayVisitsViewModel
    @State private var showingAddVisit = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let repository: any VisitRepository
    private let sync: any VisitSynchronizing

    init(repository: any VisitRepository, sync: any VisitSynchronizing) {
        self.repository = repository
        self.sync = sync
        _viewModel = StateObject(wrappedValue: TodayVisitsViewModel(repository: repository, sync: sync))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let error = viewModel.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                            Button("Try again") { Task { await viewModel.loadVisits() } }
                        }
                    }
                    if viewModel.isLoading && viewModel.visits.isEmpty {
                        ProgressView("Loading visits")
                            .frame(maxWidth: .infinity)
                            .padding()
                    } else if viewModel.visits.isEmpty && viewModel.errorMessage == nil {
                        emptyState
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.visits) { visit in
                                VisitRowView(visit: visit, isSyncing: viewModel.syncingVisitID == visit.id)
                            }
                        }
                    }
                }
                .frame(maxWidth: 640)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Today's Visits")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showingAddVisit = true } label: {
                        Label("Add Visit", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddVisit, onDismiss: {
                Task { await viewModel.loadVisits() }
            }) {
                NavigationStack {
                    AddVisitView(repository: repository, sync: sync)
                }
            }
            .refreshable { await viewModel.loadVisits() }
            .task(id: scenePhase) {
                await viewModel.observeSyncUpdates()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                Task { await viewModel.loadVisits() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text("\(viewModel.visits.count) \(viewModel.visits.count == 1 ? "visit" : "visits")")
                    .font(.title2.weight(.semibold))
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Label(viewModel.networkState.title, systemImage: viewModel.networkState.symbol)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Network status: \(viewModel.networkState.title)")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No visits today", systemImage: "storefront")
        } description: {
            Text("Add a visit to keep a record of your field work.")
        } actions: {
            Button("Add Visit") { showingAddVisit = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

