import SwiftUI

struct DatingHubDashboardView: View {
    @Bindable var viewModel: DateHubViewModel
    let onOpenDatingLoop: () -> Void
    let onOpenBlindDate: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            dashboardHeroCard
            if !viewModel.canAccessDating {
                DateHubSharedViews.statusBanner(viewModel.datingAccessDeniedMessage)
            }
            loopRoutesCard
            metricsCard

            if let status = viewModel.statusMessage, !status.isEmpty {
                DateHubSharedViews.statusBanner(status)
            }
        }
    }

    @ViewBuilder
    private var dashboardHeroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.18, green: 0.12, blue: 0.37),
                            Color(red: 0.48, green: 0.17, blue: 0.56),
                            Color(red: 0.84, green: 0.31, blue: 0.52)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(alignment: .topLeading) {
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 160, height: 160)
                        .blur(radius: 8)
                        .offset(x: -32, y: -48)
                }
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(Color(red: 1.00, green: 0.80, blue: 0.86).opacity(0.26))
                        .frame(width: 150, height: 150)
                        .blur(radius: 10)
                        .offset(x: 42, y: 54)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Adults only • community matching")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.82))
                    Text("Dating Hub")
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                    Text("A calmer, more guided way to discover people, set your intent, and move into chat or private matches.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))
                }

                HStack(spacing: 8) {
                    DateHubSharedViews.heroBadge(
                        title: viewModel.hasVerifiedAge ? "18+ confirmed" : "18+ required",
                        icon: viewModel.hasVerifiedAge ? "checkmark.circle.fill" : "person.badge.key.fill"
                    )
                    DateHubSharedViews.heroBadge(
                        title: viewModel.hasDatingProfile ? "Profile ready" : "Profile needed",
                        icon: viewModel.hasDatingProfile ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus"
                    )
                    if viewModel.hasDatingProfile || !viewModel.profileName.isEmpty {
                        DateHubSharedViews.heroBadge(
                            title: viewModel.datingProfileCompleteness.percentLabel,
                            icon: "chart.pie.fill"
                        )
                    }
                }

                HStack(spacing: 10) {
                    DateHubSharedViews.heroSnapshotTile(
                        value: DateHubPresentationSupport.blindStatusTitle(viewModel.blindStatus),
                        label: "Blind date"
                    )
                    DateHubSharedViews.heroSnapshotTile(
                        value: "\(viewModel.filteredDatingProfiles.count)",
                        label: "People for you"
                    )
                    DateHubSharedViews.heroSnapshotTile(
                        value: "\(viewModel.receivedInvitations.count)",
                        label: "Pending invites"
                    )
                }
            }
            .padding(20)

            if viewModel.isStaffExempt {
                Label("Staff Exempt", systemImage: "checkmark.shield.fill")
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
    private var loopRoutesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            DateHubSharedViews.sectionHeader(
                eyebrow: "Choose your experience",
                title: "Start with the route that fits your pace",
                subtitle: "Dating Loop is free: browse, like, and comment. Blind Date is where matches chat privately."
            )

            VStack(spacing: 12) {
                DateHubSharedViews.routeCard(
                    title: "Dating Loop",
                    subtitle: "Swipe through people, like them, and leave a comment. Like each other and it's a match.",
                    note: "Free",
                    icon: "heart.circle.fill",
                    accentLabel: viewModel.hasDatingProfile ? "Profile live" : "Create profile",
                    tint: .pink,
                    action: onOpenDatingLoop
                )

                DateHubSharedViews.routeCard(
                    title: "Blind Date",
                    subtitle: "Private one-on-one chats for serious members. Unlock your matches and reply to comments.",
                    note: viewModel.blindDateRequiresPayment ? "\(viewModel.blindDatePriceLabel) per match" : "Profile required",
                    icon: "person.2.circle.fill",
                    accentLabel: DateHubPresentationSupport.blindStatusTitle(viewModel.blindStatus),
                    tint: .purple,
                    action: onOpenBlindDate
                )
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var metricsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            DateHubSharedViews.sectionHeader(
                eyebrow: "Activity snapshot",
                title: "What is live right now",
                subtitle: "A quick read on your current dating and blind-date activity."
            )

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                DateHubSharedViews.metricTile(value: "\(viewModel.filteredDatingProfiles.count)", label: "People for you", tint: .pink)
                DateHubSharedViews.metricTile(value: "\(viewModel.datingMatches.count)", label: "Matches", tint: .purple)
                DateHubSharedViews.metricTile(value: "\(viewModel.visibleDatingComments.count)", label: "Comments for you", tint: .indigo)
                DateHubSharedViews.metricTile(value: "\(viewModel.receivedInvitations.count)", label: "Blind Date invites", tint: .orange)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }
}
