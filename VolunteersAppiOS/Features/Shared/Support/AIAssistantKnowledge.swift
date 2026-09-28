import Foundation

struct AIAssistantKnowledgeArticle {
    let id: String
    let answer: String
    let keywords: [String]
    let contexts: Set<AIAssistantContext>
}

enum AIAssistantKnowledgeBase {
    static func faqAnswer(for prompt: String, faqItems: [FAQItemRecord]) -> String? {
        let normalized = normalize(prompt)
        let tokens = tokenize(normalized)

        let best = faqItems.compactMap { item -> (FAQItemRecord, Int)? in
            let question = normalize(item.question ?? "")
            let tags = item.tags?.map(normalize) ?? []
            let score = phraseScore(for: question, prompt: normalized, tokens: tokens) +
                tags.reduce(0) { $0 + phraseScore(for: $1, prompt: normalized, tokens: tokens) }
            guard score > 0 else { return nil }
            return (item, score)
        }
        .max { lhs, rhs in lhs.1 < rhs.1 }

        guard let best, best.1 >= 3 else { return nil }
        return best.0.answer
    }

    static func articleAnswer(for prompt: String, context: AIAssistantContext) -> String? {
        let normalized = normalize(prompt)
        let tokens = tokenize(normalized)

        let best = articles.compactMap { article -> (AIAssistantKnowledgeArticle, Int)? in
            let score = articleScore(article, prompt: normalized, tokens: tokens, context: context)
            guard score > 0 else { return nil }
            return (article, score)
        }
        .max { lhs, rhs in lhs.1 < rhs.1 }

        guard let best, best.1 >= 4 else { return nil }
        return best.0.answer
    }

    private static func articleScore(
        _ article: AIAssistantKnowledgeArticle,
        prompt: String,
        tokens: Set<String>,
        context: AIAssistantContext
    ) -> Int {
        var score = 0
        for keyword in article.keywords {
            score += phraseScore(for: keyword, prompt: prompt, tokens: tokens)
        }
        if article.contexts.isEmpty || article.contexts.contains(.general) {
            score += 1
        }
        if article.contexts.contains(context) {
            score += 3
        }
        return score
    }

    private static func phraseScore(for phrase: String, prompt: String, tokens: Set<String>) -> Int {
        let normalizedPhrase = normalize(phrase)
        guard !normalizedPhrase.isEmpty else { return 0 }
        if prompt.contains(normalizedPhrase) {
            return normalizedPhrase.contains(" ") ? 5 : 3
        }

        let phraseTokens = tokenize(normalizedPhrase)
        guard !phraseTokens.isEmpty else { return 0 }
        let overlap = phraseTokens.intersection(tokens).count
        if overlap == phraseTokens.count {
            return phraseTokens.count >= 2 ? 4 : 2
        }
        if overlap >= 2 {
            return 3
        }
        if overlap == 1 {
            return 1
        }
        return 0
    }

    private static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func tokenize(_ value: String) -> Set<String> {
        Set(
            value
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { token in
                    token.count > 1 && !stopWords.contains(token)
                }
        )
    }

    private static let stopWords: Set<String> = [
        "a", "an", "and", "are", "at", "be", "can", "do", "for", "from", "get", "has", "how",
        "i", "if", "in", "is", "it", "let", "me", "my", "of", "on", "or", "that", "the",
        "this", "to", "up", "use", "what", "when", "where", "why", "with", "you", "your"
    ]

