import SwiftUI
import Combine

@MainActor
final class EmployerDashboardViewModel: ObservableObject {
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var displayName = "Employer"
    @Published private(set) var jobCount = 0
    @Published private(set) var openJobCount = 0
    @Published private(set) var closedJobCount = 0
    @Published private(set) var applicationCount = 0
    @Published private(set) var pendingApplicationCount = 0
    @Published private(set) var approvedApplicationCount = 0

    private let repository = EmployerRepository()

    func refresh(user: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let fallbackName = user.email?.split(separator: "@").first.map(String.init) ?? "Employer"
        displayName = fallbackName

        do {
            async let jobsTask = repository.fetchPostedJobs(uid: user.uid)
            async let appsTask = repository.fetchManagedApplications(uid: user.uid)
            let jobs = try await jobsTask
            let applications = try await appsTask

            jobCount = jobs.count
            openJobCount = jobs.filter { normalizedJobStatus($0.status) == "open" }.count
            closedJobCount = jobs.filter { normalizedJobStatus($0.status) == "closed" }.count

            applicationCount = applications.count
            pendingApplicationCount = applications.filter { $0.status.isPendingLike }.count
            approvedApplicationCount = applications.filter { $0.status.isApprovedLike }.count
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func normalizedJobStatus(_ status: String?) -> String {
        let clean = (status ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return clean.isEmpty ? "open" : clean
    }
}

struct EmployerDashboardView: View {
    let user: AppSessionUser
    let onOpenTab: (EmployerHomeTab) -> Void

    @StateObject private var viewModel = EmployerDashboardViewModel()
    @State private var showComposer = false
    @State private var showLive = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroCard
                metricsGrid
                workspaceCard
                quickActionsCard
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
        .navigationTitle("Employer Hub")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .sheet(isPresented: $showComposer) {
            EmployerJobComposerView(user: user) {
                Task { await viewModel.refresh(user: user) }
            }
        }
        .sheet(isPresented: $showLive) {
            NavigationStack {
                LiveSessionsView(user: user)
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showComposer = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.teal],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
            }
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.09, green: 0.22, blue: 0.36),
                            Color(red: 0.08, green: 0.41, blue: 0.53),
                            Color(red: 0.11, green: 0.53, blue: 0.58)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 14) {
                Text("Employer Command Center")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(viewModel.displayName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("Publish opportunities, review applicants, and keep your hiring loop moving clearly.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        heroStatPill(
                            title: "Jobs",
                            value: "\(viewModel.jobCount)",
                            icon: "briefcase.fill"
                        )
                        heroStatPill(
                            title: "Open",
                            value: "\(viewModel.openJobCount)",
                            icon: "checkmark.seal.fill"
                        )
                        heroStatPill(
                            title: "Pending",
                            value: "\(viewModel.pendingApplicationCount)",
                            icon: "clock.fill"
                        )
                        heroStatPill(
                            title: "Approved",
                            value: "\(viewModel.approvedApplicationCount)",
                            icon: "hand.thumbsup.fill"
                        )
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(18)

            Label(viewModel.isLoading ? "Refreshing" : "Active", systemImage: "dot.radiowaves.left.and.right")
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
    private var metricsGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 110), spacing: 10)]
        LazyVGrid(columns: columns, spacing: 10) {
            metricCard(
                title: "Jobs Posted",
                value: "\(viewModel.jobCount)",
                icon: "briefcase.fill",
                tint: .blue
            )
            metricCard(
                title: "Open Jobs",
                value: "\(viewModel.openJobCount)",
                icon: "checkmark.circle.fill",
                tint: .green
            )
            metricCard(
                        title: "Applicants",
                        value: "\(viewModel.applicationCount)",
                        icon: "person.3.fill",
                        tint: .orange
            )
            metricCard(
                title: "Pending",
                value: "\(viewModel.pendingApplicationCount)",
                icon: "hourglass",
                tint: .purple
            )
        }
    }

    @ViewBuilder
    private var workspaceCard: some View {
        EmployerDashCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Workspace")
                    .font(.headline.weight(.semibold))
                Text("Jump directly into your most-used employer tabs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    workspaceButton(
                        title: "Jobs",
                        icon: "briefcase.fill",
                        tint: .blue
                    ) {
                        onOpenTab(.jobs)
                    }
                    workspaceButton(
                        title: "Requests",
                        icon: "person.3.fill",
                        tint: .green
                    ) {
                        onOpenTab(.applications)
                    }
                    workspaceButton(
                        title: "Profile",
                        icon: "building.2.fill",
                        tint: .indigo
                    ) {
                        onOpenTab(.profile)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var quickActionsCard: some View {
        EmployerDashCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Quick Actions")
                    .font(.headline.weight(.semibold))
                Text("Everything needed to run your employer operations.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    showComposer = true
                } label: {
                    actionRow(
                        title: "Post New Opportunity",
                        subtitle: "Create a new volunteer opportunity",
                        icon: "plus.circle.fill",
                        tint: .blue
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.jobs)
                } label: {
                    actionRow(
                        title: "Manage Posted Jobs",
                        subtitle: "Edit, close, and reopen listings",
                        icon: "briefcase.fill",
                        tint: .indigo
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.applications)
                } label: {
                    actionRow(
                        title: "Review Applications",
                        subtitle: "Approve, decline, and track applicants",
                        icon: "person.crop.rectangle.stack",
                        tint: .green
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showLive = true
                } label: {
                    actionRow(
                        title: "Go Live Now",
                        subtitle: "Engage your community in real time",
                        icon: "video.fill",
                        tint: .pink
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onOpenTab(.profile)
                } label: {
                    actionRow(
                        title: "Organization Profile",
                        subtitle: "Update employer details and branding",
                        icon: "building.2.fill",
                        tint: .purple
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
        EmployerDashCard {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.18))
                    )
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.headline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func actionRow(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(tint.opacity(0.16))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func workspaceButton(
        title: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.16))
                    )
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func heroStatPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }
}

private struct EmployerDashCard<Content: View>: View {
    private let background: Color
    @ViewBuilder private var content: Content

    init(background: Color = Color(.systemBackground), @ViewBuilder content: () -> Content) {
        self.background = background
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}
