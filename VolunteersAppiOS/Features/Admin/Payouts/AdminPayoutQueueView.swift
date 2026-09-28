import SwiftUI
import Foundation

struct AdminPayoutQueueView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = AdminPayoutQueueViewModel()
    @State private var showReverseConfirmation = false

    var body: some View {
        AdminPayoutQueueListContent(
            viewModel: viewModel,
            canManageReversals: canManageReversals,
            showReverseConfirmation: $showReverseConfirmation
        )
        .navigationTitle("Payout Queue")
        .confirmationDialog(
            "Confirm reversal for selected payout requests?",
            isPresented: $showReverseConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reverse Now", role: .destructive) {
                Task { await viewModel.reverseSelected() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action should only be used when settlement failed. Provider-hosted payouts are marked for partner-side reversal and do not credit an in-app wallet.")
        }
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .alert("Error", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    private var canManageReversals: Bool {
        user.role == .owner || user.role == .admin
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )
    }
}

private struct AdminPayoutQueueListContent: View {
    @ObservedObject var viewModel: AdminPayoutQueueViewModel
    let canManageReversals: Bool
    @Binding var showReverseConfirmation: Bool
    @State private var visibleItemCount = 5

    private let queuePageSize = 5

    private var displayedItems: [AdminPayoutRequestRecord] {
        Array(viewModel.filteredItems.prefix(visibleItemCount))
    }

    private var remainingItemCount: Int {
        max(0, viewModel.filteredItems.count - displayedItems.count)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.PAYOUT_QUEUE,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Payout Queue Reviewer",
                        mission: "Protect funds flow while keeping valid payouts moving.",
                        responsibilities: [
                            "Review payout status, destination context, and reversal risk carefully.",
                            "Use reversals only when settlement failed or fraud response requires it.",
                            "Document reasons clearly before changing payout state.",
                            "Coordinate with support and KYC when identity or fraud signals appear."
                        ],
                        escalationRule: "Escalate large-value or fraud-linked payout incidents immediately."
                    )
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    AdminInfoBanner(message: status, icon: "checkmark.seal.fill", accent: .green)
                }

                AdminSectionCard(
                    title: "Filters",
                    subtitle: "Narrow the payout queue by status or search",
                    icon: "line.3.horizontal.decrease.circle.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    AdminFilterPillBar(
                        filters: AdminPayoutFilter.allCases,
                        selection: $viewModel.activeFilter,
                        label: { $0.label },
                        onChange: {
                            visibleItemCount = queuePageSize
                            viewModel.clearSelection()
                            Task { await viewModel.refresh() }
                        }
                    )

                    AdminSearchField(
                        placeholder: "Search by user, id, status, destination",
                        text: $viewModel.query
                    )
                    .onChange(of: viewModel.query) { _ in
                        visibleItemCount = queuePageSize
                        viewModel.clearSelection()
                    }

                    Text("Queue preview \(displayedItems.count) of \(viewModel.filteredItems.count) • Selected \(viewModel.selectedIds.count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if canManageReversals {
                    AdminSectionCard(
                        title: "Payout Actions",
                        subtitle: "Select shown requests and reverse only when settlement failed",
                        icon: "arrow.uturn.backward.circle.fill",
                        accent: .red
                    ) {
                        TextField("Reversal reason (minimum 12 characters)", text: $viewModel.reversalReason, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        HStack {
                            Button("Select shown (\(displayedItems.count))") {
                                viewModel.select(displayedItems)
                            }
                            .disabled(displayedItems.isEmpty || viewModel.isReversing)

                            Spacer()

                            Button("Clear selection") {
                                viewModel.clearSelection()
                            }
                            .disabled(viewModel.selectedIds.isEmpty || viewModel.isReversing)
                        }
                        .font(.subheadline.weight(.semibold))

                        Button(role: .destructive) {
                            showReverseConfirmation = true
                        } label: {
                            if viewModel.isReversing {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("Reverse selected (\(viewModel.selectedIds.count))")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(!viewModel.canReverse)
                    }
                }

                AdminSectionCard(
                    title: "Queue",
                    subtitle: "Showing \(displayedItems.count) of \(viewModel.filteredItems.count) settlement requests",
                    icon: "tray.full.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    if viewModel.isLoading && viewModel.filteredItems.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading payout queue...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    } else if viewModel.filteredItems.isEmpty {
                        AdminEmptyState(
                            icon: "tray",
                            title: "No payout requests",
                            message: "No payout requests match this filter."
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(displayedItems) { item in
                                AdminPayoutQueueRow(
                                    item: item,
                                    canSelect: canManageReversals,
                                    isSelected: viewModel.selectedIds.contains(item.id),
                                    onToggleSelection: { viewModel.toggleSelection(item.id) }
                                )
                            }
                        }

                        if remainingItemCount > 0 {
                            Button {
                                visibleItemCount += queuePageSize
                            } label: {
                                Label(
                                    "Show \(min(queuePageSize, remainingItemCount)) more",
                                    systemImage: "chevron.down.circle.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        if displayedItems.count > queuePageSize {
                            Button("Show first \(queuePageSize)") {
                                visibleItemCount = queuePageSize
                                viewModel.clearSelection()
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }
}

private struct AdminPayoutQueueRow: View {
    let item: AdminPayoutRequestRecord
    let canSelect: Bool
    let isSelected: Bool
    let onToggleSelection: () -> Void

    var body: some View {
        AdminQueueItemCard(accent: AdminDesign.operationsAccent) {
            HStack(alignment: .top, spacing: 10) {
                if canSelect {
                    Button(action: onToggleSelection) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? .blue : .secondary)
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.requesterName)
                            .font(.headline)
                        Spacer(minLength: 8)
                        Text("\(item.currency) \(String(format: "%.2f", item.amount))")
                            .font(.subheadline.weight(.semibold))
                    }

                    Text(item.requesterId)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        AdminStatusBadge(item.status)
                        if item.afriexSelectionRequired {
                            AdminStatusBadge("Route Required", accent: .orange)
                        }
                        if item.providerAttentionRequired {
                            AdminStatusBadge("Needs Review", accent: .orange)
                        }
                        if item.refundActionRequired {
                            AdminStatusBadge("Refund Action", accent: .orange)
                        }
                    }

                    if let flowText = flowText {
                        rowCaption(flowText)
                    }

                    if let collectionText = collectionText {
                        rowCaption(collectionText)
                    }

                    if let settlementText = settlementText {
                        rowCaption(settlementText)
                    }

                    if let feeSplitText = feeSplitText {
                        rowCaption(feeSplitText)
                    }

                    if let feeUsdText = feeUsdText {
                        rowCaption(feeUsdText)
                    }

                    if let providerStatusText = providerStatusText {
                        rowCaption(providerStatusText)
                    }

                    if let providerAttentionText = providerAttentionText {
                        warningCaption(providerAttentionText)
                    }

                    if item.refundProcessed, item.refundAmount > 0 {
                        Text("Refund mirrored: \(refundAmountText)")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    if let refundSkipText = refundSkipText {
                        rowCaption(refundSkipText)
                    }

                    if let mirrorCreditText = mirrorCreditText {
                        rowCaption(mirrorCreditText)
                    }

                    if let destinationText = destinationText {
                        rowCaption(destinationText)
                    }

                    if let detailText = detailText {
                        rowCaption(detailText)
                    }

                    if let createdAtText = createdAtText {
                        Text(createdAtText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var refundAmountText: String {
        "\(item.currency) \(String(format: "%.2f", item.refundAmount))"
    }

    private var flowText: String? {
        guard let settlementCategory = item.settlementCategory, !settlementCategory.isEmpty else {
            return nil
        }
        return "Flow: \(settlementCategory.replacingOccurrences(of: "_", with: " "))"
    }

    private var collectionText: String? {
        guard let processor = item.processor, !processor.isEmpty else {
            return nil
        }
        return "Collection: \(processor)"
    }

    private var settlementText: String? {
        guard let settlementProvider = item.settlementProvider, !settlementProvider.isEmpty else {
            return nil
        }

        let providerChannel = item.providerChannel?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if providerChannel == "SWIFT" {
            return "Settlement: \(settlementProvider) via SWIFT"
        }

        guard let preferredRoute = item.afriexPreferredPayoutRoute, !preferredRoute.isEmpty else {
            return "Settlement: \(settlementProvider)"
        }

        return "Settlement: \(settlementProvider) via \(preferredRoute)"
    }

    private var feeSplitText: String? {
        let currency = item.transferFeeCurrency ?? item.currency
        let total = item.transferFeeAmount
        let provider = item.transferFeeProviderAmount
        let ownerTopUp = item.transferFeeTopUpAmount
        let ownerCardFee = item.stripeTransactionOwnerFeeAmount
        guard total != nil || provider != nil || ownerTopUp != nil || ownerCardFee != nil else {
            return nil
        }

        var parts: [String] = []
        if let total {
            parts.append("customer total \(money(total, code: currency))")
        }
        if let provider {
            parts.append("partner charge \(money(provider, code: currency))")
        }
        if let ownerTopUp {
            parts.append("owner top-up \(money(ownerTopUp, code: currency))")
        }
        if let ownerCardFee {
            parts.append("owner card fee \(money(ownerCardFee, code: currency))")
        }
        return "Fees: \(parts.joined(separator: " • "))"
    }

    private var feeUsdText: String? {
        var parts: [String] = []
        if let provider = item.transferFeeProviderUsd {
            parts.append("partner USD \(money(provider, code: "USD"))")
        }
        if let ownerTopUp = item.transferFeeTopUpUsd {
            parts.append("owner USD \(money(ownerTopUp, code: "USD"))")
        }
        if let ownerCardFee = item.stripeTransactionOwnerFeeUsd {
            parts.append("owner card USD \(money(ownerCardFee, code: "USD"))")
        }
        guard !parts.isEmpty else { return nil }
        return "Fee reconciliation: \(parts.joined(separator: " • "))"
    }

    private var providerStatusText: String? {
        guard let providerStatus = item.providerStatus, !providerStatus.isEmpty else {
            return nil
        }
        return "Partner status: \(providerStatus.replacingOccurrences(of: "_", with: " "))"
    }

    private var refundSkipText: String? {
        guard item.refundSkipped else {
            return nil
        }
        return item.refundSkipReason ?? "Refund was not posted into an in-app wallet."
    }

    private var mirrorCreditText: String? {
        guard item.walletCreditSkipped else {
            return nil
        }
        return item.walletCreditSkipReason ?? "No in-app balance credit was issued."
    }

    private var destinationText: String? {
        guard let destination = item.destinationLabel, !destination.isEmpty else {
            return nil
        }
        return destination
    }

    private var detailText: String? {
        guard let detailMessage = item.detailMessage, !detailMessage.isEmpty else {
            return nil
        }
        return detailMessage
    }

    private var providerAttentionText: String? {
        guard item.providerAttentionRequired else {
            return nil
        }
        if let providerAttentionMessage = item.providerAttentionMessage, !providerAttentionMessage.isEmpty {
            return providerAttentionMessage
        }
        if let providerPendingAgeMinutes = item.providerPendingAgeMinutes {
            return "Provider payout has been pending for \(providerPendingAgeMinutes) min and needs review."
        }
        return "Provider payout needs review."
    }

    private var createdAtText: String? {
        guard let createdAt = item.createdAt else {
            return nil
        }
        return DateFormatter.localizedString(from: createdAt, dateStyle: .medium, timeStyle: .short)
    }

    private func money(_ amount: Double, code: String) -> String {
        "\(code) \(String(format: "%.2f", amount))"
    }

    private func rowCaption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func warningCaption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.orange)
    }
}
