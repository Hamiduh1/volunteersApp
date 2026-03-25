import SwiftUI

struct OrganizerWalletView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = OrganizerWalletViewModel()
    @State private var showingAI = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                balanceCard
                operationsCard
                recentTransactionsCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Organizer Wallet")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAI = true
                } label: {
                    Image(systemName: "sparkles")
                }
                .accessibilityLabel("AI Assistant")
            }
        }
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .sheet(isPresented: $showingAI) {
            NavigationStack {
                AIAssistantView()
            }
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var balanceCard: some View {
        OrganizerWalletCard(background: .clear, padding: 0) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.95), Color.cyan.opacity(0.86)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                VStack(alignment: .leading, spacing: 10) {
                    Text("Available Balance")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))")
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.white)
                    if viewModel.trackedEventIncome > 0 {
                        Text("Tracked Event Income: \(viewModel.summary.currency) \(String(format: "%.2f", viewModel.trackedEventIncome))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.95))
                    }
                    if let note = viewModel.incomeSourceNote, !note.isEmpty {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    if let status = viewModel.statusMessage, !status.isEmpty {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(20)
            }
            .frame(minHeight: 196)
        }
    }

    @ViewBuilder
    private var operationsCard: some View {
        OrganizerWalletCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Wallet Tools")
                    .font(.headline.weight(.semibold))

                HStack(spacing: 10) {
                    NavigationLink {
                        WalletTransactionHistoryView(user: user)
                    } label: {
                        dashboardTile(
                            title: "Wallet History",
                            subtitle: "Review receipts and wallet activity",
                            icon: "clock.arrow.circlepath"
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        dashboardTile(
                            title: "Payment Methods",
                            subtitle: "Cards, banks, and mobile money setup",
                            icon: "creditcard.fill"
                        )
                    }
                    .buttonStyle(.plain)
                }

                Text("Organizer wallet view focuses on event earnings, settlement history, and payout setup.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var recentTransactionsCard: some View {
        OrganizerWalletCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Recent Transactions")
                    .font(.headline.weight(.semibold))

                if viewModel.isLoading && viewModel.transactions.isEmpty {
                    ProgressView("Loading wallet...")
                } else if viewModel.transactions.isEmpty {
                    Text("No transactions found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.transactions.prefix(10)) { tx in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tx.title)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(String(format: "%.2f", tx.amount))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(tx.amount < 0 ? .red : .green)
                            }
                            HStack {
                                Text(tx.type)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let date = tx.createdAt {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let note = tx.note, !note.isEmpty {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func actionRow(title: String, subtitle: String, icon: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(.blue)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.blue.opacity(0.13)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func dashboardTile(title: String, subtitle: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(.blue)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.blue.opacity(0.14)))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(.secondarySystemGroupedBackground).opacity(0.96))
        )
    }
}

private struct OrganizerWalletCard<Content: View>: View {
    private let background: Color
    private let padding: CGFloat
    @ViewBuilder private var content: Content

    init(
        background: Color = Color(.secondarySystemBackground),
        padding: CGFloat = 14,
        @ViewBuilder content: () -> Content
    ) {
        self.background = background
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
