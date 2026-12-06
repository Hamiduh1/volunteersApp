import Foundation
import Combine
import FirebaseFirestore

enum MindLoomFeedScope: String, CaseIterable, Identifiable {
    case forYou = "For You"
    case following = "Following"

    var id: String { rawValue }
}

@MainActor
final class MindLoomFeedViewModel: ObservableObject {
    @Published private(set) var posts: [MindLoomPostRecord] = []
    @Published private(set) var followingIds: Set<String> = []
    @Published private(set) var blockedUserIds: Set<String> = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    @Published private(set) var creatorSearchResults: [MindLoomCreatorSearchResult] = []
    @Published private(set) var likingPostIds: Set<String> = []
    @Published private(set) var followUpdatingAuthorIds: Set<String> = []
    @Published private(set) var commentsByPostId: [String: [MindLoomCommentRecord]] = [:]
    @Published private(set) var commentingPostIds: Set<String> = []
    private var commentLoadGenerations: [String: Int] = [:]
    @Published private(set) var deletingPostIds: Set<String> = []
    @Published private(set) var updatingPostIds: Set<String> = []
    @Published var selectedScope: MindLoomFeedScope = .forYou
    @Published var postText = ""
    @Published var creatorSearchQuery = ""
    @Published var isLoading = false
    @Published var isPosting = false
    @Published private(set) var isSearchingCreators = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    static let termsRequiredMessage = "Agree to the Community Guidelines before posting or commenting. Tap + to review them."

    private let repository = CommunityRepository()
    private let safetyRepository = UserSafetyRepository()
    private var postsListener: ListenerRegistration?
    private var sentInvitationsListener: ListenerRegistration?
    private var creatorSearchTask: Task<Void, Never>?
    private var currentUser: AppSessionUser?
    private var refreshInFlight = false
    private var lastRefreshAt: Date?
    private let minRefreshInterval: TimeInterval = 1.5

    var displayedPosts: [MindLoomPostRecord] {
        let visible = posts.filter { post in
            guard let authorId = post.authorId?.trimmingCharacters(in: .whitespacesAndNewlines), !authorId.isEmpty else {
                return true
            }
            return !blockedUserIds.contains(authorId)
        }
        guard selectedScope == .following else { return visible }
        return visible.filter { post in
            guard let authorId = post.authorId, !authorId.isEmpty else { return false }
            return followingIds.contains(authorId)
        }
    }

    var displayedCreatorSearchResults: [MindLoomCreatorSearchResult] {
        let cleanQuery = creatorSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanQuery.count >= 2 else {
            return localCreatorsFromFeed(matching: cleanQuery)
        }

        let lowered = cleanQuery.lowercased()
        var merged: [String: MindLoomCreatorSearchResult] = [:]
        for creator in creatorSearchResults where creatorMatches(creator, lowered: lowered) {
            merged[creator.uid] = creator
        }
        for creator in localCreatorsFromFeed(matching: cleanQuery) {
            merged[creator.uid] = creator
        }
        return merged.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func startObservers(for user: AppSessionUser) {
        currentUser = user
        stopObservers()

        postsListener = repository.observeMindLoomPosts { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let incoming):
                    self.posts = incoming
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        sentInvitationsListener = repository.observeSentMindLoomInvitations(senderUid: user.uid) { [weak self] result in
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
        postsListener?.remove()
        postsListener = nil
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
        creatorSearchTask?.cancel()
        creatorSearchTask = nil
    }

    func scheduleCreatorSearch() {
        creatorSearchTask?.cancel()
        let cleanQuery = creatorSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanQuery.count >= 2, let currentUser else {
            creatorSearchResults = []
            isSearchingCreators = false
            return
        }

        let querySnapshot = cleanQuery
        creatorSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isSearchingCreators = true
            defer { isSearchingCreators = false }

            let results = await repository.searchMindLoomCreators(
                currentUid: currentUser.uid,
                query: querySnapshot
            )
            guard !Task.isCancelled else { return }
            guard creatorSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == querySnapshot else { return }
            creatorSearchResults = results
        }
    }

    func resetCreatorSearch() {
        creatorSearchQuery = ""
        creatorSearchResults = []
        creatorSearchTask?.cancel()
        creatorSearchTask = nil
        isSearchingCreators = false
    }

    func refresh(for user: AppSessionUser) async {
        if refreshInFlight { return }
        if let last = lastRefreshAt, Date().timeIntervalSince(last) < minRefreshInterval { return }
        refreshInFlight = true
        lastRefreshAt = Date()
        currentUser = user
        isLoading = posts.isEmpty
        errorMessage = nil
        statusMessage = nil
        defer {
            isLoading = false
            refreshInFlight = false
        }

        var encounteredErrors: [String] = []

        if posts.isEmpty {
            do {
                posts = try await repository.fetchMindLoomPosts()
            } catch {
                encounteredErrors.append("Feed: \(AppErrorMapper.message(from: error))")
            }
        }

        do {
            var following = try await repository.fetchFollowingIds(currentUid: user.uid)
            following.insert(user.uid)
            followingIds = following
        } catch {
            encounteredErrors.append("Following: \(AppErrorMapper.message(from: error))")
        }

        do {
            blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                encounteredErrors.append("Blocked users: \(AppErrorMapper.message(from: error))")
            }
        }

        do {
            sentInvitationUserIds = try await repository.fetchSentMindLoomInvitations(senderUid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                encounteredErrors.append("Invitations: \(AppErrorMapper.message(from: error))")
            }
        }

        if !encounteredErrors.isEmpty {
            errorMessage = encounteredErrors.joined(separator: "\n")
        }
    }

