import Foundation
import Combine
import FirebaseFirestore

@MainActor
final class MindLoomProfileViewModel: ObservableObject {
    @Published private(set) var summary: MindLoomProfileSummary?
    @Published private(set) var posts: [MindLoomPostRecord] = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    @Published private(set) var likingPostIds: Set<String> = []
    @Published private(set) var commentsByPostId: [String: [MindLoomCommentRecord]] = [:]
    @Published private(set) var commentingPostIds: Set<String> = []
    private var commentLoadGenerations: [String: Int] = [:]
    @Published var isFollowing = false
    @Published var isFollowUpdating = false
    @Published var statusMessage: String?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var blockedUserIds: Set<String> = []

    private let repository = CommunityRepository()
    private let safetyRepository = UserSafetyRepository()
    private var sentInvitationsListener: ListenerRegistration?
    private var currentUserId: String?

    /// Photo/video/document posts that the immersive viewer can actually play.
    var mediaThreadPosts: [MindLoomPostRecord] {
        posts.filter { post in
            let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let mediaUrl = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mediaUrl.isEmpty else { return false }
            return mediaType == "IMAGE" || mediaType == "VIDEO" || mediaType == "DOCUMENT"
        }
    }

    /// All creator posts for the profile showcase (text, live, and media).
    var showcasePosts: [MindLoomPostRecord] {
        posts
    }

