import SwiftUI

struct AddVisitView: View {
    @StateObject private var viewModel: AddVisitViewModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var shopNameFocused: Bool
    @ScaledMetric(relativeTo: .body) private var editorHeight = 120

    init(repository: any VisitRepository, sync: any VisitSynchronizing) {
        _viewModel = StateObject(wrappedValue: AddVisitViewModel(repository: repository, sync: sync))
    }

    var body: some View {
        Form {
            Section {
                TextField("Shop name", text: $viewModel.shopName)
                    .textInputAutocapitalization(.words)
                    .focused($shopNameFocused)
                    .accessibilityHint("Required")
                if let error = viewModel.shopNameError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Picker("Outcome", selection: $viewModel.outcome) {
                    ForEach(VisitOutcome.allCases, id: \.self) { outcome in
                        Text(outcome.title).tag(outcome)
                    }
                }
            } header: {
                Text("Visit details")
            }

            Section {
                TextEditor(text: $viewModel.notes)
                    .frame(minHeight: editorHeight)
                    .accessibilityLabel("Notes")
            } header: {
                Text("Notes")
            } footer: {
                Text("Add any details you want to remember.")
            }

            if let error = viewModel.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Add Visit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .disabled(viewModel.isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    shopNameFocused = false
                    Task {
                        await viewModel.save()
                        if viewModel.shopNameError != nil { shopNameFocused = true }
                    }
                } label: {
                    if viewModel.isSaving {
                        ProgressView()
                    } else {
                        Text("Save").fontWeight(.semibold)
                    }
                }
                .disabled(viewModel.isSaving || viewModel.didSave)
            }
        }
        .interactiveDismissDisabled(viewModel.isSaving || viewModel.didSave)
        .alert("Visit saved", isPresented: $viewModel.didSave) {
            Button("Done") { dismiss() }
        } message: {
            Text("Your visit has been saved on this device.")
        }
    }
}
