import Combine
import Foundation

@MainActor
final class SharedContentStore: ObservableObject {
    @Published private(set) var items: [SharedContentItem] = []
    @Published private(set) var isLoading = false

    func refresh(households: [Household]) async {
        let sharedHouseholds = households.filter { !$0.cloudRecordName.isEmpty }
        guard !sharedHouseholds.isEmpty else {
            items = []
            return
        }

        isLoading = true
        defer { isLoading = false }

        var loadedItems: [SharedContentItem] = []
        for household in sharedHouseholds {
            do {
                loadedItems += try await CloudKitSharedContentService().fetchSharedContent(for: household)
            } catch {
                continue
            }
        }
        items = loadedItems
    }
}
