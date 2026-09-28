import SwiftUI

struct OwnerKYCReviewView: View {
    @StateObject private var viewModel = OwnerKYCReviewViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.KYC_REVIEW,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "KYC Review Analyst",
                        mission: "Confirm identity and profile integrity before risky actions proceed.",
                        responsibilities: [
                            "Review role, verification status, and profile completeness together.",
                            "Spot unusual patterns that suggest impersonation or policy abuse.",
                            "Coordinate with support or payouts when verification gaps block operations.",
                            "Record decisions consistently so follow-up teams have full context."
                        ],
                        escalationRule: "Escalate suspected identity fraud or compliance risk immediately."
                    )
                )

                if let status = viewModel.statusMessage, !status.isEmpty {
                    AdminInfoBanner(message: status, icon: "checkmark.seal.fill", accent: .green)
                }

                AdminSectionCard(
                    title: "Filters",
                    subtitle: "Search and narrow KYC records",
                    icon: "line.3.horizontal.decrease.circle.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    AdminSearchField(placeholder: "Search name/email/role", text: $viewModel.query)

                    Picker("Role", selection: $viewModel.roleFilter) {
                        ForEach(OwnerKycRoleFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.menu)

                    Toggle("Show Unverified Only", isOn: $viewModel.unverifiedOnly)

                    Text("Showing \(viewModel.filteredItems.count) record(s)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                AdminSectionCard(
                    title: "KYC Records",
                    subtitle: "Identity and profile verification status",
                    icon: "person.text.rectangle.fill",
                    accent: AdminDesign.operationsAccent
                ) {
                    if viewModel.isLoading && viewModel.filteredItems.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading KYC records...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if viewModel.filteredItems.isEmpty {
                        AdminEmptyState(
                            icon: "person.crop.circle.badge.xmark",
                            title: "No KYC records",
                            message: "No records match the current filters."
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.filteredItems) { item in
                                OwnerKYCReviewRow(item: item)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("KYC Review")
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

private struct OwnerKYCReviewRow: View {
    let item: OwnerKYCRecord

    var body: some View {
        AdminQueueItemCard(accent: AdminDesign.operationsAccent) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name)
                    .font(.headline)
                Spacer(minLength: 8)
                AdminStatusBadge(item.profileStatus)
            }

            Text(item.email.isEmpty ? "No email" : item.email)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                AdminStatusBadge(item.role, accent: .blue)
                AdminStatusBadge(item.emailVerified ? "Email Verified" : "Email Unverified", accent: item.emailVerified ? .green : .orange)
            }

            if let updatedAt = item.updatedAt {
                Text(updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
