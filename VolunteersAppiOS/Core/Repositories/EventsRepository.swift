import Foundation
import FirebaseAuth
import FirebaseFirestore

enum EventTicketFundingPreference: String {
    case stripeCard = "STRIPE_CARD"
    case afriexMobileMoney = "AFRIEX_MOBILE_MONEY"

    var buttonTitle: String {
        switch self {
        case .stripeCard:
            return "Pay by saved card"
        case .afriexMobileMoney:
            return "Pay by mobile money"
        }
    }
}

struct EventLiveSessionSummary: Identifiable, Equatable {
    let id: String
    let eventId: String
    let hostId: String
    let hostName: String
    let title: String
    let startedAt: Date?
}

final class EventsRepository {
    private let db = Firestore.firestore()

    func fetchEvents(limit: Int = 50) async throws -> [EventRecord] {
        let snapshot = try await db.collection(FirestoreCollection.events.rawValue)
            .limit(to: max(limit * 3, 150))
            .getDocuments()

        let now = Date()
        let filtered = snapshot.documents.compactMap { doc -> EventRecord? in
            guard let event = try? doc.data(as: EventRecord.self) else { return nil }
            return Self.isAcceptingApplications(event, now: now) ? event : nil
        }

        return filtered.sorted {
            let l = $0.eventDateTime?.dateValue() ?? .distantFuture
            let r = $1.eventDateTime?.dateValue() ?? .distantFuture
            return l < r
        }
        .prefix(limit)
        .map { $0 }
    }

    func hasApplied(eventId: String, uid: String) async throws -> Bool {
        let normalizedEventId = normalizeDocumentId(eventId)
        guard !normalizedEventId.isEmpty else { return false }
        let snap = try await db.collection(FirestoreCollection.events.rawValue)
            .document(normalizedEventId)
            .collection(FirestoreSubcollection.applications.rawValue)
            .document(uid)
            .getDocument()
        return snap.exists
    }

    func fetchEvent(eventId: String) async throws -> EventRecord? {
        let normalizedEventId = normalizeDocumentId(eventId)
        guard !normalizedEventId.isEmpty else { return nil }
        let snapshot = try await db.collection(FirestoreCollection.events.rawValue)
            .document(normalizedEventId)
            .getDocument()
        return try? snapshot.data(as: EventRecord.self)
    }