    @discardableResult
    func createPost(user: AppSessionUser, attachment: CommunityAttachmentDraft?) async -> Bool {
        guard !isPosting else { return false }
        let text = postText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || attachment != nil else { return false }
        guard CommunityTermsAcceptance.isAccepted(uid: user.uid) else {
            errorMessage = Self.termsRequiredMessage
            return false
        }

        isPosting = true
        errorMessage = nil
        statusMessage = nil
        defer { isPosting = false }

        do {
            try await repository.createMindLoomPost(user: user, text: text, attachment: attachment)
            postText = ""
            statusMessage = "Post shared to MindLoom."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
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
                    self.statusMessage = currentlyLiked ? "Like removed." : "Post liked."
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
        profileImageUrl: String? = nil
    ) async -> Bool {
        do {
            try await ContentSafetyActions.submitReport(target: target, reporter: user, reason: reason, details: details)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
        if alsoBlock {
            _ = await blockUser(
                user: user,
                userId: target.reportedUid,
                name: target.reportedName,
                profileImageUrl: profileImageUrl
            )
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
            followingIds.remove(cleanUserId)
            statusMessage = "\(name) is blocked. You won't see their posts or comments."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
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

    func postComment(user: AppSessionUser, post: MindLoomPostRecord, text: String) async {
        let postId = (post.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !postId.isEmpty else { return }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        guard CommunityTermsAcceptance.isAccepted(uid: user.uid) else {
            errorMessage = Self.termsRequiredMessage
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

    func updatePost(user: AppSessionUser, postId: String, text: String) async {
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPostId.isEmpty else { return }
        guard !updatingPostIds.contains(cleanPostId) else { return }
        updatingPostIds.insert(cleanPostId)
        defer { updatingPostIds.remove(cleanPostId) }

        do {
            try await repository.updateMindLoomPost(authorUid: user.uid, postId: cleanPostId, newText: text)
            if let index = posts.firstIndex(where: { $0.id == cleanPostId }) {
                var updated = posts[index]
                updated.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                posts[index] = updated
            }
            statusMessage = "Post updated successfully."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func deletePost(user: AppSessionUser, postId: String) async {
        let cleanPostId = postId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPostId.isEmpty else { return }
        guard !deletingPostIds.contains(cleanPostId) else { return }
        deletingPostIds.insert(cleanPostId)
        defer { deletingPostIds.remove(cleanPostId) }

        do {
            try await repository.deleteMindLoomPost(authorUid: user.uid, postId: cleanPostId)
            posts.removeAll { $0.id == cleanPostId }
            commentsByPostId.removeValue(forKey: cleanPostId)
            statusMessage = "Post deleted."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendChatInvitation(user: AppSessionUser, targetUserId: String) async {
        errorMessage = nil
        statusMessage = nil
        let cleanTarget = targetUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTarget.isEmpty else {
            errorMessage = "User info missing."
            return
        }
        guard !sentInvitationUserIds.contains(cleanTarget) else {
            statusMessage = "Invitation already sent."
            return
        }
        do {
            let message = try await repository.sendSponsoredChatInvitation(
                sender: user,
                recipientId: cleanTarget,
                contextLabel: "MindLoom",
                duplicateMessage: "Invitation already sent."
            )
            sentInvitationUserIds.insert(cleanTarget)
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isInvitationSent(for userId: String) -> Bool {
        sentInvitationUserIds.contains(userId)
    }

    func isFollowing(_ authorId: String) -> Bool {
        followingIds.contains(authorId)
    }

    func isFollowUpdating(_ authorId: String) -> Bool {
        followUpdatingAuthorIds.contains(authorId)
    }

    func toggleFollow(authorId: String, currentUserId: String) async {
        let cleanAuthorId = authorId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrentUserId = currentUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAuthorId.isEmpty, !cleanCurrentUserId.isEmpty, cleanAuthorId != cleanCurrentUserId else { return }
        guard !followUpdatingAuthorIds.contains(cleanAuthorId) else { return }

        let wasFollowing = followingIds.contains(cleanAuthorId)
        followUpdatingAuthorIds.insert(cleanAuthorId)
        if wasFollowing {
            followingIds.remove(cleanAuthorId)
        } else {
            followingIds.insert(cleanAuthorId)
        }

        do {
            try await repository.setFollow(
                currentUid: cleanCurrentUserId,
                targetUid: cleanAuthorId,
                follow: !wasFollowing
            )
            statusMessage = wasFollowing ? "Unfollowed." : "Following."
        } catch {
            if wasFollowing {
                followingIds.insert(cleanAuthorId)
            } else {
                followingIds.remove(cleanAuthorId)
            }
            errorMessage = AppErrorMapper.message(from: error)
        }

        followUpdatingAuthorIds.remove(cleanAuthorId)
    }

    private func localCreatorsFromFeed(matching query: String) -> [MindLoomCreatorSearchResult] {
        var seen = Set<String>()
        var output: [MindLoomCreatorSearchResult] = []
        let lowered = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        for post in displayedPosts {
            let authorId = (post.authorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !authorId.isEmpty, !seen.contains(authorId), !blockedUserIds.contains(authorId) else { continue }
            let name = (post.authorName ?? "User").trimmingCharacters(in: .whitespacesAndNewlines)
            let creator = MindLoomCreatorSearchResult(
                uid: authorId,
                name: name.isEmpty ? "User" : name,
                username: "",
                profileImageUrl: post.authorProfileUrl
            )
            if lowered.isEmpty || creatorMatches(creator, lowered: lowered) {
                seen.insert(authorId)
                output.append(creator)
            }
        }
        return output.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func creatorMatches(_ creator: MindLoomCreatorSearchResult, lowered: String) -> Bool {
        creator.name.lowercased().contains(lowered)
            || creator.username.lowercased().contains(lowered)
            || creator.displayHandle.lowercased().contains(lowered)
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
