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

    var summary: String {
        switch self {
        case .general:
            return "General guidance across events, jobs, wallet, profile, community, and support."
        case .volunteerHome:
            return "Help with events, jobs, activity, wallet access, chats, and community entry points."
        case .organizerHome:
            return "Help with event creation, live studio, settlement mirror, community, and organizer setup."
        case .employerHome:
            return "Help with job posting, reviewing applications, resumes, and employer dashboard tasks."
        case .profile:
            return "Help with profile details, contact info, country, privacy, and save/update actions."
        case .marketplace:
            return "Help with browsing listings, seller profiles, checkout, funding, and receive routes."
        case .marketplaceComposer:
            return "Help with listing media, pricing, location, publish readiness, and payout routing."
        case .sponsored:
            return "Help with sponsored ads, garage sales, storefront browsing, and paid community campaigns."
        case .advertisingComposer:
            return "Help with ad media, campaign fee approval, publish flow, and ad setup."
        case .garageSaleComposer:
            return "Help with garage listing media, pickup/contact details, and publish readiness."
        case .dating:
            return "Help with join/rejoin steps, profile state, payment approval prompts, and safety flow."
        case .chatInbox:
            return "Help with conversations, media uploads, calling, video, blocking, and inbox navigation."
        case .supportCenter:
            return "Help with support contact options, email, website, and escalation steps."
        case .tools:
            return "Help with privacy, notifications, support, policies, and advanced utility screens."
        }
    }

    var welcomePrompt: String {
        "I’m focused on \(title). Ask about what this screen does, how to complete a task here, or what to do if something fails."
    }

    var quickPrompts: [String] {
        switch self {
        case .general:
            return [
                "How do I use wallet safely?",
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
                "What does settlement mirror mean?",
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
                "What does payment approval on my phone mean?",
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
                "When should I use AI vs support?",
                "How do I request account help?"
            ]
        case .tools:
            return [
                "Where are privacy and notification settings?",
                "How do I open support or policies?",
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

struct AIAssistantMessage: Identifiable {
    let id = UUID()
    let role: String // user | assistant
    let text: String
    let createdAt: Date
    let supportDraft: AIAssistantSupportDraft?
}

@MainActor
final class AIAssistantViewModel: ObservableObject {
    @Published private(set) var faqItems: [FAQItemRecord] = []
    @Published private(set) var messages: [AIAssistantMessage] = []
    @Published var query = ""
    @Published var noticeMessage: String?
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let repository = AppConfigRepository()
    private let supportRepository = SupportSubmissionsRepository()
    let context: AIAssistantContext

    init(context: AIAssistantContext = .general) {
        self.context = context
    }

    func loadFaq() async {
        isLoading = true
        errorMessage = nil
        noticeMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await repository.fetchFaq()
            faqItems = fetched.isEmpty ? Self.defaultFaqItems() : fetched
            if fetched.isEmpty {
                noticeMessage = "Using in-app FAQ defaults until cloud FAQ content is available."
            }
            if messages.isEmpty {
                messages.append(
                    AIAssistantMessage(
                        role: "assistant",
                        text: context.welcomePrompt,
                        createdAt: Date(),
                        supportDraft: nil
                    )
                )
            }
        } catch {
            faqItems = Self.defaultFaqItems()
            noticeMessage = "Cloud FAQ is unavailable. Using in-app FAQ defaults."
            errorMessage = nil
            if messages.isEmpty {
                messages.append(
                    AIAssistantMessage(
                        role: "assistant",
                        text: context.welcomePrompt,
                        createdAt: Date(),
                        supportDraft: nil
                    )
                )
            }
        }
    }

    func useSuggestion(_ item: FAQItemRecord) {
        query = item.question ?? ""
    }

    func send() {
        let prompt = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        messages.append(AIAssistantMessage(role: "user", text: prompt, createdAt: Date(), supportDraft: nil))
        let response = respond(to: prompt)
        messages.append(
            AIAssistantMessage(
                role: "assistant",
                text: response.text,
                createdAt: Date(),
                supportDraft: response.supportDraft
            )
        )
        if let draft = response.supportDraft {
            noticeMessage = "AI could not answer confidently, so I’m forwarding this to support and keeping an email copy ready with your contact details."
            Task { await autoEscalateToSupport(for: prompt, draft: draft) }
        }
        query = ""
    }

    var contextTitle: String { context.title }
    var contextSummary: String { context.summary }
    var quickPrompts: [String] { context.quickPrompts }

    func escalateToSupport(using draft: AIAssistantSupportDraft) async -> URL? {
        noticeMessage = "Opening an email copy with the same support details and your contact information."
        return draft.mailtoURL
    }

    private struct AIAssistantResponse {
        let text: String
        let supportDraft: AIAssistantSupportDraft?
    }

    private func respond(to prompt: String) -> AIAssistantResponse {
        let normalized = prompt.lowercased()

        if let faqAnswer = AIAssistantKnowledgeBase.faqAnswer(for: prompt, faqItems: faqItems) {
            return AIAssistantResponse(
                text: faqAnswer,
                supportDraft: nil
            )
        }

        if let contextual = contextualResponse(for: normalized) {
            return AIAssistantResponse(text: contextual, supportDraft: nil)
        }

        if let articleAnswer = AIAssistantKnowledgeBase.articleAnswer(for: prompt, context: context) {
            return AIAssistantResponse(text: articleAnswer, supportDraft: nil)
        }

        if normalized.contains("wallet") {
            return AIAssistantResponse(
                text: "Open Wallet from your role home tab to view live balance, transfers, payment methods, and receive routes. The app mirrors provider-backed wallet state rather than holding customer funds locally.",
                supportDraft: nil
            )
        }
        if normalized.contains("job") {
            return AIAssistantResponse(
                text: "Use Jobs to browse opportunities, apply once per role rules, and track status from the job detail screen or Activity.",
                supportDraft: nil
            )
        }
        if normalized.contains("event") {
            return AIAssistantResponse(
                text: "Use Events to browse, open the event detail screen, and apply there. Paid events can route through the active checkout lane before the organizer reviews your application.",
                supportDraft: nil
            )
        }
        if normalized.contains("call") || normalized.contains("video") {
            return AIAssistantResponse(
                text: "Calls use the inbox conversation flow. If ringing, camera, or uploads fail, refresh the conversation first and confirm permissions are enabled on the device.",
                supportDraft: nil
            )
        }
        if normalized.contains("profile") || normalized.contains("country") {
            return AIAssistantResponse(
                text: "Open Profile or Account Settings to update your name, phone, and country. Wallet and payout readiness often depend on those saved details.",
                supportDraft: nil
            )
        }

        let draft = buildSupportDraft(for: prompt)
        return AIAssistantResponse(
            text: "I’m not fully confident about that part of \(context.title) yet. I prepared a support draft with your contact details so the team can follow up.",
            supportDraft: draft
        )
    }

    private func autoEscalateToSupport(for prompt: String, draft: AIAssistantSupportDraft) async {
        guard let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !currentUid.isEmpty else {
            noticeMessage = "A support draft is ready. Sign in again if you want the app to forward it automatically."
            return
        }

        do {
            let result = try await supportRepository.submitAIAssistantEscalation(
                uid: currentUid,
                prompt: prompt,
                contextTitle: context.title,
                draft: draft
            )
            if result.emailSent {
                noticeMessage = "Your question was forwarded to support@softsolutionstech.com and recorded in Support Console."
            } else if result.reportStored {
                noticeMessage = "Your question was recorded for Support Console. An email copy is also ready if you want to send it directly."
            } else {
                noticeMessage = "A support draft is ready with your contact details."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            noticeMessage = "A support draft is ready with your contact details in case you want to email support directly."
        }
    }

    private func contextualResponse(for normalized: String) -> String? {
        switch context {
        case .volunteerHome:
            if normalized.contains("activity") {
                return "Use Activity to review event applications, job applications, and other recent volunteer actions."
            }
            if normalized.contains("chats") || normalized.contains("inbox") {
                return "Use Chats to open conversations, calls, and shared media. The directory is where you can start new direct conversations."
            }
        case .organizerHome:
            if normalized.contains("paid event") || normalized.contains("event") {
                return "Organizers can create paid events when they have a supported settlement route. The organizer wallet screen mirrors settlement activity instead of holding funds in-app."
            }
            if normalized.contains("live") || normalized.contains("go live") {
                return "Use Live Studio to start sessions. It is separate from settlement, so live status should not affect event proceeds."
            }
        case .employerHome:
            if normalized.contains("post") || normalized.contains("job") {
                return "Post jobs from the employer side, then review applicants from the applications review screen. Resume upload happens after volunteers apply."
            }
            if normalized.contains("approve") || normalized.contains("decline") || normalized.contains("application") {
                return "Employers review applications from the job posting side. Approve or decline there, and the applicant status updates back to the volunteer side."
            }
        case .profile:
            if normalized.contains("country") || normalized.contains("phone") || normalized.contains("name") {
                return "Save your real name, phone number, and country here. Those fields support wallet activation, payout routing, and receive-route matching."
            }
        case .marketplace:
            if normalized.contains("buy") || normalized.contains("checkout") || normalized.contains("pay") {
                return "Marketplace checkout uses the active provider or commerce route for that corridor. Cards can fund checkout, while seller receive routes depend on the seller’s saved payout or provider destination."
            }
            if normalized.contains("seller") || normalized.contains("receive") || normalized.contains("payout") {
                return "Seller proceeds follow the configured settlement route and appear as mirrored settlement activity, not an internal stored wallet balance."
            }
        case .marketplaceComposer:
            if normalized.contains("photo") || normalized.contains("video") || normalized.contains("media") {
                return "Add clear photos or short videos, then set title, pricing, and location. Publish readiness depends on having at least one attachment and a real receive route."
            }
            if normalized.contains("publish") || normalized.contains("post") {
                return "Publishing a listing should use your saved receive route and seller readiness checks. If publish is blocked, check payment methods and required listing fields first."
            }
        case .sponsored:
            if normalized.contains("garage") || normalized.contains("sale") {
                return "Garage sale items behave like seller collections with contact and checkout details. Sponsored listings should read like storefront collections, not flat posts."
            }
            if normalized.contains("advert") || normalized.contains("ad") || normalized.contains("campaign") {
                return "Sponsored ads can require an approval prompt on the configured funding method before publication. The exact fee and approval route appear during publish."
            }
        case .advertisingComposer:
            if normalized.contains("publish") || normalized.contains("fee") || normalized.contains("approval") {
                return "Publishing an ad may send a funding approval prompt to the configured method. Review the media, copy, and destination details before confirming."
            }
        case .garageSaleComposer:
            if normalized.contains("pickup") || normalized.contains("contact") || normalized.contains("location") {
                return "Garage sale listings work best when pickup area, contact details, and media are complete. Buyers should understand how pickup and checkout work before you publish."
            }
        case .dating:
            if normalized.contains("join") || normalized.contains("rejoin") || normalized.contains("approve") {
                return "Dating access can require a payment approval prompt on your phone. After approval, refresh the screen so your profile state updates."
            }
            if normalized.contains("pending") || normalized.contains("profile") {
                return "A pending dating state usually means payment or profile verification is still incomplete. Refresh after approval and confirm your profile details are saved."
            }
        case .chatInbox:
            if normalized.contains("upload") || normalized.contains("photo") || normalized.contains("video") {
                return "Chat uploads use the conversation attachment flow. If a photo or video fails, reopen the conversation, choose the media again, and keep the chat open until the upload finishes."
            }
            if normalized.contains("call") || normalized.contains("ring") || normalized.contains("answer") {
                return "Incoming calls should ring through the in-app prompt when active, and use the stronger call path when the app is backgrounded. If answer or ringing fails, refresh the chat and check notification permissions."
            }
            if normalized.contains("blocked") || normalized.contains("permission") {
                return "Direct chats can become unavailable if one side blocks the other or if conversation access changes. In that case the assistant will guide you back to Support if needed."
            }
        case .supportCenter:
            if normalized.contains("email") || normalized.contains("support") || normalized.contains("contact") {
                return "Use Support Center for official phone, email, and website links. If AI cannot answer clearly, you can escalate with your contact details attached."
            }
        case .tools:
            if normalized.contains("privacy") || normalized.contains("notifications") || normalized.contains("policy") {
                return "Advanced Tools groups privacy, notification, policy, and support screens. Use it for account-help topics rather than transactional workflows."
            }
        case .general:
            break
        }

        return nil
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
            "The in-app AI assistant could not confidently answer this question.",
            "",
            "Screen context: \(context.title)",
            "Question: \(prompt)",
            "",
            "User contact details:",
            "Name: \(name.isEmpty ? "Not available" : name)",
            "Email: \(email.isEmpty ? "Not available" : email)",
            "Phone: \(phone.isEmpty ? "Not available" : phone)",
            "UID: \(uid.isEmpty ? "Not available" : uid)",
            "",
            "Please follow up with guidance.",
            "",
            "Sent from the Volunteers iOS app AI assistant."
        ]
        return AIAssistantSupportDraft(
            subject: "AI Help Escalation - \(context.title)",
            body: lines.joined(separator: "\n"),
            reportTitle: "AI escalation - \(context.title)",
            reportCategory: "AI Support",
            source: context.supportSource
        )
    }

    private static func defaultFaqItems() -> [FAQItemRecord] {
        [
            FAQItemRecord(
                id: nil,
                question: "How do I apply to an event or job?",
                answer: "Open Events or Jobs, select an item, and tap Apply once. You can track status updates in My Activity.",
                tags: ["events", "jobs", "apply", "activity"]
            ),
            FAQItemRecord(
                id: nil,
                question: "How do I send money from wallet?",
                answer: "Legacy wallet send-money is being migrated to licensed provider rails. Use Stripe-backed checkout for marketplace, sponsored, or event payments, and use the provider-hosted remittance flow when it becomes available.",
                tags: ["wallet", "transfer", "quote", "payments"]
            ),
            FAQItemRecord(
                id: nil,
                question: "Where can I see call and live features?",
                answer: "Open Tools for Call History and Live Sessions. You can also use Support Center for help if something fails to load.",
                tags: ["calls", "video", "live", "tools"]
            )
        ]
    }
}
