import Combine
import Foundation

@MainActor
final class AddVisitViewModel: ObservableObject {
    @Published var shopName = "" {
        didSet {
            if !shopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                shopNameError = nil
            }
        }
    }
    @Published var outcome: VisitOutcome = .completed
    @Published var notes = ""
    @Published private(set) var shopNameError: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isSaving = false
    @Published var didSave = false

    private let repository: any VisitRepository
    private let sync: any VisitSynchronizing

    init(repository: any VisitRepository, sync: any VisitSynchronizing) {
        self.repository = repository
        self.sync = sync
    }

    func save() async {
        guard !isSaving, !didSave else { return }
        let name = shopName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            shopNameError = "Enter a shop name to save this visit."
            return
        }

        shopNameError = nil
        errorMessage = nil
        isSaving = true
        defer { isSaving = false }

        do {
            _ = try await repository.saveVisit(shopName: name, outcome: outcome, notes: notes)
            didSave = true
            await sync.requestSync()
        } catch {
            errorMessage = "Your visit could not be saved. \(error.localizedDescription)"
        }
    }
}
