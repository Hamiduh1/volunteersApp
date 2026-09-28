import SwiftUI

private enum VolunteerJobsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case open = "Open"
    case applied = "Applied"

    var id: String { rawValue }
}

struct JobsListView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = JobsListViewModel()
    @State private var searchText = ""
    @State private var selectedFilter: VolunteerJobsFilter = .all

    private var normalizedSearch: String {
        searchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private var totalJobsCount: Int {
        viewModel.jobs.count
    }

    private var openJobsCount: Int {
        viewModel.jobs.filter { !isClosed($0) }.count
    }

    private var appliedJobsCount: Int {
        viewModel.jobs.filter { job in
            viewModel.appliedJobIds.contains(normalizedJobId(job))
        }.count
    }

    private var filteredJobs: [JobRecord] {
        viewModel.jobs.filter { job in
            let jobId = normalizedJobId(job)

            switch selectedFilter {
            case .all:
                break
            case .open:
                if isClosed(job) { return false }
            case .applied:
                if !viewModel.appliedJobIds.contains(jobId) { return false }
            }

            if normalizedSearch.isEmpty { return true }
            let searchableFields = [
                job.title,
                job.jobTitle,
                job.organizationName,
                job.employerName,
                job.locationName,
                job.locationString,
                job.category
            ]
            return searchableFields
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .contains(where: { $0.lowercased().contains(normalizedSearch) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                controlsCard

                if viewModel.isLoading {
                    loadingCard
                } else if filteredJobs.isEmpty {
                    emptyStateCard
                } else {
                    jobsSection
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
        .navigationTitle("Jobs")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh(for: user) }
        .refreshable { await viewModel.refresh(for: user) }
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
                            Color(red: 0.08, green: 0.20, blue: 0.36),
                            Color(red: 0.10, green: 0.38, blue: 0.56),
                            Color(red: 0.09, green: 0.52, blue: 0.71)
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
                Text("Volunteer Jobs Loop")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Find opportunities and apply faster.")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        heroMetricPill(title: "All", value: "\(totalJobsCount)", icon: "briefcase.fill")
                        heroMetricPill(title: "Open", value: "\(openJobsCount)", icon: "checkmark.seal.fill")
                        heroMetricPill(title: "Applied", value: "\(appliedJobsCount)", icon: "paperplane.fill")
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(18)

            Label("Organizer Style", systemImage: "paintpalette.fill")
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
    private var controlsCard: some View {
        JobsSurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search jobs by title, role, organization, location", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                Picker("Filter", selection: $selectedFilter) {
                    ForEach(VolunteerJobsFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    @ViewBuilder
    private var loadingCard: some View {
        JobsSurfaceCard {
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading jobs...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var emptyStateCard: some View {
        JobsSurfaceCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("No jobs found")
                    .font(.headline)
                Text("Try another search term or switch filter.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var jobsSection: some View {
        LazyVStack(spacing: 12) {
            ForEach(filteredJobs) { job in
                jobCard(job)
            }
        }
    }

    @ViewBuilder
    private func jobCard(_ job: JobRecord) -> some View {
        let jobId = normalizedJobId(job)
        let applied = viewModel.appliedJobIds.contains(jobId)
        let closed = isClosed(job)
        let applyInFlight = viewModel.applyInFlightJobIds.contains(jobId)
        let canApply = !jobId.isEmpty && !closed && !applied && !applyInFlight

        JobsSurfaceCard(tint: .blue) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.title ?? "Untitled Job")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let role = job.jobTitle, !role.isEmpty {
                            Text(role)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text(job.organizationName ?? job.employerName ?? "Unknown organization")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    statusBadge(title: applied ? "APPLIED" : (closed ? "CLOSED" : "OPEN"), tint: applied ? .indigo : (closed ? .red : .green))
                }

                HStack(spacing: 8) {
                    infoChip(icon: "mappin.circle.fill", text: job.locationName ?? job.locationString ?? "Location pending")
                    if let date = job.date, !date.isEmpty {
                        infoChip(icon: "calendar", text: date)
                    }
                }

                if let needed = job.volunteersNeeded ?? job.totalSlots {
                    HStack(spacing: 8) {
                        Image(systemName: "person.2.fill")
                            .foregroundStyle(.blue)
                        Text("Volunteers needed: \(needed)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }

                HStack(spacing: 10) {
                    NavigationLink {
                        JobDetailView(jobId: jobId, user: user)
                    } label: {
                        Label("View Details", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.black.opacity(0.08), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await viewModel.apply(jobId: jobId, user: user) }
                    } label: {
                        Group {
                            if applyInFlight {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(.white)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text(applied ? "Applied" : (closed ? "Closed" : "Apply"))
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.vertical, 10)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(canApply ? Color.blue : Color.gray.opacity(0.5))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canApply)
                }
            }
        }
    }

    @ViewBuilder
    private func heroMetricPill(title: String, value: String, icon: String) -> some View {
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

    @ViewBuilder
    private func statusBadge(title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tint.opacity(0.16))
            .foregroundStyle(tint)
            .clipShape(Capsule())
    }

    @ViewBuilder
    private func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(text)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func normalizedJobId(_ job: JobRecord) -> String {
        (job.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isClosed(_ job: JobRecord) -> Bool {
        let status = (job.status ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return status == "closed" || status == "completed"
    }
}

private struct JobsSurfaceCard<Content: View>: View {
    private let tint: Color
    @ViewBuilder private var content: Content

    init(tint: Color = .black.opacity(0.12), @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(tint.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}
