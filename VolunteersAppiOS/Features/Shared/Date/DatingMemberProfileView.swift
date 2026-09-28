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

    @State private var showBlockConfirm = false

    private var isMine: Bool { profile.uid == user.uid }
    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                profileHeader
                gallerySection
                detailsSection
                if !isMine {
                    inviteSection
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
            DatingLoopInviteActionButton(
                inviteState: inviteState,
                isSending: isSendingInvite,
                action: onSendChatInvitation
            )

            if inviteState.isPending {
                Text("They'll see your invitation in Social Inbox.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if inviteState.isAccepted {
                Text("You're connected. Open Social Inbox to continue the conversation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var profileHeader: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.pink.opacity(0.88), Color.purple.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                Text(profile.profileInitials)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 6) {
                Text(profile.displayName)
                    .font(.title2.weight(.bold))
                Text(isMine ? "Your dating profile" : "Dating Loop member")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                statChip(value: "\(profile.normalizedImageURLs.count)", label: "Photos", tint: .pink)
                statChip(value: profile.gender.capitalized, label: "Gender", tint: .purple)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Photo Gallery")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(profile.normalizedImageURLs.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text("Tap any tile for full-screen photos.")
                .font(.caption)
                .foregroundStyle(.secondary)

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
        VStack(alignment: .leading, spacing: 10) {
            Text("About")
                .font(.headline.weight(.semibold))
            Text(profile.bio.isEmpty ? "No bio yet." : profile.bio)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Label("Looking for \(profile.lookingFor.capitalized)", systemImage: "heart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                if !profile.country.isEmpty {
                    Label(profile.country, systemImage: "globe")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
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

    @ViewBuilder
    private func statChip(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.10))
        )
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
