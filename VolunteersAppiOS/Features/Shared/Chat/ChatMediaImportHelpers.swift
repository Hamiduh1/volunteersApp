import AVFoundation
import FirebaseStorage
import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

enum ChatMediaImportHelpers {
    private static let imageMaxDimension: CGFloat = 2048
    private static let imageJPEGQuality: CGFloat = 0.78
    private static let videoMaxBytes = 20 * 1024 * 1024
    private static let audioMaxBytes = 8 * 1024 * 1024

    static var isPhotoLibraryAccessDenied: Bool {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .denied, .restricted:
            return true
        default:
            return false
        }
    }

    static var limitedLibraryAccessHint: String {
        "Full Photos access is off in Settings. You can still pick a photo or video from the system chooser below."
    }

    static func makePhotoDraft(from imageData: Data) -> PendingChatMediaDraft? {
        guard let jpeg = makeChatReadyImageJPEGData(from: imageData) else { return nil }
        return PendingChatMediaDraft(
            type: .image,
            data: jpeg,
            contentType: "image/jpeg",
            fileExtension: "jpg",
            fileName: "photo.jpg",
            byteCount: Int64(jpeg.count),
            uploadSourceFileURL: nil,
            previewImageData: jpeg,
            durationSeconds: nil
        )
    }

    static func makeVideoDraft(
        copyingFrom pickedFileURL: URL,
        preferredFileName: String
    ) -> PendingChatMediaDraft? {
        do {
            let rawExt = pickedFileURL.pathExtension.lowercased()
            let normalizedExt = rawExt.isEmpty ? "mp4" : rawExt
            let dest = try copyPickedFileToTemporaryUploadSource(
                pickedFileURL,
                prefix: "chat_video_upload",
                fileExtension: normalizedExt
            )
            return makeVideoDraft(atTemporaryFile: dest, preferredFileName: preferredFileName, normalizedExt: normalizedExt)
        } catch {
            return nil
        }
    }

    static func makeVideoDraft(from videoData: Data, preferredFileName: String = "video.mp4") -> PendingChatMediaDraft? {
        guard !videoData.isEmpty, videoData.count <= videoMaxBytes else { return nil }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("chat_video_upload_\(UUID().uuidString).mp4")
        do {
            try videoData.write(to: dest, options: .atomic)
            return makeVideoDraft(atTemporaryFile: dest, preferredFileName: preferredFileName, normalizedExt: "mp4")
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
    }

    static func userFacingPhotoLoadFailure() -> String {
        if isPhotoLibraryAccessDenied {
            return "Could not load this photo. Open Settings > Volunteers App > Photos and allow access, or pick another photo from the chooser."
        }
        return "Could not load this photo. Try another image or a smaller file."
    }

    static func userFacingVideoLoadFailure() -> String {
        if isPhotoLibraryAccessDenied {
            return "Could not load this video. Open Settings > Volunteers App > Photos and allow access, or pick a shorter clip from the chooser."
        }
        return "Could not prepare this video. Try a shorter clip or another format (MP4/MOV)."
    }

    static func userFacingUploadFailure(from error: Error) -> String {
        let nsError = error as NSError
        let mapped = AppErrorMapper.message(from: error)
        let lower = mapped.lowercased()

        if nsError.domain == "ChatRepository" {
            switch nsError.code {
            case 33:
                return "Video must be under 20 MB. Try a shorter clip or lower resolution."
            case 35:
                return "Photo must be under 8 MB after compression. Try a smaller image."
            case 36:
                return "Upload could not start because app security verification failed. Reopen the app and try again."
            case 37:
                return mapped
            case 38:
                return "Voice message must be under 8 MB. Try a shorter recording."
            default:
                break
            }
        }

        if nsError.domain == StorageErrorDomain,
           let code = StorageErrorCode(rawValue: nsError.code) {
            switch code {
            case .unauthenticated:
                return "Your sign-in session expired. Sign in again, reopen this chat, and retry the upload."
            case .unauthorized:
                if !mapped.isEmpty,
                   !lower.contains("permission denied for this action") {
                    return mapped
                }
                return """
                Firebase blocked this upload. Common causes: you left this chat, the other person blocked you, \
                App Check is not configured for this build, or Storage rules are out of date. Sign out/in, reopen the chat, and retry.
                """
            default:
                break
            }
        }

        if lower.contains("app security check") || lower.contains("app check") {
            return "Upload could not start because app security verification failed. Reopen the app and try again."
        }
        if lower.contains("timed out") && lower.contains("upload") {
            return mapped
        }
        if lower.contains("no longer available") {
            return mapped
        }
        if lower.contains("permission denied")
            || lower.contains("does not have permission")
            || lower.contains("unauthorized")
            || lower.contains("firebase storage refused") {
            return """
            Upload was blocked by server permissions. Confirm you can still message in this chat, then sign out/in and retry. \
            If it keeps failing, Storage rules or App Check may need to be deployed for this Firebase project.
            """
        }
        return mapped
    }

    static func makeChatReadyImageJPEGData(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let longestEdge = max(size.width, size.height)

        let normalizedImage: UIImage
        if longestEdge > imageMaxDimension, longestEdge > 0 {
            let scale = imageMaxDimension / longestEdge
            let targetSize = CGSize(
                width: max(1, floor(size.width * scale)),
                height: max(1, floor(size.height * scale))
            )
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            normalizedImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            normalizedImage = image
        }

        return normalizedImage.jpegData(compressionQuality: imageJPEGQuality)
    }

    private static func makeVideoDraft(
        atTemporaryFile dest: URL,
        preferredFileName: String,
        normalizedExt: String
    ) -> PendingChatMediaDraft? {
        do {
            let values = try dest.resourceValues(forKeys: [.fileSizeKey])
            let byteCount = Int64(values.fileSize ?? 0)
            guard byteCount > 0, byteCount <= videoMaxBytes else {
                try? FileManager.default.removeItem(at: dest)
                return nil
            }

            let mime = preferredVideoMimeType(for: normalizedExt)
            return PendingChatMediaDraft(
                type: .video,
                data: Data(),
                contentType: mime,
                fileExtension: normalizedExt,
                fileName: preferredFileName.isEmpty ? "video.\(normalizedExt)" : preferredFileName,
                byteCount: byteCount,
                uploadSourceFileURL: dest,
                previewImageData: makeVideoThumbnailData(from: dest),
                durationSeconds: nil
            )
        } catch {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
    }

    static func makeAudioDraft(
        copyingFrom fileURL: URL,
        durationSeconds: TimeInterval
    ) -> PendingChatMediaDraft? {
        do {
            let dest = try copyPickedFileToTemporaryUploadSource(
                fileURL,
                prefix: "chat_voice_upload",
                fileExtension: "m4a"
            )
            let values = try dest.resourceValues(forKeys: [.fileSizeKey])
            let byteCount = Int64(values.fileSize ?? 0)
            guard byteCount > 0, byteCount <= audioMaxBytes else {
                try? FileManager.default.removeItem(at: dest)
                return nil
            }
            return PendingChatMediaDraft(
                type: .audio,
                data: Data(),
                contentType: "audio/mp4",
                fileExtension: "m4a",
                fileName: "voice.m4a",
                byteCount: byteCount,
                uploadSourceFileURL: dest,
                previewImageData: nil,
                durationSeconds: durationSeconds
            )
        } catch {
            return nil
        }
    }

    static func userFacingVoiceRecordFailure() -> String {
        "Could not record a voice message. Check microphone access in Settings > Volunteers App, then try again."
    }

    static func userFacingVoiceTooShort() -> String {
        "Record a little longer to send a voice message."
    }

    @discardableResult
    static func copyPickedFileToTemporaryUploadSource(
        _ pickedFileURL: URL,
        prefix: String,
        fileExtension: String
    ) throws -> URL {
        let cleanExtension = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedExt = cleanExtension.isEmpty ? "bin" : cleanExtension
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)_\(UUID().uuidString).\(normalizedExt)")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }

        let accessing = pickedFileURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                pickedFileURL.stopAccessingSecurityScopedResource()
            }
        }
        try FileManager.default.copyItem(at: pickedFileURL, to: dest)
        return dest
    }

    private static func preferredVideoMimeType(for fileExtension: String) -> String {
        let manual: [String: String] = [
            "mp4": "video/mp4",
            "mov": "video/quicktime",
            "m4v": "video/x-m4v",
            "webm": "video/webm",
            "3gp": "video/3gpp",
            "3gpp": "video/3gpp"
        ]
        if let resolved = manual[fileExtension] {
            return resolved
        }
        return UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "video/mp4"
    }

    private static func makeVideoThumbnailData(from url: URL) -> Data? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let time = CMTime(seconds: 0.2, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.72)
    }
}