    func startObservers(currentUserId: String) {
        let cleanUid = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        self.currentUserId = cleanUid
        stopObservers()

        sentInvitationsListener = repository.observeSentMindLoomInvitations(senderUid: cleanUid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let recipientIds):
                    self.sentInvitationUserIds = recipientIds
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    func stopObservers() {
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
    }

    func refresh(authorId: String, currentUserId: String) async {
        guard !authorId.isEmpty else { return }
        self.currentUserId = currentUserId
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        var refreshedSummary: MindLoomProfileSummary?
        var refreshedPosts: [MindLoomPostRecord] = []
        var refreshedIsFollowing = false
        var encounteredErrors: [String] = []

        do {
            refreshedSummary = try await repository.fetchMindLoomProfile(authorId: authorId)
        } catch {
            encounteredErrors.append("Profile: \(AppErrorMapper.message(from: error))")
        }

        do {
            refreshedPosts = try await repository.fetchMindLoomPosts(authorId: authorId)
        } catch {
            encounteredErrors.append("Posts: \(AppErrorMapper.message(from: error))")
        }

        do {
            refreshedIsFollowing = try await repository.isFollowing(currentUid: currentUserId, targetUid: authorId)
        } catch {
            refreshedIsFollowing = false
            encounteredErrors.append("Follow status: \(AppErrorMapper.message(from: error))")
        }

        do {
            sentInvitationUserIds = try await repository.fetchSentMindLoomInvitations(senderUid: currentUserId)
        } catch {
            if !isPermissionDenied(error) {
                encounteredErrors.append("Invitations: \(AppErrorMapper.message(from: error))")
            }
        }

        if let blocked = try? await safetyRepository.fetchBlockedUserIds(uid: currentUserId) {
            blockedUserIds = blocked
        }

        summary = refreshedSummary
        posts = refreshedPosts
        isFollowing = refreshedIsFollowing

        if !encounteredErrors.isEmpty {
            errorMessage = encounteredErrors.joined(separator: "\n")
        }
    }

    func toggleFollow(authorId: String, currentUserId: String) async {
        guard !authorId.isEmpty, !currentUserId.isEmpty, authorId != currentUserId else { return }
        guard !isFollowUpdating else { return }
        let followTarget = !isFollowing
        isFollowUpdating = true
        defer { isFollowUpdating = false }

        do {
            try await repository.setFollow(currentUid: currentUserId, targetUid: authorId, follow: followTarget)
            await refresh(authorId: authorId, currentUserId: currentUserId)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendChatInvitation(currentUser: AppSessionUser, authorId: String) async {
        errorMessage = nil
        statusMessage = nil
        let cleanAuthorId = authorId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorId.isEmpty else {
            errorMessage = "User info missing."
            return
        }
        guard !sentInvitationUserIds.contains(cleanAuthorId) else {
            statusMessage = "Invitation already sent."
            return
        }
        do {
            let message = try await repository.sendSponsoredChatInvitation(
                sender: currentUser,
                recipientId: cleanAuthorId,
                contextLabel: "MindLoom",
                duplicateMessage: "Invitation already sent."
            )
            sentInvitationUserIds.insert(cleanAuthorId)
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isInvitationSent(for userId: String) -> Bool {
        sentInvitationUserIds.contains(userId)
    }

    func toggleLike(post: MindLoomPostRecord, uid: String) {
        guard let postId = post.id, !postId.isEmpty else { return }
        guard !likingPostIds.contains(postId) else { return }
        setLiking(postId, isActive: true)

        let currentlyLiked = (post.likes ?? []).contains(uid)
        updateLocalLikes(postId: postId, uid: uid, like: !currentlyLiked)

        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.toggleMindLoomLike(post: post, uid: uid)
                await MainActor.run {
                    self.setLiking(postId, isActive: false)
                }
            } catch {
                await MainActor.run {
                    self.updateLocalLikes(postId: postId, uid: uid, like: currentlyLiked)
                    self.setLiking(postId, isActive: false)
                    self.errorMessage = AppErrorMapper.message(from: error)
                }
            }
        }
    }

    func loadComments(for post: MindLoomPostRecord) async {
        guard let postId = post.id, !postId.isEmpty else { return }
        guard !commentingPostIds.contains(postId) else { return }
        await refreshComments(for: post, postId: postId)
    }

    /// A newer refresh supersedes older in-flight loads so a just-posted reply is never overwritten by a stale fetch.
    private func refreshComments(
        for post: MindLoomPostRecord,
        postId: String,
        excludingLocalCommentId: String? = nil
    ) async {
        let generation = (commentLoadGenerations[postId] ?? 0) + 1
        commentLoadGenerations[postId] = generation
        commentingPostIds.insert(postId)
        defer {
            if commentLoadGenerations[postId] == generation {
                commentingPostIds.remove(postId)
            }
        }

        do {
            let comments = try await repository.fetchMindLoomComments(post: post)
            guard commentLoadGenerations[postId] == generation else { return }
            let pendingLocal = (commentsByPostId[postId] ?? []).filter { comment in
                let id = comment.id ?? ""
                return id.hasPrefix("local-") && id != excludingLocalCommentId
            }
            commentsByPostId[postId] = comments + pendingLocal
        } catch {
            guard commentLoadGenerations[postId] == generation else { return }
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func deleteComment(post: MindLoomPostRecord, comment: MindLoomCommentRecord) async {
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let commentId = (comment.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !postId.isEmpty, !commentId.isEmpty, !commentId.hasPrefix("local-") else { return }
        do {
            try await repository.deleteMindLoomComment(post: post, commentId: commentId)
            commentsByPostId[postId]?.removeAll { $0.id == commentId }
            incrementCommentsCount(for: postId, by: -1)
            statusMessage = "Comment deleted."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func visibleComments(forPostId postId: String) -> [MindLoomCommentRecord] {
        (commentsByPostId[postId] ?? []).filter { comment in
            let authorId = (comment.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return authorId.isEmpty || !blockedUserIds.contains(authorId)
        }
    }

    func isBlocked(_ userId: String) -> Bool {
        blockedUserIds.contains(userId.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func submitReport(
        user: AppSessionUser,
        target: ContentReportTarget,
        reason: ContentReportReason,
        details: String,
        alsoBlock: Bool,
        profileImageUrl: String?
    ) async -> Bool {
        do {
            try await ContentSafetyActions.submitReport(target: target, reporter: user, reason: reason, details: details)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
        if alsoBlock {
            await blockUser(user: user, userId: target.reportedUid, name: target.reportedName, profileImageUrl: profileImageUrl)
        }
        statusMessage = "Thanks for reporting. We review reports within 24 hours."
        return true
    }

    @discardableResult
    func blockUser(user: AppSessionUser, userId: String, name: String, profileImageUrl: String?) async -> Bool {
        let cleanUserId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUserId.isEmpty, cleanUserId != user.uid else { return false }
        do {
            try await ContentSafetyActions.block(
                blocker: user,
                blockedUid: cleanUserId,
                blockedName: name,
                profileImageUrl: profileImageUrl
            )
            blockedUserIds.insert(cleanUserId)
            isFollowing = false
            statusMessage = "\(name) is blocked."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func postComment(user: AppSessionUser, post: MindLoomPostRecord, text: String) async {
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !postId.isEmpty else { return }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard CommunityTermsAcceptance.isAccepted(uid: user.uid) else {
            errorMessage = MindLoomFeedViewModel.termsRequiredMessage
            return
        }

        let optimisticCommentId = "local-\(UUID().uuidString)"
        let optimisticComment = MindLoomCommentRecord(
            id: optimisticCommentId,
            authorId: user.uid,
            authorName: userDisplayName(from: user),
            authorProfileUrl: nil,
            text: cleanText,
            isOwnerResponse: nil,
            timestamp: nil
        )

        var optimisticList = commentsByPostId[postId] ?? []
        optimisticList.append(optimisticComment)
        commentsByPostId[postId] = optimisticList
        incrementCommentsCount(for: postId, by: 1)

        do {
            try await repository.postMindLoomComment(user: user, post: post, text: cleanText)
            statusMessage = "Comment posted."
            await refreshComments(for: post, postId: postId, excludingLocalCommentId: optimisticCommentId)
        } catch {
            commentsByPostId[postId] = commentsByPostId[postId]?.filter { $0.id != optimisticCommentId }
            incrementCommentsCount(for: postId, by: -1)
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func updateLocalLikes(postId: String, uid: String, like: Bool) {
        guard let index = posts.firstIndex(where: { $0.id == postId }) else { return }
        var updated = posts[index]
        var likes = updated.likes ?? []
        if like {
            if !likes.contains(uid) { likes.append(uid) }
        } else {
            likes.removeAll { $0 == uid }
        }
        updated.likes = likes
        posts[index] = updated
    }

    private func setLiking(_ postId: String, isActive: Bool) {
        var updated = likingPostIds
        if isActive {
            updated.insert(postId)
        } else {
            updated.remove(postId)
        }
        likingPostIds = updated
    }

    private func incrementCommentsCount(for postId: String, by delta: Int) {
        guard let index = posts.firstIndex(where: { $0.id == postId }) else { return }
        var updated = posts[index]
        let current = updated.commentsCount ?? 0
        updated.commentsCount = max(0, current + delta)
        posts[index] = updated
    }

    private func userDisplayName(from user: AppSessionUser) -> String {
        guard let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else {
            return "User"
        }
        let prefix = email.split(separator: "@").first.map(String.init) ?? email
        let cleanPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanPrefix.isEmpty ? "User" : cleanPrefix
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied")
            || message.contains("insufficient permissions")
            || message.contains("missing or insufficient permissions")
    }
}
