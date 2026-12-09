import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVKit
import FirebaseCore

private struct MindLoomCreatorItem: Identifiable {
    let id: String
    let name: String
    let profileUrl: String?
    let isLive: Bool
}

private enum MindLoomBrand {
    static let gold = Color(red: 1.00, green: 0.70, blue: 0.00)
    static let ink = Color(red: 0.12, green: 0.12, blue: 0.14)
}

private struct MindLoomCreatorThreadRoute: Hashable, Identifiable {
    let authorId: String
    var id: String { authorId }
}

struct MindLoomBlockCandidate: Identifiable {
    let userId: String
    let name: String
    let profileImageUrl: String?
    var id: String { userId }
}

private struct MindLoomFeedMediaRoute: Identifiable {
    let id = UUID()
    let posts: [MindLoomPostRecord]
    let startIndex: Int
    let title: String
}

private struct MindLoomIndexedPost: Identifiable {
    let index: Int
    let post: MindLoomPostRecord
    var id: String { "\(index)-\(post.mindLoomStableRowId)" }
}

private struct MindLoomInlineVideoVisibilitySample: Equatable {
    let postId: String
    let visibleFraction: CGFloat
    let distanceToCenter: CGFloat
}

private struct MindLoomInlineVideoVisibilityPreferenceKey: PreferenceKey {
    static var defaultValue: [MindLoomInlineVideoVisibilitySample] = []

    static func reduce(value: inout [MindLoomInlineVideoVisibilitySample], nextValue: () -> [MindLoomInlineVideoVisibilitySample]) {
        value.append(contentsOf: nextValue())
    }
}

struct MindLoomFeedView: View {
    let user: AppSessionUser
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @Environment(\.liveDeepLinksRoutedByShell) private var liveDeepLinksRoutedByShell
    @StateObject private var viewModel = MindLoomFeedViewModel()
    @StateObject private var mediaSharer = MindLoomMediaShareController()
    @AppStorage("mindloom.feed.scope") private var storedFeedScopeRawValue = MindLoomFeedScope.forYou.rawValue
    @State private var showComposer = false
    @State private var showSearch = false
    @State private var activeCommentsPost: MindLoomPostRecord?
    @State private var activeEditPost: MindLoomPostRecord?
    @State private var editPostText = ""
    @State private var pendingDeletePost: MindLoomPostRecord?
    @State private var activeCreatorThread: MindLoomCreatorThreadRoute?
    @State private var activeMediaRoute: MindLoomFeedMediaRoute?
    @State private var activeInlineVideoPostId: String?
    @State private var activeLikeBurst: MindLoomLikeBurst?
    @State private var showLiveDestination = false
    @State private var activeReportTarget: ContentReportTarget?
    @State private var pendingBlockCandidate: MindLoomBlockCandidate?
    @State private var showCommunityTerms = false
    @State private var openComposerAfterTerms = false

    private var creatorItems: [MindLoomCreatorItem] {
        var seen = Set<String>()
        var liveAuthors = Set<String>()
        var output: [MindLoomCreatorItem] = []
        for post in viewModel.displayedPosts {
            let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !authorId.isEmpty else { continue }
            if post.isLiveSessionPost {
                liveAuthors.insert(authorId)
            }
            guard !seen.contains(authorId) else { continue }
            seen.insert(authorId)
            let cleanName = (post.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines)
            output.append(
                MindLoomCreatorItem(
                    id: authorId,
                    name: cleanName.isEmpty ? "User" : cleanName,
                    profileUrl: post.authorProfileUrl,
                    isLive: false
                )
            )
        }
        return output.map { item in
            MindLoomCreatorItem(
                id: item.id,
                name: item.name,
                profileUrl: item.profileUrl,
                isLive: liveAuthors.contains(item.id)
            )
        }
    }

