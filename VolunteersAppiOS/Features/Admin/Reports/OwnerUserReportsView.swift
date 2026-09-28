import SwiftUI

enum OwnerModerationQueueMode {
    case disputes
    case reports

    var title: String {
        switch self {
        case .disputes:
            return "Disputes"
        case .reports:
            return "User Reports"
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .disputes:
            return "Search disputes"
        case .reports:
            return "Search reports"
        }
    }

    var emptyMessage: String {
        switch self {
        case .disputes:
            return "No disputes found."
        case .reports:
            return "No user reports found."
        }
    }

    var emptyTitle: String {
        switch self {
        case .disputes:
            return "No disputes"
        case .reports:
            return "No reports"
        }
    }

    var emptyIcon: String {
        switch self {
        case .disputes:
            return "exclamationmark.bubble"
        case .reports:
            return "doc.text.magnifyingglass"
        }
    }

    var screenKey: String {
        switch self {
        case .disputes:
            return AdminRoleResponsibilitiesScreenKey.DISPUTES
        case .reports:
            return AdminRoleResponsibilitiesScreenKey.USER_REPORTS
        }
    }

    var fallbackGuide: AdminRoleResponsibilitiesGuide {
        switch self {
        case .disputes:
            return AdminRoleResponsibilitiesGuide(
                roleTitle: "Disputes Operations Lead",
                mission: "Resolve complaint-driven incidents quickly, fairly, and with a clean audit trail.",
                responsibilities: [
                    "Triage disputes by severity, fraud risk, and user harm.",
                    "Collect facts before reversing funds or restricting accounts.",
                    "Coordinate with support, payouts, and KYC when cases overlap.",
                    "Document resolutions clearly for follow-up and compliance review."
                ],
                escalationRule: "Escalate legal, fraud, or financial-loss disputes immediately."
            )
        case .reports:
            return AdminRoleResponsibilitiesGuide(
                roleTitle: "User Reports Reviewer",
                mission: "Review reported behavior and protect community trust.",
                responsibilities: [
                    "Review abuse reports with consistent moderation standards.",
                    "Identify repeat patterns across users, events, and submissions.",
                    "Escalate high-risk safety cases to owner or admin leads promptly.",
                    "Record enough context for future audits and repeat-offender action."
                ],
                escalationRule: "Escalate threats, harassment, or repeat-abuse patterns immediately."
            )
        }
    }
}

struct OwnerUserReportsView: View {
    let mode: OwnerModerationQueueMode
    @StateObject private var viewModel = OwnerUserReportsViewModel()

    init(mode: OwnerModerationQueueMode = .reports) {
        self.mode = mode
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminRoleResponsibilitiesCard(
                    screenKey: mode.screenKey,
                    fallbackGuide: mode.fallbackGuide
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    AdminInfoBanner(message: status, icon: "checkmark.seal.fill", accent: .green)
                }

                AdminSectionCard(
                    title: "Filters",
                    subtitle: "Search and narrow the moderation queue",
                    icon: "line.3.horizontal.decrease.circle.fill",
                    accent: AdminDesign.moderationAccent
                ) {
                    AdminSearchField(placeholder: mode.searchPlaceholder, text: $viewModel.query)

                    AdminFilterPillBar(
                        filters: OwnerUserReportsFilter.allCases,
                        selection: $viewModel.activeFilter,
                        label: { $0.title }
                    )

                    Text("Showing \(viewModel.filteredReports.count) report(s)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                AdminSectionCard(
                    title: mode.title,
                    subtitle: "Review and triage moderation cases",
                    icon: mode.emptyIcon,
                    accent: AdminDesign.moderationAccent
                ) {
                    if viewModel.isLoading && viewModel.filteredReports.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading \(mode.title.lowercased())...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if viewModel.filteredReports.isEmpty {
                        AdminEmptyState(
                            icon: mode.emptyIcon,
                            title: mode.emptyTitle,
                            message: mode.emptyMessage
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.filteredReports) { report in
                                OwnerUserReportRow(report: report)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(mode.title)
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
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

private struct OwnerUserReportRow: View {
    let report: OwnerUserReportRecord

    var body: some View {
        AdminQueueItemCard(accent: AdminDesign.moderationAccent) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.reportedUserName)
                    .font(.headline)
                Spacer(minLength: 8)
                AdminStatusBadge(report.sourceCollection, accent: .blue)
            }

            Text(report.reason)
                .font(.subheadline)

            if let reporter = report.reportingUserDisplayName {
                Text("Reporter: \(reporter)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let eventName = report.eventName {
                Text("Context: \(eventName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let at = report.timestamp {
                Text(at.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
