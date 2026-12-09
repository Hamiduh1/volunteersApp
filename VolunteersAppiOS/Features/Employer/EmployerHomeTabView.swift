import SwiftUI
import Combine

enum EmployerHomeTab: Hashable {
    case home
    case jobs
    case applications
    case wallet
    case profile

    var navigationTitle: String {
        switch self {
        case .home: return "Employer Hub"
        case .jobs: return "Posted Jobs"
        case .applications: return "Requests"
        case .wallet:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                WalletProductReleasePolicy.transferHubTitle :
                "Global Wallet"
        case .profile: return "Employer Profile"
        }
    }
}

private enum EmployerDrawerRoute: Hashable {
    case wallet
    case paymentMethods
    case community
    case chats
    case userDirectory
    case marketplace
    case dateHub
    case mindLoom
    case sponsored
    case live
    case aiAssistant
    case accountSettings
    case securityPrivacy
    case supportCenter
    case privacyPolicy
    case termsAndConditions
    case notifications
    case communityAlerts
    case amlCft
    case howToUse
}

struct EmployerHomeTabView: View {
    let user: AppSessionUser
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @ObservedObject private var activeCallCoordinator = ActiveCallCoordinator.shared
    @State private var selectedTab: EmployerHomeTab = .home
    @State private var showDrawer = false
    @State private var path: [EmployerDrawerRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            TabView(selection: $selectedTab) {
                EmployerDashboardView(user: user) { tab in
                    selectedTab = tab
                }
                .tabItem {
                    BrandTabLabel(
                        title: "Home",
                        assetName: BrandAsset.tabDashboard,
                        fallbackSystemName: "house.fill"
                    )
                }
                .tag(EmployerHomeTab.home)

                EmployerPostedJobsView(user: user)
                    .tabItem {
                        BrandTabLabel(
                            title: "Jobs",
                            assetName: BrandAsset.tabPostedJobs,
                            fallbackSystemName: "briefcase.fill"
                        )
                    }
                    .tag(EmployerHomeTab.jobs)

                EmployerApplicationsReviewView(user: user)
                    .tabItem {
                        BrandTabLabel(
                            title: "Requests",
                            assetName: BrandAsset.tabApplications,
                            fallbackSystemName: "person.3.fill"
                        )
                    }
                    .tag(EmployerHomeTab.applications)

                GlobalWalletHomeView(user: user)
                    .tabItem {
                        BrandTabLabel(
                            title: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubTitle :
                                "Wallet",
                            assetName: BrandAsset.tabWallet,
                            fallbackSystemName: "wallet.pass.fill"
                        )
                    }
                    .tag(EmployerHomeTab.wallet)

                EmployerProfileSetupView(user: user)
                    .tabItem {
                        BrandTabLabel(
                            title: "Profile",
                            assetName: BrandAsset.tabProfile,
                            fallbackSystemName: "person.crop.circle"
                        )
                    }
                    .tag(EmployerHomeTab.profile)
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
                        path.append(.aiAssistant)
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("AI Assistant")
                }
            }
            .navigationDestination(for: EmployerDrawerRoute.self) { route in
                destinationView(for: route)
            }
            .sheet(isPresented: $showDrawer) {
                EmployerDrawerSheet(
                    user: user,
                    onDismiss: { showDrawer = false },
                    onNavigateTab: { tab in
                        selectedTab = tab
                        path.removeAll()
                        showDrawer = false
                    },
                    onNavigateRoute: { route in
                        path.append(route)
                        showDrawer = false
                    }
                )
            }
            .task {
                routePendingDeepLinkIfNeeded()
            }
            .onReceive(deepLinkManager.$pendingRequest) { _ in
                routePendingDeepLinkIfNeeded()
            }
            .onChange(of: activeCallCoordinator.isCallFlowActive) { _, isActive in
                guard isActive else { return }
                showDrawer = false
            }
        }
        .environment(\.liveDeepLinksRoutedByShell, true)
    }

    @ViewBuilder
    private func destinationView(for route: EmployerDrawerRoute) -> some View {
        switch route {
        case .wallet:
            GlobalWalletHomeView(user: user)
        case .paymentMethods:
            PaymentMethodsView(user: user)
        case .community:
            CommunityHubView(user: user)
        case .chats:
            ConversationsListView(user: user)
        case .userDirectory:
            UserDirectoryView(user: user)
        case .marketplace:
            MarketplaceView(user: user)
        case .dateHub:
            DateHubView(user: user)
        case .mindLoom:
            MindLoomFeedView(user: user)
        case .sponsored:
            SponsoredContentView(user: user)
        case .live:
            LiveSessionsView(user: user)
        case .aiAssistant:
            AIAssistantView(context: .employerHome)
        case .accountSettings:
            EmployerProfileSetupView(user: user)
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
            EmployerGuidanceView(
                title: "How to Use",
                subtitle: "Quick guide to run your employer loop inside the app.",
                sections: [
                    "Use Home quick actions to post opportunities and review incoming applications.",
                    "Manage listings from Posted Jobs and close or reopen roles as needed.",
                    "Open Community tools from the drawer for inbox, directory, and marketplace engagement."
                ]
            )
        }
    }

    private func routePendingDeepLinkIfNeeded() {
        guard !ActiveCallCoordinator.shared.isCallFlowActive else { return }
        guard let request = deepLinkManager.pendingRequest else { return }
        switch request.destination {
        case .datingLoop, .blindDate:
            showDrawer = false
            if path.last != .dateHub {
                path.append(.dateHub)
            }
        case .liveSession:
            guard !LiveRoomActivity.isHostBroadcasting else { return }
            showDrawer = false
            if path.last != .live {
                path.append(.live)
            }
        case .mindLoom:
            showDrawer = false
            if path.last != .mindLoom {
                path.append(.mindLoom)
            }
            deepLinkManager.consume(requestId: request.id)
        case .stripeConnectOnboarding:
            break
        }
    }
}

