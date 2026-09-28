import Foundation
import Combine

@MainActor
final class MindLoomProfileViewModel: ObservableObject {
    @Published private(set) var summary: MindLoomProfileSummary?
    @Published private(set) var posts: [MindLoomPostRecord] = []
    @Published var isFollowing = false
    @Published var isFollowUpdating = false
    @Published var statusMessage: String?
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let repository = CommunityRepository()

    var mediaThreadPosts: [MindLoomPostRecord] {
        posts.filter { post in
            let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let mediaUrl = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mediaUrl.isEmpty else { return false }
            return mediaType == "IMAGE" || mediaType == "VIDEO" || mediaType == "DOCUMENT"
        }
    }

    func refresh(authorId: String, currentUserId: String) async {
        guard !authorId.isEmpty else { return }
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
            statusMessage = followTarget ? "Following." : "Unfollowed."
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
        do {
            let message = try await repository.sendSponsoredChatInvitation(
                sender: currentUser,
                recipientId: cleanAuthorId,
                contextLabel: "MindLoom",
                duplicateMessage: "Invitation already sent."
            )
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
