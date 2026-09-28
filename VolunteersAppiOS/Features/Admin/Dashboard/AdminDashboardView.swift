import SwiftUI

struct AdminDashboardView: View {
    let user: AppSessionUser
    private let embedded: Bool

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
    }

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                NavigationStack { content }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminConsoleHeroCard(
                    eyebrow: "Admin Console",
                    title: "Manage operations",
                    subtitle: "Admins can manage payout workflows, disputes, KYC checks, and add junior staff.",
                    badge: "Staff",
                    badgeIcon: "shield.lefthalf.filled"
                )

                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.OWNER_DASHBOARD,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Operations Admin",
                        mission: "Keep payout, moderation, and staff workflows moving safely.",
                        responsibilities: [
                            "Review payout queue items and escalations daily.",
                            "Route disputes and user reports to the right associate.",
                            "Verify KYC and profile issues before account actions.",
                            "Coordinate with owner on policy-sensitive decisions."
                        ],
                        escalationRule: "Escalate fraud or legal-risk cases to the owner immediately."
                    )
                )

                AdminSectionCard(
                    title: "Operations",
                    subtitle: "Moderation and payout workflows",
                    icon: "gearshape.2.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    VStack(spacing: 2) {
                        AdminRouteRow(
                            title: "Payout Queue",
                            subtitle: "Review payout requests and reversals",
                            icon: "tray.full.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            AdminPayoutQueueView(user: user)
                        }

                        AdminRouteRow(
                            title: "Archived Deposit Queue",
                            subtitle: "Review historical top-up cleanup items",
                            icon: "tray.and.arrow.down.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            AdminDepositQueueView(user: user)
                        }

                        AdminRouteRow(
                            title: "Staff Console",
                            subtitle: "Search users and view account details",
                            icon: "person.2.badge.gearshape",
                            accent: AdminDesign.operationsAccent
                        ) {
                            SupportConsoleView(user: user, embedded: true)
                        }

                        AdminRouteRow(
                            title: "Disputes",
                            subtitle: "Review escalations and complaint cases",
                            icon: "exclamationmark.bubble.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerUserReportsView(mode: .disputes)
                        }

                        AdminRouteRow(
                            title: "User Reports",
                            subtitle: "Review submitted abuse and moderation reports",
                            icon: "doc.text.magnifyingglass",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerUserReportsView(mode: .reports)
                        }

                        AdminRouteRow(
                            title: "KYC",
                            subtitle: "Inspect verification and profile status",
                            icon: "person.text.rectangle.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerKYCReviewView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                AdminSectionCard(
                    title: "Staff",
                    subtitle: "Manage junior staff access by email",
                    icon: "person.badge.plus",
                    accent: AdminDesign.configAccent
                ) {
                    StaffDirectoryView(currentUser: user)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Admin Dashboard")
        .navigationBarTitleDisplayMode(.inline)
    }
}
