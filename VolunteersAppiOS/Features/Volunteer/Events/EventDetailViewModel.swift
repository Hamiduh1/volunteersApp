import Foundation
import Combine
import FirebaseCore

@MainActor
final class EventDetailViewModel: ObservableObject {
    @Published private(set) var event: EventRecord?
    @Published private(set) var application: EventApplicationRecord?
    @Published private(set) var liveSession: EventLiveSessionSummary?
    @Published var checkoutURL: URL?
    @Published var isApplying = false
    @Published var isWithdrawing = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let repository = EventsRepository()

    var isApplied: Bool {
        guard let status = application?.status else { return false }
        return status != .withdrawn
    }

    enum ApplicationActionState: Equatable {
        case canApply
        case paymentPending
        case applicationPending
        case approved
        case rejected
        case eventFull
        case eventClosed
        case checking
    }

    var actionState: ApplicationActionState {
        if isApplying || isWithdrawing {
            return .checking
        }

        if let applicationStatus = application?.status, applicationStatus != .withdrawn {
            if applicationStatus == .pendingPayment {
                return .paymentPending
            }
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

    /// Mirrors withdrawEventApplication: free registrations and unfinished checkouts, before the event starts.
    var canWithdraw: Bool {
        guard let application,
              let status = application.status,
              status != .withdrawn,
              !status.isRejectedLike else { return false }
        if let start = event?.eventDateTime?.dateValue(), start <= Date() { return false }
        if status == .pendingPayment { return true }
        let paymentStatus = (application.paymentStatus ?? "").uppercased()
        if ["NOT_REQUIRED", "STAFF_EXEMPT"].contains(paymentStatus) { return true }
        if !paymentStatus.isEmpty { return false }
        let amounts = [application.ticketPrice, application.transactionAmount, application.organizerNetAmount]
        return amounts.allSatisfy { ($0 ?? 0) == 0 }
    }

    var hasPaidTicket: Bool {
        (application?.paymentStatus ?? "").uppercased() == "PAID"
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
        await refreshLiveSession(eventId: eventId)
    }

    func refreshLiveSession(eventId: String) async {
        guard application?.status?.isApprovedLike == true else {
            liveSession = nil
            return
        }
        let sessions = (try? await repository.fetchMyEventLiveSessions()) ?? []
        liveSession = sessions.first { $0.eventId == eventId }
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
        guard actionState == .canApply || actionState == .paymentPending else { return }
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            let checkout = try await repository.applyToEvent(
                eventId: eventId,
                user: user,
                fundingPreference: fundingPreference
            )
            application = try await repository.fetchEventApplication(eventId: eventId, uid: user.uid)
            if let checkout {
                checkoutURL = checkout
            } else if application?.status == .pending {
                statusMessage = "You're registered. The organizer will confirm your spot."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func checkoutClosed(eventId: String, user: AppSessionUser) async {
        checkoutURL = nil
        await load(eventId: eventId, user: user)
        if application?.status?.isApprovedLike == true {
            statusMessage = "Payment received. Your ticket is confirmed."
        }
    }

    func withdraw(eventId: String, user: AppSessionUser) async {
        guard canWithdraw, !isWithdrawing else { return }
        isWithdrawing = true
        defer { isWithdrawing = false }
        do {
            try await repository.withdrawFromEvent(eventId: eventId)
            event = try await repository.fetchEvent(eventId: eventId)
            application = try await repository.fetchEventApplication(eventId: eventId, uid: user.uid)
            liveSession = nil
            statusMessage = "Your registration was cancelled."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
