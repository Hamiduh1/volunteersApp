import SwiftUI

struct DatingMemberProfileView: View {
    let user: AppSessionUser
    let profile: DatingProfileRecord
    let inviteState: DatingLoopInviteState
    let isSendingInvite: Bool
    var isBlocked: Bool = false
    let onSendChatInvitation: () -> Void
    var onBlockUser: (() -> Void)?
    let onOpenGallery: (_ urls: [String], _ startIndex: Int) -> Void
    var onOpenChat: (() -> Void)?
    var viewerInterests: Set<String> = []
    var superLikedYou = false
    var receivedComment: DatingCommentRecord?
    var onSendComment: ((String) async -> Bool)?

    @State private var showBlockConfirm = false
    @State private var showCommentComposer = false
    @State private var photoIndex = 0

    private var isMine: Bool { profile.uid == user.uid }
    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                photoHero
                if !isMine {
                    if let receivedComment {
                        DatingReceivedCommentCard(comment: receivedComment)
                    }
                    inviteSection
                }
                if let goal = profile.goal {
                    goalCard(goal)
                }
                detailsSection
                ForEach(profile.answeredPrompts) { prompt in
                    DatingPromptCard(prompt: prompt)
                }
                if !profile.interests.isEmpty {
                    interestsSection
                }
                if profile.normalizedImageURLs.count > 1 {
                    gallerySection
                }
                if !isMine {
                    safetySection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .confirmationDialog(
            "Block \(profile.displayName)?",
            isPresented: $showBlockConfirm,
            titleVisibility: .visible
        ) {
            Button("Block User", role: .destructive) {
                onBlockUser?()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They will no longer appear in your Dating Loop browse feed.")
        }
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.95, blue: 0.98),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle(profile.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCommentComposer) {
            if let onSendComment {
                DatingCommentComposerSheet(profile: profile, onSend: onSendComment)
            }
        }
    }

    @ViewBuilder
    private var safetySection: some View {
        if isBlocked {
            Label("You blocked this user.", systemImage: "hand.raised.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if onBlockUser != nil {
            Button("Block User", role: .destructive) {
                showBlockConfirm = true
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var inviteSection: some View {
        VStack(spacing: 8) {
            if inviteState.isAccepted, let onOpenChat {
                DatingSendMessageButton(action: onOpenChat)
            } else {
                HStack(spacing: 10) {
                    DatingLoopInviteActionButton(
                        inviteState: inviteState,
                        isSending: isSendingInvite,
                        action: onSendChatInvitation
                    )
                    if onSendComment != nil {
                        Button {
                            showCommentComposer = true
                        } label: {
                            Label("Comment", systemImage: "text.bubble.fill")
                                .fontWeight(.semibold)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.pink)
                    }
                }
            }

            if inviteState.isPending {
                Text("They'll see your like. If they like you back, you can chat on Blind Date.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if inviteState.isAccepted {
                Text("You both liked each other. Chat privately on Blind Date.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var photoHero: some View {
        let urls = profile.normalizedImageURLs

        return Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                DatingPhotoCarousel(
                    urls: urls,
                    initials: profile.profileInitials,
                    name: profile.displayName,
                    index: $photoIndex
                )
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [.clear, .black.opacity(0.8)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.nameWithAge)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if isMine {
                        Text("This is how others see your profile")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    } else if !profile.country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(profile.country, systemImage: "mappin.and.ellipse")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
                .padding(18)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                if !urls.isEmpty {
                    Button {
                        onOpenGallery(urls, min(photoIndex, urls.count - 1))
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(16)
                    .accessibilityLabel("View photos full screen")
                }
            }
            .overlay(alignment: .top) {
                if superLikedYou {
                    Label("Super Liked you", systemImage: "star.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.blue))
                        .padding(.top, 22)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 14, x: 0, y: 8)
    }

    private func goalCard(_ goal: DatingRelationshipGoal) -> some View {
        HStack(spacing: 14) {
            Text(goal.emoji)
                .font(.system(size: 34))
            VStack(alignment: .leading, spacing: 2) {
                Text("Looking for")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(goal.title)
                    .font(.headline.weight(.bold))
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.pink.opacity(0.08))
        )
    }

    private var interestsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Interests")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                let sharedCount = profile.interests.filter { viewerInterests.contains($0) }.count
                if !isMine, sharedCount > 0 {
                    Text("\(sharedCount) in common")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.pink)
                }
            }
            DatingChipFlowLayout {
                ForEach(profile.interests, id: \.self) { interest in
                    DatingInterestChip(title: interest, isShared: !isMine && viewerInterests.contains(interest))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
    }

    @ViewBuilder
    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("All photos")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(profile.normalizedImageURLs.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            let urls = profile.normalizedImageURLs
            if urls.isEmpty {
                Text("No photos posted yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 6) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                        Button {
                            onOpenGallery(urls, index)
                        } label: {
                            MarketplaceProfileGridTile(
                                media: DateHubPresentationSupport.mediaRecord(for: url),
                                price: nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About \(profile.displayName)")
                .font(.headline.weight(.semibold))
            Text(profile.bio.isEmpty ? "No bio yet." : profile.bio)
                .font(.body)
                .foregroundStyle(profile.bio.isEmpty ? .secondary : .primary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let lookingFor = profile.lookingForSummary {
                        infoChip(lookingFor, systemImage: "heart.fill", tint: .pink)
                    }
                    if !profile.jobTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        infoChip(profile.jobTitle, systemImage: "briefcase.fill", tint: .teal)
                    }
                    if !profile.school.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        infoChip(profile.school, systemImage: "graduationcap.fill", tint: .blue)
                    }
                    if let gender = DatingGender(rawValue: profile.gender.uppercased()) {
                        infoChip(gender.title, systemImage: "person.fill", tint: .purple)
                    }
                    if !profile.country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        infoChip(profile.country, systemImage: "globe", tint: .indigo)
                    }
                    if let joined = profile.relativePostedLabel {
                        infoChip("Joined \(joined)", systemImage: "clock", tint: .orange)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    private func infoChip(_ title: String, systemImage: String, tint: Color) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(tint.opacity(0.12)))
    }
}

extension DatingProfileRecord: Hashable {
    static func == (lhs: DatingProfileRecord, rhs: DatingProfileRecord) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