    private static let articles: [AIAssistantKnowledgeArticle] = [
        .init(
            id: "wallet_overview",
            answer: "Wallet services are now focused on provider-routed transactions and mirrored status, not stored in-app customer balances. Use send money, checkout, settlement, and history flows as guided by the screen, while disabled wallet loops stay marked as coming soon.",
            keywords: ["wallet", "balance", "dashboard", "history", "beneficiary", "transaction only", "coming soon"],
            contexts: [.general, .volunteerHome, .organizerHome, .employerHome]
        ),
        .init(
            id: "send_money_app_user",
            answer: "App User send money is for sending from a saved funding method to another app user’s supported receive route. In practice, US users normally receive by bank, while African users can receive by bank or mobile money depending on corridor support.",
            keywords: ["app user", "send money", "bank receive", "mobile money receive", "recipient route"],
            contexts: [.general]
        ),
        .init(
            id: "send_money_mobile_money",
            answer: "Mobile money send flow uses the sender’s saved funding method, then routes to the recipient’s selected mobile money network or supported bank route. The app should show the corridor, fee breakdown, and provider-backed status instead of holding customer funds locally.",
            keywords: ["mobile money", "momo", "send money", "network", "airtel", "mtn", "mpesa", "recipient phone"],
            contexts: [.general]
        ),
        .init(
            id: "funding_methods",
            answer: "Cards and bank sources can be used to fund supported checkout or transfer flows, while payout and receive routes depend on the destination rules for that product. A card is typically a funding source, not the final place where the recipient receives payout.",
            keywords: ["card", "bank", "funding method", "payment method", "source", "top up", "receive funds"],
            contexts: [.general, .marketplace, .marketplaceComposer]
        ),
        .init(
            id: "fees_and_quote",
            answer: "Transfer review should show the send amount, transfer fee, and quoted destination output before confirmation. The fee line helps users understand the total debit and the amount being delivered without exposing third-party provider names unless you decide to show them.",
            keywords: ["fees", "quote", "review", "price", "breakdown", "debit", "charged"],
            contexts: [.general]
        ),
        .init(
            id: "agent_portal",
            answer: "The agent portal is for assisted customer flows, cash desk operations, customer collection, and agent earnings tracking. Agents should work from live provider-backed transaction status and approved float controls rather than any internal app-held wallet balance.",
            keywords: ["agent", "agent portal", "cash desk", "customer collection", "agent earnings", "float"],
            contexts: [.general]
        ),
        .init(
            id: "customer_collection",
            answer: "Customer collection helps an agent serve a customer by verifying the person, initiating the approved collection or withdrawal step, and completing the handoff through the cash desk or OTP approval path. It is meant to document and route the transaction safely, not to create an internal customer wallet.",
            keywords: ["customer collection", "cash out", "withdrawal", "otp", "approval request", "customer code"],
            contexts: [.general]
        ),
        .init(
            id: "events",
            answer: "Volunteers apply to events from the event detail screen, while organizers create and manage events from the organizer side. Paid events should route through the active provider-backed checkout and settlement mirror rather than an internal stored wallet balance.",
            keywords: ["event", "apply event", "paid event", "organizer", "settlement", "ticket"],
            contexts: [.general, .volunteerHome, .organizerHome]
        ),
        .init(
            id: "jobs",
            answer: "Volunteers apply to jobs from the job detail screen, and employers review or decline applications from the employer workspace. Status should sync back to the volunteer side so applicants can track progress without extra support steps.",
            keywords: ["job", "apply job", "job post", "application", "employer", "resume"],
            contexts: [.general, .volunteerHome, .employerHome]
        ),
        .init(
            id: "marketplace",
            answer: "Marketplace checkout is meant for product purchase flows, while seller receive routes follow the seller’s configured settlement or payout path. The commerce side should mirror provider-backed payment status instead of storing proceeds as an internal customer wallet.",
            keywords: ["marketplace", "checkout", "seller", "listing", "buyer", "commerce", "payout"],
            contexts: [.marketplace, .marketplaceComposer, .sponsored]
        ),
        .init(
            id: "sponsored_and_garage",
            answer: "Sponsored ads and garage sale posts rely on complete media, contact details, and a valid funding or receive route before publishing. The AI can help explain publish readiness, but the screen should remain the source of truth for price, approval, and payout routing.",
            keywords: ["sponsored", "ad", "advertisement", "garage sale", "publish", "campaign", "listing media"],
            contexts: [.sponsored, .advertisingComposer, .garageSaleComposer]
        ),
        .init(
            id: "social_inbox",
            answer: "Social Inbox covers conversations, uploads, calls, video, and user discovery. If photos, videos, or calls fail, the safest checks are conversation access, permissions, network state, and App Check or Firestore/Storage enforcement rather than assuming the user did something wrong.",
            keywords: ["chat", "conversation", "social inbox", "upload", "photo", "video", "call", "ring", "permission denied"],
            contexts: [.chatInbox]
        ),
        .init(
            id: "live_stream",
            answer: "Live sessions are separate from wallet settlement and should work for organizers, employers, volunteers, and other enabled roles. Hosts need a valid live session, token, and permissions path, while replay or recording depends on the backend live configuration.",
            keywords: ["live", "livestream", "go live", "recording", "replay", "agora", "watch live"],
            contexts: [.organizerHome, .employerHome, .volunteerHome]
        ),
        .init(
            id: "profile_and_country",
            answer: "Profile details like country, phone number, and name are important because payment routes, eligibility, and verification often depend on them. If something payment-related looks wrong, first confirm the profile data is saved correctly.",
            keywords: ["profile", "country", "phone", "name", "account details", "identity"],
            contexts: [.profile, .general]
        ),
        .init(
            id: "directory_and_users",
            answer: "The member directory and user search flows are for finding real app users and starting supported social or transfer actions. Search results depend on existing app accounts, eligibility, and any privacy or block rules between users.",
            keywords: ["directory", "member", "search user", "find user", "recent users", "recipient search"],
            contexts: [.chatInbox, .general]
        ),
        .init(
            id: "dating",
            answer: "Dating access can require profile readiness and payment approval before the profile becomes active. If the screen shows pending or asks for approval, finish the payment or verification step first and then refresh the profile state.",
            keywords: ["dating", "blind date", "join", "rejoin", "pending", "approval"],
            contexts: [.dating]
        ),
        .init(
            id: "support_and_admin",
            answer: "Support Center handles official phone, email, website, and escalation options, while admin or support staff tools handle authorized account review and staff access. If the assistant cannot answer clearly, it should prepare a support case with the user’s contact details.",
            keywords: ["support", "admin", "staff", "support associate", "dashboard access", "disable staff"],
            contexts: [.supportCenter, .tools, .general]
        ),
        .init(
            id: "provider_mirror",
            answer: "Across wallet, settlement, and payout flows, the app should mirror provider-backed transaction state instead of acting like the custody layer for customer funds. That distinction matters for transfers, refunds, agent flows, and every production-facing balance label.",
            keywords: ["mirror", "provider wallet", "hold funds", "custody", "refund", "status mirror"],
            contexts: [.general, .organizerHome, .employerHome, .marketplace]
        )
    ]
}