    /// Returns the Stripe Checkout link for paid events; free registrations return nil.
    @discardableResult
    func applyToEvent(
        eventId: String,
        user: AppSessionUser,
        fundingPreference: EventTicketFundingPreference = .stripeCard,
        userName: String? = nil
    ) async throws -> URL? {
        let normalizedEventId = normalizeDocumentId(eventId)
        guard !normalizedEventId.isEmpty else { return nil }
        let result = try await FunctionsService.shared.callMap(
            function: .applyForEvent,
            data: [
                "eventId": normalizedEventId,
                "fundingPreference": fundingPreference.rawValue
            ],
            requiresAppCheck: true
        )

        let success = (result["success"] as? Bool) ?? false
        if success {
            let link = (result["checkoutUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return link.isEmpty ? nil : URL(string: link)
        }

        let explicitMessage = (result["message"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitMessage, !explicitMessage.isEmpty {
            throw EventApplyError(message: explicitMessage)
        }

        throw EventApplyError(message: "Event signup failed. Please try again.")
    }

    func withdrawFromEvent(eventId: String) async throws {
        let normalizedEventId = normalizeDocumentId(eventId)
        guard !normalizedEventId.isEmpty else { return }
        _ = try await FunctionsService.shared.callMap(
            function: .withdrawEventApplication,
            data: ["eventId": normalizedEventId],
            requiresAppCheck: true
        )
    }

    /// Event-only streams stay out of the public Live directory; the server lists the ones this volunteer may watch.
    func fetchMyEventLiveSessions() async throws -> [EventLiveSessionSummary] {
        let result = try await FunctionsService.shared.callMap(
            function: .getMyEventLiveSessions,
            requiresAppCheck: true
        )
        let rows = result["sessions"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            let sessionId = (row["sessionId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard DeepLinkManager.isValidDocumentId(sessionId) else { return nil }
            let startedMillis = (row["startedAtMillis"] as? NSNumber)?.doubleValue
            return EventLiveSessionSummary(
                id: sessionId,
                eventId: row["eventId"] as? String ?? "",
                hostId: row["hostId"] as? String ?? "",
                hostName: row["hostName"] as? String ?? "Organizer",
                title: row["title"] as? String ?? "Live now",
                startedAt: startedMillis.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }
    }

    func fetchEventApplication(eventId: String, uid: String) async throws -> EventApplicationRecord? {
        let normalizedEventId = normalizeDocumentId(eventId)
        guard !normalizedEventId.isEmpty else { return nil }
        let snap = try await db.collection(FirestoreCollection.events.rawValue)
            .document(normalizedEventId)
            .collection(FirestoreSubcollection.applications.rawValue)
            .document(uid)
            .getDocument()
        guard snap.exists else { return nil }
        if let decoded = try? snap.data(as: EventApplicationRecord.self) {
            return decoded
        }

        let data = snap.data() ?? [:]
        return EventApplicationRecord(
            id: snap.documentID,
            applicationId: data.firstNonEmptyString(keys: ["applicationId", "id"]) ?? snap.documentID,
            eventId: data.firstNonEmptyString(keys: ["eventId"]) ?? normalizedEventId,
            eventTitle: data.firstNonEmptyString(keys: ["eventTitle", "title"]),
            volunteerId: data.firstNonEmptyString(keys: ["volunteerId", "userId", "volunteerUid"]),
            volunteerUid: data.firstNonEmptyString(keys: ["volunteerUid", "userId", "volunteerId"]),
            userId: data.firstNonEmptyString(keys: ["userId", "volunteerUid", "volunteerId"]),
            volunteerName: data.firstNonEmptyString(keys: ["volunteerName", "name"]),
            volunteerEmail: data.firstNonEmptyString(keys: ["volunteerEmail", "email"]),
            organizerId: data.firstNonEmptyString(keys: ["organizerId"]),
            organizerUid: data.firstNonEmptyString(keys: ["organizerUid", "organizerId"]),
            status: ApplicationStatus(rawValue: (data.firstNonEmptyString(keys: ["status"]) ?? "UNKNOWN").uppercased()) ?? .unknown,
            transactionAmount: data.firstDouble(keys: ["transactionAmount", "organizerNetAmount", "amount"]),
            ticketPrice: data.firstDouble(keys: ["ticketPrice", "eventFee", "payment", "amount"]),
            ownerFeeRate: data.firstDouble(keys: ["ownerFeeRate"]),
            ownerFeeAmount: data.firstDouble(keys: ["ownerFeeAmount"]),
            organizerNetAmount: data.firstDouble(keys: ["organizerNetAmount", "transactionAmount"]),
            paymentStatus: data.firstNonEmptyString(keys: ["paymentStatus"]),
            currency: data.firstNonEmptyString(keys: ["currency"]),
            appliedAt: data.firstTimestamp(keys: ["appliedAt", "appliedDate", "createdAt", "timestamp"]),
            appliedDate: data.firstTimestamp(keys: ["appliedDate", "appliedAt", "createdAt", "timestamp"]),
            paymentProcessedAt: data.firstTimestamp(keys: ["paymentProcessedAt", "paidAt"]),
            lastUpdatedAt: data.firstTimestamp(keys: ["lastUpdatedAt", "updatedAt"])
        )
    }

    static func isAcceptingApplications(_ event: EventRecord, now: Date = .now) -> Bool {
        applicationAvailabilityMessage(for: event, now: now) == nil
    }

    static func applicationAvailabilityMessage(for event: EventRecord, now: Date = .now) -> String? {
        if event.isDeleted == true {
            return "This event is no longer available."
        }
        if event.isActive == false {
            return "This event is not accepting applications."
        }
        if event.closeEntries == true {
            return "Event entries are closed."
        }

        let status = (event.status ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let openStatuses: Set<String> = ["OPEN", "UPCOMING", "ACTIVE", "PUBLISHED"]
        if !status.isEmpty && !openStatuses.contains(status) {
            return "This event is closed for applications."
        }
        if let eventDate = event.eventDateTime?.dateValue(), eventDate < now {
            return "This event has already started."
        }
        return nil
    }

    private func normalizeDocumentId(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let segments = trimmed.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !segments.isEmpty else { return "" }
        if let index = segments.firstIndex(of: FirestoreCollection.events.rawValue), segments.count > index + 1 {
            return segments[index + 1]
        }
        return segments.last ?? trimmed
    }
}

private struct EventApplyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private extension Dictionary where Key == String, Value == Any {
    func firstNonEmptyString(keys: [String]) -> String? {
        for key in keys {
            if let value = self[key] as? String {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { return clean }
            }
        }
        return nil
    }

    func firstTimestamp(keys: [String]) -> Timestamp? {
        for key in keys {
            if let timestamp = self[key] as? Timestamp {
                return timestamp
            }
            if let date = self[key] as? Date {
                return Timestamp(date: date)
            }
            if let number = self[key] as? NSNumber {
                let raw = number.doubleValue
                if raw > 1_000_000_000_000 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw / 1000.0))
                }
                if raw > 0 {
                    return Timestamp(date: Date(timeIntervalSince1970: raw))
                }
            }
        }
        return nil
    }

    func firstDouble(keys: [String]) -> Double? {
        for key in keys {
            if let number = self[key] as? NSNumber {
                return number.doubleValue
            }
            if let text = self[key] as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
                if let value = Double(cleaned) {
                    return value
                }
            }
        }
        return nil
    }
}
