import SwiftUI
import AVFoundation
import AVKit
import FirebaseCore
import UIKit
import WebKit

private enum MindLoomProfileThreadMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case feed = "Feed"

    var id: String { rawValue }
}

private struct MindLoomProfileIndexedPost: Identifiable {
    let index: Int
    let post: MindLoomPostRecord
    var id: String { "\(index)-\(post.mindLoomStableRowId)" }
}

private struct MindLoomProfileNavigationRoute: Hashable, Identifiable {
    let authorId: String
    var id: String { authorId }
}

private struct MindLoomLinkedMediaRoute: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

struct MindLoomLikeBurst: Identifiable, Equatable {
    let id = UUID()
    let postId: String
}

struct MindLoomLikeBurstOverlay: View {
    @State private var isVisible = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 74, weight: .black))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color.pink.opacity(0.96))
            .shadow(color: .black.opacity(0.24), radius: 18, x: 0, y: 8)
            .scaleEffect(isVisible ? 1.0 : 0.26)
            .opacity(isVisible ? 0.96 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    isVisible = true
                }
                Task {
                    try? await Task.sleep(nanoseconds: 420_000_000)
                    await MainActor.run {
                        withAnimation(.easeOut(duration: 0.18)) {
                            isVisible = false
                        }
                    }
                }
            }
            .allowsHitTesting(false)
    }
}

enum MindLoomInteractionHaptics {
    static func like() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

struct MindLoomProfileView: View {
    let authorId: String
    let currentUserId: String
    let currentUser: AppSessionUser?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @StateObject private var viewModel = MindLoomProfileViewModel()
    @State private var activeMediaStartIndex: Int?
    @State private var activeProfileRoute: MindLoomProfileNavigationRoute?
    @State private var activeShowcaseCommentsPost: MindLoomPostRecord?
    @State private var profileReportTarget: ContentReportTarget?
    @State private var confirmBlockProfile = false
    @AppStorage("mindloom.profile.thread_mode") private var storedThreadModeRawValue = MindLoomProfileThreadMode.grid.rawValue

    init(authorId: String, currentUserId: String, currentUser: AppSessionUser? = nil) {
        self.authorId = authorId
        self.currentUserId = currentUserId
        self.currentUser = currentUser
    }

    private var isSelf: Bool {
        authorId == currentUserId
    }

    private var profileTitle: String {
        let rawName = (viewModel.summary?.authorName ?? "Creator")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return rawName.isEmpty ? "Creator" : rawName
    }

    private var indexedMediaPosts: [MindLoomProfileIndexedPost] {
        viewModel.mediaThreadPosts.enumerated().map { entry in
            MindLoomProfileIndexedPost(index: entry.offset, post: entry.element)
        }
    }

    private var indexedShowcasePosts: [MindLoomProfileIndexedPost] {
        viewModel.showcasePosts.enumerated().map { entry in
            MindLoomProfileIndexedPost(index: entry.offset, post: entry.element)
        }
    }

    private var threadMode: MindLoomProfileThreadMode {
        MindLoomProfileThreadMode(rawValue: storedThreadModeRawValue) ?? .grid
    }

