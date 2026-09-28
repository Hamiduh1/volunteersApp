import SwiftUI
import UniformTypeIdentifiers

struct JobDetailView: View {
    let jobId: String
    let user: AppSessionUser
    @StateObject private var viewModel = JobDetailViewModel()
    @State private var showResumeImporter = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if viewModel.isLoading {
                    ProgressView("Loading job...")
                } else if let job = viewModel.job {
                    jobHeaderCard(job)

                    if !viewModel.isApplied,
                       let availabilityMessage = JobsRepository.applicationAvailabilityMessage(for: job) {
                        Label(availabilityMessage, systemImage: "lock.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    infoCard(
                        title: "Employer",
                        rows: [
                            ("Organization", job.organizationName ?? job.employerName ?? "Unknown"),
                            ("Category", (job.category?.isEmpty == false ? job.category! : "General")),
                            ("Type", (job.jobType?.isEmpty == false ? job.jobType! : "Volunteer"))
                        ]
                    )

                    infoCard(
                        title: "Schedule",
                        rows: [
                            ("Date", (job.date?.isEmpty == false ? job.date! : "TBD")),
                            ("Time", (job.time?.isEmpty == false ? job.time! : "TBD")),
                            ("Location", job.locationName ?? job.locationString ?? "Unavailable")
                        ]
                    )

                    infoCard(
                        title: "Requirements",
                        rows: [
                            ("Volunteers Needed", "\(job.volunteersNeeded ?? job.totalSlots ?? 0)"),
                            ("Compensation", job.salaryOrCompensation?.isEmpty == false ? job.salaryOrCompensation! : "Volunteer")
                        ]
                    )

                    if let skills = job.requiredSkills, !skills.isEmpty {
                        Text("Required Skills")
                            .font(.headline)
                        Text(skills.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let preferred = job.preferredSkills, !preferred.isEmpty {
                        Text("Preferred Skills")
                            .font(.headline)
                        Text(preferred.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let responsibilities = job.responsibilities, !responsibilities.isEmpty {
                        Text("Responsibilities")
                            .font(.headline)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(responsibilities, id: \.self) { item in
                                Text("* \(item)")
                                    .font(.subheadline)
                            }
                        }
                    }

                    Text("Description")
                        .font(.headline)
                    Text(job.description?.isEmpty == false ? job.description! : "No description provided.")
                        .font(.body)

                    if viewModel.actionState != .canApply {
                        Text("Application status: \((viewModel.application?.status ?? .unknown).displayTitle)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    resumeSection
                } else {
                    Text("Job not found.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(red: 0.88, green: 0.95, blue: 1.00).opacity(0.36)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Job Details")
        .refreshable { await viewModel.load(jobId: jobId, user: user) }
        .safeAreaInset(edge: .bottom) {
            if !viewModel.isLoading, viewModel.job != nil {
                applyActionBar
            }
        }
        .task { await viewModel.load(jobId: jobId, user: user) }
        .fileImporter(
            isPresented: $showResumeImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await viewModel.uploadResume(jobId: jobId, user: user, fileURL: url) }
            case .failure(let error):
                Task { @MainActor in
                    viewModel.errorMessage = error.localizedDescription
                }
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
    }

    @ViewBuilder
    private var resumeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Resume")
                .font(.headline)

            if viewModel.actionState == .canApply {
                Text("After you apply, you can upload a PDF resume here so the employer can review it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if viewModel.isApplied {
                if let urlString = viewModel.application?.resumeDownloadUrl,
                   let url = URL(string: urlString),
                   !urlString.isEmpty {
                    Link(destination: url) {
                        Label(
                            viewModel.application?.resumeFileName ?? "View resume (PDF)",
                            systemImage: "doc.richtext"
                        )
                    }
                    .font(.subheadline.weight(.semibold))
                } else {
                    Text("No resume uploaded yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Button {
                    showResumeImporter = true
                } label: {
                    if viewModel.isUploadingResume {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text(viewModel.application?.resumeDownloadUrl == nil ? "Upload resume (PDF)" : "Replace resume (PDF)")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isUploadingResume)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var applyActionBar: some View {
        let state = viewModel.actionState
        let config: (title: String, tint: Color, enabled: Bool) = {
            switch state {
            case .canApply:
                return ("Apply Now", .blue, true)
            case .appliedPending:
                return ("Application Sent", .gray, false)
            case .approved:
                return ("Application Approved", .green, false)
            case .rejected:
                return ("Not Selected", .red, false)
            case .jobClosed:
                return ("Job Closed", .gray, false)
            case .checking:
                return ("Checking Status...", .gray, false)
            }
        }()

        return VStack(spacing: 6) {
            Button {
                Task { await viewModel.apply(jobId: jobId, user: user) }
            } label: {
                if viewModel.isApplying {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                } else {
                    Text(config.title)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(config.tint)
            .disabled(!config.enabled || viewModel.isApplying)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func jobHeaderCard(_ job: JobRecord) -> some View {
        let isAvailable = JobsRepository.isAcceptingApplications(job)
        let statusTitle: String = {
            if viewModel.isApplied {
                return (viewModel.application?.status ?? .unknown).displayTitle
            }
            return isAvailable ? "Open now" : "Closed"
        }()
        let organization = (job.organizationName ?? job.employerName ?? "Organization")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let location = (job.locationName ?? job.locationString ?? "Location pending")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.04, green: 0.19, blue: 0.39),
                            Color(red: 0.06, green: 0.40, blue: 0.64),
                            Color(red: 0.10, green: 0.61, blue: 0.70)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(alignment: .leading, spacing: 12) {
                Label("Volunteer opportunity", systemImage: "briefcase.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.88))

                Text((job.title ?? "Job").trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let role = job.jobTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
                    Text(role)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.90))
                }

                HStack(spacing: 8) {
                    Label(organization.isEmpty ? "Organization" : organization, systemImage: "building.2.fill")
                    Label(location.isEmpty ? "Location pending" : location, systemImage: "mappin.circle.fill")
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(statusTitle)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.18), in: Capsule())
                .padding(14)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.20), lineWidth: 1)
        )
        .shadow(color: Color.blue.opacity(0.18), radius: 14, x: 0, y: 8)
    }

    private func infoCard(title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            ForEach(rows.indices, id: \.self) { idx in
                HStack(alignment: .top) {
                    Text(rows[idx].0)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 130, alignment: .leading)
                    Text(rows[idx].1)
                        .font(.subheadline)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
