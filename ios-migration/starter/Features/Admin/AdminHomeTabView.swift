import SwiftUI
import FirebaseFirestore

struct AdminHomeTabView: View {
    let user: AppSessionUser

    private var isOwner: Bool { user.role == .owner }
    private var isOwnerOrAdmin: Bool { user.role == .owner || user.role == .admin }

    var body: some View {
        TabView {
            if isOwnerOrAdmin {
                Group {
                    if isOwner {
                        OwnerDashboardView(user: user)
                    } else {
                        AdminDashboardView(user: user)
                    }
                }
                .tabItem {
                    BrandTabLabel(
                        title: "Dashboard",
                        assetName: BrandAsset.tabDashboard,
                        fallbackSystemName: "chart.line.uptrend.xyaxis"
                    )
                }

                AdminControlsHubView(user: user)
                    .tabItem {
                        BrandTabLabel(
                            title: "Controls",
                            assetName: BrandAsset.tabControls,
                            fallbackSystemName: "switch.2"
                        )
                    }
            }

            SupportConsoleView(user: user)
                .tabItem {
                    BrandTabLabel(
                        title: "Support",
                        assetName: BrandAsset.tabSupport,
                        fallbackSystemName: "person.2.badge.gearshape"
                    )
                }

            NavigationStack {
                GlobalWalletHomeView(user: user)
            }
                .tabItem {
                    BrandTabLabel(
                        title: "Wallet",
                        assetName: BrandAsset.tabWallet,
                        fallbackSystemName: "wallet.pass"
                    )
                }

            NavigationStack {
                CommunityHubView(user: user)
            }
                .tabItem {
                    BrandTabLabel(
                        title: "Community",
                        assetName: BrandAsset.tabCommunity,
                        fallbackSystemName: "person.3.sequence"
                    )
                }

            AdvancedToolsHomeView(user: user)
                .tabItem {
                    BrandTabLabel(
                        title: "Tools",
                        assetName: BrandAsset.tabTools,
                        fallbackSystemName: "sparkles"
                    )
                }

            ProfileHomeView(user: user)
                .tabItem {
                    BrandTabLabel(
                        title: "Profile",
                        assetName: BrandAsset.tabProfile,
                        fallbackSystemName: "person"
                    )
                }
        }
    }
}

