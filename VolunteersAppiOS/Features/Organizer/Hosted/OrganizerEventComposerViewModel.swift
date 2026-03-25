import Foundation
import FirebaseCore
import Combine

@MainActor
final class OrganizerEventComposerViewModel: ObservableObject {
    private let bannerLimit = 6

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
    @Published var existingBannerUrls: [String] = []
    @Published var pendingBannerImageData: [Data] = []

    @Published var isSubmitting = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?

    private let repository = OrganizerRepository()
    private let existingEventId: String?

    var isEditMode: Bool { existingEventId != nil }
    var totalBannerCount: Int { existingBannerUrls.count + pendingBannerImageData.count }
    var remainingBannerSlots: Int { max(0, bannerLimit - totalBannerCount) }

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
        self.existingBannerUrls = Array((existingEvent?.imageUrls ?? []).prefix(bannerLimit))
    }

    func appendPendingBanners(_ images: [Data]) {
        guard !images.isEmpty else { return }
        let allowed = remainingBannerSlots
        guard allowed > 0 else {
            errorMessage = "You can upload up to \(bannerLimit) event banners."
            return
        }
        pendingBannerImageData.append(contentsOf: images.prefix(allowed))
        if images.count > allowed {
            errorMessage = "Only \(allowed) additional banner(s) were added. Maximum is \(bannerLimit)."
        }
    }

    func removeExistingBanner(at index: Int) {
        guard existingBannerUrls.indices.contains(index) else { return }
        existingBannerUrls.remove(at: index)
    }

    func removePendingBanner(at index: Int) {
        guard pendingBannerImageData.indices.contains(index) else { return }
        pendingBannerImageData.remove(at: index)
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
                try await persistBannerState(uid: uid, eventId: existingEventId, forceWriteIfEmpty: true)
                statusMessage = "Event updated."
            } else {
                let eventId = try await repository.createHostedEvent(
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
                try await persistBannerState(uid: uid, eventId: eventId, forceWriteIfEmpty: false)
                statusMessage = "Event created."
            }
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    private func persistBannerState(uid: String, eventId: String, forceWriteIfEmpty: Bool) async throws {
        let retainedUrls = Array(existingBannerUrls.prefix(bannerLimit))
        let uploadSlots = max(0, bannerLimit - retainedUrls.count)
        let toUpload = Array(pendingBannerImageData.prefix(uploadSlots))

        var finalUrls = retainedUrls
        if !toUpload.isEmpty {
            let uploaded = try await repository.uploadHostedEventBanners(uid: uid, eventId: eventId, imageData: toUpload)
            finalUrls.append(contentsOf: uploaded)
        }
        finalUrls = Array(finalUrls.prefix(bannerLimit))

        if !finalUrls.isEmpty || forceWriteIfEmpty {
            try await repository.saveHostedEventBannerUrls(uid: uid, eventId: eventId, urls: finalUrls)
        }

        existingBannerUrls = finalUrls
        pendingBannerImageData.removeAll()
    }
}
