import SwiftUI

struct BlindDateMemberProfileView: View {
    let profile: BlindDateProfileRecord
    let inviteState: BlindDateInviteState
    let isSendingInvite: Bool
    var canSend: Bool = true
    let onSendInvitation: () -> Void
    let onOpenGallery: (_ urls: [String], _ startIndex: Int) -> Void

    init(
        profile: BlindDateProfileRecord,
        inviteState: BlindDateInviteState = .none,
        isSendingInvite: Bool = false,
        canSend: Bool = true,
        onSendInvitation: @escaping () -> Void,
        onOpenGallery: @escaping (_ urls: [String], _ startIndex: Int) -> Void
    ) {
        self.profile = profile
        self.inviteState = inviteState
        self.isSendingInvite = isSendingInvite
        self.canSend = canSend
        self.onSendInvitation = onSendInvitation
        self.onOpenGallery = onOpenGallery
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                profileHeader
                gallerySection
                detailsSection
                BlindDateInviteActionButton(
                    inviteState: inviteState,
                    isSending: isSendingInvite,
                    canSend: canSend,
                    action: onSendInvitation
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(BlindDateTheme.background)
        .toolbarBackground(BlindDateTheme.backgroundTop, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationTitle(profile.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var profileHeader: some View {
        VStack(spacing: 14) {
            Group {
                if let firstPhoto = profile.normalizedMediaURLs.first(where: { !DateHubViewModel.isVideoMediaURL($0) }) {
                    DateHubCachedRemoteImage(urlString: firstPhoto, contentMode: .fill, accessibilityLabel: "\(profile.displayName) photo")
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Color.purple.opacity(0.88), Color.indigo.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(profile.profileInitials)
                            .font(.title.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(Circle())
            .overlay(Circle().stroke(BlindDateTheme.accent, lineWidth: 2))

            VStack(spacing: 6) {
                Text(profile.displayName)
                    .font(.title2.weight(.bold))
                Text("Blind Date profile")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                statChip(value: "\(profile.normalizedMediaURLs.count)", label: "Photos", tint: .purple)
                if let posted = profile.relativePostedLabel {
                    statChip(value: posted, label: "Joined", tint: .indigo)
                }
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
                Text("\(profile.normalizedMediaURLs.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Text("Tap any tile for full-screen photos.")
                .font(.caption)
                .foregroundStyle(.secondary)

            let urls = profile.normalizedMediaURLs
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

            Label(profile.gender.capitalized, systemImage: "person.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.purple)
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

extension BlindDateProfileRecord: Hashable {
    static func == (lhs: BlindDateProfileRecord, rhs: BlindDateProfileRecord) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
