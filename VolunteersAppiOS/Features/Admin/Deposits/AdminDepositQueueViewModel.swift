import Foundation
import Combine

enum AdminDepositFilter: String, CaseIterable, Identifiable {
    case open
    case failed
    case completed
    case all

    var id: String { rawValue }

    var label: String {
        rawValue.capitalized
    }

    var statuses: [String]? {
        switch self {
        case .open:
            return ["PENDING", "PROCESSING_BANK", "PENDING_SETTLEMENT"]
        case .failed:
            return ["FAILED"]
        case .completed:
            return ["COMPLETED"]
        case .all:
            return nil
        }
    }
}

@MainActor
final class AdminDepositQueueViewModel: ObservableObject {
    @Published var activeFilter: AdminDepositFilter = .open
    @Published var query = ""
    @Published private(set) var items: [AdminDepositRequestRecord] = []
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = OwnerAdminRepository()

    var filteredItems: [AdminDepositRequestRecord] {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return items }
        return items.filter { item in
            item.requesterName.lowercased().contains(cleanQuery)
                || item.requesterId.lowercased().contains(cleanQuery)
                || item.paymentMethodId.lowercased().contains(cleanQuery)
                || item.methodType.lowercased().contains(cleanQuery)
                || item.status.lowercased().contains(cleanQuery)
                || item.currency.lowercased().contains(cleanQuery)
                || (item.sourceLabel?.lowercased().contains(cleanQuery) ?? false)
                || (item.detailMessage?.lowercased().contains(cleanQuery) ?? false)
        }
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            items = try await repository.listDepositRequests(statuses: activeFilter.statuses)
            statusMessage = items.isEmpty ? "No deposit requests in this filter." : "Loaded \(items.count) deposit request(s)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
