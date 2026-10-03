import SwiftUI

struct OrganizerDashboardView: View {
    let user: AppSessionUser
    let onOpenTab: (OrganizerHomeTab) -> Void
    @StateObject private var viewModel = OrganizerDashboardViewModel()
    @State private var showingComposer = false
    @State private var showingProfile = false
    @State private var showingLive = false
    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    /// The organizer shell is itself proof of hosting rights; don't hide Live if the snapshot load fails.
    private var canOpenLiveStudio: Bool {
        viewModel.snapshot.canGoLive || user.role == .organizer
    }

    private var organizerDisplayName: String {
        let clean = viewModel.snapshot.organizerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return clean }
        return user.email?.split(separator: "@").first.map(String.init) ?? "Organizer"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroCard
                metricsGrid
                workspaceCard
                actionsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Organizer Hub")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingComposer = true
                } label: {
                    Image(systemName: "plus")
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
            }
        }
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .sheet(isPresented: $showingComposer) {
            OrganizerEventComposerView(user: user) {
                Task { await viewModel.refresh(uid: user.uid) }
            }
        }
        .sheet(isPresented: $showingProfile) {
            NavigationStack {
                OrganizerProfileSetupView(user: user)
            }
        }
        .sheet(isPresented: $showingLive) {
            NavigationStack {
                LiveSessionsView(user: user)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showingLive = false }
                        }
                    }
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

            VStack(alignment: .leading, spacing: 14) {
                Text("Organizer Control Center")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(organizerDisplayName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("Plan events, manage applications, and track provider-backed organizer settlements.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        heroStatPill(
                            title: "Events",
                            value: "\(viewModel.snapshot.eventCount)",
                            icon: "calendar"
                        )
                        heroStatPill(
                            title: "Volunteers",
                            value: "\(viewModel.snapshot.totalVolunteers)",
                            icon: "person.2"
                        )
                        heroStatPill(
                            title: "Settlements",
                            value: compactCurrency(viewModel.snapshot.totalEarnings),
                            icon: "dollarsign.circle"
                        )
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(18)

            if canOpenLiveStudio {
                Label("Live Ready", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(12)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var metricsGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 110), spacing: 10)]
        LazyVGrid(columns: columns, spacing: 10) {
            metricCard(
                title: "Hosted Events",
                value: "\(viewModel.snapshot.eventCount)",
                icon: "calendar.badge.clock",
                tint: .blue
            )
            metricCard(
                title: "Volunteers",
                value: "\(viewModel.snapshot.totalVolunteers)",
                icon: "person.2.fill",
                tint: .mint
            )
            metricCard(
                        title: "Event Settlements",
                        value: compactCurrency(viewModel.snapshot.totalEarnings),
                        icon: "dollarsign.circle.fill",
                        tint: .orange
            )
        }
    }

    @ViewBuilder
    private var workspaceCard: some View {
        OrganizerDashCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Workspace")
                    .font(.headline.weight(.semibold))
                Text("Jump straight to your primary organizer tabs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    workspaceButton(
                        title: "Events",
                        icon: "calendar.badge.clock",
                        tint: .blue
                    ) {
                        onOpenTab(.events)
                    }
                    workspaceButton(
                        title: "Requests",
                        icon: "person.2.fill",
                        tint: .green
                    ) {
                        onOpenTab(.requests)
                    }
                    workspaceButton(
                        title: "Summary",
                        icon: "chart.bar.xaxis",
                        tint: .purple
                    ) {
                        onOpenTab(.summary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionsCard: some View {
        OrganizerDashCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Actions")
                    .font(.headline.weight(.semibold))
                Text("Everything you need to run the organizer loop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    showingComposer = true
                } label: {
                    actionRow(
                        title: "Create New Event",
                        subtitle: "Host a new volunteer event",
                        icon: "plus.circle.fill",
                        tint: .blue
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.events)
                } label: {
                    actionRow(
                        title: "Manage Events",
                        subtitle: "View and edit hosted events",
                        icon: "calendar.badge.clock",
                        tint: .indigo
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.requests)
                } label: {
                    actionRow(
                        title: "Review Applications",
                        subtitle: "All, pending, approved, and rejected",
                        icon: "person.crop.rectangle.stack",
                        tint: .green
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.summary)
                } label: {
                    actionRow(
                        title: "Event Summary",
                        subtitle: "Hosted and active volunteer metrics",
                        icon: "chart.bar.xaxis",
                        tint: .teal
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.wallet)
                } label: {
                    actionRow(
                        title: "Settlement Mirror",
                        subtitle: "Provider-backed event earnings and reversals",
                        icon: "wallet.pass",
                        tint: .orange
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showingProfile = true
                } label: {
                    actionRow(
                        title: "Organizer Profile",
                        subtitle: "Organization name, bio, and location",
                        icon: "person.crop.circle",
                        tint: .purple
                    )
                }
                .buttonStyle(.plain)

                if canOpenLiveStudio {
                    Button {
                        showingLive = true
                    } label: {
                        actionRow(
                            title: "Live Studio",
                            subtitle: "Go live publicly or stream an event to its accepted guests",
                            icon: "video.fill",
                            tint: .pink
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
        OrganizerDashCard {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.18))
                    )
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.headline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func actionRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(tint.opacity(0.16))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func workspaceButton(
        title: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.16))
                    )
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func heroStatPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    private func currency(_ amount: Double) -> String {
        Self.currencyFormatter.string(from: NSNumber(value: amount)) ?? String(format: "$%.2f", amount)
    }

    private func compactCurrency(_ amount: Double) -> String {
        let absolute = abs(amount)
        if absolute >= 1_000_000 {
            return String(format: "$%.1fM", amount / 1_000_000)
        }
        if absolute >= 1_000 {
            return String(format: "$%.1fK", amount / 1_000)
        }
        return currency(amount)
    }
}

private struct OrganizerDashCard<Content: View>: View {
    private let background: Color
    @ViewBuilder private var content: Content

    init(background: Color = Color(.systemBackground), @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}
