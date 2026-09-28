import SwiftUI

struct EventsListView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = EventsListViewModel()
    @State private var searchText = ""
    @State private var selectedFilter: VolunteerEventsFilter = .all

    private var normalizedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var totalEventsCount: Int { viewModel.events.count }
    private var openEventsCount: Int {
        viewModel.events.filter { !isEventFull($0) }.count
    }
    private var appliedEventsCount: Int { viewModel.appliedEventIds.count }

    private var filteredEvents: [EventRecord] {
        viewModel.events.filter { event in
            let eventId = (event.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch selectedFilter {
            case .all:
                break
            case .applied:
                if !viewModel.appliedEventIds.contains(eventId) { return false }
            }

            if normalizedSearch.isEmpty { return true }
            let searchable = [
                event.title,
                event.locationName,
                event.locationAddress,
                event.organizerName
            ]
            return searchable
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
                } else if filteredEvents.isEmpty {
                    emptyStateCard
                } else {
                    eventsSection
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
        .navigationTitle("Events")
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
                            Color(red: 0.06, green: 0.18, blue: 0.34),
                            Color(red: 0.12, green: 0.35, blue: 0.62),
                            Color(red: 0.16, green: 0.52, blue: 0.78)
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
                Text("Volunteer Events Loop")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Find nearby events and apply in seconds.")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        heroMetricPill(title: "All", value: "\(totalEventsCount)", icon: "calendar")
                        heroMetricPill(title: "Open", value: "\(openEventsCount)", icon: "checkmark.seal.fill")
                        heroMetricPill(title: "Applied", value: "\(appliedEventsCount)", icon: "paperplane.fill")
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(18)

            Label("Open now", systemImage: "sparkles")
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
        EventsSurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search events by title or location", text: $searchText)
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
                    ForEach(VolunteerEventsFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    @ViewBuilder
    private var loadingCard: some View {
        EventsSurfaceCard {
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading events...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var emptyStateCard: some View {
        EventsSurfaceCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("No events found")
                    .font(.headline)
                Text("Try another search term or switch filter.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var eventsSection: some View {
        LazyVStack(spacing: 12) {
            ForEach(filteredEvents) { event in
                eventCard(event)
            }
        }
    }

    @ViewBuilder
    private func eventCard(_ event: EventRecord) -> some View {
        let eventId = (event.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let applied = viewModel.appliedEventIds.contains(eventId)
        let inFlight = viewModel.applyInFlightEventIds.contains(eventId)
        let isOpenForApplications = EventsRepository.isAcceptingApplications(event)
        let isFull = isEventFull(event)
        let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = (event.locationName ?? event.locationAddress ?? "Location unavailable")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        EventsSurfaceCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text((title?.isEmpty == false ? title : "Untitled Event") ?? "Untitled Event")
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                        Text(location.isEmpty ? "Location unavailable" : location)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    NavigationLink {
                        EventDetailView(eventId: eventId, user: user)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color(.secondarySystemGroupedBackground)))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    if applied {
                        Label("Applied", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.green.opacity(0.12)))
                    } else if !isOpenForApplications {
                        Label("Closed", systemImage: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    } else if isFull {
                        Label("Full", systemImage: "person.3.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.orange.opacity(0.12)))
                    } else if eventRequiresPayment(event) {
                        NavigationLink {
                            EventDetailView(eventId: eventId, user: user)
                        } label: {
                            Label("Choose payment", systemImage: "creditcard.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .disabled(eventId.isEmpty)
                    } else {
                        Button {
                            Task { await viewModel.apply(eventId: eventId, user: user) }
                        } label: {
                            if inFlight {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Applying")
                                }
                                .frame(maxWidth: .infinity)
                            } else {
                                Label(eventApplyLabel(for: event), systemImage: "paperplane.fill")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .disabled(eventId.isEmpty || inFlight)
                    }

                    NavigationLink {
                        EventDetailView(eventId: eventId, user: user)
                    } label: {
                        Label("Details", systemImage: "info.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private func heroMetricPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.subheadline.weight(.bold))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.white.opacity(0.14)))
    }

    private func eventApplyLabel(for event: EventRecord) -> String {
        let payment = event.payment ?? event.eventFee ?? 0
        if user.role.isStaff && payment > 0 {
            return "Apply free"
        }
        return payment > 0 ? "Pay & apply" : "Apply"
    }

    private func eventRequiresPayment(_ event: EventRecord) -> Bool {
        let payment = event.payment ?? event.eventFee ?? 0
        return payment > 0 && !user.role.isStaff
    }

    private func isEventFull(_ event: EventRecord) -> Bool {
        guard let limit = event.volunteerLimit,
              let participants = event.participantsCount,
              limit > 0 else {
            return false
        }
        return participants >= limit
    }
}

private enum VolunteerEventsFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case applied = "Applied"
    var id: String { rawValue }
}

private struct EventsSurfaceCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.blue.opacity(0.10), lineWidth: 1)
                    )
            )
            .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
    }
}
