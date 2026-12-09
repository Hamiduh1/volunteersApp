import SwiftUI
import Combine
import FirebaseFirestore

private enum VolunteerBottomTab: String, CaseIterable, Identifiable {
    case home
    case events
    case jobs
    case live
    case community

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .events: return "Events"
        case .jobs: return "Jobs"
        case .live: return "Live"
        case .community: return "Loop"
        }
    }

    var iconName: String {
        switch self {
        case .home: return "house.fill"
        case .events: return "calendar.badge.clock"
        case .jobs: return "briefcase.fill"
        case .live: return "video.fill"
        case .community: return "person.3.fill"
        }
    }

    var navigationTitle: String {
        switch self {
        case .home: return "Volunteers App"
        case .events: return "Events"
        case .jobs: return "Jobs"
        case .live: return "Live Streams"
        case .community: return "Community Hub"
        }
    }
}

private enum VolunteerDrawerRoute: Hashable {
    case profile
    case adminDashboard
    case associateDashboard
    case activity
    case wallet
    case marketplace
    case dateHub
    case mindLoom
    case sponsored
    case paymentMethods
    case chats
    case userDirectory
    case aiAssistant
    case accountSettings
    case accountingSettings
    case securityPrivacy
    case supportCenter
    case privacyPolicy
    case termsAndConditions
    case notifications
    case communityAlerts
    case amlCft
    case howToUse
    case feedback
    case reportIssue
}

