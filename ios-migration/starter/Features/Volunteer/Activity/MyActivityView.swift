import SwiftUI

struct MyActivityView: View {
    let user: AppSessionUser
    private let embedded: Bool
    @StateObject private var viewModel = MyActivityViewModel()

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
    }

    var body: some View {
        Group {
            if embedded {
                activityContent
            } else {
                NavigationStack {
                    activityContent
                }
            }
        }
    }

    @ViewBuilder
    private var activityContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                filtersCard

                if let statusMessage = viewModel.statusMessage, !statusMessage.isEmpty {
                    statusBanner(statusMessage)
                }

                if viewModel.isLoading {
                    loadingCard
                } else if viewModel.filteredItems.isEmpty {
                    emptyStateCard
                } else {
                    statusSection(
                        title: "Pending",
                        subtitle: "Awaiting organizer or employer review",
                        count: viewModel.pendingItems.count,
                        items: viewModel.pendingItems,
                        icon: "clock.fill",
                        tint: .orange
                    )

                    statusSection(
                        title: "Approved",
                        subtitle: "Accepted and confirmed activity",
                        count: viewModel.approvedItems.count,
                        items: viewModel.approvedItems,
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )

                    statusSection(
                        title: "Rejected",
                        subtitle: "Declined or withdrawn activity",
                        count: viewModel.rejectedItems.count,
                        items: viewModel.rejectedItems,
                        icon: "xmark.octagon.fill",
                        tint: .red
                    )

                    statusSection(
                        title: "Other Updates",
                        subtitle: "Additional status updates and transitions",
                        count: viewModel.otherItems.count,
                        items: viewModel.otherItems,
                        icon: "ellipsis.bubble.fill",
                        tint: .indigo
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.42)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("My Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    PaymentMethodsView(user: user)
                } label: {
                    Image(systemName: "creditcard.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                .accessibilityLabel("Payment Methods")
            }
        }
        .task { await viewModel.refresh(for: user) }
        .refreshable { await viewModel.refresh(for: user) }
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
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Volunteer Activity Center")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Track every application update")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Review pending, approved, and rejected activity in one organized timeline.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    heroMetricPill("Total", value: "\(viewModel.items.count)", icon: "list.bullet.rectangle")
                    heroMetricPill("Visible", value: "\(viewModel.filteredItems.count)", icon: "line.3.horizontal.decrease.circle")
                    heroMetricPill("Pending", value: "\(viewModel.pendingItems.count)", icon: "clock")
                }
            }
            .padding(18)

            Text(viewModel.selectedType.title)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(.white)
                .padding(12)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var filtersCard: some View {
        activityCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Filters")
                    .font(.headline.weight(.semibold))
                Text("Search by title, status, or reference and filter by activity type.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("Search activity", text: $viewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(.tertiarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                Picker("Type", selection: $viewModel.selectedType) {
                    ForEach(VolunteerActivityType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .pickerStyle(.segmented)

                Text("Showing \(viewModel.filteredItems.count) of \(viewModel.totalForCurrentType) \(viewModel.selectedType == .all ? "items" : viewModel.selectedType.title.lowercased())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func statusSection(
        title: String,
        subtitle: String,
        count: Int,
        items: [VolunteerActivityItem],
        icon: String,
        tint: Color
    ) -> some View {
        activityCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(title, systemImage: icon)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(tint)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(count)")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(tint.opacity(0.14), in: Capsule())
                        .foregroundStyle(tint)
                }

                if items.isEmpty {
                    Text("No \(title.lowercased()) items.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        activityNavigationRow(item: item, tint: tint)
                        if index < items.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func activityNavigationRow(item: VolunteerActivityItem, tint: Color) -> some View {
        switch item.type {
        case .event:
            NavigationLink {
                EventDetailView(eventId: item.referenceId, user: user)
            } label: {
                ActivityRow(item: item, tint: tint)
            }
            .buttonStyle(.plain)
        case .job:
            NavigationLink {
                JobDetailView(jobId: item.referenceId, user: user)
            } label: {
                ActivityRow(item: item, tint: tint)
            }
            .buttonStyle(.plain)
        case .all:
            ActivityRow(item: item, tint: tint)
        }
    }

    @ViewBuilder
    private var loadingCard: some View {
        activityCard {
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading activity...")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var emptyStateCard: some View {
        activityCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("No activity found", systemImage: "tray")
                    .font(.headline.weight(.semibold))
                Text("Try another search term or switch the activity type filter.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func heroMetricPill(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func activityCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ActivityRow: View {
    let item: VolunteerActivityItem
    let tint: Color

    private var typeTitle: String {
        item.type == .event ? "Event" : "Job"
    }

    private var appliedDateText: String {
        guard let appliedAt = item.appliedAt else { return "Updated recently" }
        return appliedAt.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.type == .event ? "calendar.badge.clock" : "briefcase.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(typeTitle)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemBackground), in: Capsule())
                    Text(appliedDateText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            Text(item.status.displayTitle)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(tint.opacity(0.14), in: Capsule())
                .foregroundStyle(tint)
        }
        .padding(.vertical, 2)
    }
}
