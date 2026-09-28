import SwiftUI

struct AdminDepositQueueView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = AdminDepositQueueViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.DEPOSIT_QUEUE,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Deposit Queue Reviewer",
                        mission: "Audit archived top-up activity and settlement outcomes.",
                        responsibilities: [
                            "Review deposit status, funding method, and wallet credit flags.",
                            "Investigate failed or stuck settlement items with support.",
                            "Coordinate with payouts when refund or reversal overlap appears.",
                            "Document anomalies before escalating to owner review."
                        ],
                        escalationRule: "Escalate large-value deposit failures or fraud signals immediately."
                    )
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    AdminInfoBanner(message: status, icon: "checkmark.seal.fill", accent: .green)
                }

                AdminSectionCard(
                    title: "Filters",
                    subtitle: "Narrow archived deposits by status or search",
                    icon: "line.3.horizontal.decrease.circle.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    AdminFilterPillBar(
                        filters: AdminDepositFilter.allCases,
                        selection: $viewModel.activeFilter,
                        label: { $0.label },
                        onChange: { Task { await viewModel.refresh() } }
                    )

                    AdminSearchField(
                        placeholder: "Search by user, id, status, method, source",
                        text: $viewModel.query
                    )

                    Text("Showing \(viewModel.filteredItems.count) item(s)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                AdminSectionCard(
                    title: "Archived Queue",
                    subtitle: "Historical deposit requests and settlement outcomes",
                    icon: "tray.and.arrow.down.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    if viewModel.isLoading && viewModel.filteredItems.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading archived deposit queue...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    } else if viewModel.filteredItems.isEmpty {
                        AdminEmptyState(
                            icon: "tray.and.arrow.down",
                            title: "No archived deposits",
                            message: "No archived deposit requests match this filter."
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.filteredItems) { item in
                                AdminDepositQueueRow(item: item)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Archived Deposit Queue")
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }
}

private struct AdminDepositQueueRow: View {
    let item: AdminDepositRequestRecord

    var body: some View {
        AdminQueueItemCard(accent: AdminDesign.operationsAccent) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.requesterName)
                    .font(.headline)
                Spacer()
                Text("\(item.currency) \(String(format: "%.2f", item.amount))")
                    .font(.subheadline.weight(.semibold))
            }

            Text(item.requesterId)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                AdminStatusBadge(item.status)
                AdminStatusBadge(item.methodType, accent: .blue)
                if item.walletCredited {
                    AdminStatusBadge("Wallet Credited", accent: .green)
                }
            }

            if let sourceLabel = item.sourceLabel, !sourceLabel.isEmpty {
                Text(sourceLabel)
                    .font(.subheadline)
            }

            if !item.paymentMethodId.isEmpty {
                Text("Method ID: \(item.paymentMethodId)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let detail = item.detailMessage, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(item.status.uppercased() == "FAILED" ? .red : .secondary)
            }

            HStack(spacing: 10) {
                if let createdAt = item.createdAt {
                    Text("Created \(createdAt.formatted(date: .abbreviated, time: .shortened))")
                }
                if let processedAt = item.processedAt {
                    Text("Updated \(processedAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}