struct AdminControlsHubView: View {
    let user: AppSessionUser
    let embedded: Bool

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
    }

    var body: some View {
        Group {
            if embedded {
                controlsContent
            } else {
                NavigationStack {
                    controlsContent
                }
            }
        }
    }

    @ViewBuilder
    private var controlsContent: some View {
            List {
                AdminRoleResponsibilitiesSection(
                    screenKey: AdminRoleResponsibilitiesScreenKey.ADMIN_CONTROLS_HUB,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Admin Controls Coordinator",
                        mission: "Route the right workstream to the right operations role.",
                        responsibilities: [
                            "Direct payout, reports, KYC, and config work to trained associates.",
                            "Confirm each task has clear ownership and due time.",
                            "Escalate blocked issues and cross-team dependencies quickly.",
                            "Ensure actions align with policy and audit requirements."
                        ],
                        escalationRule: "Escalate unresolved critical incidents to owner immediately."
                    )
                )

                Section("Moderation") {
                    NavigationLink("Payout Queue") {
                        AdminPayoutQueueView(user: user)
                    }
                    NavigationLink("Deposit Queue") {
                        AdminDepositQueueView(user: user)
                    }
                    NavigationLink("User Reports") {
                        OwnerUserReportsView()
                    }
                    NavigationLink("KYC Review") {
                        OwnerKYCReviewView()
                    }
                }

                if user.role == .owner {
                    Section("Configuration") {
                        NavigationLink("Fee Settings") {
                            OwnerFeeSettingsView()
                        }
                        NavigationLink("System Config") {
                            OwnerSystemConfigView()
                        }
                    }
                } else {
                    Section("Configuration") {
                        Text("Configuration is owner-only.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Admin Controls")
    }
}

struct AdminRoleResponsibilitiesGuide {
    let roleTitle: String
    let mission: String
    let responsibilities: [String]
    let escalationRule: String?
}

struct AdminRoleResponsibilitiesScreenKey {
    static let OWNER_DASHBOARD = "owner_dashboard"
    static let SUPPORT_CONSOLE_ADMIN = "support_console_admin"
    static let SUPPORT_CONSOLE_ASSOCIATE = "support_console_associate"
    static let PAYOUT_QUEUE = "payout_queue"
    static let DISPUTES = "disputes"
    static let USER_REPORTS = "user_reports"
    static let KYC_REVIEW = "kyc_review"
    static let FEE_SETTINGS = "fee_settings"
    static let SYSTEM_CONFIG = "system_config"
    static let ADMIN_CONTROLS_HUB = "admin_controls_hub"
}

final class AdminRoleResponsibilitiesConfigStore: ObservableObject {
    static let shared = AdminRoleResponsibilitiesConfigStore()

    @Published private(set) var overrides: [String: AdminRoleResponsibilitiesGuide] = [:]
    private var listener: ListenerRegistration?

    private init() {
        startListening()
    }

    deinit {
        listener?.remove()
        listener = nil
    }

    func guide(for screenKey: String, fallback: AdminRoleResponsibilitiesGuide) -> AdminRoleResponsibilitiesGuide {
        overrides[screenKey] ?? fallback
    }

    private func startListening() {
        guard listener == nil else { return }
        listener = Firestore.firestore()
            .collection(FirestoreCollection.appConfig.rawValue)
            .document("role_responsibilities")
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self else { return }
                let parsed = self.parse(snapshot?.data() ?? [:])
                DispatchQueue.main.async {
                    self.overrides = parsed
                }
            }
    }

    private func parse(_ root: [String: Any]) -> [String: AdminRoleResponsibilitiesGuide] {
        let rawScreens = (root["screens"] as? [String: Any]) ?? root
        var parsed: [String: AdminRoleResponsibilitiesGuide] = [:]

        for (key, value) in rawScreens {
            guard let map = value as? [String: Any] else { continue }
            guard let roleTitle = (map["roleTitle"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !roleTitle.isEmpty,
                  let mission = (map["mission"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !mission.isEmpty else {
                continue
            }

            let responsibilities = (map["responsibilities"] as? [Any])?
                .compactMap { item -> String? in
                    guard let text = item as? String else { return nil }
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                } ?? []
            guard !responsibilities.isEmpty else { continue }

            let escalation = (map["escalationRule"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty

            parsed[key] = AdminRoleResponsibilitiesGuide(
                roleTitle: roleTitle,
                mission: mission,
                responsibilities: responsibilities,
                escalationRule: escalation
            )
        }

        return parsed
    }
}

struct AdminRoleResponsibilitiesSection: View {
    let screenKey: String
    let fallbackGuide: AdminRoleResponsibilitiesGuide
    @StateObject private var configStore = AdminRoleResponsibilitiesConfigStore.shared
    @State private var responsibilitiesExpanded = false

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $responsibilitiesExpanded) {
                AdminRoleResponsibilitiesContent(
                    guide: configStore.guide(for: screenKey, fallback: fallbackGuide)
                )
                .padding(.top, 6)
            } label: {
                rolesAndResponsibilitiesLabel
            }
        }
    }

    private var rolesAndResponsibilitiesLabel: some View {
        Label {
            Text("Roles & responsibilities")
                .font(.subheadline.weight(.semibold))
        } icon: {
            Image(systemName: "person.2.wave.2")
                .foregroundStyle(.secondary)
        }
    }
}

struct AdminRoleResponsibilitiesCard: View {
    let screenKey: String
    let fallbackGuide: AdminRoleResponsibilitiesGuide
    @StateObject private var configStore = AdminRoleResponsibilitiesConfigStore.shared
    @State private var responsibilitiesExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $responsibilitiesExpanded) {
            AdminRoleResponsibilitiesContent(
                guide: configStore.guide(for: screenKey, fallback: fallbackGuide)
            )
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            rolesAndResponsibilitiesLabel
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var rolesAndResponsibilitiesLabel: some View {
        Label {
            Text("Roles & responsibilities")
                .font(.headline.weight(.semibold))
        } icon: {
            Image(systemName: "person.text.rectangle")
                .foregroundStyle(.secondary)
        }
    }
}

private struct AdminRoleResponsibilitiesContent: View {
    let guide: AdminRoleResponsibilitiesGuide

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(guide.roleTitle)
                .font(.subheadline.weight(.semibold))
            Text(guide.mission)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(guide.responsibilities.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .foregroundStyle(.secondary)
                        Text(item)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let escalation = guide.escalationRule, !escalation.isEmpty {
                Text("Escalation: \(escalation)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
