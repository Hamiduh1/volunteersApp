import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import AVKit
import FirebaseCore

private struct MindLoomCreatorItem: Identifiable {
    let id: String
    let name: String
    let profileUrl: String?
}

private struct MindLoomCreatorThreadRoute: Hashable, Identifiable {
    let authorId: String
    var id: String { authorId }
}

struct MindLoomFeedView: View {
    let user: AppSessionUser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var viewModel = MindLoomFeedViewModel()
    @State private var showComposer = false
    @State private var showSearch = false
    @State private var bookmarkedPostIds: Set<String> = []
    @State private var activeFeedIndex = 0
    @State private var activeCommentsPost: MindLoomPostRecord?
    @State private var activeEditPost: MindLoomPostRecord?
    @State private var editPostText = ""
    @State private var pendingDeletePost: MindLoomPostRecord?
    @State private var activeCreatorThread: MindLoomCreatorThreadRoute?
    @State private var showLivePrep = false
    @State private var showLiveDestination = false
    @State private var quickCommentDrafts: [String: String] = [:]
    @State private var postingQuickCommentIds: Set<String> = []

    private var creatorItems: [MindLoomCreatorItem] {
        var seen = Set<String>()
        var output: [MindLoomCreatorItem] = []
        for post in viewModel.posts {
            let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !authorId.isEmpty, !seen.contains(authorId) else { continue }
            seen.insert(authorId)
            let cleanName = (post.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines)
            output.append(
                MindLoomCreatorItem(
                    id: authorId,
                    name: cleanName.isEmpty ? "User" : cleanName,
                    profileUrl: post.authorProfileUrl
                )
            )
        }
        return output
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [
                        Color.black,
                        Color(red: 0.03, green: 0.05, blue: 0.10)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                feedSection
                    .blur(radius: showLivePrep ? 12 : 0)
                    .animation(.easeInOut(duration: 0.22), value: showLivePrep)

                VStack(spacing: 0) {
                    floatingTopChrome(
                        topInset: proxy.safeAreaInsets.top,
                        onBack: { dismiss() }
                    )
                    .frame(maxWidth: .infinity)

                    Spacer(minLength: 0)

                    if let status = viewModel.statusMessage, !status.isEmpty {
                        statusBanner(status)
                            .padding(.horizontal, 14)
                            .padding(.bottom, max(proxy.safeAreaInsets.bottom, 14))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .ignoresSafeArea(edges: .top)

                if showLivePrep {
                    livePrepPane(
                        topInset: proxy.safeAreaInsets.top,
                        bottomInset: proxy.safeAreaInsets.bottom
                    )
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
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
                    creators: creatorItems,
                    currentUser: user
                )
            }
        }
        .sheet(item: $activeCommentsPost) { post in
            NavigationStack {
                MindLoomCommentsSheet(
                    post: post,
                    comments: viewModel.commentsByPostId[post.id ?? ""] ?? [],
                    isLoading: viewModel.commentingPostIds.contains(post.id ?? ""),
                    onReload: {
                        Task { await viewModel.loadComments(for: post) }
                    },
                    onPostComment: { text in
                        await viewModel.postComment(user: user, post: post, text: text)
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
                            activeEditPost = nil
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
                    pendingDeletePost = nil
                }
            }
            Button("Cancel", role: .cancel) { pendingDeletePost = nil }
        }
        .task { await viewModel.refresh(for: user) }
        .refreshable { await viewModel.refresh(for: user) }
        .navigationDestination(item: $activeCreatorThread) { route in
            MindLoomProfileView(
                authorId: route.authorId,
                currentUserId: user.uid,
                currentUser: user
            )
        }
        .navigationDestination(isPresented: $showLiveDestination) {
            LiveSessionsView(user: user)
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
        .onChange(of: viewModel.selectedScope) { _ in
            activeFeedIndex = 0
        }
        .onChange(of: viewModel.displayedPosts.count) { newCount in
            guard newCount > 0 else {
                activeFeedIndex = 0
                return
            }
            if activeFeedIndex >= newCount {
                activeFeedIndex = max(0, newCount - 1)
            }
        }
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.86))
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
                        .fill(Color.white.opacity(0.12))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.white.opacity(0.75))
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
                .fill(Color.white.opacity(0.12))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundStyle(.white.opacity(0.75))
                )
                .overlay(
                    Circle()
                        .stroke(ringColor, lineWidth: ringWidth)
                )
        }
    }

    @ViewBuilder
    private func floatingTopChrome(
        topInset: CGFloat,
        onBack: @escaping () -> Void
    ) -> some View {
        let innerHPadding: CGFloat = 12

        return VStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 0) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(MindLoomPressableButtonStyle())
                .accessibilityLabel("Back")

                Spacer(minLength: 8)

                VStack(alignment: .center, spacing: 0) {
                    Text("MindLoom")
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)

                    Text("Create. Watch. Connect.")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)

                Spacer(minLength: 8)

                Color.clear
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }

            topActionRow

            if !creatorItems.isEmpty {
                creatorStrip
            }

            scopeOverlayRow
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, topInset)
        .padding(.horizontal, innerHPadding)
        .padding(.bottom, 8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(0.34)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.12))
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 4, x: 0, y: 2)
    }

    @ViewBuilder
    private var creatorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(creatorItems) { creator in
                    NavigationLink {
                        MindLoomProfileView(
                            authorId: creator.id,
                            currentUserId: user.uid,
                            currentUser: user
                        )
                    } label: {
                        VStack(spacing: 2) {
                            creatorAvatar(
                                urlString: creator.profileUrl,
                                size: 28,
                                ringColor: Color.white.opacity(0.45),
                                ringWidth: 1
                            )
                            Text(creator.name)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(width: 40)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var scopeOverlayRow: some View {
        HStack(spacing: 8) {
            floatingScopeChip(scope: .forYou, icon: "sparkles", title: "For You")
                .frame(maxWidth: .infinity)
            floatingScopeChip(scope: .following, icon: "person.2.fill", title: "Following")
                .frame(maxWidth: .infinity)
            floatingGoLiveChip
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var topActionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                topOverlayAction(
                    title: "Create",
                    systemImage: "plus"
                ) {
                    showComposer = true
                }

                topOverlayAction(
                    title: "Live",
                    systemImage: "dot.radiowaves.left.and.right",
                    accent: .pink
                ) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        showLivePrep = true
                    }
                }

                topOverlayAction(
                    title: "Search",
                    systemImage: "magnifyingglass"
                ) {
                    showSearch = true
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    topOverlayAction(
                        title: "Create",
                        systemImage: "plus"
                    ) {
                        showComposer = true
                    }

                    topOverlayAction(
                        title: "Live",
                        systemImage: "dot.radiowaves.left.and.right",
                        accent: .pink
                    ) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            showLivePrep = true
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                topOverlayAction(
                    title: "Search",
                    systemImage: "magnifyingglass"
                ) {
                    showSearch = true
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 0)
    }

    @ViewBuilder
    private func floatingScopeChip(scope: MindLoomFeedScope, icon: String, title: String) -> some View {
        let isActive = viewModel.selectedScope == scope && !showLivePrep
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                showLivePrep = false
                viewModel.selectedScope = scope
            }
        } label: {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isActive ? Color.black : Color.white.opacity(0.9))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? Color.white : Color.black.opacity(0.26))
            )
        }
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(isActive ? 0.0 : 0.12), lineWidth: 1)
        )
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private var floatingGoLiveChip: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                showLivePrep = true
            }
        } label: {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.caption2.weight(.semibold))
                Text("Go Live")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .foregroundStyle(showLivePrep ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        showLivePrep
                            ? LinearGradient(colors: [Color.yellow, Color.orange], startPoint: .leading, endPoint: .trailing)
                            : LinearGradient(colors: [Color.pink.opacity(0.86), Color.orange.opacity(0.84)], startPoint: .leading, endPoint: .trailing)
                    )
            )
        }
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private func topOverlayAction(
        title: String,
        systemImage: String,
        accent: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Spacer(minLength: 0)
            }
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.30))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private var feedSection: some View {
        if viewModel.isLoading && viewModel.posts.isEmpty {
            VStack {
                Spacer()
                MindLoomSkeletonFeedView()
                    .padding(.horizontal, 18)
                Spacer()
            }
        } else if viewModel.displayedPosts.isEmpty {
            VStack {
                Spacer()
                MindLoomCard {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles.tv")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(
                            viewModel.selectedScope == .following
                                ? "No posts yet from people you follow."
                                : "No posts yet."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                }
                .padding(.horizontal, 18)
                Spacer()
            }
        } else {
            GeometryReader { proxy in
                let pageHeight = proxy.size.height
                let bottomInset = max(24, proxy.safeAreaInsets.bottom + 14)

                MindLoomVerticalPager(
                    count: viewModel.displayedPosts.count,
                    selection: $activeFeedIndex
                ) { index in
                    immersivePostCard(
                        viewModel.displayedPosts[index],
                        index: index,
                        totalCount: viewModel.displayedPosts.count,
                        pageHeight: pageHeight,
                        bottomInset: bottomInset
                    )
                }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func immersivePostCard(
        _ post: MindLoomPostRecord,
        index: Int,
        totalCount: Int,
        pageHeight: CGFloat = 430,
        bottomInset: CGFloat = 16
    ) -> some View {
        let postId = post.id ?? ""
        let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isOwner = authorId == user.uid
        let isLiked = (post.likes ?? []).contains(user.uid)
        let likeCount = (post.likes ?? []).count
        let commentCount = post.commentsCount ?? 0
        let mediaType = (post.mediaType ?? "").uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let canOpenCreatorThread = !authorId.isEmpty && isMediaThreadPost(type: mediaType, mediaUrlText: mediaUrlText)
        let canTapToOpenCreatorThread = canOpenCreatorThread && mediaType != "VIDEO"
        let canMessage = !isOwner && !authorId.isEmpty
        let isFollowingAuthor = viewModel.isFollowing(authorId)
        let isFollowUpdating = viewModel.isFollowUpdating(authorId)
        let isBookmarked = bookmarkedPostIds.contains(postId)
        let timestampLabel = post.timestamp?.dateValue().formatted(date: .abbreviated, time: .shortened) ?? "--"
        let bottomContentMaxHeight = max(240, min(pageHeight * 0.62, 500))
        let displayName: String = {
            let cleaned = (post.authorName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "User" : cleaned
        }()
        let handle: String = {
            let normalized = displayName.lowercased().replacingOccurrences(of: " ", with: "")
            if normalized.isEmpty {
                return "@\(authorId.prefix(6))"
            }
            return "@\(normalized)"
        }()
        let quickCommentText = quickCommentDrafts[postId] ?? ""
        let canSendQuickComment = !postId.isEmpty
            && !quickCommentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !postingQuickCommentIds.contains(postId)

        ZStack {
            postBackdrop(post: post, mediaType: mediaType, mediaURL: mediaURL)
                .frame(height: pageHeight)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard canTapToOpenCreatorThread else { return }
                    activeCreatorThread = MindLoomCreatorThreadRoute(authorId: authorId)
                }

            LinearGradient(
                colors: [
                    Color.clear,
                    Color.black.opacity(0.06),
                    Color.black.opacity(0.38)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    HStack(spacing: 4) {
                        topMetaChip(
                            title: mediaType.isEmpty ? "Post" : mediaType.capitalized,
                            systemImage: mediaType == "VIDEO" ? "play.rectangle.fill" : mediaType == "DOCUMENT" ? "doc.text.fill" : "photo.fill"
                        )

                        topMetaChip(title: timestampLabel, systemImage: "clock.fill")

                        if totalCount > 1 {
                            topMetaChip(title: "\(index + 1)/\(totalCount)", systemImage: "square.stack.3d.up.fill")
                        }
                    }
                    Spacer(minLength: 0)

                    if isOwner {
                        HStack(spacing: 4) {
                            ownerOverlayButton(title: "Edit", systemImage: "pencil") {
                                editPostText = post.text ?? ""
                                activeEditPost = post
                            }

                            ownerOverlayButton(
                                title: "Delete",
                                systemImage: "trash",
                                tint: .red
                            ) {
                                pendingDeletePost = post
                            }
                        }
                    }
                }

                Spacer(minLength: 0)

                HStack(alignment: .bottom, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        NavigationLink {
                            MindLoomProfileView(
                                authorId: authorId,
                                currentUserId: user.uid,
                                currentUser: user
                            )
                        } label: {
                            HStack(spacing: 6) {
                                creatorAvatar(
                                    urlString: post.authorProfileUrl,
                                    size: 28,
                                    ringColor: .white.opacity(0.5),
                                    ringWidth: 1
                                )

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(displayName)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                                    Text(handle)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.86))
                                        .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            Text(text)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.98))
                                .lineLimit(3)
                                .shadow(color: .black.opacity(0.6), radius: 4, x: 0, y: 1)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            mediaLinkRow(canOpenCreatorThread: canOpenCreatorThread, authorId: authorId)

                            HStack(spacing: 5) {
                                infoChip(title: "Original sound", systemImage: "music.note")

                                if mediaType == "VIDEO", let mediaURL {
                                    Button {
                                        openURL(mediaURL)
                                    } label: {
                                        infoChip(title: "Open clip", systemImage: "play.fill")
                                    }
                                    .buttonStyle(MindLoomPressableButtonStyle())
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)

                    Spacer(minLength: 56)
                }
                .padding(.bottom, bottomContentMaxHeight * 0.12)
            }
            .padding(.top, 2)
            .padding(.horizontal, 12)
            .padding(.bottom, bottomInset)

            VStack {
                Spacer(minLength: 0)

                quickComposerBar(
                    post: post,
                    commentCount: commentCount,
                    canSend: canSendQuickComment,
                    postId: postId
                )
                .padding(.horizontal, 14)
                .padding(.bottom, bottomInset)
            }

            HStack {
                Spacer(minLength: 0)

                VStack(spacing: 5) {
                    Button {
                        activeCreatorThread = MindLoomCreatorThreadRoute(authorId: authorId)
                    } label: {
                        creatorAvatar(
                            urlString: post.authorProfileUrl,
                            size: 36,
                            ringColor: .white.opacity(0.55),
                            ringWidth: 1.1
                        )
                        .padding(1.5)
                        .background(Circle().fill(Color.black.opacity(0.22)))
                    }
                    .buttonStyle(MindLoomPressableButtonStyle())
                    .disabled(authorId.isEmpty)

                    if canMessage {
                        railActionButton(
                            systemImage: isFollowingAuthor ? "checkmark" : "plus",
                            title: isFollowingAuthor ? "Following" : "Follow",
                            tint: isFollowingAuthor ? .green : .white,
                            isActive: isFollowingAuthor
                        ) {
                            Task {
                                await viewModel.toggleFollow(authorId: authorId, currentUserId: user.uid)
                            }
                        }
                        .disabled(isFollowUpdating)
                    }

                    railActionButton(
                        systemImage: isLiked ? "heart.fill" : "heart",
                        title: "\(likeCount)",
                        tint: isLiked ? .pink : .white,
                        isActive: isLiked
                    ) {
                        Task { await viewModel.toggleLike(post: post, uid: user.uid) }
                    }
                    .disabled(postId.isEmpty || viewModel.likingPostIds.contains(postId))

                    railActionButton(systemImage: "text.bubble.fill", title: "\(commentCount)") {
                        activeCommentsPost = post
                        Task { await viewModel.loadComments(for: post) }
                    }

                    railActionButton(
                        systemImage: isBookmarked ? "bookmark.fill" : "bookmark",
                        title: "Save",
                        tint: isBookmarked ? .yellow : .white,
                        isActive: isBookmarked
                    ) {
                        guard !postId.isEmpty else { return }
                        if isBookmarked {
                            bookmarkedPostIds.remove(postId)
                        } else {
                            bookmarkedPostIds.insert(postId)
                        }
                    }

                    ShareLink(item: shareText(for: post)) {
                        railActionLabel(systemImage: "square.and.arrow.up", title: "Share", tint: .white)
                    }
                    .buttonStyle(MindLoomPressableButtonStyle())
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            mindLoomHapticTap()
                        }
                    )

                    if canMessage {
                        railActionButton(systemImage: "paperplane.fill", title: "Chat") {
                            Task { await viewModel.sendChatInvitation(user: user, targetUserId: authorId) }
                        }
                    }
                }
                .padding(.trailing, 8)
                .padding(.top, max(56, pageHeight * 0.08))
                .padding(.bottom, max(bottomInset + 72, pageHeight * 0.18))
            }
        }
        .frame(height: pageHeight)
    }

    @ViewBuilder
    private func postBackdrop(post: MindLoomPostRecord, mediaType: String, mediaURL: URL?) -> some View {
        if mediaType == "IMAGE", let mediaURL {
            AsyncImage(url: mediaURL) { phase in
                switch phase {
                case .success(let image):
                    ZStack {
                        Color.black
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
                case .empty:
                    ZStack {
                        LinearGradient(
                            colors: [Color.black.opacity(0.7), Color.blue.opacity(0.3)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        ProgressView()
                            .tint(.white)
                    }
                default:
                    defaultBackdrop(icon: "photo", title: "Image Post")
                }
            }
        } else if mediaType == "VIDEO", let mediaURL {
            ZStack {
                MindLoomInlineVideoView(url: mediaURL)
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.06), Color.black.opacity(0.26)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            openURL(mediaURL)
                        } label: {
                            Label("Open clip", systemImage: "play.fill")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(.white)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                        }
                        .buttonStyle(MindLoomPressableButtonStyle())
                    }
                    .padding(.trailing, 12)
                    .padding(.bottom, 14)
                }
            }
        } else if mediaType == "DOCUMENT" {
            defaultBackdrop(icon: "doc.fill", title: "Document Post")
        } else {
            defaultBackdrop(icon: "text.alignleft", title: "Text Post")
        }
    }

    @ViewBuilder
    private func defaultBackdrop(icon: String, title: String) -> some View {
        LinearGradient(
            colors: [
                Color(red: 0.11, green: 0.13, blue: 0.20),
                Color(red: 0.12, green: 0.30, blue: 0.43),
                Color(red: 0.06, green: 0.24, blue: 0.36)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.9))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    @ViewBuilder
    private func mediaLinkRow(canOpenCreatorThread: Bool, authorId: String) -> some View {
        if canOpenCreatorThread {
            Button {
                activeCreatorThread = MindLoomCreatorThreadRoute(authorId: authorId)
            } label: {
                Label("More from creator", systemImage: "person.text.rectangle.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(MindLoomPressableButtonStyle())
        }
    }

    private func isMediaThreadPost(type: String, mediaUrlText: String) -> Bool {
        let normalizedType = type.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !mediaUrlText.isEmpty else { return false }
        return normalizedType == "IMAGE" || normalizedType == "VIDEO" || normalizedType == "DOCUMENT"
    }

    @ViewBuilder
    private func railActionButton(
        systemImage: String,
        title: String,
        tint: Color = .white,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            mindLoomHapticTap()
            action()
        } label: {
            railActionLabel(systemImage: systemImage, title: title, tint: tint, isActive: isActive)
        }
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private func railActionLabel(systemImage: String, title: String, tint: Color, isActive: Bool = false) -> some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .bold))
                .symbolRenderingMode(.hierarchical)
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .frame(width: 50, height: 42)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.26))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .overlay {
            if isActive {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.20), Color.white.opacity(0.05), tint.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .blendMode(.plusLighter)
            }
        }
        .shadow(color: isActive ? tint.opacity(0.20) : .clear, radius: 10, x: 0, y: 6)
        .scaleEffect(isActive ? 1.08 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.60), value: isActive)
    }

    private func mindLoomHapticTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @ViewBuilder
    private func topMetaChip(title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func ownerOverlayButton(
        title: String,
        systemImage: String,
        tint: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private func infoChip(title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.22)))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func quickComposerBar(
        post: MindLoomPostRecord,
        commentCount: Int,
        canSend: Bool,
        postId: String
    ) -> some View {
        let draftBinding = quickCommentBinding(for: postId)
        let isPosting = postingQuickCommentIds.contains(postId)

        HStack(spacing: 8) {
            quickCommentsButton(post: post, commentCount: commentCount)
            quickCommentTextField(binding: draftBinding)
            quickSendButton(post: post, canSend: canSend, isPosting: isPosting)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Capsule(style: .continuous).fill(Color.black.opacity(0.24)))
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func quickCommentsButton(post: MindLoomPostRecord, commentCount: Int) -> some View {
        Button {
            mindLoomHapticTap()
            activeCommentsPost = post
            Task { await viewModel.loadComments(for: post) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "text.bubble.fill")
                    .font(.caption2.weight(.bold))
                Text("\(commentCount)")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Capsule(style: .continuous).fill(Color.black.opacity(0.26)))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(MindLoomPressableButtonStyle())
    }

    @ViewBuilder
    private func quickCommentTextField(binding: Binding<String>) -> some View {
        TextField("Message MindLoom...", text: binding)
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .textInputAutocapitalization(.sentences)
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.28))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func quickSendButton(post: MindLoomPostRecord, canSend: Bool, isPosting: Bool) -> some View {
        Button {
            mindLoomHapticTap()
            submitQuickComment(for: post)
        } label: {
            Group {
                if isPosting {
                    ProgressView()
                        .tint(.black)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.caption.weight(.bold))
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .foregroundStyle(canSend ? .black : .white.opacity(0.66))
            .frame(width: 36, height: 36)
            .background(
                Circle()
                    .fill(canSend ? Color.yellow : Color.white.opacity(0.12))
            )
            .overlay(
                Circle()
                    .stroke(Color.white.opacity(canSend ? 0.0 : 0.10), lineWidth: 1)
            )
            .shadow(color: canSend ? Color.yellow.opacity(0.18) : .clear, radius: 10, x: 0, y: 6)
        }
        .buttonStyle(MindLoomPressableButtonStyle())
        .disabled(!canSend)
    }

    @ViewBuilder
    private func livePrepPane(topInset: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showLivePrep = false
                    }
                }

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Go Live")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Prep your stream inside MindLoom before you jump into the live surface.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.76))
                    }

                    Spacer(minLength: 0)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showLivePrep = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(MindLoomPressableButtonStyle())
                }

                VStack(alignment: .leading, spacing: 10) {
                    livePrepPoint(icon: "camera.fill", title: "Camera check", detail: "Make sure your photo and video permissions are ready.")
                    livePrepPoint(icon: "mic.fill", title: "Audio check", detail: "Confirm your mic setup before starting the session.")
                    livePrepPoint(icon: "sparkles", title: "Set the vibe", detail: "Open with a short topic so viewers know why they should join.")
                }

                HStack(spacing: 10) {
                    Button("Not now") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showLivePrep = false
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                    .buttonStyle(MindLoomPressableButtonStyle())

                    Button {
                        showLivePrep = false
                        showLiveDestination = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.caption.weight(.bold))
                            Text("Open live prep")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.yellow, Color.orange],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                    }
                    .buttonStyle(MindLoomPressableButtonStyle())
                }
            }
            .padding(18)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.top, topInset + 132)
            .padding(.bottom, bottomInset + 22)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    @ViewBuilder
    private func livePrepPoint(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.yellow)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }

    private func quickCommentBinding(for postId: String) -> Binding<String> {
        Binding(
            get: { quickCommentDrafts[postId] ?? "" },
            set: { quickCommentDrafts[postId] = $0 }
        )
    }

    private func submitQuickComment(for post: MindLoomPostRecord) {
        guard let postId = post.id?.trimmingCharacters(in: .whitespacesAndNewlines), !postId.isEmpty else { return }
        let draft = (quickCommentDrafts[postId] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, !postingQuickCommentIds.contains(postId) else { return }

        postingQuickCommentIds.insert(postId)
        quickCommentDrafts[postId] = ""

        Task {
            await viewModel.postComment(user: user, post: post, text: draft)
            postingQuickCommentIds.remove(postId)
        }
    }

    private func shareText(for post: MindLoomPostRecord) -> String {
        let author = (post.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return "Check out \(author) on MindLoom."
        }
        return "\(author): \(text)"
    }
}

