import Foundation
import Combine
import FirebaseAuth

enum AIAssistantContext: String {
    case general
    case volunteerHome
    case organizerHome
    case employerHome
    case profile
    case marketplace
    case marketplaceComposer
    case sponsored
    case advertisingComposer
    case garageSaleComposer
    case dating
    case chatInbox
    case supportCenter
    case tools

    var title: String {
        switch self {
        case .general: return "App Help"
        case .volunteerHome: return "Volunteer Home"
        case .organizerHome: return "Organizer Home"
        case .employerHome: return "Employer Home"
        case .profile: return "Profile"
        case .marketplace: return "Marketplace"
        case .marketplaceComposer: return "Marketplace Composer"
        case .sponsored: return "Sponsored Hub"
        case .advertisingComposer: return "Ad Composer"
        case .garageSaleComposer: return "Garage Sale Composer"
        case .dating: return "Dating Hub"
        case .chatInbox: return "Social Inbox"
        case .supportCenter: return "Support Center"
        case .tools: return "Advanced Tools"
        }
    }

    var welcomePrompt: String {
        let intro = "Hi! I’m the Volunteers App assistant. Ask me anything about the app: events, jobs, Send Money, payment methods, marketplace, chats, live, dating, or your account."
        let focus = self == .general ? "" : " I see you’re in **\(title)**, so I can start there."
        return intro + focus + "\n\nIf I can’t answer, I’ll send your question to our support team and they’ll reply by email."
    }

    var quickPrompts: [String] {
        switch self {
        case .general:
            return [
                "How do I send money?",
                "How do I apply to jobs or events?",
                "How do I contact support?"
            ]
        case .volunteerHome:
            return [
                "Where do I find my activity?",
                "How do I open wallet or chats?",
                "How do I apply to an event?"
            ]
        case .organizerHome:
            return [
                "How do I create a paid event?",
                "How do I get paid for ticket sales?",
                "How do I go live?"
            ]
        case .employerHome:
            return [
                "How do I post a job?",
                "How do I review applicants?",
                "How do resumes get uploaded?"
            ]
        case .profile:
            return [
                "How do I update my country?",
                "Why does wallet ask for profile details?",
                "How do I save contact changes?"
            ]
        case .marketplace:
            return [
                "How does checkout work here?",
                "How do sellers receive money?",
                "How do I view seller collections?"
            ]
        case .marketplaceComposer:
            return [
                "What is required before I publish?",
                "How many photos or videos can I add?",
                "How do payout routes work for listings?"
            ]
        case .sponsored:
            return [
                "How do sponsored campaigns work?",
                "How do garage sales appear to buyers?",
                "How do paid promotions get approved?"
            ]
        case .advertisingComposer:
            return [
                "What happens when I publish this ad?",
                "Which funding method is used?",
                "How should I prepare ad media?"
            ]
        case .garageSaleComposer:
            return [
                "How do I prepare my garage listing?",
                "What contact details should I include?",
                "How do buyers check out?"
            ]
        case .dating:
            return [
                "How do I join or rejoin?",
                "How does Blind Date work?",
                "Why is my profile pending?"
            ]
        case .chatInbox:
            return [
                "Why is media upload failing?",
                "How do calls and video work?",
                "What happens if a user is blocked?"
            ]
        case .supportCenter:
            return [
                "How do I email support?",
                "How do I report a user?",
                "How do I request account help?"
            ]
        case .tools:
            return [
                "Where are privacy and notification settings?",
                "How do I delete my account?",
                "What can I do from this tools area?"
            ]
        }
    }

    var supportSource: String {
        "ai_assistant_\(rawValue)"
    }
}

struct AIAssistantSupportDraft {
    let subject: String
    let body: String
    let reportTitle: String
    let reportCategory: String
    let source: String

    var mailtoURL: URL? {
        let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? subject
        let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? body
        return URL(string: "mailto:support@softsolutionstech.com?subject=\(encodedSubject)&body=\(encodedBody)")
    }
}

enum AIAssistantSupportState: Equatable {
    /// The answer may not have helped; offer to forward the question.
    case offered
    case sending
    case sent(emailSent: Bool)
    case failed
}

struct AIAssistantMessage: Identifiable, Equatable {
    enum Role {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    let text: String
    let createdAt: Date
    /// The member question this assistant message answers.
    var question: String?
    var supportState: AIAssistantSupportState?

    var isUser: Bool { role == .user }
}

@MainActor
final class AIAssistantViewModel: ObservableObject {
    @Published private(set) var faqQuestions: [String] = []
    @Published private(set) var messages: [AIAssistantMessage] = []
    @Published private(set) var isThinking = false
    @Published var query = ""
    @Published var errorMessage: String?

    private let configRepository = AppConfigRepository()
    private let supportRepository = SupportSubmissionsRepository()
    private var faqItems: [FAQItemRecord] = []
    let context: AIAssistantContext

    init(context: AIAssistantContext = .general) {
        self.context = context
        messages = [Self.welcomeMessage(for: context)]
    }

