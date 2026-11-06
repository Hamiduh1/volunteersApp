import Foundation
import Combine

@MainActor
final class OrganizerHostedEventsViewModel: ObservableObject {
    @Published private(set) var events: [EventRecord] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let repository = OrganizerRepository()

    func refresh(uid: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            events = try await repository.fetchHostedEvents(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func deleteEvent(eventId: String, uid: String) async {
        errorMessage = nil
        do {
            statusMessage = try await repository.deleteHostedEvent(eventId: eventId)
            await refresh(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func setEntriesClosed(_ closed: Bool, eventId: String, uid: String) async {
        errorMessage = nil
        do {
            try await repository.setEntriesClosed(eventId: eventId, closed: closed)
            statusMessage = closed ? "Entries closed. Registered volunteers keep their spots." : "Entries reopened."
            await refresh(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

