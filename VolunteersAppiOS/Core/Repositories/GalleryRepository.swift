import Foundation
import UIKit
import FirebaseFirestore
import FirebaseStorage

final class GalleryRepository {
    static let maxEventNameLength = 80

    private let db = Firestore.firestore()
    private let storage = Storage.storage()
    private let maxPixelSize: CGFloat = 2048

    func fetchUploads(limit: Int = 300) async throws -> [GalleryUploadRecord] {
        let snapshot = try await db.collection(FirestoreCollection.galleryUploads.rawValue)
            .order(by: "timestamp", descending: true)
            .limit(to: limit)
            .getDocuments()

        return snapshot.documents.compactMap { try? $0.data(as: GalleryUploadRecord.self) }
    }

    func fetchDisplayName(uid: String) async -> String {
        let data = (try? await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument())?.data() ?? [:]
        let name = [data["name"], data["displayName"], data["username"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return String((name ?? "").prefix(Self.maxEventNameLength))
    }

    func uploadImage(
        user: AppSessionUser,
        uploaderName: String,
        eventName: String,
        imageData: Data,
        eventId: String? = nil
    ) async throws {
        try await AppCheckPreflight.ensureTokenReady()

        let cleanName = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw NSError(
                domain: "GalleryRepository",
                code: 8101,
                userInfo: [NSLocalizedDescriptionKey: "Add the event name first."]
            )
        }
        guard cleanName.count <= Self.maxEventNameLength else {
            throw NSError(
                domain: "GalleryRepository",
                code: 8103,
                userInfo: [NSLocalizedDescriptionKey: "Keep the event name under \(Self.maxEventNameLength) characters."]
            )
        }
        guard let jpeg = compressedJPEG(from: imageData) else {
            throw NSError(
                domain: "GalleryRepository",
                code: 8104,
                userInfo: [NSLocalizedDescriptionKey: "That file isn't a photo we can upload."]
            )
        }

        let fileName = "\(UUID().uuidString).jpg"
        let storagePath = "\(StorageFolder.galleryUploads.rawValue)/\(user.uid)/\(fileName)"
        let fileRef = storage.reference().child(storagePath)
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"

        _ = try await fileRef.putDataAsync(jpeg, metadata: metadata)
        let downloadUrl = try await fileRef.downloadURL()

        var data: [String: Any] = [
            "name": cleanName,
            "imageUrl": downloadUrl.absoluteString,
            "imagePathInStorage": storagePath,
            "uploaderId": user.uid,
            "timestamp": FieldValue.serverTimestamp()
        ]
        if !uploaderName.isEmpty {
            data["uploaderName"] = uploaderName
        }
        if let eventId, !eventId.isEmpty {
            data["eventId"] = eventId
        }
        do {
            try await db.collection(FirestoreCollection.galleryUploads.rawValue).document().setData(data)
        } catch {
            try? await fileRef.delete()
            throw error
        }
    }

    func deleteUpload(_ upload: GalleryUploadRecord, currentUid: String) async throws {
        guard let id = upload.id, !id.isEmpty else { return }
        try await db.collection(FirestoreCollection.galleryUploads.rawValue).document(id).delete()
        if upload.uploaderId == currentUid,
           let path = upload.imagePathInStorage, !path.isEmpty {
            try? await storage.reference().child(path).delete()
        }
    }

    private func compressedJPEG(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        guard longest > maxPixelSize else { return image.jpegData(compressionQuality: 0.82) }
        let scale = maxPixelSize / longest
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.82)
    }
}
