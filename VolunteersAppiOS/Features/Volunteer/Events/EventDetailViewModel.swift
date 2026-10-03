import Foundation
import Combine

@MainActor
final class EventDetailViewModel: ObservableObject {
    @Published private(set) var event: EventRecord?
    @Published private(set) var application: EventApplicationRecord?
    @Published var isApplying = false
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let repository = EventsRepository()

    var isApplied: Bool {
        application != nil
    }

    enum ApplicationActionState: Equatable {
        case canApply
        case applicationPending
        case approved
        case rejected
        case eventFull
        case eventClosed
        case checking
    }

    var actionState: ApplicationActionState {
        if isApplying {
            return .checking
        }

        if let applicationStatus = application?.status {
            if applicationStatus.isApprovedLike {
                return .approved
            }
            if applicationStatus.isRejectedLike {
                return .rejected
            }
            return .applicationPending
        }

        if let event, !EventsRepository.isAcceptingApplications(event) {
            return .eventClosed
        }
        if let event,
           let limit = event.volunteerLimit,
           let participants = event.participantsCount,
           limit > 0,
           participants >= limit {
            return .eventFull
        }
        return .canApply
    }

    func load(eventId: String, user: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            event = try await repository.fetchEvent(eventId: eventId)
            application = try await repository.fetchEventApplication(eventId: eventId, uid: user.uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func apply(
        eventId: String,
        user: AppSessionUser,
        fundingPreference: EventTicketFundingPreference = .stripeCard
    ) async {
        guard fundingPreference == .stripeCard else {
            errorMessage = "Mobile money checkout is not available for organizer payments. Use a card so the organizer is paid through Stripe Connect."
            return
        }
        guard !eventId.isEmpty else { return }
        guard actionState == .canApply else { return }
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await repository.applyToEvent(
                eventId: eventId,
                user: user,
                fundingPreference: fundingPreference
            )
            application = try await repository.fetchEventApplication(eventId: eventId, uid: user.uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
