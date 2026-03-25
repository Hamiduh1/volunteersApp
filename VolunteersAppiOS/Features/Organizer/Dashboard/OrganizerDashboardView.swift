import SwiftUI

private enum OrganizerDrawerRoute: String, Identifiable {
    case supportCenter
    case aiAssistant
    case privacyPolicy
    case termsAndConditions

    var id: String { rawValue }
}

struct OrganizerDashboardView: View {
    let user: AppSessionUser
    let onOpenTab: (OrganizerHomeTab) -> Void
    @StateObject private var viewModel = OrganizerDashboardViewModel()
    @State private var showingComposer = false
    @State private var showingWallet = false
    @State private var showingProfile = false
    @State private var showingLive = false
    @State private var showingDrawer = false
    @State private var activeDrawerRoute: OrganizerDrawerRoute?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    welcomeCard
                    metricsGrid
                    actionsCard
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Dashboard")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingDrawer = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Open navigation drawer")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        activeDrawerRoute = .aiAssistant
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("AI Assistant")
                }
            }
            .task { await viewModel.refresh(uid: user.uid) }
            .refreshable { await viewModel.refresh(uid: user.uid) }
            .sheet(isPresented: $showingComposer) {
                OrganizerEventComposerView(user: user) {
                    Task { await viewModel.refresh(uid: user.uid) }
                }
            }
            .sheet(isPresented: $showingWallet) {
                NavigationStack {
                    OrganizerWalletView(user: user)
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
                }
            }
            .sheet(isPresented: $showingDrawer) {
                OrganizerDrawerSheet(
                    user: user,
                    onDismiss: { showingDrawer = false },
                    onNavigateTab: { tab in
                        onOpenTab(tab)
                        showingDrawer = false
                    },
                    onNavigateRoute: { route in
                        activeDrawerRoute = route
                        showingDrawer = false
                    },
                    onOpenWallet: {
                        showingWallet = true
                    },
                    onOpenProfile: {
                        showingProfile = true
                    },
                    onOpenLive: viewModel.snapshot.canGoLive ? {
                        showingLive = true
                    } : nil
                )
            }
            .sheet(item: $activeDrawerRoute) { route in
                NavigationStack {
                    switch route {
                    case .supportCenter:
                        SupportCenterView()
                    case .aiAssistant:
                        AIAssistantView()
                    case .privacyPolicy:
                        PrivacyPolicyView()
                    case .termsAndConditions:
                        TermsAndConditionsView()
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
    }

    @ViewBuilder
    private var welcomeCard: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.blue.opacity(0.95), Color.cyan.opacity(0.88)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            VStack(alignment: .leading, spacing: 10) {
                Text("Organizer Studio")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Text(viewModel.snapshot.organizerName)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
                Text("Plan, launch, and track events with clearer workflows.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                if viewModel.snapshot.canGoLive {
                    Label("Go Live enabled", systemImage: "video.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 184)
    }

    @ViewBuilder
    private var metricsGrid: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                metricCard(title: "Hosted Events", value: "\(viewModel.snapshot.eventCount)", icon: "calendar")
                metricCard(title: "Volunteers", value: "\(viewModel.snapshot.totalVolunteers)", icon: "person.2")
            }
            metricCard(
                title: "Total Earnings",
                value: "$\(String(format: "%.2f", viewModel.snapshot.totalEarnings))",
                icon: "dollarsign.circle"
            )
        }
    }

    @ViewBuilder
    private var actionsCard: some View {
        OrganizerDashCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Operations")
                    .font(.headline.weight(.semibold))

                Button {
                    showingComposer = true
                } label: {
                    actionRow(
                        title: "Create New Event",
                        subtitle: "Publish details and open volunteer registration",
                        icon: "plus.circle.fill",
                        tint: .blue
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.events)
                } label: {
                    actionRow(
                        title: "Hosted Events",
                        subtitle: "Review event setup and edit active entries",
                        icon: "calendar.badge.clock",
                        tint: .indigo
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.requests)
                } label: {
                    actionRow(
                        title: "Volunteer Requests",
                        subtitle: "Approve, reject, and monitor pipeline status",
                        icon: "person.crop.rectangle.stack",
                        tint: .orange
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.summary)
                } label: {
                    actionRow(
                        title: "Organizer Summary",
                        subtitle: "Performance, participation, and earnings snapshots",
                        icon: "chart.bar.xaxis",
                        tint: .mint
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showingWallet = true
                } label: {
                    actionRow(
                        title: "Organizer Wallet",
                        subtitle: "Track balance, event income, and transactions",
                        icon: "wallet.pass",
                        tint: .green
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showingProfile = true
                } label: {
                    actionRow(
                        title: "Organizer Profile",
                        subtitle: "Keep organization details up to date",
                        icon: "person.crop.circle",
                        tint: .purple
                    )
                }
                .buttonStyle(.plain)

                if viewModel.snapshot.canGoLive {
                    Button {
                        showingLive = true
                    } label: {
                        actionRow(
                            title: "Go Live",
                            subtitle: "Start or monitor live community sessions",
                            icon: "video",
                            tint: .red
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func metricCard(title: String, value: String, icon: String) -> some View {
        OrganizerDashCard(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(.blue)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.blue.opacity(0.12)))
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func actionRow(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(Circle().fill(tint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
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
}

private struct OrganizerDrawerSheet: View {
    let user: AppSessionUser
    let onDismiss: () -> Void
    let onNavigateTab: (OrganizerHomeTab) -> Void
    let onNavigateRoute: (OrganizerDrawerRoute) -> Void
    let onOpenWallet: () -> Void
    let onOpenProfile: () -> Void
    let onOpenLive: (() -> Void)?

    private var profileName: String {
        let clean = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.split(separator: "@").first.map(String.init) ?? "Organizer"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        BrandSymbolView(
                            assetName: BrandAsset.avatarPlaceholder,
                            fallbackSystemName: "person.crop.square.fill",
                            size: 44
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profileName)
                                .font(.headline)
                            Text(user.email ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }

                Section("Main") {
                    drawerRow("Home", "house.fill") { onNavigateTab(.home) }
                    drawerRow("Hosted Events", "calendar.badge.clock") { onNavigateTab(.events) }
                    drawerRow("Requests", "person.2.fill") { onNavigateTab(.requests) }
                    drawerRow("Summary", "chart.bar.fill") { onNavigateTab(.summary) }
                    drawerRow("Organizer Wallet", "wallet.pass.fill") {
                        onOpenWallet()
                        onDismiss()
                    }
                    drawerRow("Organizer Profile", "person.crop.circle.fill") {
                        onOpenProfile()
                        onDismiss()
                    }
                    if let onOpenLive {
                        drawerRow("Go Live", "video.fill") {
                            onOpenLive()
                            onDismiss()
                        }
                    }
                }

                Section("Support") {
                    drawerRow("Support Center", "person.2.badge.gearshape") { onNavigateRoute(.supportCenter) }
                    drawerRow("AI Assistant", "sparkles") { onNavigateRoute(.aiAssistant) }
                    drawerRow("Privacy Policy", "hand.raised") { onNavigateRoute(.privacyPolicy) }
                    drawerRow("Terms & Conditions", "doc.text") { onNavigateRoute(.termsAndConditions) }
                }

                Section {
                    Button(role: .destructive) {
                        try? AuthService.shared.signOut()
                        onDismiss()
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .navigationTitle("Menu")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { onDismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func drawerRow(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct OrganizerDashCard<Content: View>: View {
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