private struct EmployerDrawerSheet: View {
    let user: AppSessionUser
    let onDismiss: () -> Void
    let onNavigateTab: (EmployerHomeTab) -> Void
    let onNavigateRoute: (EmployerDrawerRoute) -> Void

    private var profileName: String {
        let clean = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.split(separator: "@").first.map(String.init) ?? "Employer"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        BrandSymbolView(
                            assetName: BrandAsset.avatarPlaceholder,
                            fallbackSystemName: "building.2.crop.circle.fill",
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
                        quickDrawerChip("Jobs", icon: "briefcase.fill") { onNavigateTab(.jobs) }
                        quickDrawerChip("Requests", icon: "person.3.fill") { onNavigateTab(.applications) }
                        quickDrawerChip(
                            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                                WalletProductReleasePolicy.transferHubTitle :
                                "Wallet",
                            icon: "wallet.pass.fill"
                        ) { onNavigateTab(.wallet) }
                    }
                }

                Section("Main") {
                    drawerRow("Home", "house.fill") { onNavigateTab(.home) }
                    drawerRow("Posted Jobs", "briefcase.fill") { onNavigateTab(.jobs) }
                    drawerRow("Requests", "person.3.fill") { onNavigateTab(.applications) }
                    drawerRow(
                        WalletProductReleasePolicy.isTransactionOnlyRelease ?
                            WalletProductReleasePolicy.transferHubTitle :
                            "Wallet",
                        "wallet.pass.fill"
                    ) { onNavigateTab(.wallet) }
                    drawerRow("Employer Profile", "building.2.fill") { onNavigateTab(.profile) }
                    drawerRow("Payment Methods", "creditcard") { onNavigateRoute(.paymentMethods) }
                    drawerRow("Live Sessions", "video.fill") { onNavigateRoute(.live) }
                }

                Section("Community") {
                    drawerRow("Community Hub", "person.3.fill") { onNavigateRoute(.community) }
                    drawerRow("Social Inbox", "bubble.left.and.bubble.right.fill") { onNavigateRoute(.chats) }
                    drawerRow("User Directory", "person.2.fill") { onNavigateRoute(.userDirectory) }
                    drawerRow("Marketplace", "storefront.fill") { onNavigateRoute(.marketplace) }
                    drawerRow("MindLoom", "sparkles.tv") { onNavigateRoute(.mindLoom) }
                    drawerRow("Sponsored", "megaphone.fill") { onNavigateRoute(.sponsored) }
                    drawerRow("Date Hub", "heart.fill") { onNavigateRoute(.dateHub) }
                }

                Section("Personal") {
                    drawerRow("Account Settings", "person.text.rectangle") { onNavigateRoute(.accountSettings) }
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

private struct EmployerGuidanceView: View {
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
                Text("Employer Guidance")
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