struct VolunteerHomeTabView: View {
    let user: AppSessionUser

    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @State private var selectedTab: VolunteerBottomTab = .home
    @State private var showDrawer = false
    @State private var path: [VolunteerDrawerRoute] = []
    @State private var drawerAccessError: String?
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .bottom) {
                activeRootContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
            }
            .navigationTitle(path.isEmpty ? selectedTab.navigationTitle : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if path.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showDrawer = true
                        } label: {
                            Image(systemName: "line.3.horizontal")
                        }
                        .accessibilityLabel("Open navigation drawer")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        path.append(VolunteerDrawerRoute.aiAssistant)
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("AI Assistant")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if path.isEmpty {
                    VolunteerBottomNavigationBar(
                        selectedTab: $selectedTab,
                        onSelect: { tab in
                            selectedTab = tab
                        }
                    )
                    .padding(.bottom, 4)
                }
            }
            .navigationDestination(for: VolunteerDrawerRoute.self) { route in
                destinationView(for: route)
            }
            .sheet(isPresented: $showDrawer) {
                VolunteerDrawerSheet(
                    user: user,
                    onDismiss: { showDrawer = false },
                    onNavigateTab: { tab in
                        selectedTab = tab
                        path.removeAll()
                        showDrawer = false
                    },
                    onNavigateRoute: { route in
                        requestRouteOpen(route, initiatedFromDrawer: true)
                    }
                )
            }
            .alert("Access Restricted", isPresented: Binding(
                get: { drawerAccessError != nil },
                set: { if !$0 { drawerAccessError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(drawerAccessError ?? "This section is restricted.")
            }
            .task {
                routePendingDeepLinkIfNeeded()
            }
            .onReceive(deepLinkManager.$pendingRequest) { _ in
                routePendingDeepLinkIfNeeded()
            }
            .onChange(of: activeCallCoordinator.isCallFlowActive) { _, isActive in
                guard isActive else { return }
                if path.last == .wallet {
                    path.removeLast()
                }
            }
        }
        .environment(\.liveDeepLinksRoutedByShell, true)
    }

    private func isRestrictedRoute(_ route: VolunteerDrawerRoute) -> Bool {
        switch route {
        case .adminDashboard:
            return !(user.role == .owner || user.role == .admin)
        case .associateDashboard:
            return !(
                user.role == .associate
                    || user.role == .support
                    || user.role == .supportAssociate
                    || user.role == .owner
                    || user.role == .admin
            )
        default:
            return false
        }
    }

    @ViewBuilder
    private var activeRootContent: some View {
        switch selectedTab {
        case .home:
            VolunteerMainHomeView(
                user: user,
                onOpenTab: { tab in selectedTab = tab },
                onOpenRoute: { route in requestRouteOpen(route) }
            )
        case .events:
            EventsListView(user: user)
        case .jobs:
            JobsListView(user: user)
        case .live:
            LiveSessionsView(user: user)
        case .community:
            CommunityHubView(user: user)
        }
    }

    @ViewBuilder
    private func destinationView(for route: VolunteerDrawerRoute) -> some View {
        switch route {
        case .profile:
            ProfileHomeView(user: user, embedded: true)
        case .adminDashboard:
            if user.role == .owner {
                OwnerDashboardView(user: user, embedded: true)
            } else if user.role == .admin {
                AdminDashboardView(user: user, embedded: true)
            } else {
                VolunteerGuidanceView(
                    title: "Access Restricted",
                    subtitle: "This dashboard is available to owners and admins only.",
                    sections: ["If you believe this is an error, contact support."]
                )
            }
        case .associateDashboard:
            if user.role == .associate || user.role == .support || user.role == .supportAssociate || user.role == .owner || user.role == .admin {
                SupportConsoleView(user: user, embedded: true)
            } else {
                VolunteerGuidanceView(
                    title: "Access Restricted",
                    subtitle: "This console is available to staff accounts only.",
                    sections: ["If you believe this is an error, contact support."]
                )
            }
        case .activity:
            MyActivityView(user: user, embedded: true)
        case .wallet:
            GlobalWalletHomeView(user: user)
        case .marketplace:
            MarketplaceView(user: user)
        case .dateHub:
            DateHubView(user: user)
        case .mindLoom:
            MindLoomFeedView(user: user)
        case .sponsored:
            SponsoredContentView(user: user)
        case .paymentMethods:
            PaymentMethodsView(user: user)
        case .chats:
            ConversationsListView(user: user)
        case .userDirectory:
            UserDirectoryView(user: user)
        case .aiAssistant:
            AIAssistantView(context: .volunteerHome)
        case .accountSettings:
            ProfileHomeView(user: user, embedded: true)
        case .accountingSettings:
            VolunteerAccountingSettingsView(user: user)
        case .securityPrivacy:
            AccountSecurityView(email: user.email ?? "")
        case .supportCenter:
            SupportCenterView()
        case .privacyPolicy:
            PrivacyPolicyView()
        case .termsAndConditions:
            TermsAndConditionsView()
        case .notifications:
            NotificationCenterView(user: user)
        case .communityAlerts:
            CommunityAlertsView(user: user)
        case .amlCft:
            AmlCftQuestionnaireView()
        case .howToUse:
            VolunteerGuidanceView(
                title: "How to Use",
                subtitle: "Quick guide to navigate volunteer loops in the app.",
                sections: [
                    "Use Home cards for Events, Jobs, Inbox, and Marketplace.",
                    "Open Community Loop to access MindLoom, Sponsored, and social tools.",
                    "Track applications and updates in My Activity and Social Inbox."
                ]
            )
        case .feedback:
            VolunteerFeedbackView(user: user)
        case .reportIssue:
            VolunteerReportIssueView(user: user)
        }
    }

    private func routePendingDeepLinkIfNeeded() {
        guard !ActiveCallCoordinator.shared.isCallFlowActive else { return }
        guard let request = deepLinkManager.pendingRequest else { return }
        switch request.destination {
        case .datingLoop, .blindDate:
            showDrawer = false
            selectedTab = .community
            if path.last != .dateHub {
                path.append(.dateHub)
            }
        case .liveSession:
            // Switching tabs would tear down the room presenting the host's broadcast;
            // the LiveSessionsView under that room claims the request and declines it.
            guard !LiveRoomActivity.isHostBroadcasting else { return }
            showDrawer = false
            selectedTab = .live
            path.removeAll()
        case .mindLoom:
            showDrawer = false
            selectedTab = .community
            if path.last != .mindLoom {
                path.append(.mindLoom)
            }
            deepLinkManager.consume(requestId: request.id)
        case .stripeConnectOnboarding:
            break
        }
    }

    private func requestRouteOpen(_ route: VolunteerDrawerRoute, initiatedFromDrawer: Bool = false) {
        if isRestrictedRoute(route) {
            drawerAccessError = "This section is restricted for your account."
            showDrawer = false
            return
        }

        let openAction = { [route] in
            if route == .wallet {
                guard !ActiveCallCoordinator.shared.isCallFlowActive else { return }
                path.append(route)
            } else {
                path.append(route)
            }
        }

        if initiatedFromDrawer {
            showDrawer = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                openAction()
            }
        } else {
            openAction()
        }
    }
}

