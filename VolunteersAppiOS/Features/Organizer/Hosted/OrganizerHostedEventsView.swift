import SwiftUI
import FirebaseCore

struct OrganizerHostedEventsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = OrganizerHostedEventsViewModel()
    @State private var showingComposer = false
    @State private var editingEvent: EventRecord?
    @State private var liveLaunchEvent: EventRecord?
    @State private var deletingEvent: EventRecord?

    private func canStreamLive(for event: EventRecord) -> Bool {
        let status = (event.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !(event.id ?? "").isEmpty
            && event.isDeleted != true
            && !["cancelled", "canceled", "deleted"].contains(status)
    }

    var body: some View {
        Group {
            if viewModel.isLoading {
                ProgressView("Loading hosted events...")
            } else if viewModel.events.isEmpty {
                Text("No hosted events yet.")
                    .foregroundStyle(.secondary)
            } else {
                List(viewModel.events) { event in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(event.title ?? "Untitled Event")
                            .font(.headline)
                        Text(event.locationName ?? event.locationAddress ?? "Location unavailable")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        if let date = event.eventDateTime?.dateValue() {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Text("Registered: \(event.participantsCount ?? 0) of \(event.volunteerLimit ?? 0)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if event.isActive == false {
                                Text("Closed")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            } else if event.closeEntries == true {
                                Text("Entries closed")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                            } else if let limit = event.volunteerLimit, limit > 0, (event.participantsCount ?? 0) >= limit {
                                Text("Full")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                            }
                        }

                        HStack(spacing: 8) {
                            NavigationLink {
                                OrganizerApplicationsReviewView(user: user, preselectedEventId: event.id)
                            } label: {
                                Text("Applicants")
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Edit") {
                                editingEvent = event
                            }
                            .buttonStyle(.bordered)

                            Spacer(minLength: 0)

                            if canStreamLive(for: event) {
                                Button {
                                    liveLaunchEvent = event
                                } label: {
                                    Label("Go Live", systemImage: "video.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                                .accessibilityHint("Stream live to this event's accepted guests")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if let eventId = event.id, !eventId.isEmpty {
                            Button(role: .destructive) {
                                deletingEvent = event
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            if event.isActive != false {
                                let closed = event.closeEntries == true
                                Button {
                                    Task { await viewModel.setEntriesClosed(!closed, eventId: eventId, uid: user.uid) }
                                } label: {
                                    Label(closed ? "Reopen" : "Close entries", systemImage: closed ? "lock.open" : "lock")
                                }
                                .tint(.orange)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Hosted Events")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingComposer = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
        .sheet(isPresented: $showingComposer) {
            OrganizerEventComposerView(user: user) {
                Task { await viewModel.refresh(uid: user.uid) }
            }
        }
        .sheet(item: $editingEvent) { event in
            OrganizerEventComposerView(user: user, existingEvent: event) {
                Task { await viewModel.refresh(uid: user.uid) }
            }
        }
        .sheet(item: $liveLaunchEvent) { event in
            NavigationStack {
                LiveSessionsView(user: user, launchEvent: event)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { liveLaunchEvent = nil }
                        }
                    }
            }
        }
        .confirmationDialog(
            "Remove this event?",
            isPresented: Binding(
                get: { deletingEvent != nil },
                set: { if !$0 { deletingEvent = nil } }
            ),
            titleVisibility: .visible,
            presenting: deletingEvent
        ) { event in
            Button("Remove event", role: .destructive) {
                if let eventId = event.id {
                    Task { await viewModel.deleteEvent(eventId: eventId, uid: user.uid) }
                }
            }
        } message: { _ in
            Text("Events nobody has registered for are deleted. Events with registrations or a stream are closed and hidden from discovery, so volunteers keep their records.")
        }
        .alert("Done", isPresented: Binding(
            get: { viewModel.statusMessage != nil },
            set: { if !$0 { viewModel.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.statusMessage ?? "")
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
}
