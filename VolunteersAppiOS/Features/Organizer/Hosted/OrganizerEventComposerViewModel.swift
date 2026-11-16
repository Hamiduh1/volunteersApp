import Foundation
import Combine
import FirebaseCore

@MainActor
final class OrganizerEventComposerViewModel: ObservableObject {
    @Published var title = ""
    @Published var description = ""
    @Published var category = "Community"
    @Published var locationName = ""
    @Published var locationAddress = ""
    @Published var requirements = ""
    @Published var contactInfo = ""
    @Published var eventDate = Date().addingTimeInterval(3600)
    @Published var volunteerLimitText = "20"
    @Published var paymentText = "0"

    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let repository = OrganizerRepository()
    private let paymentsRepository = PaymentsRepository()
    private let existingEventId: String?

    var isEditMode: Bool { existingEventId != nil }

    init(existingEvent: EventRecord? = nil) {
        self.existingEventId = existingEvent?.id
        self.title = existingEvent?.title ?? ""
        self.description = existingEvent?.description ?? ""
        self.category = existingEvent?.category ?? "Community"
        self.locationName = existingEvent?.locationName ?? ""
        self.locationAddress = existingEvent?.locationAddress ?? ""
        self.requirements = existingEvent?.requirements ?? ""
        self.contactInfo = existingEvent?.contactInfo ?? ""
        self.eventDate = existingEvent?.eventDateTime?.dateValue() ?? Date().addingTimeInterval(3600)
        if let limit = existingEvent?.volunteerLimit, limit > 0 {
            self.volunteerLimitText = String(limit)
        }
        let fee = existingEvent?.payment ?? existingEvent?.eventFee ?? 0
        self.paymentText = String(format: "%.2f", fee)
    }

    func create(uid: String) async -> Bool {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLocation = locationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanDescription.isEmpty, !cleanLocation.isEmpty else {
            errorMessage = "Title, description, and location are required."
            return false
        }

        guard let volunteerLimit = Int(volunteerLimitText), volunteerLimit > 0 else {
            errorMessage = "Volunteer limit must be a positive number."
            return false
        }
        guard let payment = Double(paymentText), payment >= 0 else {
            errorMessage = "Payment must be a valid number."
            return false
        }
        if payment > 0, let setupMessage = await commercePayoutSetupMessage(
            uid: uid,
            action: isEditMode ? "save this paid event" : "create this paid event"
        ) {
            errorMessage = setupMessage
            return false
        }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            if let existingEventId, !existingEventId.isEmpty {
                try await repository.updateHostedEvent(
                    eventId: existingEventId,
                    uid: uid,
                    title: cleanTitle,
                    description: cleanDescription,
                    category: category,
                    locationName: cleanLocation,
                    locationAddress: locationAddress,
                    eventDate: eventDate,
                    volunteerLimit: volunteerLimit,
                    payment: payment,
                    requirements: requirements,
                    contactInfo: contactInfo
                )
                statusMessage = "Event updated."
            } else {
                _ = try await repository.createHostedEvent(
                    uid: uid,
                    title: cleanTitle,
                    description: cleanDescription,
                    category: category,
                    locationName: cleanLocation,
                    locationAddress: locationAddress,
                    eventDate: eventDate,
                    volunteerLimit: volunteerLimit,
                    payment: payment,
                    requirements: requirements,
                    contactInfo: contactInfo
                )
                statusMessage = "Event created."
            }
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    private func commercePayoutSetupMessage(uid: String, action: String) async -> String? {
        do {
            let setupStatus = try await paymentsRepository.fetchCommerceSettlementSetupStatus(uid: uid)
            // Paid-event earnings require Stripe Connect, same as Marketplace.
            if setupStatus.hasStripeCommerceSettlementLane {
                return nil
            }

            if setupStatus.stripeSupportedForProfile {
                return "Finish Stripe seller setup in Wallet > Payment Methods (Seller earnings) before you \(action). Mobile money receive routes do not pay event ticket earnings."
            }

            return "Paid-event payouts need Stripe in a supported country. Open Wallet > Payment Methods and finish Seller earnings before you \(action)."
        } catch {
            return "We couldn't verify Stripe seller setup right now. Open Wallet > Payment Methods and finish Seller earnings before you \(action)."
        }
    }
}
