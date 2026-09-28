import SwiftUI

struct DatingLoopBrowseView: View {
    let user: AppSessionUser
    @Bindable var viewModel: DateHubViewModel
    @Binding var feedLayoutRaw: String
    @Binding var selectedMember: DatingProfileRecord?
    @Binding var photoGallery: DatePhotoGalleryContext?
    let onOpenProfileEditor: () -> Void

    private var feedLayout: DateFeedLayout {
        DateFeedLayout(rawValue: feedLayoutRaw) ?? .browse
    }

    private let discoverColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    private var totalMediaCount: Int {
        viewModel.filteredDatingProfiles.reduce(0) { $0 + $1.imageUrls.count }
    }

    var body: some View {
        let profiles = viewModel.filteredDatingProfiles
        let discoverTiles = DateHubPresentationSupport.datingPhotoTiles(for: profiles)

        DateHubSharedViews.loopContentCard(tint: .pink) {
            TextField("Search by name, bio, or country", text: Binding(
                get: { viewModel.datingSearchQuery },
                set: { viewModel.updateDatingSearchQuery($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()

            filterChips

            if !viewModel.datingCountryFilterOptions.isEmpty {
                countryChips
            }

            HStack(alignment: .firstTextBaseline) {
                Text(feedLayout == .browse ? "People" : "Discover")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text(feedLayout == .browse ? "\(profiles.count)" : "\(discoverTiles.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if !profiles.isEmpty {
                Text(
                    feedLayout == .browse
                        ? "\(profiles.count) members • \(totalMediaCount) photos. Tap someone to open their profile."
                        : "Browse every photo in Dating Loop. Tap a tile to open that member's profile."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Picker("Dating browse", selection: $feedLayoutRaw) {
                ForEach(DateFeedLayout.allCases) { layout in
                    Text(layout.tabTitle(forBlindDate: false)).tag(layout.rawValue)
                }
            }
            .pickerStyle(.segmented)

            if !viewModel.hasDatingProfile {
                Button("Create your profile first", action: onOpenProfileEditor)
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
            }

            if viewModel.isLoading && profiles.isEmpty {
                DateDiscoverSkeletonGrid()
            } else if profiles.isEmpty {
                Label(
                    viewModel.datingProfiles.isEmpty
                        ? "No dating profiles found yet."
                        : "No profiles match your filters yet.",
                    systemImage: "person.2.slash"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            } else if feedLayout == .discover {
                discoverGrid(tiles: discoverTiles)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(profiles) { profile in
                        profileCard(profile)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BlindGenderFilter.allCases) { filter in
                    Button(filter.rawValue) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.updateDatingGenderFilter(filter)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(viewModel.datingGenderFilter == filter ? Color.pink.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                    )
                    .foregroundStyle(viewModel.datingGenderFilter == filter ? Color.pink : Color.secondary)
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.updateDatingRequiresPhotos(!viewModel.datingRequiresPhotos)
                } label: {
                    Text("Has photos")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(viewModel.datingRequiresPhotos ? Color.pink.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                        )
                        .foregroundStyle(viewModel.datingRequiresPhotos ? Color.pink : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var countryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button("All countries") {
                    viewModel.updateDatingCountryFilter("")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(viewModel.datingCountryFilter.isEmpty ? Color.pink.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                )
                .foregroundStyle(viewModel.datingCountryFilter.isEmpty ? Color.pink : Color.secondary)
                .buttonStyle(.plain)

                ForEach(viewModel.datingCountryFilterOptions, id: \.self) { country in
                    Button(country) {
                        viewModel.updateDatingCountryFilter(country)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(viewModel.datingCountryFilter == country ? Color.pink.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                    )
                    .foregroundStyle(viewModel.datingCountryFilter == country ? Color.pink : Color.secondary)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func discoverGrid(tiles: [DatingPhotoTile]) -> some View {
        if tiles.isEmpty {
            Text("No photos to discover yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: discoverColumns, spacing: 6) {
                ForEach(tiles) { tile in
                    Button {
                        selectedMember = tile.profile
                    } label: {
                        DatePhotoDiscoverTile(
                            imageURL: tile.imageURL,
                            name: tile.profile.displayName,
                            accent: .pink
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func profileCard(_ profile: DatingProfileRecord) -> some View {
        let isMine = profile.uid == user.uid
        let urls = profile.normalizedImageURLs
        let previewURLs = Array(urls.prefix(6))
        let remaining = max(0, urls.count - previewURLs.count)

        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                DatingMemberProfileView(
                    user: user,
                    profile: profile,
                    inviteState: viewModel.datingInviteState(for: profile.uid),
                    isSendingInvite: viewModel.isSendingDatingInvitation(to: profile.uid),
                    isBlocked: viewModel.isBlockedDatingProfile(profile.uid),
                    onSendChatInvitation: {
                        Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
                    },
                    onBlockUser: {
                        Task { await viewModel.blockDatingProfile(profile) }
                    },
                    onOpenGallery: { galleryURLs, index in
                        photoGallery = DatePhotoGalleryContext(
                            urls: galleryURLs,
                            startIndex: index,
                            title: profile.displayName
                        )
                    }
                )
            } label: {
                profileHeader(profile, isMine: isMine)
            }
            .buttonStyle(.plain)

            if !previewURLs.isEmpty {
                LazyVGrid(columns: discoverColumns, spacing: 6) {
                    ForEach(Array(previewURLs.enumerated()), id: \.offset) { index, url in
                        Button {
                            photoGallery = DatePhotoGalleryContext(
                                urls: urls,
                                startIndex: index,
                                title: profile.displayName
                            )
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MarketplaceProfileGridTile(
                                    media: DateHubPresentationSupport.mediaRecord(for: url),
                                    price: nil
                                )
                                if index == previewURLs.count - 1, remaining > 0 {
                                    Text("+\(remaining)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                selectedMember = profile
            } label: {
                DatingCompactProfileCard(
                    profile: profile,
                    isMine: isMine,
                    badge: isMine ? "You" : inviteBadge(for: profile.uid)
                )
            }
            .buttonStyle(.plain)

            if !isMine {
                DatingLoopInviteActionButton(
                    inviteState: viewModel.datingInviteState(for: profile.uid),
                    isSending: viewModel.isSendingDatingInvitation(to: profile.uid)
                ) {
                    Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.62))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.pink.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func profileHeader(_ profile: DatingProfileRecord, isMine: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.pink.opacity(0.85), Color.purple.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(profile.profileInitials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayName)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(profile.normalizedImageURLs.count) photos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if isMine {
                Text("You")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.pink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.pink.opacity(0.12)))
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    private func inviteBadge(for recipientId: String) -> String {
        switch viewModel.datingInviteState(for: recipientId) {
        case .none:
            return "Featured"
        case .pending:
            return "Invited"
        case .accepted:
            return "Connected"
        }
    }
}
