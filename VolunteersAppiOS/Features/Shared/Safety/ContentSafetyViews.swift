import SwiftUI

enum ContentReportReason: String, CaseIterable, Identifiable {
    case harassment = "Harassment or bullying"
    case hate = "Hate speech or symbols"
    case sexual = "Nudity or sexual content"
    case violence = "Violence or dangerous acts"
    case selfHarm = "Self-harm or suicide"
    case minorSafety = "Involves a minor"
    case spam = "Spam or scam"
    case falseInfo = "False information"
    case other = "Something else"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .harassment: return "exclamationmark.bubble"
        case .hate: return "hand.raised.slash"
        case .sexual: return "eye.slash"
        case .violence: return "exclamationmark.triangle"
        case .selfHarm: return "heart.text.square"
        case .minorSafety: return "person.badge.shield.checkmark"
        case .spam: return "megaphone"
        case .falseInfo: return "questionmark.diamond"
        case .other: return "ellipsis.circle"
        }
    }
}

struct ContentReportTarget: Identifiable {
    enum Kind: String {
        case mindLoomPost = "mindloom_post"
        case mindLoomComment = "mindloom_comment"
        case mindLoomProfile = "mindloom_profile"
        case liveStream = "live_stream"
        case liveComment = "live_comment"
        case bulletinAd = "bulletin_ad"
        case garageSale = "garage_sale"
        case galleryPhoto = "gallery_photo"
    }

    let kind: Kind
    let reportedUid: String
    let reportedName: String
    /// Shown to moderators as the report's context.
    let contextLabel: String
    let contentPath: String?

    var id: String { "\(kind.rawValue):\(contentPath ?? reportedUid)" }

    var category: String {
        switch kind {
        case .mindLoomPost, .mindLoomComment, .mindLoomProfile: return "MindLoom"
        case .liveStream, .liveComment: return "Live"
        case .bulletinAd: return "Ads"
        case .garageSale: return "Garage Sale"
        case .galleryPhoto: return "Gallery"
        }
    }

    var subject: String {
        switch kind {
        case .mindLoomPost: return "this post"
        case .mindLoomComment, .liveComment: return "this comment"
        case .mindLoomProfile: return reportedName
        case .liveStream: return "this live stream"
        case .bulletinAd: return "this ad"
        case .garageSale: return "this sale"
        case .galleryPhoto: return "this photo"
        }
    }

    static func preview(_ text: String?) -> String {
        let clean = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 120 else { return clean }
        return String(clean.prefix(120)) + "…"
    }
}

@MainActor
enum ContentSafetyActions {
    static func submitReport(
        target: ContentReportTarget,
        reporter: AppSessionUser,
        reason: ContentReportReason,
        details: String
    ) async throws {
        try await UserSafetyRepository().reportUser(
            reporterUid: reporter.uid,
            reporterName: reporter.email ?? "",
            reportedUid: target.reportedUid,
            reportedName: target.reportedName,
            reason: reason.rawValue,
            details: details,
            eventName: target.contextLabel,
            source: "ios_\(target.kind.rawValue)",
            category: target.category,
            contentType: target.kind.rawValue,
            contentPath: target.contentPath
        )
    }

    static func block(
        blocker: AppSessionUser,
        blockedUid: String,
        blockedName: String,
        profileImageUrl: String?
    ) async throws {
        let repository = UserSafetyRepository()
        try await repository.blockUser(
            blocker: blocker,
            blocked: DirectoryUserRecord(
                id: blockedUid,
                uid: blockedUid,
                name: blockedName,
                email: "",
                username: "",
                phoneNumber: "",
                profileImageUrl: profileImageUrl
            )
        )
        await repository.severFollowRelationship(currentUid: blocker.uid, otherUid: blockedUid)
    }
}

struct ContentReportSheet: View {
    let target: ContentReportTarget
    let isAlreadyBlocked: Bool
    let onSubmit: (_ reason: ContentReportReason, _ details: String, _ alsoBlock: Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var reason: ContentReportReason?
    @State private var details = ""
    @State private var alsoBlock = false
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ContentReportReason.allCases) { option in
                        Button {
                            reason = option
                        } label: {
                            HStack {
                                Label(option.rawValue, systemImage: option.systemImage)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if reason == option {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .fontWeight(.semibold)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(reason == option ? .isSelected : [])
                    }
                } header: {
                    Text("Why are you reporting \(target.subject)?")
                } footer: {
                    Text("Reports are confidential and reviewed within 24 hours. Content that breaks our guidelines is removed and repeat offenders are banned.")
                }

                Section("Anything else? (optional)") {
                    TextField("Add details that help us review", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: details) { _, value in
                            if value.count > 1_000 { details = String(value.prefix(1_000)) }
                        }
                }

                if !isAlreadyBlocked {
                    Section {
                        Toggle("Also block \(target.reportedName)", isOn: $alsoBlock)
                    } footer: {
                        Text("You won't see their posts, comments or live streams, and they can't comment on yours.")
                    }
                }
            }
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("Submit") {
                            guard let reason else { return }
                            isSubmitting = true
                            Task {
                                let didSubmit = await onSubmit(reason, details, alsoBlock && !isAlreadyBlocked)
                                isSubmitting = false
                                if didSubmit { dismiss() }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(reason == nil)
                    }
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
    }
}

/// App Review 1.2: users must agree to terms with zero tolerance for objectionable content before
/// they can post user-generated content.
enum CommunityTermsAcceptance {
    private static let version = 1

    private static func key(for uid: String) -> String {
        "community.terms.accepted.v\(version).\(uid)"
    }

    static func isAccepted(uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: key(for: uid))
    }

    static func accept(uid: String) {
        UserDefaults.standard.set(true, forKey: key(for: uid))
    }
}

struct CommunityTermsSheet: View {
    let onAccept: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "hand.raised.square.on.square")
                        .font(.system(size: 44))
                        .foregroundStyle(.tint)
                    Text("Community Guidelines")
                        .font(.title2.bold())
                    Text("MindLoom and Live have zero tolerance for objectionable content or abusive users. By posting, commenting or going live you agree to:")
                    VStack(alignment: .leading, spacing: 10) {
                        guideline("No harassment, bullying, threats or hate speech.")
                        guideline("No nudity, sexual content, or anything involving minors.")
                        guideline("No violence, self-harm promotion, or illegal activity.")
                        guideline("No spam, scams or impersonation.")
                    }
                    Text("You can report any post, comment, stream or profile, and block anyone. We review reports within 24 hours, remove violating content, and ban users who post it.")
                        .foregroundStyle(.secondary)
                    NavigationLink("Read the full Terms of Use") {
                        TermsAndConditionsView()
                    }
                }
                .padding(20)
            }
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button {
                    onAccept()
                    dismiss()
                } label: {
                    Text("I Agree")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { dismiss() }
                }
            }
        }
    }

    private func guideline(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.shield")
            .font(.subheadline)
    }
}
