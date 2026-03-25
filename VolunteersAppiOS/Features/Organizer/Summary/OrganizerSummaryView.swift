import SwiftUI

struct OrganizerSummaryView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = OrganizerSummaryViewModel()
    @State private var showingAI = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCard
                    overviewMetrics

                    if viewModel.isLoading && viewModel.items.isEmpty {
                        ProgressView("Loading summary...")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } else if viewModel.items.isEmpty {
                        summaryCard {
                            Text("No summary data available.")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 12) {
                            ForEach(viewModel.items) { item in
                                summaryCard {
                                    VStack(alignment: .leading, spacing: 10) {
                                        HStack(alignment: .top) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.title)
                                                    .font(.headline)
                                                if let date = item.date {
                                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer()
                                            Text("$\(String(format: "%.2f", item.totalEarnings))")
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.green)
                                        }

                                        HStack(spacing: 8) {
                                            summaryChip("Applied", "\(item.appliedCount)")
                                            summaryChip("Pending", "\(item.pendingCount)")
                                            summaryChip("Approved", "\(item.approvedCount)")
                                            summaryChip("Rejected", "\(item.rejectedCount)")
                                        }

                                        HStack {
                                            Label("Limit \(item.volunteerLimit)", systemImage: "person.3")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                            Text("Event earnings")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Organizer Summary")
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
    }

    private var totalApplied: Int {
        viewModel.items.reduce(0) { $0 + $1.appliedCount }
    }

    private var totalApproved: Int {
        viewModel.items.reduce(0) { $0 + $1.approvedCount }
    }

    private var totalPending: Int {
        viewModel.items.reduce(0) { $0 + $1.pendingCount }
    }

    private var totalRejected: Int {
        viewModel.items.reduce(0) { $0 + $1.rejectedCount }
    }

    private var totalEarnings: Double {
        viewModel.items.reduce(0) { $0 + $1.totalEarnings }
    }

    @ViewBuilder
    private var heroCard: some View {
        summaryCard(background: .blue.opacity(0.9)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Organizer Overview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Text("Track events and outcomes in one place")
                    .font(.headline)
                    .foregroundStyle(.white)
                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
        }
    }

    @ViewBuilder
    private var overviewMetrics: some View {
        summaryCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Totals")
                    .font(.headline)
                HStack(spacing: 8) {
                    summaryChip("Applied", "\(totalApplied)")
                    summaryChip("Approved", "\(totalApproved)")
                    summaryChip("Pending", "\(totalPending)")
                    summaryChip("Rejected", "\(totalRejected)")
                }
                Text("Total Earnings: $\(String(format: "%.2f", totalEarnings))")
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private func summaryChip(_ title: String, _ value: String) -> some View {
        Text("\(title): \(value)")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color(.tertiarySystemFill))
            .clipShape(Capsule(style: .continuous))
    }

    @ViewBuilder
    private func summaryCard<Content: View>(
        background: Color = Color(.secondarySystemBackground),
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