    var contextTitle: String { context.title }
    var quickPrompts: [String] { context.quickPrompts }
    var canSend: Bool {
        !isThinking && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var hasConversation: Bool { messages.count > 1 }

    var generalSupportDraft: AIAssistantSupportDraft {
        buildSupportDraft(for: "I need help with \(context.title).")
    }

    func loadFaq() async {
        guard faqItems.isEmpty else { return }
        let fetched = (try? await configRepository.fetchFaq()) ?? []
        faqItems = fetched
        var seen = Set(context.quickPrompts.map { $0.lowercased() })
        faqQuestions = fetched.compactMap { item in
            let question = (item.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty, seen.insert(question.lowercased()).inserted else { return nil }
            return question
        }
    }

    func send(_ preset: String? = nil) {
        let prompt = (preset ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isThinking else { return }

        let history = conversationHistory()
        messages.append(AIAssistantMessage(role: .user, text: prompt, createdAt: Date()))
        query = ""
        isThinking = true

        Task {
            await answer(prompt, history: history)
            isThinking = false
        }
    }

    func clearConversation() {
        guard !isThinking else { return }
        messages = [Self.welcomeMessage(for: context)]
        query = ""
    }

    func requestSupport(for messageID: AIAssistantMessage.ID) {
        guard let index = messages.firstIndex(where: { $0.id == messageID }),
              let question = messages[index].question else { return }
        let aiAnswer = messages[index].text
        messages[index].supportState = .sending
        let history = conversationHistory()

        Task {
            let state = await escalate(question: question, aiAnswer: aiAnswer, history: history)
            if let current = messages.firstIndex(where: { $0.id == messageID }) {
                messages[current].supportState = state
            }
        }
    }

    func supportDraft(for message: AIAssistantMessage) -> AIAssistantSupportDraft {
        buildSupportDraft(for: message.question ?? message.text)
    }

    private func answer(_ prompt: String, history: [AIAssistantHistoryTurn]) async {
        do {
            let reply = try await supportRepository.askAppAssistant(
                question: prompt,
                screen: context.title,
                history: history
            )
            let supportState: AIAssistantSupportState
            if reply.escalated {
                supportState = .sent(emailSent: reply.emailSent)
            } else {
                supportState = .offered
            }
            appendAssistant(reply.answer, question: prompt, supportState: supportState)
        } catch {
            await answerOffline(prompt, history: history, error: error)
        }
    }

    /// Used when the assistant service is unreachable: answer from the bundled
    /// knowledge base, otherwise forward the question to support.
    private func answerOffline(_ prompt: String, history: [AIAssistantHistoryTurn], error: Error) async {
        if isRateLimited(error) {
            appendAssistant(
                "You’ve asked a lot of questions in a short time. Please try again a bit later, or send this question to support.",
                question: prompt,
                supportState: .offered
            )
            return
        }

        if let local = AIAssistantKnowledgeBase.faqAnswer(for: prompt, faqItems: faqItems)
            ?? AIAssistantKnowledgeBase.articleAnswer(for: prompt, context: context) {
            appendAssistant(local, question: prompt, supportState: .offered)
            return
        }

        let placeholderID = appendAssistant(
            "I couldn’t find an answer to that, so I’m sending your question to our support team.",
            question: prompt,
            supportState: .sending
        )
        let state = await escalate(question: prompt, aiAnswer: "", history: history)
        if let index = messages.firstIndex(where: { $0.id == placeholderID }) {
            messages[index].supportState = state
        }
    }

    private func escalate(
        question: String,
        aiAnswer: String,
        history: [AIAssistantHistoryTurn]
    ) async -> AIAssistantSupportState {
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty else {
            errorMessage = "Please sign in again to contact support."
            return .failed
        }
        do {
            let result = try await supportRepository.submitAIAssistantEscalation(
                uid: uid,
                prompt: question,
                contextTitle: context.title,
                aiAnswer: aiAnswer,
                history: history,
                draft: buildSupportDraft(for: question)
            )
            return .sent(emailSent: result.emailSent)
        } catch {
            return .failed
        }
    }

    @discardableResult
    private func appendAssistant(
        _ text: String,
        question: String,
        supportState: AIAssistantSupportState?
    ) -> AIAssistantMessage.ID {
        let message = AIAssistantMessage(
            role: .assistant,
            text: text,
            createdAt: Date(),
            question: question,
            supportState: supportState
        )
        messages.append(message)
        return message.id
    }

    private func conversationHistory() -> [AIAssistantHistoryTurn] {
        messages.dropFirst().suffix(10).map { AIAssistantHistoryTurn(isUser: $0.isUser, text: $0.text) }
    }

    private func isRateLimited(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == "com.firebase.functions" && nsError.code == 8
    }

    private func buildSupportDraft(for prompt: String) -> AIAssistantSupportDraft {
        let authUser = Auth.auth().currentUser
        let name = (authUser?.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (authUser?.email ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = (authUser?.phoneNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let uid = (authUser?.uid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = [
            "Hello Support,",
            "",
            "I need help with the Volunteers App.",
            "",
            "Screen: \(context.title)",
            "Question: \(prompt)",
            "",
            "My contact details:",
            "Name: \(name.isEmpty ? "Not available" : name)",
            "Email: \(email.isEmpty ? "Not available" : email)",
            "Phone: \(phone.isEmpty ? "Not available" : phone)",
            "UID: \(uid.isEmpty ? "Not available" : uid)",
            "",
            "Sent from the Volunteers iOS app AI assistant."
        ]
        return AIAssistantSupportDraft(
            subject: "App help - \(context.title)",
            body: lines.joined(separator: "\n"),
            reportTitle: "AI escalation - \(context.title)",
            reportCategory: "AI Support",
            source: context.supportSource
        )
    }

    private static func welcomeMessage(for context: AIAssistantContext) -> AIAssistantMessage {
        AIAssistantMessage(role: .assistant, text: context.welcomePrompt, createdAt: Date())
    }
}
