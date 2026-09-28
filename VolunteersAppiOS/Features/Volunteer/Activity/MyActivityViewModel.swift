import Foundation
import Combine

@MainActor
final class MyActivityViewModel: ObservableObject {
    @Published private(set) var items: [VolunteerActivityItem] = []
    @Published var selectedType: VolunteerActivityType = .all
    @Published var query = ""
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = MyActivityRepository()

    var filteredItems: [VolunteerActivityItem] {
        let byType = typeFilteredItems
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return byType }
        return byType.filter { item in
            item.title.lowercased().contains(cleanQuery)
                || item.subtitle.lowercased().contains(cleanQuery)
                || item.referenceId.lowercased().contains(cleanQuery)
                || item.status.displayTitle.lowercased().contains(cleanQuery)
        }
    }

    var pendingItems: [VolunteerActivityItem] {
        filteredItems.filter { $0.status.isPendingLike }
    }

    var approvedItems: [VolunteerActivityItem] {
        filteredItems.filter { $0.status.isApprovedLike }
    }

    var rejectedItems: [VolunteerActivityItem] {
        filteredItems.filter { $0.status.isRejectedLike }
    }

    var otherItems: [VolunteerActivityItem] {
        filteredItems.filter { item in
            !item.status.isPendingLike && !item.status.isApprovedLike && !item.status.isRejectedLike
        }
    }

    var totalForCurrentType: Int {
        typeFilteredItems.count
    }

    private var typeFilteredItems: [VolunteerActivityItem] {
        switch selectedType {
        case .all:
            return items
        case .event:
            return items.filter { $0.type == .event }
        case .job:
            return items.filter { $0.type == .job }
        }
    }

    func refresh(for user: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            items = try await repository.fetchActivity(for: user.uid)
            statusMessage = items.isEmpty ? "No activity found." : "Loaded \(items.count) activity item(s)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
