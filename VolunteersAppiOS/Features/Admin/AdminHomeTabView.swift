import SwiftUI

struct AdminHomeTabView: View {
    let user: AppSessionUser

    private var isOwnerOrAdmin: Bool {
        user.role == .owner || user.role == .admin
    }

    private var isSupportRole: Bool {
        user.role == .support || user.role == .supportAssociate
    }

    private var canRenderAdminShell: Bool {
        isOwnerOrAdmin || isSupportRole
    }

    var body: some View {
        Group {
            if canRenderAdminShell {
                TabView {
                    if isOwnerOrAdmin {
                        OwnerDashboardView(user: user)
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

                    GlobalWalletHomeView(user: user)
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

                    NavigationStack {
                        ProfileHomeView(user: user)
                    }
                    .tabItem {
                        BrandTabLabel(
                            title: "Profile",
                            assetName: BrandAsset.tabProfile,
                            fallbackSystemName: "person"
                        )
                    }
                }
            } else {
                NavigationStack {
                    Text("This dashboard is available for admin and support roles.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .navigationTitle("Access Restricted")
                }
            }
        }
    }
}

struct AdminControlsHubView: View {
    let user: AppSessionUser

    var body: some View {
        NavigationStack {
            List {
                Section("Moderation") {
                    NavigationLink("Payout Queue") {
                        AdminPayoutQueueView(user: user)
                    }
                    NavigationLink("User Reports") {
                        OwnerUserReportsView()
                    }
                    NavigationLink("KYC Review") {
                        OwnerKYCReviewView()
                    }
                }

                Section("Configuration") {
                    NavigationLink("Fee Settings") {
                        OwnerFeeSettingsView()
                    }
                    NavigationLink("System Config") {
                        OwnerSystemConfigView()
                    }
                }
            }
            .navigationTitle("Admin Controls")
        }
    }
}
