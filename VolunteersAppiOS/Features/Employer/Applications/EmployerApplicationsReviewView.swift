import SwiftUI

struct EmployerApplicationsReviewView: View {
    let user: AppSessionUser
    let jobId: String?
    let jobTitle: String?
    @StateObject private var viewModel = EmployerApplicationsReviewViewModel()
    @State private var selectedItem: EmployerManagedApplicationItem?

    init(user: AppSessionUser, jobId: String? = nil, jobTitle: String? = nil) {
        self.user = user
        self.jobId = jobId
        self.jobTitle = jobTitle
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                reviewHero

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Picker("Filter", selection: $viewModel.selectedFilter) {
                    ForEach(EmployerApplicationFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)

                if viewModel.isLoading {
                    VStack(spacing: 12) {
                        ProgressView("Loading applications...")
                        Text("Checking the latest applicant activity for this role.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                } else if viewModel.filteredItems.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No applications yet")
                            .font(.headline.weight(.semibold))
                        Text("New requests will appear here once volunteers apply.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(.systemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.black.opacity(0.06), lineWidth: 1)
                    )
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(viewModel.filteredItems) { item in
                            applicationCard(item)
                        }
                    }
                }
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
        .navigationTitle(jobTitle?.isEmpty == false ? (jobTitle ?? "Applicant Review") : "Applicant Review")
        .task { await viewModel.refresh(uid: user.uid, jobId: jobId) }
        .refreshable { await viewModel.refresh(uid: user.uid, jobId: jobId) }
        .sheet(item: $selectedItem) { item in
            EmployerApplicationDetailSheet(
                item: item,
                isUpdating: viewModel.updatingIds.contains(item.id),
                onApprove: {
                    Task {
                        await viewModel.approve(item, uid: user.uid)
                        if !viewModel.updatingIds.contains(item.id) {
                            selectedItem = nil
                        }
                    }
                },
                onReject: {
                    Task {
                        await viewModel.reject(item, uid: user.uid)
                        if !viewModel.updatingIds.contains(item.id) {
                            selectedItem = nil
                        }
                    }
                }
            )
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
    private var reviewHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(jobTitle?.isEmpty == false ? "Review this role" : "Review incoming applicants")
                .font(.headline.weight(.semibold))
            Text(jobTitle?.isEmpty == false ? "Approve or decline this role's applicants and keep hiring decisions in one place." : "Approve or decline applicants, open resumes, and keep hiring decisions moving.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                heroPill("Pending first", icon: "clock.fill", tint: .orange)
                heroPill("Resume ready", icon: "doc.richtext.fill", tint: .blue)
                heroPill("One-tap review", icon: "checkmark.circle.fill", tint: .green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func applicationCard(_ item: EmployerManagedApplicationItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.volunteerName)
                        .font(.headline.weight(.semibold))
                    Text(item.jobTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !item.volunteerEmail.isEmpty {
                        Text(item.volunteerEmail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                statusBadge(for: item.status)
            }

            HStack(spacing: 12) {
                Label(formattedDate(item.appliedAt), systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if item.resumeDownloadUrl?.isEmpty == false {
                    Label("Resume attached", systemImage: "paperclip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if item.status.isPendingLike {
                HStack(spacing: 10) {
                    Button("Approve") {
                        Task { await viewModel.approve(item, uid: user.uid) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(viewModel.updatingIds.contains(item.id))

                    Button("Decline") {
                        Task { await viewModel.reject(item, uid: user.uid) }
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .disabled(viewModel.updatingIds.contains(item.id))

                    if viewModel.updatingIds.contains(item.id) {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }

            Button {
                selectedItem = item
            } label: {
                HStack {
                    Text("Open application")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                }
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
        }
        .padding(16)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 4)
    }

    @ViewBuilder
    private func statusBadge(for status: ApplicationStatus) -> some View {
        let tint: Color = status.isApprovedLike ? .green : (status.isRejectedLike ? .red : .orange)
        Text(status.displayTitle)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(tint.opacity(0.12))
            )
            .foregroundStyle(tint)
    }

    private func formattedDate(_ value: Date?) -> String {
        guard let value else { return "Recently" }
        return value.formatted(date: .abbreviated, time: .shortened)
    }

    @ViewBuilder
    private func heroPill(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(tint.opacity(0.12))
        )
    }
}

private struct EmployerApplicationDetailSheet: View {
    let item: EmployerManagedApplicationItem
    let isUpdating: Bool
    let onApprove: () -> Void
    let onReject: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Volunteer") {
                    detailRow("Name", item.volunteerName)
                    detailRow("Email", item.volunteerEmail.isEmpty ? "N/A" : item.volunteerEmail)
                }

                Section("Application") {
                    detailRow("Job", item.jobTitle)
                    detailRow("Status", item.status.displayTitle)
                    detailRow("Applied", formattedDate(item.appliedAt))
                }

                if let resumeUrl = item.resumeDownloadUrl,
                   let url = URL(string: resumeUrl),
                   !resumeUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Resume") {
                        Link(destination: url) {
                            Label(item.resumeFileName ?? "Open resume (PDF)", systemImage: "doc.richtext")
                        }
                    }
                }

                if item.status.isPendingLike {
                    Section("Decision") {
                        Button {
                            onApprove()
                        } label: {
                            if isUpdating {
                                ProgressView()
                            } else {
                                Text("Approve")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isUpdating)

                        Button(role: .destructive) {
                            onReject()
                        } label: {
                            if isUpdating {
                                ProgressView()
                            } else {
                                Text("Reject")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isUpdating)
                    }
                }
            }
            .navigationTitle("Application Detail")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
        }
    }

    private func formattedDate(_ value: Date?) -> String {
        guard let value else { return "N/A" }
        return value.formatted(date: .abbreviated, time: .shortened)
    }
}
