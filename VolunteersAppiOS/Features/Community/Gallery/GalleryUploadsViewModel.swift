import Foundation
import Combine

@MainActor
final class GalleryUploadsViewModel: ObservableObject {
    static let maxPhotosPerUpload = 10

    @Published private(set) var uploads: [GalleryUploadRecord] = []
    @Published private(set) var blockedUserIds: Set<String> = []
    @Published var searchText = ""
    @Published var selectedEvent: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isUploading = false
    @Published private(set) var uploadedCount = 0
    @Published private(set) var uploadTotal = 0
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = GalleryRepository()
    private let safetyRepository = UserSafetyRepository()
    private var uploaderName: String?

    /// Uploads from members the viewer hasn't blocked.
    var visibleUploads: [GalleryUploadRecord] {
        uploads.filter { upload in
            guard let uploader = upload.uploaderId else { return true }
            return !blockedUserIds.contains(uploader)
        }
    }

    var filteredUploads: [GalleryUploadRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return visibleUploads.filter { upload in
            let name = upload.displayEventName
            if let selectedEvent, name.caseInsensitiveCompare(selectedEvent) != .orderedSame {
                return false
            }
            guard !query.isEmpty else { return true }
            return name.localizedCaseInsensitiveContains(query)
                || (upload.uploaderName ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    /// Event names, most recent first, for the filter chips and upload suggestions.
    var eventNames: [String] {
        var seen = Set<String>()
        return visibleUploads.compactMap { upload in
            let name = upload.displayEventName
            return seen.insert(name.lowercased()).inserted ? name : nil
        }
    }

    func refresh(user: AppSessionUser) async {
        isLoading = true
        defer { isLoading = false }

        async let blocked = try? safetyRepository.fetchBlockedUserIds(uid: user.uid)
        do {
            uploads = try await repository.fetchUploads()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
        blockedUserIds = await blocked ?? blockedUserIds
        if let selectedEvent, !eventNames.contains(where: { $0.caseInsensitiveCompare(selectedEvent) == .orderedSame }) {
            self.selectedEvent = nil
        }
    }

    /// Uploads each photo in turn; returns true when all of them were saved.
    func upload(user: AppSessionUser, eventName: String, photos: [Data]) async -> Bool {
        guard !isUploading, !photos.isEmpty else { return false }
        isUploading = true
        uploadedCount = 0
        uploadTotal = photos.count
        errorMessage = nil
        defer {
            isUploading = false
            uploadTotal = 0
        }

        if uploaderName == nil {
            uploaderName = await repository.fetchDisplayName(uid: user.uid)
        }
        for photo in photos {
            do {
                try await repository.uploadImage(
                    user: user,
                    uploaderName: uploaderName ?? "",
                    eventName: eventName,
                    imageData: photo
                )
                uploadedCount += 1
            } catch {
                errorMessage = AppErrorMapper.message(from: error)
                break
            }
        }

        await refresh(user: user)
        let allSaved = uploadedCount == photos.count
        if uploadedCount > 0 {
            statusMessage = allSaved
                ? (uploadedCount == 1 ? "Your photo is in the gallery." : "Your \(uploadedCount) photos are in the gallery.")
                : "\(uploadedCount) of \(photos.count) photos uploaded."
        }
        return allSaved
    }

    func delete(_ upload: GalleryUploadRecord, user: AppSessionUser) async -> Bool {
        do {
            try await repository.deleteUpload(upload, currentUid: user.uid)
            uploads.removeAll { $0.id == upload.id }
            statusMessage = "Photo deleted."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func report(
        _ upload: GalleryUploadRecord,
        reporter: AppSessionUser,
        reason: ContentReportReason,
        details: String,
        alsoBlock: Bool
    ) async -> Bool {
        guard let target = upload.reportTarget else { return false }
        do {
            try await ContentSafetyActions.submitReport(
                target: target,
                reporter: reporter,
                reason: reason,
                details: details
            )
            if alsoBlock {
                try await ContentSafetyActions.block(
                    blocker: reporter,
                    blockedUid: target.reportedUid,
                    blockedName: target.reportedName,
                    profileImageUrl: nil
                )
                blockedUserIds.insert(target.reportedUid)
            }
            statusMessage = alsoBlock
                ? "Thanks. We'll review this photo, and you won't see \(target.reportedName)'s photos anymore."
                : "Thanks. We'll review this photo within 24 hours."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func block(uploaderOf upload: GalleryUploadRecord, blocker: AppSessionUser) async {
        guard let uid = upload.uploaderId, !uid.isEmpty, uid != blocker.uid else { return }
        do {
            try await ContentSafetyActions.block(
                blocker: blocker,
                blockedUid: uid,
                blockedName: upload.displayUploaderName,
                profileImageUrl: nil
            )
            blockedUserIds.insert(uid)
            statusMessage = "Blocked. You won't see \(upload.displayUploaderName)'s photos anymore."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}

extension GalleryUploadRecord {
    var displayEventName: String {
        let name = (self.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled event" : name
    }

    var displayUploaderName: String {
        let name = (uploaderName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "A member" : name
    }

    var reportTarget: ContentReportTarget? {
        guard let uploaderId, !uploaderId.isEmpty, let id, !id.isEmpty else { return nil }
        return ContentReportTarget(
            kind: .galleryPhoto,
            reportedUid: uploaderId,
            reportedName: displayUploaderName,
            contextLabel: "Gallery photo · \(displayEventName)",
            contentPath: "galleryUploads/\(id)"
        )
    }
}
