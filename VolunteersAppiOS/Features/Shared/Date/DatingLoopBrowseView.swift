import SwiftUI

struct DatingLoopBrowseView: View {
    let user: AppSessionUser
    @Bindable var viewModel: DateHubViewModel
    @Binding var modeRaw: String
    @Binding var selectedMember: DatingProfileRecord?
    let onOpenProfileEditor: () -> Void
    let onOpenMatch: (DatingProfileRecord) -> Void
    let onOpenLikesYou: () -> Void

    @State private var showFilters = false

    private var mode: DatingLoopMode {
        DatingLoopMode(rawValue: modeRaw) ?? .swipe
    }

    private let discoverColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        VStack(spacing: 12) {
            controlsBar

            if !viewModel.hasDatingProfile {
                profileNeededBanner
            }

            if mode != .photos {
                let matches = viewModel.datingMatches
                let likes = viewModel.datingLikesYou
                if !matches.isEmpty || !likes.isEmpty {
                    DatingMatchesStrip(
                        matches: matches,
                        likesYou: likes,
                        onOpenLikesYou: onOpenLikesYou,
                        onOpen: onOpenMatch
                    )
                }
            }

            switch mode {
            case .swipe:
                DatingSwipeDeckView(
                    viewModel: viewModel,
                    onOpenProfile: { selectedMember = $0 },
                    onOpenProfileEditor: onOpenProfileEditor,
                    onOpenFilters: { showFilters = true },
                    onShowList: { modeRaw = DatingLoopMode.people.rawValue }
                )
            case .people:
                peopleContent
            case .photos:
                photosContent
            }
        }
        .sheet(isPresented: $showFilters) {
            DatingLoopFiltersSheet(viewModel: viewModel)
        }
    }

    private var controlsBar: some View {
        HStack(spacing: 10) {
            Picker("Dating Loop view", selection: $modeRaw) {
                ForEach(DatingLoopMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)

            Button {
                showFilters = true
            } label: {
                Image(systemName: viewModel.activeDatingFilterCount > 0
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
                    .font(.title2)
                    .foregroundStyle(.pink)
                    .overlay(alignment: .topTrailing) {
                        if viewModel.activeDatingFilterCount > 0 {
                            Text("\(viewModel.activeDatingFilterCount)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Circle().fill(Color.pink))
                                .offset(x: 6, y: -6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                viewModel.activeDatingFilterCount > 0
                    ? "Filters, \(viewModel.activeDatingFilterCount) active"
                    : "Filters"
            )
        }
    }

    private var profileNeededBanner: some View {
        Button(action: onOpenProfileEditor) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.title2)
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create your dating profile")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Add photos and a bio so you can start liking people.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(12)
            .background(
                LinearGradient(colors: [.pink, .purple.opacity(0.85)], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var peopleContent: some View {
        let profiles = viewModel.filteredDatingProfiles

        return DateHubSharedViews.loopContentCard(tint: .pink) {
            TextField("Search by name, bio, or country", text: Binding(
                get: { viewModel.datingSearchQuery },
                set: { viewModel.updateDatingSearchQuery($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()

            HStack(alignment: .firstTextBaseline) {
                Text("People")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(profiles.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            if viewModel.isLoading && profiles.isEmpty {
                DateDiscoverSkeletonGrid()
            } else if profiles.isEmpty {
                emptyLabel
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(profiles) { profile in
                        profileRow(profile)
                    }
                }
            }
        }
    }

    private var photosContent: some View {
        let tiles = DateHubPresentationSupport.datingPhotoTiles(for: viewModel.filteredDatingProfiles)

        return DateHubSharedViews.loopContentCard(tint: .pink) {
            HStack(alignment: .firstTextBaseline) {
                Text("Photos")
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(tiles.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text("Tap a photo to open that person's profile.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if viewModel.isLoading && tiles.isEmpty {
                DateDiscoverSkeletonGrid()
            } else if tiles.isEmpty {
                emptyLabel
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
    }

    private var emptyLabel: some View {
        Label(
            viewModel.datingProfiles.isEmpty
                ? "No dating profiles found yet."
                : "No profiles match your filters yet.",
            systemImage: "person.2.slash"
        )
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func profileRow(_ profile: DatingProfileRecord) -> some View {
        let isMine = profile.uid == user.uid

        VStack(spacing: 10) {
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
                if viewModel.datingInviteState(for: profile.uid).isAccepted {
                    DatingSendMessageButton { onOpenMatch(profile) }
                } else {
                    DatingLoopInviteActionButton(
                        inviteState: viewModel.datingInviteState(for: profile.uid),
                        isSending: viewModel.isSendingDatingInvitation(to: profile.uid)
                    ) {
                        Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
                    }
                }
            }
        }
    }

    private func inviteBadge(for recipientId: String) -> String? {
        switch viewModel.datingInviteState(for: recipientId) {
        case .none:
            return viewModel.passedDatingProfileIds.contains(recipientId) ? "Passed" : nil
        case .pending:
            return "Liked"
        case .accepted:
            return "Match"
        }
    }
}
