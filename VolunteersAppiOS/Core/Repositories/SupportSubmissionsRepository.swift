import Foundation
import FirebaseAuth
import FirebaseFirestore

struct AIAssistantEscalationDispatchResult {
    let reportStored: Bool
    let emailSent: Bool
    let supportEmail: String
}

struct AIAssistantHistoryTurn {
    let isUser: Bool
    let text: String
}

struct AIAssistantReply {
    let answer: String
    let answered: Bool
    let escalated: Bool
    let emailSent: Bool
    let supportEmail: String
}

final class SupportSubmissionsRepository {
    private let db = Firestore.firestore()
    private let supportEmailAddress = "support@softsolutionstech.com"

    private func assertCurrentUser(uid: String) throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3000,
                userInfo: [NSLocalizedDescriptionKey: "User session unavailable."]
            )
        }
        let authed = (Auth.auth().currentUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authed.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3001,
                userInfo: [NSLocalizedDescriptionKey: "Please log in again."]
            )
        }
        guard authed == cleanUid else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3002,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch. Please sign in again."]
            )
        }
    }

    func submitFeedback(
        uid: String,
        rating: Int,
        message: String,
        source: String
    ) async throws {
        try assertCurrentUser(uid: uid)

        let cleanMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMessage.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3010,
                userInfo: [NSLocalizedDescriptionKey: "Feedback message is required."]
            )
        }
        guard cleanMessage.count <= 2_000 else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3011,
                userInfo: [NSLocalizedDescriptionKey: "Feedback is too long (max 2000 characters)."]
            )
        }
        guard (1...5).contains(rating) else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3012,
                userInfo: [NSLocalizedDescriptionKey: "Invalid rating."]
            )
        }

        try await db.collection("feedback").addDocument(data: [
            "uid": uid,
            "rating": rating,
            "message": cleanMessage,
            "source": source,
            "createdAt": FieldValue.serverTimestamp()
        ])
    }

    func submitUserReport(
        uid: String,
        title: String,
        details: String,
        category: String,
        source: String
    ) async throws {
        try assertCurrentUser(uid: uid)

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanTitle.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3020,
                userInfo: [NSLocalizedDescriptionKey: "Issue title is required."]
            )
        }
        guard cleanTitle.count <= 120 else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3021,
                userInfo: [NSLocalizedDescriptionKey: "Issue title is too long (max 120 characters)."]
            )
        }
        guard !cleanDetails.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3022,
                userInfo: [NSLocalizedDescriptionKey: "Issue details are required."]
            )
        }
        guard cleanDetails.count <= 4_000 else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3023,
                userInfo: [NSLocalizedDescriptionKey: "Issue details are too long (max 4000 characters)."]
            )
        }

        let cleanCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryOut = cleanCategory.isEmpty ? "General" : cleanCategory

        try await db.collection("user_reports").addDocument(data: [
            "reportedByUid": uid,
            "title": cleanTitle,
            "description": cleanDetails,
            "category": categoryOut,
            "status": "open",
            "source": source,
            "createdAt": FieldValue.serverTimestamp()
        ])
    }

    func askAppAssistant(
        question: String,
        screen: String,
        history: [AIAssistantHistoryTurn]
    ) async throws -> AIAssistantReply {
        let map = try await FunctionsService.shared.callMap(
            function: .askAppAssistant,
            data: [
                "question": question,
                "screen": screen,
                "platform": "ios",
                "history": Self.historyPayload(history)
            ],
            requiresAppCheck: true
        )
        let data = (map["data"] as? [String: Any]) ?? map
        let answer = ((data["answer"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3040,
                userInfo: [NSLocalizedDescriptionKey: "The assistant returned an empty answer."]
            )
        }
        let resolvedSupportEmail = ((data["supportEmail"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AIAssistantReply(
            answer: answer,
            answered: (data["answered"] as? Bool) ?? true,
            escalated: (data["escalated"] as? Bool) ?? false,
            emailSent: (data["emailSent"] as? Bool) ?? false,
            supportEmail: resolvedSupportEmail.isEmpty ? supportEmailAddress : resolvedSupportEmail
        )
    }

    private static func historyPayload(_ history: [AIAssistantHistoryTurn]) -> [[String: String]] {
        history.suffix(10).map { turn in
            ["role": turn.isUser ? "user" : "model", "text": String(turn.text.prefix(2_000))]
        }
    }

    func submitAIAssistantEscalation(
        uid: String,
        prompt: String,
        contextTitle: String,
        aiAnswer: String,
        history: [AIAssistantHistoryTurn],
        draft: AIAssistantSupportDraft
    ) async throws -> AIAssistantEscalationDispatchResult {
        try assertCurrentUser(uid: uid)

        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContextTitle = contextTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty else {
            throw NSError(
                domain: "SupportSubmissionsRepository",
                code: 3030,
                userInfo: [NSLocalizedDescriptionKey: "Question is required."]
            )
        }

        let payload: [String: Any] = [
            "question": cleanPrompt,
            "screen": cleanContextTitle,
            "platform": "ios",
            "aiAnswer": String(aiAnswer.prefix(2_000)),
            "history": Self.historyPayload(history)
        ]

        do {
            let map = try await FunctionsService.shared.callMap(
                function: .submitAIAssistantEscalation,
                data: payload,
                requiresAppCheck: true
            )
            let data = (map["data"] as? [String: Any]) ?? map
            let reportStored = (data["reportStored"] as? Bool) ?? true
            let emailSent = (data["emailSent"] as? Bool) ?? false
            let resolvedSupportEmail = (data["supportEmail"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let supportEmail = (resolvedSupportEmail?.isEmpty == false ? resolvedSupportEmail : nil) ?? supportEmailAddress
            return AIAssistantEscalationDispatchResult(
                reportStored: reportStored,
                emailSent: emailSent,
                supportEmail: supportEmail
            )
        } catch {
            try await submitUserReport(
                uid: uid,
                title: draft.reportTitle,
                details: draft.body,
                category: draft.reportCategory,
                source: draft.source
            )
            return AIAssistantEscalationDispatchResult(
                reportStored: true,
                emailSent: false,
                supportEmail: supportEmailAddress
            )
        }
    }
}