private struct MindLoomVerticalPager<Page: View>: View {
    let count: Int
    @Binding var selection: Int
    @ViewBuilder let page: (Int) -> Page

    var body: some View {
        GeometryReader { proxy in
            TabView(selection: $selection) {
                ForEach(0..<count, id: \.self) { index in
                    page(index)
                        .rotationEffect(.degrees(90))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .tag(index)
                }
            }
            .frame(width: proxy.size.height, height: proxy.size.width)
            .rotationEffect(.degrees(-90), anchor: .topLeading)
            .offset(x: 0, y: proxy.size.height)
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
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

private struct MindLoomInlineVideoView: View {
    let url: URL
    @State private var player: AVPlayer

    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                player.isMuted = true
                player.actionAtItemEnd = .none
                player.play()
            }
            .onDisappear {
                player.pause()
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
                guard let item = note.object as? AVPlayerItem else { return }
                guard item == player.currentItem else { return }
                player.seek(to: .zero)
                player.play()
            }
    }
}

private struct MindLoomSearchSheet: View {
    let creators: [MindLoomCreatorItem]
    let currentUser: AppSessionUser
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filteredCreators: [MindLoomCreatorItem] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return creators }
        return creators.filter { creator in
            creator.name.lowercased().contains(clean)
                || creator.id.lowercased().contains(clean)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                MindLoomCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Search Creators")
                            .font(.headline.weight(.semibold))
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search name or id", text: $query)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                }

                MindLoomCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Results")
                            .font(.headline.weight(.semibold))

                        if filteredCreators.isEmpty {
                            Text("No creators found.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(filteredCreators) { creator in
                                    NavigationLink {
                                        MindLoomProfileView(
                                            authorId: creator.id,
                                            currentUserId: currentUser.uid,
                                            currentUser: currentUser
                                        )
                                    } label: {
                                        HStack(spacing: 10) {
                                            creatorAvatar(urlString: creator.profileUrl)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(creator.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                Text("@\(creator.id)")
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

private struct MindLoomCommentsSheet: View {
    let post: MindLoomPostRecord
    let comments: [MindLoomCommentRecord]
    let isLoading: Bool
    let onReload: () -> Void
    let onPostComment: (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var commentText = ""
    @State private var isSubmittingComment = false
    @State private var keyboardBottomInset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    MindLoomCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Post")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if let text = post.text, !text.isEmpty {
                                Text(text)
                                    .font(.body)
                            } else {
                                Text("No post text.")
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
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            mindLoomCommentsKeyboardInset(from: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardBottomInset = 0
        }
    }

    private func mindLoomCommentsKeyboardInset(from notification: Notification) {
        guard
            let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let window = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first(where: { $0.isKeyWindow })
        else {
            keyboardBottomInset = 0
            return
        }
        let endFrame = window.convert(frame, from: nil)
        let overlap = max(0, window.bounds.maxY - endFrame.minY)
        keyboardBottomInset = overlap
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
            .padding(.bottom, 10 + keyboardBottomInset)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MindLoomCard {
                    OutlinedFieldLike(
                        text: $viewModel.postText,
                        title: "What's on your mind?"
                    )
                }

                if let selectedAttachment {
                    MindLoomCard {
                        attachmentPreview(selectedAttachment)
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
                        ProgressView()
                            .tint(.white)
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
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self) {
                    selectedAttachment = CommunityAttachmentDraft(
                        type: .image,
                        data: data,
                        fileName: "mindloom_image_\(Int(Date().timeIntervalSince1970)).jpg",
                        contentType: "image/jpeg"
                    )
                    selectedVideoItem = nil
                }
            }
        }
        .onChange(of: selectedVideoItem) { newValue in
            guard let newValue else { return }
            Task {
                if let data = try? await newValue.loadTransferable(type: Data.self) {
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
            allowedContentTypes: [.pdf, .item],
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
        HStack(spacing: 10) {
            PhotosPicker(selection: $selectedImageItem, matching: .images) {
                Label("Image", systemImage: "photo")
            }
            .buttonStyle(.bordered)

            PhotosPicker(selection: $selectedVideoItem, matching: .videos) {
                Label("Video", systemImage: "video")
            }
            .buttonStyle(.bordered)

            Button {
                showDocumentPicker = true
            } label: {
                Label("Document", systemImage: "doc")
            }
            .buttonStyle(.bordered)

            if selectedAttachment != nil {
                Button("Clear", role: .destructive) {
                    selectedAttachment = nil
                    selectedImageItem = nil
                    selectedVideoItem = nil
                }
                .buttonStyle(.bordered)
            }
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
            Label(attachment.fileName, systemImage: "video.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .document:
            Label(attachment.fileName, systemImage: "doc.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct OutlinedFieldLike: View {
    @Binding var text: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            TextField("", text: $text, axis: .vertical)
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
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 140, height: 12)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 90, height: 10)
                }

                Spacer(minLength: 0)
            }

            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(height: 180)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 220, height: 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 18, style: .continuous)))
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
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
        .blendMode(.plusLighter)
    }
}