private struct VolunteerAccountingSettingsView: View {
    let user: AppSessionUser

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                receiptsCard
                exportsCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.38)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Accounting")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var heroCard: some View {
        supportCard(tint: .orange) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.orange.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Accounting Settings")
                        .font(.headline.weight(.semibold))
                    Text("Receipts and exports for your wallet activity. For privacy, statements are generated only for the signed-in account.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var receiptsCard: some View {
        supportCard(tint: .orange) {
            Text("Receipts")
                .font(.subheadline.weight(.semibold))

            Text("Receipts appear inside wallet transaction details. If you need a copy for support, include the transaction ID only.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Label(user.email ?? "Signed-in account", systemImage: "person.crop.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var exportsCard: some View {
        supportCard(tint: .orange) {
            Text("Exports")
                .font(.subheadline.weight(.semibold))

            Text("Statement export is coming soon.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {} label: {
                Label("Export wallet statement", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(true)
        }
    }

    @ViewBuilder
    private func supportCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct VolunteerBottomNavigationBar: View {
    @Binding var selectedTab: VolunteerBottomTab
    let onSelect: (VolunteerBottomTab) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(VolunteerBottomTab.allCases) { tab in
                let selected = selectedTab == tab
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 16, weight: .semibold))
                        Text(tab.title)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
        )
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

private struct VolunteerMainHomeView: View {
    let user: AppSessionUser
    let onOpenTab: (VolunteerBottomTab) -> Void
    let onOpenRoute: (VolunteerDrawerRoute) -> Void
    @StateObject private var activityPreviewModel = VolunteerActivityPreviewViewModel()

    private enum CommunityShortcut: String, CaseIterable, Identifiable {
        case socialInbox
        case userDirectory
        case mindLoom
        case dating
        case marketplace
        case sponsored

        var id: String { rawValue }

        var title: String {
            switch self {
            case .socialInbox: return "Social Inbox"
            case .userDirectory: return "User Directory"
            case .mindLoom: return "MindLoom"
            case .dating: return "Dating Loop"
            case .marketplace: return "Marketplace"
            case .sponsored: return "Sponsored"
            }
        }

        var subtitle: String {
            switch self {
            case .socialInbox: return "Chats, invitations, and calls"
            case .userDirectory: return "Browse app users and connect"
            case .mindLoom: return "Short videos and live content"
            case .dating: return "Dating and blind date hub"
            case .marketplace: return "Discover and list products"
            case .sponsored: return "Advertisements and garage sales"
            }
        }

        var icon: String {
            switch self {
            case .socialInbox: return "bubble.left.and.bubble.right.fill"
            case .userDirectory: return "person.2.fill"
            case .mindLoom: return "sparkles.tv"
            case .dating: return "heart.fill"
            case .marketplace: return "storefront.fill"
            case .sponsored: return "megaphone.fill"
            }
        }

        var tint: Color {
            switch self {
            case .socialInbox: return Color(red: 0.56, green: 0.14, blue: 0.67)
            case .userDirectory: return Color(red: 0.12, green: 0.53, blue: 0.90)
            case .mindLoom: return Color(red: 1.00, green: 0.70, blue: 0.00)
            case .dating: return Color(red: 0.90, green: 0.22, blue: 0.21)
            case .marketplace: return Color(red: 0.98, green: 0.55, blue: 0.00)
            case .sponsored: return Color(red: 0.43, green: 0.30, blue: 0.25)
            }
        }
    }

    private var displayName: String {
        let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prefix = email.split(separator: "@").first.map(String.init) ?? ""
        let normalized = prefix.replacingOccurrences(of: ".", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? "Volunteer" : normalized.capitalized
    }

    private var greeting: String {
        "Welcome back, \(displayName)"
    }

    private var dateLabel: String {
        Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroCard
                activityPreviewCard
                quickActionGrid
                communitySection
                walletPromo
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(red: 0.88, green: 0.95, blue: 1.00).opacity(0.24)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .task { await activityPreviewModel.refresh(uid: user.uid) }
        .refreshable { await activityPreviewModel.refresh(uid: user.uid) }
    }

    @ViewBuilder
    private var activityPreviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("My Activity")
                        .font(.headline.weight(.semibold))
                    Text("Track applications and updates")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onOpenRoute(.activity)
                } label: {
                    Text("View all")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }

            if activityPreviewModel.isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading activity…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let error = activityPreviewModel.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    activityMetricPill(
                        title: "Pending",
                        value: "\(activityPreviewModel.pendingCount)",
                        icon: "clock.fill",
                        tint: .orange
                    )
                    activityMetricPill(
                        title: "Approved",
                        value: "\(activityPreviewModel.approvedCount)",
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )
                    activityMetricPill(
                        title: "Rejected",
                        value: "\(activityPreviewModel.rejectedCount)",
                        icon: "xmark.octagon.fill",
                        tint: .red
                    )
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.blue.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
        )
    }

    private func activityMetricPill(title: String, value: String, icon: String, tint: Color) -> some View {
        Button {
            onOpenRoute(.activity)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(value)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground).opacity(0.85))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(value). Opens My Activity.")
    }

    private var heroCard: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.14, blue: 0.19),
                            Color(red: 0.10, green: 0.23, blue: 0.33),
                            Color(red: 0.16, green: 0.30, blue: 0.42)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )

            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 150, height: 150)
                .offset(x: 190, y: -70)

            Circle()
                .fill(Color.white.opacity(0.05))
                .frame(width: 120, height: 120)
                .offset(x: 220, y: 90)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Label("Volunteer HQ", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                    Spacer()
                    Text(dateLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.8))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(greeting)
                        .font(.title2.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.white)
                    Text("Find your next opportunity and keep your impact moving.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.88))
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        heroActionButton("Explore Events", icon: "calendar.badge.clock", style: .subtle) {
                            onOpenTab(.events)
                        }
                        heroActionButton(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubActionTitle :
                                "Wallet, Manage Funds",
                            icon: "wallet.pass.fill",
                            style: .prominent
                        ) {
                            onOpenRoute(.wallet)
                        }
                    }
                    VStack(spacing: 10) {
                        heroActionButton("Explore Events", icon: "calendar.badge.clock", style: .subtle) {
                            onOpenTab(.events)
                        }
                        .frame(maxWidth: .infinity)

                        heroActionButton(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubActionTitle :
                                "Wallet, Manage Funds",
                            icon: "wallet.pass.fill",
                            style: .prominent
                        ) {
                            onOpenRoute(.wallet)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                HStack(spacing: 10) {
                    heroLinkPill(title: "Community", subtitle: "Open loop", icon: "person.3.fill") {
                        onOpenTab(.community)
                    }
                    heroLinkPill(title: "Jobs", subtitle: "Browse roles", icon: "briefcase.fill") {
                        onOpenTab(.jobs)
                    }
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, minHeight: 250)
    }

    private var quickActionGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "Quick Actions",
                subtitle: "Jump straight into the places you use most."
            )
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                quickActionCard(title: "Events", subtitle: "Find upcoming opportunities", icon: "calendar", tint: .blue) {
                    onOpenTab(.events)
                }
                quickActionCard(title: "Jobs", subtitle: "Browse volunteer roles", icon: "briefcase", tint: .green) {
                    onOpenTab(.jobs)
                }
                quickActionCard(title: "Inbox", subtitle: "Open messages and calls", icon: "bubble.left.and.bubble.right", tint: .indigo) {
                    onOpenRoute(.chats)
                }
                quickActionCard(title: "Marketplace", subtitle: "Discover and post items", icon: "storefront", tint: .orange) {
                    onOpenRoute(.marketplace)
                }
                quickActionCard(title: "Live", subtitle: "Streams and live sessions", icon: "video.fill", tint: .purple) {
                    onOpenTab(.live)
                }
                .gridCellColumns(2)
            }
        }
    }

    private var communitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: "Community Loop",
                subtitle: "Stay connected through social and discovery spaces."
            )
            Button {
                onOpenTab(.community)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.3.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(Circle().fill(Color.white.opacity(0.2)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Community Hub")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Open MindLoom, chats, sponsored posts, dating, and more.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.07, green: 0.18, blue: 0.30), Color(red: 0.16, green: 0.27, blue: 0.42)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(CommunityShortcut.allCases) { shortcut in
                        communityShortcutChip(shortcut)
                    }
                }
                .padding(.horizontal, 1)
            }
        }
    }

    private func openCommunityShortcut(_ shortcut: CommunityShortcut) {
        switch shortcut {
        case .socialInbox:
            onOpenRoute(.chats)
        case .userDirectory:
            onOpenRoute(.userDirectory)
        case .mindLoom:
            onOpenRoute(.mindLoom)
        case .dating:
            onOpenRoute(.dateHub)
        case .marketplace:
            onOpenRoute(.marketplace)
        case .sponsored:
            onOpenRoute(.sponsored)
        }
    }

    private var walletPromo: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    WalletProductReleasePolicy.transferHubTitle :
                    "Global Wallet",
                subtitle: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    WalletProductReleasePolicy.transferHubSummary :
                    "Keep transfers, balance, and history in one place."
            )
            Button {
                onOpenRoute(.wallet)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "wallet.pass.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubOpenTitle :
                                "Open Wallet Center"
                        )
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubSummary :
                                "Review balance, manage payment methods, and track transactions."
                        )
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.07, green: 0.30, blue: 0.63), Color(red: 0.17, green: 0.44, blue: 0.83)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func sectionHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline.weight(.semibold))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private enum HeroActionStyle {
        case prominent
        case subtle
    }

    private func heroActionButton(
        _ title: String,
        icon: String,
        style: HeroActionStyle,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                Text(title)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(style == .prominent ? Color.yellow : Color.white.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        style == .prominent ? Color.black.opacity(0.12) : Color.white.opacity(0.22),
                        lineWidth: 1
                    )
            )
            .foregroundStyle(style == .prominent ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
    }

    private func heroLinkPill(
        title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.76))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.12))
            )
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func quickActionCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(tint.opacity(0.16)))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(tint.opacity(0.22), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func communityShortcutChip(_ shortcut: CommunityShortcut) -> some View {
        Button {
            openCommunityShortcut(shortcut)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: shortcut.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(shortcut.tint)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(shortcut.tint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(shortcut.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(shortcut.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct VolunteerDrawerSheet: View {
    let user: AppSessionUser
    let onDismiss: () -> Void
    let onNavigateTab: (VolunteerBottomTab) -> Void
    let onNavigateRoute: (VolunteerDrawerRoute) -> Void

    private var profileName: String {
        let clean = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.split(separator: "@").first.map(String.init) ?? "Volunteer"
    }

    private var isOwnerOrAdmin: Bool {
        user.role == .owner || user.role == .admin
    }

    private var isAssociate: Bool {
        user.role == .associate
    }

    private var isStaff: Bool {
        user.role == .associate || user.role == .support || user.role == .supportAssociate || isOwnerOrAdmin
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        BrandSymbolView(
                            assetName: BrandAsset.avatarPlaceholder,
                            fallbackSystemName: "person.crop.circle.fill",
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

                    HStack(spacing: 10) {
                        quickDrawerChip("Community", icon: "person.3.fill") { onNavigateTab(.community) }
                        quickDrawerChip(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubTitle :
                                "Wallet",
                            icon: "wallet.pass.fill"
                        ) { onNavigateRoute(.wallet) }
                        quickDrawerChip("Inbox", icon: "bubble.left.and.bubble.right.fill") { onNavigateRoute(.chats) }
                    }
                }

                Section("Main") {
                    drawerRow("Home", "house.fill") { onNavigateTab(.home) }
                    drawerRow("My Profile", "person.crop.circle") { onNavigateRoute(.profile) }
                    if isOwnerOrAdmin {
                        drawerRow("Admin Dashboard", "chart.line.uptrend.xyaxis") { onNavigateRoute(.adminDashboard) }
                    }
                    if isStaff, !isOwnerOrAdmin {
                        drawerRow("Staff Console", "person.2.badge.gearshape") { onNavigateRoute(.associateDashboard) }
                    }
                    drawerRow("My Activity", "checklist") { onNavigateRoute(.activity) }
                    drawerRow(
                        WalletProductReleasePolicy.isTransactionOnlyRelease ?
                            WalletProductReleasePolicy.transferHubTitle :
                            "Global Wallet",
                        "wallet.pass.fill"
                    ) { onNavigateRoute(.wallet) }
                    drawerRow("Payment Methods", "creditcard") { onNavigateRoute(.paymentMethods) }
                }

                Section("Personal") {
                    drawerRow("Account Settings", "person.text.rectangle") { onNavigateRoute(.accountSettings) }
                    drawerRow("Accounting Settings", "doc.text.magnifyingglass") { onNavigateRoute(.accountingSettings) }
                    drawerRow("Security & Privacy", "lock.shield") { onNavigateRoute(.securityPrivacy) }
                    drawerRow("Notifications", "bell.badge") { onNavigateRoute(.notifications) }
                    drawerRow("Community Alerts", "megaphone") { onNavigateRoute(.communityAlerts) }
                }

                Section("Support") {
                    drawerRow("Support Center", "person.2.badge.gearshape") { onNavigateRoute(.supportCenter) }
                    drawerRow("Privacy Policy", "hand.raised") { onNavigateRoute(.privacyPolicy) }
                    drawerRow("Terms", "doc.text") { onNavigateRoute(.termsAndConditions) }
                    drawerRow("AML/CFT", "shield.lefthalf.filled") { onNavigateRoute(.amlCft) }
                    drawerRow("How to Use", "questionmark.circle") { onNavigateRoute(.howToUse) }
                    drawerRow("AI Assistant", "sparkles") { onNavigateRoute(.aiAssistant) }
                    drawerRow("Feedback", "bubble.left.and.exclamationmark.bubble.right") { onNavigateRoute(.feedback) }
                    drawerRow("Report Issue", "exclamationmark.bubble") { onNavigateRoute(.reportIssue) }
                }

                Section {
                    Button(role: .destructive) {
                        Task {
                            try? await AuthService.shared.signOutClearingRemotePushTokens()
                            onDismiss()
                        }
                    } label: {
                        Label("Logout", systemImage: "rectangle.portrait.and.arrow.right")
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

    private func quickDrawerChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
                    .lineLimit(1)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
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

@MainActor
private final class VolunteerActivityPreviewViewModel: ObservableObject {
    @Published var pendingCount: Int = 0
    @Published var approvedCount: Int = 0
    @Published var rejectedCount: Int = 0
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let repository = MyActivityRepository()

    func refresh(uid: String) async {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let items = try await repository.fetchActivity(for: cleanUid)
            pendingCount = items.filter { $0.status.isPendingLike }.count
            approvedCount = items.filter { $0.status.isApprovedLike }.count
            rejectedCount = items.filter { $0.status.isRejectedLike }.count
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

private struct VolunteerGuidanceView: View {
    let title: String
    let subtitle: String
    let sections: [String]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                guidanceCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
                Text("Volunteer Guidance")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Text("\(sections.count) Tips")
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
    private var guidanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Guidance Checklist", systemImage: "checklist.checked")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.blue)

            ForEach(Array(sections.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.blue)
                        .frame(width: 22, height: 22)
                        .background(Color.blue.opacity(0.14), in: Circle())

                    Text(item)
                        .font(.subheadline)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)

                if index < sections.count - 1 {
                    Divider()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

@MainActor
private final class VolunteerFeedbackViewModel: ObservableObject {
    @Published var message = ""
    @Published var rating = 4
    @Published var isSubmitting = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = SupportSubmissionsRepository()

    func submit(user: AppSessionUser) async {
        let cleanMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMessage.isEmpty else {
            errorMessage = "Feedback message is required."
            return
        }
        guard !isSubmitting else { return }

        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmitting = false }

        do {
            try await repository.submitFeedback(
                uid: user.uid,
                rating: rating,
                message: cleanMessage,
                source: "ios_volunteer"
            )
            message = ""
            statusMessage = "Thanks. Your feedback was submitted."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

private struct VolunteerFeedbackView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = VolunteerFeedbackViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                feedbackCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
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
        .navigationTitle("Feedback")
        .navigationBarTitleDisplayMode(.inline)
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
                Text("Feedback Loop")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Tell us how the app feels")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Your feedback helps us improve speed, reliability, and UX across volunteer tools.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Label("Anonymous-safe", systemImage: "lock.fill")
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
    private var feedbackCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Rate Your Experience", systemImage: "star.bubble.fill")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.orange)

            Picker("Rating", selection: $viewModel.rating) {
                ForEach(1...5, id: \.self) { value in
                    Text("\(value) Star\(value == 1 ? "" : "s")").tag(value)
                }
            }
            .pickerStyle(.segmented)

            Text("Feedback Details")
                .font(.subheadline.weight(.semibold))

            TextEditor(text: $viewModel.message)
                .frame(minHeight: 150)
                .padding(8)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button(viewModel.isSubmitting ? "Sending..." : "Submit Feedback") {
                Task { await viewModel.submit(user: user) }
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(viewModel.isSubmitting)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
}

@MainActor
private final class VolunteerReportIssueViewModel: ObservableObject {
    @Published var title = ""
    @Published var details = ""
    @Published var category = "General"
    @Published var isSubmitting = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    let categories = ["General", "Payments", "Events", "Jobs", "Chat", "Community", "Security"]
    private let repository = SupportSubmissionsRepository()

    func submit(user: AppSessionUser) async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            errorMessage = "Issue title is required."
            return
        }
        guard !cleanDetails.isEmpty else {
            errorMessage = "Issue details are required."
            return
        }
        guard !isSubmitting else { return }

        isSubmitting = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmitting = false }

        do {
            try await repository.submitUserReport(
                uid: user.uid,
                title: cleanTitle,
                details: cleanDetails,
                category: category,
                source: "ios_volunteer"
            )
            title = ""
            details = ""
            statusMessage = "Issue submitted successfully."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

private struct VolunteerReportIssueView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = VolunteerReportIssueViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                reportCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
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
        .navigationTitle("Report Issue")
        .navigationBarTitleDisplayMode(.inline)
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
                Text("Issue Reporting")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Flag a problem quickly")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Describe what happened so the support team can investigate and resolve it faster.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Label("Priority", systemImage: "exclamationmark.bubble.fill")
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
    private var reportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Issue Details", systemImage: "doc.text.magnifyingglass")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.red)

            TextField("Issue title", text: $viewModel.title)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled(false)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Picker("Category", selection: $viewModel.category) {
                ForEach(viewModel.categories, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .pickerStyle(.menu)

            TextEditor(text: $viewModel.details)
                .frame(minHeight: 160)
                .padding(8)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button(viewModel.isSubmitting ? "Submitting..." : "Submit Report") {
                Task { await viewModel.submit(user: user) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(viewModel.isSubmitting)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
}