    private var currentUserProfileUrl: String? {
        viewModel.displayedPosts
            .first(where: { ($0.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == user.uid })?
            .authorProfileUrl
    }

    private var indexedDisplayedPosts: [MindLoomIndexedPost] {
        viewModel.displayedPosts.enumerated().map { entry in
            MindLoomIndexedPost(index: entry.offset, post: entry.element)
        }
    }

    private var storedFeedScope: MindLoomFeedScope {
        MindLoomFeedScope(rawValue: storedFeedScopeRawValue) ?? .forYou
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    if let status = viewModel.statusMessage, !status.isEmpty {
                        statusBanner(status)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                    }

                    feedSection
                }
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .modifier(MindLoomMediaShareAlertModifier(controller: mediaSharer))
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            instagramTopBar
        }
        .sheet(isPresented: $showComposer) {
            NavigationStack {
                MindLoomComposerSheet(
                    user: user,
                    viewModel: viewModel
                ) {
                    showComposer = false
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            NavigationStack {
                MindLoomSearchSheet(
                    viewModel: viewModel,
                    currentUser: user
                )
            }
        }
        .fullScreenCover(item: $activeMediaRoute) { route in
            feedMediaViewer(route)
        }
        .sheet(item: $activeCommentsPost) { post in
            NavigationStack {
                MindLoomCommentsSheet(
                    post: post,
                    comments: viewModel.visibleComments(forPostId: post.id ?? ""),
                    isLoading: viewModel.commentingPostIds.contains(post.id ?? ""),
                    currentUserId: user.uid,
                    isUserBlocked: { viewModel.isBlocked($0) },
                    onReload: {
                        Task { await viewModel.loadComments(for: post) }
                    },
                    onPostComment: { text in
                        await viewModel.postComment(user: user, post: post, text: text)
                    },
                    onDeleteComment: { comment in
                        await viewModel.deleteComment(post: post, comment: comment)
                    },
                    onSubmitReport: { target, reason, details, alsoBlock in
                        await viewModel.submitReport(
                            user: user,
                            target: target,
                            reason: reason,
                            details: details,
                            alsoBlock: alsoBlock
                        )
                    },
                    onBlockUser: { candidate in
                        await viewModel.blockUser(
                            user: user,
                            userId: candidate.userId,
                            name: candidate.name,
                            profileImageUrl: candidate.profileImageUrl
                        )
                    }
                )
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $activeEditPost) { post in
            NavigationStack {
                MindLoomEditPostSheet(
                    text: $editPostText,
                    isSaving: viewModel.updatingPostIds.contains(post.id ?? ""),
                    onCancel: { activeEditPost = nil },
                    onSave: {
                        let postId = post.id ?? ""
                        guard !postId.isEmpty else { return }
                        Task {
                            await viewModel.updatePost(user: user, postId: postId, text: editPostText)
                            await MainActor.run {
                                activeEditPost = nil
                            }
                        }
                    }
                )
            }
        }
        .confirmationDialog(
            "Delete Post",
            isPresented: Binding(
                get: { pendingDeletePost != nil },
                set: { if !$0 { pendingDeletePost = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let postId = pendingDeletePost?.id, !postId.isEmpty else {
                    pendingDeletePost = nil
                    return
                }
                Task {
                    await viewModel.deletePost(user: user, postId: postId)
                    await MainActor.run {
                        pendingDeletePost = nil
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingDeletePost = nil }
        }
        .sheet(item: $activeReportTarget) { target in
            ContentReportSheet(
                target: target,
                isAlreadyBlocked: viewModel.isBlocked(target.reportedUid)
            ) { reason, details, alsoBlock in
                await viewModel.submitReport(
                    user: user,
                    target: target,
                    reason: reason,
                    details: details,
                    alsoBlock: alsoBlock
                )
            }
        }
        .sheet(isPresented: $showCommunityTerms, onDismiss: {
            guard openComposerAfterTerms else { return }
            openComposerAfterTerms = false
            showComposer = CommunityTermsAcceptance.isAccepted(uid: user.uid)
        }) {
            CommunityTermsSheet {
                CommunityTermsAcceptance.accept(uid: user.uid)
            }
        }
        .confirmationDialog(
            "Block \(pendingBlockCandidate?.name ?? "this user")?",
            isPresented: Binding(
                get: { pendingBlockCandidate != nil },
                set: { if !$0 { pendingBlockCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) {
                guard let candidate = pendingBlockCandidate else { return }
                pendingBlockCandidate = nil
                Task {
                    await viewModel.blockUser(
                        user: user,
                        userId: candidate.userId,
                        name: candidate.name,
                        profileImageUrl: candidate.profileImageUrl
                    )
                }
            }
            Button("Cancel", role: .cancel) { pendingBlockCandidate = nil }
        } message: {
            Text("You won't see their posts, comments or live streams, and they can't comment on yours.")
        }
        .task {
            viewModel.selectedScope = storedFeedScope
            viewModel.startObservers(for: user)
            await viewModel.refresh(for: user)
        }
        .refreshable { await viewModel.refresh(for: user) }
        .onChange(of: viewModel.selectedScope) { _, newValue in
            storedFeedScopeRawValue = newValue.rawValue
        }
        .navigationDestination(item: $activeCreatorThread) { route in
            MindLoomProfileView(
                authorId: route.authorId,
                currentUserId: user.uid,
                currentUser: user
            )
        }
        .navigationDestination(isPresented: $showLiveDestination) {
            LiveSessionsView(user: user)
                .onAppear {
                    handlePendingLiveDeepLinkIfNeeded()
                }
        }
        .onReceive(deepLinkManager.$pendingRequest) { _ in
            handlePendingLiveDeepLinkIfNeeded()
        }
        .alert(
            "Error",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .onDisappear {
            viewModel.stopObservers()
            activeInlineVideoPostId = nil
        }
    }

    private func feedMediaViewer(_ route: MindLoomFeedMediaRoute) -> some View {
        MindLoomCreatorMediaViewer(
            posts: route.posts,
            startIndex: route.startIndex,
            creatorName: route.title,
            currentUserId: user.uid,
            currentUser: user,
            likingPostIds: viewModel.likingPostIds,
            commentsForPost: { post in
                let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return viewModel.visibleComments(forPostId: postId)
            },
            isLoadingCommentsForPost: { post in
                let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return viewModel.commentingPostIds.contains(postId)
            },
            onLoadComments: { post in
                await viewModel.loadComments(for: post)
            },
            onToggleLike: { post in
                viewModel.toggleLike(post: post, uid: user.uid)
            },
            onSubmitComment: { post, text in
                await viewModel.postComment(user: user, post: post, text: text)
            },
            onOpenProfile: { selectedAuthorId in
                let cleanAuthorId = selectedAuthorId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanAuthorId.isEmpty else { return }
                activeCreatorThread = MindLoomCreatorThreadRoute(authorId: cleanAuthorId)
            },
            isUserBlocked: { viewModel.isBlocked($0) },
            onDeleteComment: { post, comment in
                await viewModel.deleteComment(post: post, comment: comment)
            },
            onSubmitReport: { target, reason, details, alsoBlock in
                await viewModel.submitReport(
                    user: user,
                    target: target,
                    reason: reason,
                    details: details,
                    alsoBlock: alsoBlock
                )
            },
            onBlockUser: { candidate in
                await viewModel.blockUser(
                    user: user,
                    userId: candidate.userId,
                    name: candidate.name,
                    profileImageUrl: candidate.profileImageUrl
                )
            }
        )
    }

    private func openComposer() {
        if CommunityTermsAcceptance.isAccepted(uid: user.uid) {
            showComposer = true
        } else {
            openComposerAfterTerms = true
            showCommunityTerms = true
        }
    }

    private func openLiveSession(for post: MindLoomPostRecord) {
        guard let sessionId = post.liveSessionPostId else {
            showLiveDestination = true
            return
        }

        let hostId = (post.sourceLiveHostId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        deepLinkManager.openLiveSession(
            sessionId: sessionId,
            hostId: hostId.isEmpty ? nil : hostId,
            accessToken: nil
        )
        guard !liveDeepLinksRoutedByShell else { return }
        showLiveDestination = true
    }

    private func handlePendingLiveDeepLinkIfNeeded() {
        guard !liveDeepLinksRoutedByShell else { return }
        guard let request = deepLinkManager.pendingRequest else { return }
        guard case .liveSession = request.destination else { return }
        showLiveDestination = true
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.35), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func creatorAvatar(
        urlString: String?,
        size: CGFloat = 58,
        ringColor: Color = .clear,
        ringWidth: CGFloat = 0
    ) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Circle()
                        .fill(Color(uiColor: .tertiarySystemFill))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                        )
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(ringColor, lineWidth: ringWidth)
            )
        } else {
            Circle()
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                )
                .overlay(
                    Circle()
                        .stroke(ringColor, lineWidth: ringWidth)
                )
        }
    }

    @ViewBuilder
    private var instagramTopBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")

                HStack(spacing: 8) {
                    BrandSymbolView(
                        assetName: BrandAsset.hubMindLoom,
                        fallbackSystemName: "sparkles.tv",
                        size: 22,
                        useTemplate: true,
                        tint: MindLoomBrand.gold
                    )
                    Text("MindLoom")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    Button {
                        openComposer()
                    } label: {
                        Image(systemName: "plus.app")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Create post")

                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search creators")

                    Button {
                        showLiveDestination = true
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open live sessions")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)

            Rectangle()
                .fill(Color.black.opacity(0.08))
                .frame(height: 0.5)
        }
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private var feedSection: some View {
        VStack(spacing: 0) {
            instagramScopePicker
                .padding(.top, 12)

            instagramStoriesRow
                .padding(.top, 12)

            instagramComposerPrompt
                .padding(.top, 12)

            if viewModel.isLoading && viewModel.posts.isEmpty {
                MindLoomSkeletonFeedView()
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
            } else if viewModel.displayedPosts.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "sparkles.tv")
                        .font(.title2)
                        .foregroundStyle(MindLoomBrand.gold)
                    Text(
                        viewModel.selectedScope == .following
                            ? "No posts yet from people you follow."
                            : "No posts yet. Be the first to share."
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    if viewModel.selectedScope == .following {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                viewModel.selectedScope = .forYou
                            }
                        } label: {
                            Text("Browse For You")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.black)
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                openComposer()
                            } label: {
                                Text("Create")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.black)

                            Button {
                                showSearch = true
                            } label: {
                                Text("Find creators")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 220)
                .padding(.horizontal, 22)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(indexedDisplayedPosts) { item in
                        instagramFeedPost(item.post)
                    }
                }
                .padding(.top, 14)
            }
        }
        .onPreferenceChange(MindLoomInlineVideoVisibilityPreferenceKey.self) { samples in
            guard activeMediaRoute == nil else {
                activeInlineVideoPostId = nil
                return
            }

            let best = samples
                .filter { $0.visibleFraction > 0.35 }
                .sorted { lhs, rhs in
                    if lhs.visibleFraction == rhs.visibleFraction {
                        return lhs.distanceToCenter < rhs.distanceToCenter
                    }
                    return lhs.visibleFraction > rhs.visibleFraction
                }
                .first

            activeInlineVideoPostId = best?.postId
        }
    }

    @ViewBuilder
    private var instagramStoriesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                Button {
                    openComposer()
                } label: {
                    VStack(spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            creatorAvatar(
                                urlString: currentUserProfileUrl,
                                size: 68,
                                ringColor: MindLoomBrand.gold.opacity(0.90),
                                ringWidth: 2.5
                            )

                            Circle()
                                .fill(MindLoomBrand.ink)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Image(systemName: "plus")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                )
                                .offset(x: 2, y: 2)
                        }

                        Text("You")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Create a MindLoom post")

                ForEach(creatorItems) { creator in
                    NavigationLink {
                        MindLoomProfileView(
                            authorId: creator.id,
                            currentUserId: user.uid,
                            currentUser: user
                        )
                    } label: {
                        VStack(spacing: 8) {
                            ZStack(alignment: .bottom) {
                                creatorAvatar(
                                    urlString: creator.profileUrl,
                                    size: 68,
                                    ringColor: creator.isLive ? Color.red.opacity(0.95) : MindLoomBrand.gold.opacity(0.88),
                                    ringWidth: 2.5
                                )
                                if creator.isLive {
                                    Text("LIVE")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.red))
                                        .offset(y: 6)
                                }
                            }

                            Text(creator.id == user.uid ? "Your post" : creator.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(width: 70)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(creator.isLive ? "\(creator.name), live now" : creator.name)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var instagramScopePicker: some View {
        HStack(spacing: 10) {
            ForEach(MindLoomFeedScope.allCases) { scope in
                let isSelected = viewModel.selectedScope == scope
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewModel.selectedScope = scope
                    }
                    MindLoomInteractionHaptics.selection()
                } label: {
                    Text(scope.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? Color.black : Color.black.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var instagramComposerPrompt: some View {
        HStack(spacing: 12) {
            creatorAvatar(
                urlString: currentUserProfileUrl,
                size: 38,
                ringColor: MindLoomBrand.gold.opacity(0.55),
                ringWidth: 1.5
            )

            Button {
                openComposer()
            } label: {
                HStack {
                    Text("Share a thought, clip, or photo…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("Post")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(MindLoomBrand.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemFill))
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Compose a MindLoom post")
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func instagramFeedPost(_ post: MindLoomPostRecord) -> some View {
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasStablePostId = !postId.isEmpty
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isOwner = authorId == user.uid
        let canFollow = !authorId.isEmpty && !isOwner
        let isFollowingAuthor = viewModel.isFollowing(authorId)
        let isFollowUpdating = viewModel.isFollowUpdating(authorId)
        let isLiked = (post.likes ?? []).contains(user.uid)
        let likeCount = (post.likes ?? []).count
        let commentCount = post.commentsCount ?? 0
        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let hasMedia = post.isLiveReplayPost || post.isLiveSessionPost || isImmersiveMediaPost(type: mediaType, mediaUrlText: mediaUrlText)
        let inlineVideoPostId = hasStablePostId ? postId : post.mindLoomStableRowId
        let displayName: String = {
            let cleaned = (post.authorName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "User" : cleaned
        }()
        let handle: String = {
            let normalized = displayName.lowercased().replacingOccurrences(of: " ", with: "")
            if !normalized.isEmpty {
                return "@\(normalized)"
            }
            if !authorId.isEmpty {
                return "@\(authorId.prefix(6))"
            }
            return "@mindloom"
        }()
        let caption = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                NavigationLink {
                    MindLoomProfileView(
                        authorId: authorId,
                        currentUserId: user.uid,
                        currentUser: user
                    )
                } label: {
                    HStack(spacing: 10) {
                        creatorAvatar(
                            urlString: post.authorProfileUrl,
                            size: 38,
                            ringColor: Color.orange.opacity(0.85),
                            ringWidth: 1.8
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("\(handle) • \(relativeFeedTimestamp(for: post))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(authorId.isEmpty)

                Spacer(minLength: 0)

                if canFollow {
                    Button {
                        Task {
                            await viewModel.toggleFollow(authorId: authorId, currentUserId: user.uid)
                        }
                    } label: {
                        Text(isFollowingAuthor ? "Following" : "Follow")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isFollowingAuthor ? Color.primary : Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isFollowingAuthor ? Color.black.opacity(0.06) : Color.black)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isFollowUpdating)
                }

                if isOwner {
                    Menu {
                        Button {
                            editPostText = post.text ?? ""
                            activeEditPost = post
                        } label: {
                            Label("Edit Post", systemImage: "pencil")
                        }

                        Button(role: .destructive) {
                            pendingDeletePost = post
                        } label: {
                            Label("Delete Post", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                    }
                } else if !authorId.isEmpty {
                    Menu {
                        Button {
                            activeReportTarget = ContentReportTarget(
                                kind: .mindLoomPost,
                                reportedUid: authorId,
                                reportedName: displayName,
                                contextLabel: "MindLoom post: \(ContentReportTarget.preview(caption))",
                                contentPath: hasStablePostId ? "users/\(authorId)/jokes/\(postId)" : nil
                            )
                        } label: {
                            Label("Report Post", systemImage: "flag")
                        }

                        Button(role: .destructive) {
                            pendingBlockCandidate = MindLoomBlockCandidate(
                                userId: authorId,
                                name: displayName,
                                profileImageUrl: post.authorProfileUrl
                            )
                        } label: {
                            Label("Block \(displayName)", systemImage: "hand.raised")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("More options for \(displayName)'s post")
                }
            }
            .padding(.horizontal, 16)

            if hasMedia {
                instagramMediaPreview(
                    post: post,
                    postId: inlineVideoPostId,
                    mediaType: mediaType,
                    mediaURL: mediaURL,
                    isInlineVideoActive: activeInlineVideoPostId == inlineVideoPostId,
                    likeBurst: activeLikeBurst?.postId == inlineVideoPostId ? activeLikeBurst : nil,
                    onDoubleTapLike: { handleMediaDoubleTapLike(post, overlayPostId: inlineVideoPostId) },
                    onOpenFullScreen: { openMediaViewer(for: post) }
                )
            } else if !caption.isEmpty {
                instagramTextPreview(caption)
            }

            HStack(spacing: 18) {
                Button {
                    viewModel.toggleLike(post: post, uid: user.uid)
                } label: {
                    instagramFeedActionIcon(
                        systemImage: isLiked ? "heart.fill" : "heart",
                        tint: isLiked ? .pink : .primary
                    )
                }
                .buttonStyle(.plain)
                .disabled(!hasStablePostId || viewModel.likingPostIds.contains(postId))
                .accessibilityLabel(isLiked ? "Unlike post" : "Like post")
                .accessibilityValue("\(likeCount) likes")

                Button {
                    activeCommentsPost = post
                    Task { await viewModel.loadComments(for: post) }
                } label: {
                    instagramFeedActionIcon(systemImage: "text.bubble", tint: .primary)
                }
                .buttonStyle(.plain)
                .disabled(!hasStablePostId)
                .accessibilityLabel("Comments")
                .accessibilityValue("\(commentCount) comments")

                feedShareButton(for: post, postKey: inlineVideoPostId, authorName: displayName)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("\(likeCount) likes")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    if commentCount > 0 {
                        Text("\(commentCount) comments")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if !caption.isEmpty && hasMedia {
                    (
                        Text(displayName)
                            .fontWeight(.semibold)
                        +
                        Text(" \(caption)")
                    )
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                }

                if hasMedia {
                    Button {
                        openMediaViewer(for: post)
                    } label: {
                        Label(
                            (post.isLiveSessionPost || post.isLiveReplayPost) ? "Watch full screen" : "Open full screen",
                            systemImage: "arrow.up.left.and.arrow.down.right"
                        )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 20)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.black.opacity(0.08))
                .frame(height: 0.5)
                .padding(.leading, 66)
        }
    }

    @ViewBuilder
    private func instagramMediaPreview(
        post: MindLoomPostRecord,
        postId: String,
        mediaType: String,
        mediaURL: URL?,
        isInlineVideoActive: Bool,
        likeBurst: MindLoomLikeBurst?,
        onDoubleTapLike: @escaping () -> Void,
        onOpenFullScreen: @escaping () -> Void
    ) -> some View {
        Group {
            // Replay posts go through the session-aware view so viewers outside the replay audience
            // see a private card instead of a Play button the server will reject.
            if post.isLiveReplayPost || post.isLiveSessionPost, let sessionId = post.liveSessionPostId {
                MindLoomLiveSessionMediaView(
                    sessionId: sessionId,
                    title: post.liveBroadcastTitle,
                    shouldPlay: isInlineVideoActive,
                    likeBurst: likeBurst,
                    onDoubleTapLike: onDoubleTapLike,
                    onWatchLive: { openLiveSession(for: post) },
                    onOpenFullScreen: onOpenFullScreen
                )
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: MindLoomInlineVideoVisibilityPreferenceKey.self,
                            value: inlineVideoVisibilitySample(postId: postId, frame: proxy.frame(in: .global))
                        )
                    }
                }
            } else if mediaType == "VIDEO", let mediaURL {
                MindLoomInlineVideoPreview(
                    url: mediaURL,
                    shouldPlay: isInlineVideoActive,
                    likeBurst: likeBurst,
                    onDoubleTapLike: onDoubleTapLike,
                    onOpenFullScreen: onOpenFullScreen
                )
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: MindLoomInlineVideoVisibilityPreferenceKey.self,
                            value: inlineVideoVisibilitySample(postId: postId, frame: proxy.frame(in: .global))
                        )
                    }
                }
            } else {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if mediaType == "IMAGE", let mediaURL {
                            AsyncImage(url: mediaURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFill()
                                case .empty:
                                    ProgressView()
                                        .tint(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.black.opacity(0.18))
                                default:
                                    instagramMediaFallback(mediaType: mediaType)
                                }
                            }
                        } else {
                            instagramMediaFallback(mediaType: mediaType)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: mediaType == "DOCUMENT" ? 220 : 430)
                    .clipped()

                    if mediaType == "DOCUMENT" {
                        Image(systemName: "doc.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(Circle().fill(Color.black.opacity(0.52)))
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }

                    Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.62)))
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .onTapGesture(count: 2, perform: onDoubleTapLike)
                .onTapGesture(perform: onOpenFullScreen)
                .overlay {
                    if let likeBurst {
                        MindLoomLikeBurstOverlay()
                            .id(likeBurst.id)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 16)
                .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 8)
            }
        }
    }

    @ViewBuilder
    private func instagramMediaFallback(mediaType: String) -> some View {
        LinearGradient(
            colors: [
                Color(red: 0.10, green: 0.11, blue: 0.14),
                Color(red: 0.18, green: 0.20, blue: 0.25),
                Color(red: 0.30, green: 0.18, blue: 0.14)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            VStack(spacing: 12) {
                Image(systemName: mediaType == "VIDEO" ? "play.circle.fill" : "doc.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.white.opacity(0.92))
                Text(mediaType == "VIDEO" ? "Tap to open" : "Open document")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
            }
        }
    }

    @ViewBuilder
    private func instagramTextPreview(_ caption: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    MindLoomBrand.gold.opacity(0.28),
                    Color(uiColor: .secondarySystemFill)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "text.quote")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(MindLoomBrand.gold)
                Text(caption)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MindLoomBrand.ink)
                    .lineLimit(5)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 140, maxHeight: 200)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func feedShareButton(for post: MindLoomPostRecord, postKey: String, authorName: String) -> some View {
        if MindLoomMediaShareController.canShareMedia(post) {
            let isPreparing = mediaSharer.isPreparing(postKey)
            Button {
                mediaSharer.share(post: post, postKey: postKey, authorName: authorName)
            } label: {
                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 24, height: 24)
                } else {
                    instagramFeedActionIcon(systemImage: "paperplane", tint: .primary)
                }
            }
            .buttonStyle(.plain)
            .disabled(mediaSharer.isBusy)
            .accessibilityLabel(isPreparing ? "Preparing to share" : "Share")
        } else {
            ShareLink(item: shareText(for: post)) {
                instagramFeedActionIcon(systemImage: "paperplane", tint: .primary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func instagramFeedActionIcon(systemImage: String, tint: Color) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(tint)
    }

    private func relativeFeedTimestamp(for post: MindLoomPostRecord) -> String {
        guard let date = post.timestamp?.dateValue() else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func feedPostIdentity(_ post: MindLoomPostRecord) -> String {
        post.mindLoomStableRowId
    }

    private func openMediaViewer(for post: MindLoomPostRecord) {
        // Live/replay cards must open the live room — the immersive image/video
        // viewer cannot play LIVE_* posts and used to show an empty gradient.
        if post.isLiveSessionPost || post.isLiveReplayPost {
            openLiveSession(for: post)
            return
        }

        activeInlineVideoPostId = nil
        let mediaPosts = viewModel.displayedPosts.filter { candidate in
            let type = (candidate.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let mediaUrl = (candidate.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return isImmersiveMediaPost(type: type, mediaUrlText: mediaUrl)
        }

        let selectedId = feedPostIdentity(post)
        guard let startIndex = mediaPosts.firstIndex(where: { feedPostIdentity($0) == selectedId }) else { return }

        let title = (post.authorName ?? "MindLoom").trimmingCharacters(in: .whitespacesAndNewlines)
        activeMediaRoute = MindLoomFeedMediaRoute(
            posts: mediaPosts,
            startIndex: startIndex,
            title: title.isEmpty ? "MindLoom" : title
        )
    }

    private func handleMediaDoubleTapLike(_ post: MindLoomPostRecord, overlayPostId: String) {
        triggerLikeBurst(for: overlayPostId)
        MindLoomInteractionHaptics.like()

        guard !(post.likes ?? []).contains(user.uid) else { return }
        viewModel.toggleLike(post: post, uid: user.uid)
    }

    private func triggerLikeBurst(for postId: String) {
        let burst = MindLoomLikeBurst(postId: postId)
        activeLikeBurst = burst

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 720_000_000)
            if activeLikeBurst?.id == burst.id {
                activeLikeBurst = nil
            }
        }
    }

    private func inlineVideoVisibilitySample(postId: String, frame: CGRect) -> [MindLoomInlineVideoVisibilitySample] {
        guard frame.height > 0 else { return [] }
        let screenBounds = UIScreen.main.bounds
        let visibleTop = max(frame.minY, screenBounds.minY)
        let visibleBottom = min(frame.maxY, screenBounds.maxY)
        let visibleHeight = max(0, visibleBottom - visibleTop)
        let visibleFraction = visibleHeight / frame.height
        guard visibleFraction > 0 else { return [] }

        return [
            MindLoomInlineVideoVisibilitySample(
                postId: postId,
                visibleFraction: visibleFraction,
                distanceToCenter: abs(frame.midY - screenBounds.midY)
            )
        ]
    }

    private func isImmersiveMediaPost(type: String, mediaUrlText: String) -> Bool {
        let normalizedType = type.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !mediaUrlText.isEmpty else { return false }
        return normalizedType == "IMAGE" || normalizedType == "VIDEO" || normalizedType == "DOCUMENT"
    }

    private func shareText(for post: MindLoomPostRecord) -> String {
        let author = (post.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = text.isEmpty ? "Check out \(author) on MindLoom." : "\(author): \(text)"
        guard let link = post.liveShareLink else { return base }
        return "\(base)\n\(link.absoluteString)"
    }
}

private struct MindLoomPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(
                .interactiveSpring(response: 0.20, dampingFraction: 0.70, blendDuration: 0.10),
                value: configuration.isPressed
            )
    }
}

struct MindLoomInlineVideoPreview: View {
    let url: URL
    let shouldPlay: Bool
    let likeBurst: MindLoomLikeBurst?
    let onDoubleTapLike: () -> Void
    let onOpenFullScreen: () -> Void
    @State private var player: AVPlayer
    @State private var isMuted = true

    init(
        url: URL,
        shouldPlay: Bool,
        likeBurst: MindLoomLikeBurst?,
        onDoubleTapLike: @escaping () -> Void,
        onOpenFullScreen: @escaping () -> Void
    ) {
        self.url = url
        self.shouldPlay = shouldPlay
        self.likeBurst = likeBurst
        self.onDoubleTapLike = onDoubleTapLike
        self.onOpenFullScreen = onOpenFullScreen
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            MindLoomVideoPlayerLayerView(
                player: player,
                videoGravity: .resizeAspectFill
            )
            .overlay(
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.08), Color.black.opacity(0.34)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .allowsHitTesting(false)

            VStack {
                Spacer()
                HStack {
                    Button {
                        isMuted.toggle()
                    } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(0.56)))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.62)))
                }
                .padding(14)
            }

            if let likeBurst {
                MindLoomLikeBurstOverlay()
                    .id(likeBurst.id)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 430)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(count: 2, perform: onDoubleTapLike)
        .onTapGesture(perform: onOpenFullScreen)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 8)
        .onAppear {
            MindLoomVideoAudioSessionCoordinator.activatePlayback()
            player.isMuted = isMuted
            player.actionAtItemEnd = .none
            if shouldPlay {
                player.play()
            } else {
                player.pause()
            }
        }
        .onChange(of: isMuted) { _, newValue in
            player.isMuted = newValue
        }
        .onChange(of: shouldPlay) { _, newValue in
            if newValue {
                player.play()
            } else {
                player.pause()
                player.seek(to: .zero)
            }
        }
        .onDisappear {
            player.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let item = note.object as? AVPlayerItem else { return }
            guard item == player.currentItem else { return }
            player.seek(to: .zero)
            if shouldPlay {
                player.play()
            }
        }
    }
}

private struct MindLoomSearchSheet: View {
    @ObservedObject var viewModel: MindLoomFeedViewModel
    let currentUser: AppSessionUser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                MindLoomCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Search Creators")
                                .font(.headline.weight(.semibold))
                            Spacer()
                            if viewModel.isSearchingCreators {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search name or username", text: $viewModel.creatorSearchQuery)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        Text("Type at least 2 characters to search the full member directory.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                MindLoomCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Results")
                            .font(.headline.weight(.semibold))

                        if viewModel.displayedCreatorSearchResults.isEmpty {
                            Text(
                                viewModel.creatorSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? "Creators from your feed appear here."
                                    : "No creators found."
                            )
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(viewModel.displayedCreatorSearchResults) { creator in
                                    NavigationLink {
                                        MindLoomProfileView(
                                            authorId: creator.uid,
                                            currentUserId: currentUser.uid,
                                            currentUser: currentUser
                                        )
                                    } label: {
                                        HStack(spacing: 10) {
                                            creatorAvatar(urlString: creator.profileImageUrl)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(creator.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                Text(creator.displayHandle)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(12)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.blue.opacity(0.06))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(Color.blue.opacity(0.18), lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .onChange(of: viewModel.creatorSearchQuery) { _, _ in
            viewModel.scheduleCreatorSearch()
        }
        .onDisappear {
            viewModel.resetCreatorSearch()
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Back")
            }
        }
    }

    @ViewBuilder
    private func creatorAvatar(urlString: String?) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Circle()
                        .fill(Color(.tertiarySystemFill))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.secondary)
                        )
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
        } else {
            Circle()
                .fill(Color(.tertiarySystemFill))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                )
        }
    }
}

struct MindLoomCommentsSheet: View {
    let post: MindLoomPostRecord
    let comments: [MindLoomCommentRecord]
    let isLoading: Bool
    let currentUserId: String
    let isUserBlocked: (String) -> Bool
    let onReload: () -> Void
    let onPostComment: (String) async -> Void
    let onDeleteComment: (MindLoomCommentRecord) async -> Void
    let onSubmitReport: (ContentReportTarget, ContentReportReason, String, Bool) async -> Bool
    let onBlockUser: (MindLoomBlockCandidate) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var commentText = ""
    @State private var isSubmittingComment = false
    @State private var reportTarget: ContentReportTarget?
    @State private var pendingBlock: MindLoomBlockCandidate?
    @State private var pendingDeleteComment: MindLoomCommentRecord?
    @State private var showTerms = false
    @State private var pendingCommentAfterTerms: String?

    private var postAuthorId: String {
        (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var postMediaSummary: (title: String, systemImage: String) {
        switch (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "IMAGE": return ("Photo post", "photo")
        case "VIDEO": return ("Video post", "video")
        case "DOCUMENT": return ("Document post", "doc.text")
        case "LIVE_REPLAY", "LIVE_SESSION": return ("Live video post", "dot.radiowaves.left.and.right")
        default: return ("No caption", "text.bubble")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    MindLoomCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Post")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                                Text(text)
                                    .font(.body)
                            } else {
                                Label(postMediaSummary.title, systemImage: postMediaSummary.systemImage)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    MindLoomCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Comments")
                                    .font(.headline.weight(.semibold))
                                Spacer()
                                if isLoading {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }

                            if comments.isEmpty && !isLoading {
                                Text("No comments yet. Be the first.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 120)
                            } else {
                                LazyVStack(spacing: 10) {
                                    ForEach(comments) { comment in
                                        commentRow(comment)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)

            commentComposerBar
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Back")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reload") { onReload() }
            }
        }
        .sheet(item: $reportTarget) { target in
            ContentReportSheet(
                target: target,
                isAlreadyBlocked: isUserBlocked(target.reportedUid)
            ) { reason, details, alsoBlock in
                await onSubmitReport(target, reason, details, alsoBlock)
            }
        }
        .sheet(isPresented: $showTerms, onDismiss: {
            guard let text = pendingCommentAfterTerms?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty,
                  CommunityTermsAcceptance.isAccepted(uid: currentUserId) else {
                pendingCommentAfterTerms = nil
                return
            }
            pendingCommentAfterTerms = nil
            commentText = ""
            Task {
                isSubmittingComment = true
                await onPostComment(text)
                isSubmittingComment = false
            }
        }) {
            CommunityTermsSheet {
                CommunityTermsAcceptance.accept(uid: currentUserId)
            }
        }
        .confirmationDialog(
            "Block \(pendingBlock?.name ?? "this user")?",
            isPresented: Binding(
                get: { pendingBlock != nil },
                set: { if !$0 { pendingBlock = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) {
                guard let candidate = pendingBlock else { return }
                pendingBlock = nil
                Task { await onBlockUser(candidate) }
            }
            Button("Cancel", role: .cancel) { pendingBlock = nil }
        } message: {
            Text("You won't see their posts, comments or live streams, and they can't comment on yours.")
        }
        .confirmationDialog(
            "Delete this comment?",
            isPresented: Binding(
                get: { pendingDeleteComment != nil },
                set: { if !$0 { pendingDeleteComment = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let comment = pendingDeleteComment else { return }
                pendingDeleteComment = nil
                Task { await onDeleteComment(comment) }
            }
            Button("Cancel", role: .cancel) { pendingDeleteComment = nil }
        }
    }

    @ViewBuilder
    private func commentActionsMenu(_ comment: MindLoomCommentRecord) -> some View {
        let authorId = (comment.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let commentId = (comment.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isPersisted = !commentId.isEmpty && !commentId.hasPrefix("local-")
        let isOwnComment = authorId == currentUserId
        let canDelete = isPersisted && (isOwnComment || postAuthorId == currentUserId)
        let canReport = isPersisted && !authorId.isEmpty && !isOwnComment
        let authorName: String = {
            let clean = (comment.authorName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "User" : clean
        }()

        if canDelete || canReport {
            Menu {
                if canReport {
                    Button {
                        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        reportTarget = ContentReportTarget(
                            kind: .mindLoomComment,
                            reportedUid: authorId,
                            reportedName: authorName,
                            contextLabel: "MindLoom comment: \(ContentReportTarget.preview(comment.text))",
                            contentPath: "users/\(postAuthorId)/jokes/\(postId)/comments/\(commentId)"
                        )
                    } label: {
                        Label("Report Comment", systemImage: "flag")
                    }
                    if !isUserBlocked(authorId) {
                        Button(role: .destructive) {
                            pendingBlock = MindLoomBlockCandidate(
                                userId: authorId,
                                name: authorName,
                                profileImageUrl: comment.authorProfileUrl
                            )
                        } label: {
                            Label("Block \(authorName)", systemImage: "hand.raised")
                        }
                    }
                }
                if canDelete {
                    Button(role: .destructive) {
                        pendingDeleteComment = comment
                    } label: {
                        Label("Delete Comment", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Comment options")
        }
    }

    @ViewBuilder
    private func commentRow(_ comment: MindLoomCommentRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text((comment.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "User" : (comment.authorName ?? "User"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let ts = comment.timestamp?.dateValue() {
                    Text(ts.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                commentActionsMenu(comment)
            }

            Text(comment.text ?? "")
                .font(.body)
                .foregroundStyle(.primary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var commentComposerBar: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Add a comment...", text: $commentText, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                Button {
                    let text = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    guard CommunityTermsAcceptance.isAccepted(uid: currentUserId) else {
                        pendingCommentAfterTerms = text
                        showTerms = true
                        return
                    }
                    commentText = ""
                    Task {
                        isSubmittingComment = true
                        await onPostComment(text)
                        isSubmittingComment = false
                    }
                } label: {
                    if isSubmittingComment {
                        ProgressView()
                            .tint(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.blue))
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.blue))
                    }
                }
                .buttonStyle(.plain)
                .disabled(commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingComment)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial).opacity(0.55)
                Rectangle().fill(Color(.systemGroupedBackground).opacity(0.35))
            }
        )
    }
}

private struct MindLoomEditPostSheet: View {
    @Binding var text: String
    let isSaving: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        Form {
            Section("Edit Post") {
                TextField("Update text content", text: $text, axis: .vertical)
                    .lineLimit(6...10)
            }
        }
        .navigationTitle("Edit Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    onCancel()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Cancel")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Save") { onSave() }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
        }
    }
}

private struct MindLoomComposerSheet: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: MindLoomFeedViewModel
    let onClose: () -> Void

    @State private var selectedImageItem: PhotosPickerItem?
    @State private var selectedVideoItem: PhotosPickerItem?
    @State private var showDocumentPicker = false
    @State private var selectedAttachment: CommunityAttachmentDraft?

    private var canPost: Bool {
        (!viewModel.postText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedAttachment != nil)
            && !viewModel.isPosting
    }

    private var composerFieldTitle: String {
        selectedAttachment == nil ? "What's on your mind?" : "Caption"
    }

    private var composerFieldPlaceholder: String {
        switch selectedAttachment?.type {
        case .image: return "Say something about this photo..."
        case .video: return "Say something about this video..."
        case .document: return "Tell people what this document is about..."
        case nil: return "Share a thought..."
        }
    }

    private var postingProgressText: String {
        switch selectedAttachment?.type {
        case .image: return "Uploading photo..."
        case .video: return "Uploading video..."
        case .document: return "Uploading document..."
        case nil: return "Posting..."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MindLoomCard {
                    OutlinedFieldLike(
                        text: $viewModel.postText,
                        title: composerFieldTitle,
                        placeholder: composerFieldPlaceholder
                    )
                }

                if let selectedAttachment {
                    MindLoomCard {
                        attachmentPreviewCard(selectedAttachment)
                    }
                }

                MindLoomCard {
                    mediaButtons
                }

                Button {
                    Task {
                        let created = await viewModel.createPost(user: user, attachment: selectedAttachment)
                        if created {
                            selectedAttachment = nil
                            selectedImageItem = nil
                            selectedVideoItem = nil
                            onClose()
                        }
                    }
                } label: {
                    if viewModel.isPosting {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.white)
                            Text(postingProgressText)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    } else {
                        Text("Post")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(!canPost)
            }
            .padding(16)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Create Post")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("Close")
            }
        }
        .onChange(of: selectedImageItem) { newValue in
            guard let newValue else { return }
            selectedImageItem = nil
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self) {
                    selectedAttachment = makeComposerImageAttachment(
                        data: data,
                        fileName: "mindloom_image_\(Int(Date().timeIntervalSince1970)).jpg"
                    )
                    selectedVideoItem = nil
                }
            }
        }
        .onChange(of: selectedVideoItem) { newValue in
            guard let newValue else { return }
            selectedVideoItem = nil
            Task {
                if let movie = try? await newValue.loadTransferable(type: PhotosPickerMovie.self),
                   let draft = try? CommunityAttachmentDraft.makeVideoDraftForFileUpload(
                    copyingFrom: movie.url,
                    logicalFileName: "mindloom_video_\(Int(Date().timeIntervalSince1970)).mp4"
                   ) {
                    selectedAttachment = draft
                    selectedImageItem = nil
                } else if let data = try? await newValue.loadTransferable(type: Data.self), !data.isEmpty {
                    selectedAttachment = CommunityAttachmentDraft(
                        type: .video,
                        data: data,
                        fileName: "mindloom_video_\(Int(Date().timeIntervalSince1970)).mp4",
                        contentType: "video/mp4"
                    )
                    selectedImageItem = nil
                }
            }
        }
        .fileImporter(
            isPresented: $showDocumentPicker,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let granted = url.startAccessingSecurityScopedResource()
            defer {
                if granted { url.stopAccessingSecurityScopedResource() }
            }

            do {
                let data = try Data(contentsOf: url)
                selectedAttachment = CommunityAttachmentDraft(
                    type: .document,
                    data: data,
                    fileName: url.lastPathComponent,
                    contentType: "application/pdf"
                )
                selectedImageItem = nil
                selectedVideoItem = nil
            } catch {
                viewModel.errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    @ViewBuilder
    private var mediaButtons: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(selectedAttachment == nil ? "Add to your post" : "Replace attachment")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                PhotosPicker(selection: $selectedImageItem, matching: .images) {
                    mediaPickerTile(title: "Photo", systemImage: "photo", isSelected: selectedAttachment?.type == .image)
                }
                .buttonStyle(.plain)

                PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                    mediaPickerTile(title: "Video", systemImage: "video", isSelected: selectedAttachment?.type == .video)
                }
                .buttonStyle(.plain)

                Button {
                    showDocumentPicker = true
                } label: {
                    mediaPickerTile(title: "Document", systemImage: "doc.text", isSelected: selectedAttachment?.type == .document)
                }
                .buttonStyle(.plain)
            }
            .disabled(viewModel.isPosting)
        }
    }

    private func mediaPickerTile(title: String, systemImage: String, isSelected: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.accentColor.opacity(0.12))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Attach \(title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func attachmentPreviewCard(_ attachment: CommunityAttachmentDraft) -> some View {
        ZStack(alignment: .topTrailing) {
            attachmentPreview(attachment)

            Button {
                if let temp = attachment.uploadSourceFileURL {
                    try? FileManager.default.removeItem(at: temp)
                }
                selectedAttachment = nil
                selectedImageItem = nil
                selectedVideoItem = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.72), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel("Remove attachment")
        }
    }

    @ViewBuilder
    private func attachmentPreview(_ attachment: CommunityAttachmentDraft) -> some View {
        switch attachment.type {
        case .image:
            if let image = UIImage(data: attachment.data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 200)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        case .video:
            VStack(alignment: .leading, spacing: 10) {
                MindLoomComposerVideoThumbnail(fileURL: attachment.uploadSourceFileURL)
                attachmentInfoRow(
                    title: "Video",
                    systemImage: "video.fill",
                    detail: attachmentSizeText(attachment)
                )
            }
        case .document:
            HStack(spacing: 12) {
                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                    .frame(width: 52, height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.red.opacity(0.12))
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text(attachment.fileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(["PDF", attachmentSizeText(attachment)].compactMap { $0 }.joined(separator: " • "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 28)
            }
        }
    }

    private func attachmentInfoRow(title: String, systemImage: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func attachmentSizeText(_ attachment: CommunityAttachmentDraft) -> String? {
        let bytes: Int
        if let url = attachment.uploadSourceFileURL,
           let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            bytes = fileSize
        } else {
            bytes = attachment.data.count
        }
        guard bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func makeComposerImageAttachment(data: Data, fileName: String) -> CommunityAttachmentDraft {
        let normalizedData: Data
        if let image = UIImage(data: data),
           let jpeg = image.jpegData(compressionQuality: 0.82) {
            normalizedData = jpeg
        } else {
            normalizedData = data
        }

        return CommunityAttachmentDraft(
            type: .image,
            data: normalizedData,
            fileName: fileName,
            contentType: "image/jpeg"
        )
    }
}

private struct MindLoomComposerVideoThumbnail: View {
    let fileURL: URL?
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack {
            Color.black
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            }
            Image(systemName: "play.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.35), radius: 8)
        }
        .frame(height: 200)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: fileURL) {
            thumbnail = await Self.makeThumbnail(fileURL)
        }
    }

    private static func makeThumbnail(_ fileURL: URL?) async -> UIImage? {
        guard let fileURL else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: fileURL))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 900, height: 900)
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: frame.image)
    }
}

private struct OutlinedFieldLike: View {
    @Binding var text: String
    let title: String
    var placeholder: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(6...10)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
        }
    }
}

private struct MindLoomCard<Content: View>: View {
    @ViewBuilder private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
    }
}

private struct MindLoomSkeletonFeedView: View {
    @State private var isAnimating = false

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                skeletonCard
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(uiColor: .tertiarySystemFill))
                        .frame(width: 140, height: 12)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(uiColor: .quaternarySystemFill))
                        .frame(width: 90, height: 10)
                }

                Spacer(minLength: 0)
            }

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(height: 180)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(uiColor: .quaternarySystemFill))
                    .frame(width: 220, height: 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(uiColor: .secondarySystemFill))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 18, style: .continuous)))
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.35),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
    }
}