    private var threadModeBinding: Binding<MindLoomProfileThreadMode> {
        Binding(
            get: { threadMode },
            set: { newValue in
                storedThreadModeRawValue = newValue.rawValue
                MindLoomInteractionHaptics.selection()
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                if let summary = viewModel.summary {
                    profileHeader(summary)
                    postsSection
                } else if viewModel.isLoading {
                    MindLoomProfileCard {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading profile...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                } else {
                    MindLoomProfileCard {
                        VStack(spacing: 14) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.title2)
                                .foregroundStyle(.orange.opacity(0.9))
                            Text("We couldn’t load this profile.")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            if let err = viewModel.errorMessage, !err.isEmpty {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .multilineTextAlignment(.center)
                            }
                            Button {
                                Task { await viewModel.refresh(authorId: authorId, currentUserId: currentUserId) }
                            } label: {
                                Text("Try again")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color.black,
                    Color(red: 0.03, green: 0.05, blue: 0.10)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle(isSelf ? "My MindLoom" : "Profile")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(Color.black.opacity(0.96), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Back")
            }
            if !isSelf, currentUser != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            profileReportTarget = ContentReportTarget(
                                kind: .mindLoomProfile,
                                reportedUid: authorId,
                                reportedName: profileTitle,
                                contextLabel: "MindLoom profile: \(profileTitle)",
                                contentPath: "users/\(authorId)"
                            )
                        } label: {
                            Label("Report \(profileTitle)", systemImage: "flag")
                        }
                        if !viewModel.isBlocked(authorId) {
                            Button(role: .destructive) {
                                confirmBlockProfile = true
                            } label: {
                                Label("Block \(profileTitle)", systemImage: "hand.raised")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Safety options for \(profileTitle)")
                }
            }
        }
        .sheet(item: $profileReportTarget) { target in
            ContentReportSheet(
                target: target,
                isAlreadyBlocked: viewModel.isBlocked(authorId)
            ) { reason, details, alsoBlock in
                guard let currentUser else { return false }
                return await viewModel.submitReport(
                    user: currentUser,
                    target: target,
                    reason: reason,
                    details: details,
                    alsoBlock: alsoBlock,
                    profileImageUrl: viewModel.summary?.authorProfileUrl
                )
            }
        }
        .confirmationDialog(
            "Block \(profileTitle)?",
            isPresented: $confirmBlockProfile,
            titleVisibility: .visible
        ) {
            Button("Block", role: .destructive) {
                guard let currentUser else { return }
                Task {
                    let didBlock = await viewModel.blockUser(
                        user: currentUser,
                        userId: authorId,
                        name: profileTitle,
                        profileImageUrl: viewModel.summary?.authorProfileUrl
                    )
                    if didBlock { dismiss() }
                }
            }
        } message: {
            Text("You won't see their posts, comments or live streams, and they can't comment on yours.")
        }
        .preferredColorScheme(.dark)
        .task {
            viewModel.startObservers(currentUserId: currentUserId)
            await viewModel.refresh(authorId: authorId, currentUserId: currentUserId)
        }
        .refreshable { await viewModel.refresh(authorId: authorId, currentUserId: currentUserId) }
        .onDisappear {
            viewModel.stopObservers()
        }
        .navigationDestination(item: $activeProfileRoute) { route in
            MindLoomProfileView(
                authorId: route.authorId,
                currentUserId: currentUserId,
                currentUser: currentUser
            )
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
        .fullScreenCover(
            isPresented: Binding(
                get: { activeMediaStartIndex != nil },
                set: { if !$0 { activeMediaStartIndex = nil } }
            )
        ) {
            if let activeMediaStartIndex {
                profileMediaViewer(startIndex: activeMediaStartIndex)
            }
        }
        .sheet(item: $activeShowcaseCommentsPost) { post in
            NavigationStack {
                MindLoomCommentsSheet(
                    post: post,
                    comments: viewModel.visibleComments(forPostId: post.id ?? ""),
                    isLoading: viewModel.commentingPostIds.contains(post.id ?? ""),
                    currentUserId: currentUserId,
                    isUserBlocked: { viewModel.isBlocked($0) },
                    onReload: {
                        Task { await viewModel.loadComments(for: post) }
                    },
                    onPostComment: { text in
                        guard let currentUser else { return }
                        await viewModel.postComment(user: currentUser, post: post, text: text)
                    },
                    onDeleteComment: { comment in
                        await viewModel.deleteComment(post: post, comment: comment)
                    },
                    onSubmitReport: { target, reason, details, alsoBlock in
                        guard let currentUser else { return false }
                        return await viewModel.submitReport(
                            user: currentUser,
                            target: target,
                            reason: reason,
                            details: details,
                            alsoBlock: alsoBlock
                        )
                    },
                    onBlockUser: { candidate in
                        guard let currentUser else { return }
                        await viewModel.blockUser(
                            user: currentUser,
                            userId: candidate.userId,
                            name: candidate.name,
                            profileImageUrl: candidate.profileImageUrl
                        )
                    }
                )
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .task {
                await viewModel.loadComments(for: post)
            }
        }
    }

    private func showcaseAccessibilityLabel(for post: MindLoomPostRecord, index: Int) -> String {
        if post.isLiveSessionPost { return "Post \(index + 1), open live stream" }
        if post.isLiveReplayPost { return "Post \(index + 1), open live replay" }
        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrl = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !mediaUrl.isEmpty, mediaType == "IMAGE" || mediaType == "VIDEO" || mediaType == "DOCUMENT" {
            return "Post \(index + 1), open media viewer"
        }
        return "Post \(index + 1), open comments"
    }

    private func openShowcasePost(_ post: MindLoomPostRecord) {
        if post.isLiveSessionPost || post.isLiveReplayPost {
            guard let sessionId = post.liveSessionPostId else { return }
            let hostId = (post.sourceLiveHostId ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            deepLinkManager.openLiveSession(
                sessionId: sessionId,
                hostId: hostId.isEmpty ? nil : hostId,
                accessToken: nil
            )
            return
        }

        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrl = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isImmersive = !mediaUrl.isEmpty &&
            (mediaType == "IMAGE" || mediaType == "VIDEO" || mediaType == "DOCUMENT")
        if isImmersive {
            let selectedId = post.mindLoomStableRowId
            if let mediaIndex = viewModel.mediaThreadPosts.firstIndex(where: { $0.mindLoomStableRowId == selectedId }) {
                activeMediaStartIndex = mediaIndex
            }
            return
        }

        activeShowcaseCommentsPost = post
    }

    private func profileMediaViewer(startIndex: Int) -> some View {
        MindLoomCreatorMediaViewer(
            posts: viewModel.mediaThreadPosts,
            startIndex: startIndex,
            creatorName: profileTitle,
            currentUserId: currentUserId,
            currentUser: currentUser,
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
                viewModel.toggleLike(post: post, uid: currentUserId)
            },
            onSubmitComment: { post, text in
                guard let currentUser else { return }
                await viewModel.postComment(user: currentUser, post: post, text: text)
            },
            onOpenProfile: { selectedAuthorId in
                let cleanAuthorId = selectedAuthorId.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanAuthorId.isEmpty, cleanAuthorId != authorId else { return }
                activeProfileRoute = MindLoomProfileNavigationRoute(authorId: cleanAuthorId)
            },
            isUserBlocked: { viewModel.isBlocked($0) },
            onDeleteComment: { post, comment in
                await viewModel.deleteComment(post: post, comment: comment)
            },
            onSubmitReport: { target, reason, details, alsoBlock in
                guard let currentUser else { return false }
                return await viewModel.submitReport(
                    user: currentUser,
                    target: target,
                    reason: reason,
                    details: details,
                    alsoBlock: alsoBlock,
                    profileImageUrl: nil
                )
            },
            onBlockUser: { candidate in
                guard let currentUser else { return }
                await viewModel.blockUser(
                    user: currentUser,
                    userId: candidate.userId,
                    name: candidate.name,
                    profileImageUrl: candidate.profileImageUrl
                )
            }
        )
    }

    @ViewBuilder
    private func profileHeader(_ summary: MindLoomProfileSummary) -> some View {
        MindLoomProfileCard {
            VStack(spacing: 12) {
                profileAvatar(urlString: summary.authorProfileUrl)

                Text(summary.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "User" : summary.authorName)
                    .font(.title3.weight(.bold))

                Text(sanitizedHandle(summary: summary))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))

                if isSelf {
                    Text("This is your creator profile.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }

                HStack(spacing: 10) {
                    statCard("Followers", value: max(0, summary.followersCount), tint: .blue)
                    statCard("Following", value: max(0, summary.followingCount), tint: .mint)
                    statCard("Likes", value: max(0, summary.likesCount), tint: .orange)
                }

                if !isSelf {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button(viewModel.isFollowing ? "Unfollow" : "Follow") {
                                Task { await viewModel.toggleFollow(authorId: authorId, currentUserId: currentUserId) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(viewModel.isFollowing ? .gray : .blue)
                            .disabled(viewModel.isFollowUpdating)

                            if let currentUser {
                                Button(viewModel.isInvitationSent(for: authorId) ? "Sent" : "Message") {
                                    Task { await viewModel.sendChatInvitation(currentUser: currentUser, authorId: authorId) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(viewModel.isInvitationSent(for: authorId))
                            }

                            ShareLink(item: shareProfileText(summary: summary)) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 2)
                    }

                    if viewModel.isFollowUpdating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                } else {
                    ShareLink(item: shareProfileText(summary: summary)) {
                        Label("Share profile", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var postsSection: some View {
        MindLoomProfileCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Creator posts")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(
                            viewModel.showcasePosts.count == 1
                                ? "1 post from this creator."
                                : "\(viewModel.showcasePosts.count) posts from this creator."
                        )
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                    }

                    Spacer(minLength: 0)

                    Text("\(viewModel.showcasePosts.count)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.cyan.opacity(0.14)))
                        .overlay(
                            Capsule()
                                .stroke(Color.cyan.opacity(0.26), lineWidth: 1)
                        )
                }

                Picker("Layout", selection: threadModeBinding) {
                    ForEach(MindLoomProfileThreadMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(.cyan)

                if viewModel.isLoading && viewModel.showcasePosts.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading posts...")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                } else if viewModel.showcasePosts.isEmpty {
                    Text("No posts yet.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    if threadMode == .grid {
                        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(indexedShowcasePosts) { item in
                                gridPostTile(item.post)
                                    .accessibilityLabel(showcaseAccessibilityLabel(for: item.post, index: item.index))
                                    .onTapGesture {
                                        openShowcasePost(item.post)
                                    }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(indexedShowcasePosts) { item in
                                feedPostCard(item.post)
                                    .onTapGesture {
                                        openShowcasePost(item.post)
                                    }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func feedPostCard(_ post: MindLoomPostRecord) -> some View {
        let hasMedia = {
            let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let mediaUrl = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !mediaUrl.isEmpty && (mediaType == "IMAGE" || mediaType == "VIDEO" || mediaType == "DOCUMENT")
        }()

        VStack(alignment: .leading, spacing: 8) {
            if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Text(text)
                    .font(.body)
                    .foregroundStyle(.white)
            }

            postMediaView(post, height: 190)

            HStack(spacing: 10) {
                statChip("\((post.likes ?? []).count) likes", tint: .pink)
                statChip("\(post.commentsCount ?? 0) comments", tint: .blue)
                Spacer(minLength: 0)
                if let ts = post.timestamp?.dateValue() {
                    Text(ts.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if hasMedia {
                Label("Tap to open full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.74))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func gridPostTile(_ post: MindLoomPostRecord) -> some View {
        let mediaType = (post.mediaType ?? "").uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let caption = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack(alignment: .bottomLeading) {
            if post.isLiveSessionPost {
                LinearGradient(
                    colors: [Color.red.opacity(0.55), Color.black.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    VStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.title3)
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.white)
                )
            } else if post.isLiveReplayPost {
                LinearGradient(
                    colors: [Color.orange.opacity(0.45), Color.black.opacity(0.85)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: "play.rectangle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.9))
                )
            } else if mediaType == "IMAGE", let mediaURL {
                AsyncImage(url: mediaURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.white.opacity(0.08)
                            .overlay(
                                Image(systemName: "photo")
                                    .foregroundStyle(.white.opacity(0.75))
                            )
                    }
                }
            } else if mediaType == "VIDEO" || mediaType == "DOCUMENT" {
                LinearGradient(
                    colors: [Color.cyan.opacity(0.22), Color.indigo.opacity(0.35)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: mediaType == "VIDEO" ? "video.fill" : "doc.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.84))
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 1.00, green: 0.70, blue: 0.00).opacity(0.35),
                        Color.black.opacity(0.80)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Text(caption.isEmpty ? "Text" : caption)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(4)
                        .padding(10)
                )
            }

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.caption2)
                Text("\((post.likes ?? []).count)")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(8)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func postMediaView(_ post: MindLoomPostRecord, height: CGFloat) -> some View {
        if post.isLiveReplayPost {
            VStack(spacing: 8) {
                Image(systemName: "play.rectangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text("Live replay")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.orange.opacity(0.12))
            )
        } else if post.isLiveSessionPost {
            VStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(.red)
                Text("Live stream")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.red.opacity(0.12))
            )
        } else {
            legacyPostMediaView(post, height: height)
        }
    }

    @ViewBuilder
    private func legacyPostMediaView(_ post: MindLoomPostRecord, height: CGFloat) -> some View {
        let type = (post.mediaType ?? "").uppercased()
        let urlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !urlText.isEmpty, let url = URL(string: urlText) {
            if type == "IMAGE" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ProgressView()
                    default:
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if type == "VIDEO" {
                Link(destination: url) {
                    Label("Open Video", systemImage: "video.fill")
                        .font(.subheadline.weight(.semibold))
                }
            } else if type == "DOCUMENT" {
                Link(destination: url) {
                    Label("Open Document", systemImage: "doc.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private func profileAvatar(urlString: String?) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.white.opacity(0.75))
                        )
                }
            }
            .frame(width: 86, height: 86)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 2))
        } else {
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 86, height: 86)
                .overlay(
                    Image(systemName: "person.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.75))
                )
                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 2))
        }
    }

    @ViewBuilder
    private func statCard(_ label: String, value: Int, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint.opacity(0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.12))
        )
    }

    @ViewBuilder
    private func statChip(_ text: String, tint: Color) -> some View {
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(tint.opacity(0.12)))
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

    private func shareProfileText(summary: MindLoomProfileSummary) -> String {
        "Check out \(summary.authorName) on MindLoom."
    }

}

extension MindLoomProfileView {
    private func sanitizedHandle(summary: MindLoomProfileSummary) -> String {
        let base = summary.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? summary.authorId
            : summary.authorName
        var handle = ""
        var lastWasUnderscore = false

        for char in base.lowercased() {
            if char.isLetter || char.isNumber {
                handle.append(char)
                lastWasUnderscore = false
            } else if !lastWasUnderscore {
                handle.append("_")
                lastWasUnderscore = true
            }
        }

        let cleaned = handle.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if cleaned.isEmpty {
            return "@user"
        }
        return "@\(cleaned)"
    }
}

private struct MindLoomViewerChromeTapModifier: ViewModifier {
    let onToggle: () -> Void
    let onDoubleTap: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .onTapGesture(count: 2) {
                onDoubleTap?()
            }
            .onTapGesture(perform: onToggle)
    }
}

struct MindLoomCreatorMediaViewer: View {
    let posts: [MindLoomPostRecord]
    let creatorName: String
    let currentUserId: String
    let currentUser: AppSessionUser?
    let likingPostIds: Set<String>
    let commentsForPost: ((MindLoomPostRecord) -> [MindLoomCommentRecord])?
    let isLoadingCommentsForPost: ((MindLoomPostRecord) -> Bool)?
    let onLoadComments: ((MindLoomPostRecord) async -> Void)?
    let onToggleLike: ((MindLoomPostRecord) -> Void)?
    let onSubmitComment: ((MindLoomPostRecord, String) async -> Void)?
    let onOpenProfile: ((String) -> Void)?
    let isUserBlocked: ((String) -> Bool)?
    let onDeleteComment: ((MindLoomPostRecord, MindLoomCommentRecord) async -> Void)?
    let onSubmitReport: ((ContentReportTarget, ContentReportReason, String, Bool) async -> Bool)?
    let onBlockUser: ((MindLoomBlockCandidate) async -> Void)?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var mediaSharer = MindLoomMediaShareController()
    @State private var selection: Int
    @State private var viewerChromeVisible = true
    @State private var activeLinkedMedia: MindLoomLinkedMediaRoute?
    @State private var activeLikeBurst: MindLoomLikeBurst?
    @State private var fullscreenVideoMuted = false
    @State private var activeCommentsPost: MindLoomPostRecord?

    init(
        posts: [MindLoomPostRecord],
        startIndex: Int,
        creatorName: String,
        currentUserId: String = "",
        currentUser: AppSessionUser? = nil,
        likingPostIds: Set<String> = [],
        commentsForPost: ((MindLoomPostRecord) -> [MindLoomCommentRecord])? = nil,
        isLoadingCommentsForPost: ((MindLoomPostRecord) -> Bool)? = nil,
        onLoadComments: ((MindLoomPostRecord) async -> Void)? = nil,
        onToggleLike: ((MindLoomPostRecord) -> Void)? = nil,
        onSubmitComment: ((MindLoomPostRecord, String) async -> Void)? = nil,
        onOpenProfile: ((String) -> Void)? = nil,
        isUserBlocked: ((String) -> Bool)? = nil,
        onDeleteComment: ((MindLoomPostRecord, MindLoomCommentRecord) async -> Void)? = nil,
        onSubmitReport: ((ContentReportTarget, ContentReportReason, String, Bool) async -> Bool)? = nil,
        onBlockUser: ((MindLoomBlockCandidate) async -> Void)? = nil
    ) {
        self.posts = posts
        self.creatorName = creatorName
        self.currentUserId = currentUserId
        self.currentUser = currentUser
        self.likingPostIds = likingPostIds
        self.commentsForPost = commentsForPost
        self.isLoadingCommentsForPost = isLoadingCommentsForPost
        self.onLoadComments = onLoadComments
        self.onToggleLike = onToggleLike
        self.onSubmitComment = onSubmitComment
        self.onOpenProfile = onOpenProfile
        self.isUserBlocked = isUserBlocked
        self.onDeleteComment = onDeleteComment
        self.onSubmitReport = onSubmitReport
        self.onBlockUser = onBlockUser
        let clamped = max(0, min(startIndex, max(0, posts.count - 1)))
        _selection = State(initialValue: clamped)
    }

    private var activePost: MindLoomPostRecord? {
        guard posts.indices.contains(selection) else { return nil }
        return posts[selection]
    }

    private func postKey(for post: MindLoomPostRecord) -> String {
        if let id = post.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        return post.mindLoomStableRowId
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.22)) {
            viewerChromeVisible.toggle()
        }
    }

    private func openAuthorProfile(for post: MindLoomPostRecord) {
        guard let onOpenProfile else { return }
        let cleanAuthorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorId.isEmpty else { return }
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            onOpenProfile(cleanAuthorId)
        }
    }

    private func handleViewerDoubleTapLike(_ post: MindLoomPostRecord) {
        let postId = postKey(for: post)
        triggerLikeBurst(for: postId)
        MindLoomInteractionHaptics.like()

        guard !currentUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !(post.likes ?? []).contains(currentUserId) else { return }
        onToggleLike?(post)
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

    var body: some View {
        GeometryReader { screenProxy in
            ZStack {
                Color.black.ignoresSafeArea()

                if posts.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.8))
                        Text("No photo/video thread content yet.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.86))
                    }
                } else {
                    MindLoomProfileVerticalPager(
                        count: posts.count,
                        selection: $selection
                    ) { index in
                        mediaPage(
                            posts[index],
                            canvasSize: screenProxy.size,
                            isActive: index == selection
                        )
                    }
                    .ignoresSafeArea()
                }

                if viewerChromeVisible {
                    viewerTopChrome(safeAreaInsets: screenProxy.safeAreaInsets)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    viewerMinimalTopChrome(safeAreaInsets: screenProxy.safeAreaInsets)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .transition(.opacity)
                }

                if viewerChromeVisible, let activePost {
                    VStack {
                        Spacer()
                        viewerBottomChrome(for: activePost, safeAreaInsets: screenProxy.safeAreaInsets)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: selection) { _, _ in
                activeLikeBurst = nil
            }
            .animation(.easeInOut(duration: 0.24), value: viewerChromeVisible)
            .fullScreenCover(item: $activeLinkedMedia) { route in
                NavigationStack {
                    MindLoomLinkedMediaDocumentView(url: route.url)
                        .navigationTitle(route.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    activeLinkedMedia = nil
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.white)
                                }
                                .accessibilityLabel("Back")
                            }
                        }
                        .toolbarColorScheme(.dark, for: .navigationBar)
                        .toolbarBackground(Color.black.opacity(0.96), for: .navigationBar)
                        .toolbarBackground(.visible, for: .navigationBar)
                        .background(Color.black.ignoresSafeArea())
                }
                .preferredColorScheme(.dark)
            }
            .sheet(item: $activeCommentsPost) { post in
                viewerCommentsSheet(post)
            }
            .modifier(MindLoomMediaShareAlertModifier(controller: mediaSharer))
        }
    }

    @ViewBuilder
    private func mediaPage(_ post: MindLoomPostRecord, canvasSize: CGSize, isActive: Bool) -> some View {
        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let postId = postKey(for: post)

        ZStack {
            Group {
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
                                    colors: [Color.black.opacity(0.85), Color.blue.opacity(0.35)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                ProgressView()
                                    .tint(.white)
                            }
                        default:
                            fallbackMediaBackground(mediaType: mediaType)
                        }
                    }
                } else if mediaType == "VIDEO", let mediaURL {
                    MindLoomFullscreenVideoView(
                        url: mediaURL,
                        isMuted: $fullscreenVideoMuted,
                        shouldPlay: isActive
                    )
                } else {
                    fallbackMediaBackground(mediaType: mediaType)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .modifier(
                MindLoomViewerChromeTapModifier(
                    onToggle: {
                        toggleChrome()
                    },
                    onDoubleTap: {
                        handleViewerDoubleTapLike(post)
                    }
                )
            )
            .overlay {
                if let activeLikeBurst, activeLikeBurst.postId == postId {
                    MindLoomLikeBurstOverlay()
                        .id(activeLikeBurst.id)
                }
            }

            LinearGradient(
                colors: viewerChromeVisible
                    ? [Color.black.opacity(0.04), Color.clear, Color.black.opacity(0.46)]
                    : [Color.black.opacity(0.02), Color.clear, Color.black.opacity(0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipped()
    }

    @ViewBuilder
    private func viewerTopChrome(safeAreaInsets: EdgeInsets) -> some View {
        VStack(spacing: 10) {
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color.black.opacity(0.62), Color.black.opacity(0.18), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 124)
                .allowsHitTesting(false)

                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.black.opacity(0.42)))
                            .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")

                    VStack(alignment: .leading, spacing: 2) {
                        Text("MindLoom")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("Swipe vertically to browse")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.74))
                    }

                    Spacer()

                    Text("\(selection + 1)/\(max(posts.count, 1))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.42)))
                }
                .padding(.horizontal, 16)
                .padding(.top, safeAreaInsets.top + 8)
            }

            Text("Tap once for controls • double-tap to like")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.24)))

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func viewerMinimalTopChrome(safeAreaInsets: EdgeInsets) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.black.opacity(0.48)))
                        .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")

                Spacer(minLength: 0)
            }
            .padding(.top, safeAreaInsets.top + 8)
            .padding(.horizontal, 16)

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func viewerBottomChrome(for post: MindLoomPostRecord, safeAreaInsets: EdgeInsets) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            viewerMetaBlock(for: post)
            Spacer(minLength: 0)
            viewerActionRail(for: post)
        }
        .padding(.horizontal, 16)
        .padding(.top, 32)
        .padding(.bottom, max(16, safeAreaInsets.bottom + 6))
        .background(
            LinearGradient(
                colors: [
                    Color.clear,
                    Color.black.opacity(0.16),
                    Color.black.opacity(0.72),
                    Color.black.opacity(0.92)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private func viewerMetaBlock(for post: MindLoomPostRecord) -> some View {
        let displayName = postDisplayName(for: post)
        let handle = viewerHandle(for: post)
        let caption = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let canOpenProfile = !((post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && onOpenProfile != nil

        VStack(alignment: .leading, spacing: 10) {
            Button {
                openAuthorProfile(for: post)
            } label: {
                HStack(spacing: 10) {
                    viewerAvatar(urlString: post.authorProfileUrl, size: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text("\(handle) • \(relativeViewerTimestamp(for: post))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.74))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpenProfile)

            if let timestamp = post.timestamp?.dateValue() {
                Text(timestamp.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.72))
            }

            if !caption.isEmpty {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: 280, alignment: .leading)
    }

    @ViewBuilder
    private func viewerActionRail(for post: MindLoomPostRecord) -> some View {
        let postId = postKey(for: post)
        let likeCount = (post.likes ?? []).count
        let commentCount = max(0, post.commentsCount ?? 0)
        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let isLiked = (post.likes ?? []).contains(currentUserId)
        let isLiking = likingPostIds.contains(postId)

        VStack(alignment: .center, spacing: 18) {
            Button {
                onToggleLike?(post)
            } label: {
                viewerRailItem(
                    systemImage: isLiked ? "heart.fill" : "heart",
                    countText: compactCountText(likeCount),
                    tint: isLiked ? .pink : .white
                )
            }
            .buttonStyle(.plain)
            .disabled(isLiking || currentUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                openComments(for: post)
            } label: {
                viewerRailItem(
                    systemImage: "bubble.right.fill",
                    countText: compactCountText(commentCount),
                    tint: .white
                )
            }
            .buttonStyle(.plain)
            .disabled(!canOpenComments(for: post))
            .accessibilityLabel("\(commentCount) comments, reply")

            viewerShareButton(for: post, postKey: postId)

            if mediaType == "VIDEO" {
                Button {
                    fullscreenVideoMuted.toggle()
                } label: {
                    viewerRailItem(
                        systemImage: fullscreenVideoMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        countText: fullscreenVideoMuted ? "Muted" : "Sound",
                        tint: .white
                    )
                }
                .buttonStyle(.plain)
            }

            if mediaType == "DOCUMENT", let mediaURL {
                Button {
                    activeLinkedMedia = MindLoomLinkedMediaRoute(url: mediaURL, title: "Open")
                } label: {
                    viewerRailItem(
                        systemImage: "doc.text.fill",
                        countText: "Open",
                        tint: .white
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func viewerShareButton(for post: MindLoomPostRecord, postKey: String) -> some View {
        if MindLoomMediaShareController.canShareMedia(post) {
            let isPreparing = mediaSharer.isPreparing(postKey)
            Button {
                mediaSharer.share(post: post, postKey: postKey, authorName: postDisplayName(for: post))
            } label: {
                if isPreparing {
                    VStack(spacing: 6) {
                        ProgressView()
                            .tint(.white)
                            .frame(width: 32, height: 32)
                        Text("Preparing")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                } else {
                    viewerRailItem(systemImage: "paperplane.fill", countText: "Share", tint: .white)
                }
            }
            .buttonStyle(.plain)
            .disabled(mediaSharer.isBusy)
            .accessibilityLabel(isPreparing ? "Preparing to share" : "Share")
        } else {
            ShareLink(item: shareText(for: post)) {
                viewerRailItem(systemImage: "paperplane.fill", countText: "Share", tint: .white)
            }
            .buttonStyle(.plain)
        }
    }

    private func canOpenComments(for post: MindLoomPostRecord) -> Bool {
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !postId.isEmpty && (onSubmitComment != nil || onLoadComments != nil)
    }

    private func openComments(for post: MindLoomPostRecord) {
        guard canOpenComments(for: post) else { return }
        activeCommentsPost = post
        Task { await onLoadComments?(post) }
    }

    private func viewerCommentsSheet(_ post: MindLoomPostRecord) -> some View {
        NavigationStack {
            MindLoomCommentsSheet(
                post: post,
                comments: commentsForPost?(post) ?? [],
                isLoading: isLoadingCommentsForPost?(post) ?? false,
                currentUserId: currentUserId,
                isUserBlocked: { isUserBlocked?($0) ?? false },
                onReload: {
                    Task { await onLoadComments?(post) }
                },
                onPostComment: { text in
                    await onSubmitComment?(post, text)
                },
                onDeleteComment: { comment in
                    await onDeleteComment?(post, comment)
                },
                onSubmitReport: { target, reason, details, alsoBlock in
                    guard let onSubmitReport else { return false }
                    return await onSubmitReport(target, reason, details, alsoBlock)
                },
                onBlockUser: { candidate in
                    await onBlockUser?(candidate)
                }
            )
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func viewerRailItem(systemImage: String, countText: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(tint)
                .shadow(color: .black.opacity(0.22), radius: 12, x: 0, y: 4)

            Text(countText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private func viewerAvatar(urlString: String?, size: CGFloat) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Circle()
                        .fill(Color.white.opacity(0.14))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.white.opacity(0.7))
                        )
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1.5))
        } else {
            Circle()
                .fill(Color.white.opacity(0.14))
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "person.fill")
                        .foregroundStyle(.white.opacity(0.72))
                )
                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 1.5))
        }
    }

    private func postDisplayName(for post: MindLoomPostRecord) -> String {
        let cleaned = (post.authorName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? creatorName : cleaned
    }

    private func viewerHandle(for post: MindLoomPostRecord) -> String {
        let base = postDisplayName(for: post).trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let source = base.isEmpty ? fallback : base
        let cleaned = source
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "_" }
            .joined()
            .replacingOccurrences(of: "__", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return cleaned.isEmpty ? "@mindloom" : "@\(cleaned)"
    }

    private func relativeViewerTimestamp(for post: MindLoomPostRecord) -> String {
        guard let date = post.timestamp?.dateValue() else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func compactCountText(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName))
    }

    private func shareText(for post: MindLoomPostRecord) -> String {
        let author = postDisplayName(for: post)
        let text = (post.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = text.isEmpty ? "Check out \(author) on MindLoom." : "\(author): \(text)"
        guard let link = post.liveShareLink else { return base }
        return "\(base)\n\(link.absoluteString)"
    }

    @ViewBuilder
    private func fallbackMediaBackground(mediaType: String) -> some View {
        LinearGradient(
            colors: [
                Color(red: 0.09, green: 0.11, blue: 0.18),
                Color(red: 0.12, green: 0.30, blue: 0.43),
                Color(red: 0.06, green: 0.24, blue: 0.36)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            VStack(spacing: 10) {
                Image(systemName: mediaGlyph(for: mediaType))
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.92))
                Text(mediaType == "DOCUMENT" ? "Open the attachment" : "Media Post")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
    }

    private func mediaGlyph(for mediaType: String) -> String {
        switch mediaType {
        case "VIDEO": return "video.fill"
        case "DOCUMENT": return "doc.fill"
        default: return "photo.fill"
        }
    }
}

struct MindLoomVideoPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> MindLoomVideoPlayerUIView {
        let view = MindLoomVideoPlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: MindLoomVideoPlayerUIView, context: Context) {
        uiView.playerLayer.player = player
        uiView.playerLayer.videoGravity = videoGravity
    }
}

final class MindLoomVideoPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

enum MindLoomVideoAudioSessionCoordinator {
    static func activatePlayback() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true, options: [])
        } catch {
            // Best-effort session configuration; video playback can still continue.
        }
    }
}

private struct MindLoomFullscreenVideoView: View {
    let url: URL
    @Binding var isMuted: Bool
    let shouldPlay: Bool
    @State private var player: AVPlayer

    init(url: URL, isMuted: Binding<Bool>, shouldPlay: Bool) {
        self.url = url
        _isMuted = isMuted
        self.shouldPlay = shouldPlay
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        MindLoomVideoPlayerLayerView(
            player: player,
            videoGravity: .resizeAspectFill
        )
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

private struct MindLoomLinkedMediaDocumentView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.isOpaque = false
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != url {
            uiView.load(URLRequest(url: url))
        }
    }
}

private struct MindLoomProfileVerticalPager<Page: View>: View {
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

private struct MindLoomProfileCard<Content: View>: View {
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
