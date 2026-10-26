import Combine
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum MindLoomShareMediaKind {
    case image
    case video
    case document

    init?(mediaType: String?) {
        switch (mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "IMAGE": self = .image
        case "VIDEO": self = .video
        case "DOCUMENT": self = .document
        default: return nil
        }
    }

    var noun: String {
        switch self {
        case .image: return "photo"
        case .video: return "video"
        case .document: return "document"
        }
    }

    var expectedType: UTType {
        switch self {
        case .image: return .image
        case .video: return .movie
        case .document: return .content
        }
    }

    var fallbackExtension: String {
        switch self {
        case .image: return "jpg"
        case .video: return "mp4"
        case .document: return "pdf"
        }
    }
}

/// Downloads a MindLoom post's media and hands the actual file (not a text summary) to the system share sheet.
@MainActor
final class MindLoomMediaShareController: ObservableObject {
    @Published private(set) var preparingPostKey: String?
    @Published var errorMessage: String?

    private var activeTask: Task<Void, Never>?

    var isBusy: Bool { preparingPostKey != nil }

    func isPreparing(_ postKey: String) -> Bool {
        preparingPostKey == postKey
    }

    static func shareableMedia(for post: MindLoomPostRecord) -> (kind: MindLoomShareMediaKind, url: URL)? {
        guard let kind = MindLoomShareMediaKind(mediaType: post.mediaType) else { return nil }
        let urlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let url = URL(string: urlText),
            let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http"
        else { return nil }
        return (kind, url)
    }

    static func canShareMedia(_ post: MindLoomPostRecord) -> Bool {
        shareableMedia(for: post) != nil
    }

    func share(post: MindLoomPostRecord, postKey: String, authorName: String) {
        guard !isBusy, let media = Self.shareableMedia(for: post) else { return }
        preparingPostKey = postKey
        let baseName = Self.fileBaseName(kind: media.kind, authorName: authorName)
        let expectedType = media.kind.expectedType
        let fallbackExtension = media.kind.fallbackExtension

        activeTask = Task { [weak self] in
            do {
                let fileURL = try await Self.downloadToShareFolder(
                    from: media.url,
                    expectedType: expectedType,
                    fallbackExtension: fallbackExtension,
                    baseName: baseName
                )
                guard let self, !Task.isCancelled else {
                    Self.removeShareFolder(containing: fileURL)
                    return
                }
                self.preparingPostKey = nil
                self.presentShareSheet(for: fileURL)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.preparingPostKey = nil
                self.errorMessage = "Couldn't prepare this \(media.kind.noun) to share. \(AppErrorMapper.message(from: error))"
            }
        }
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        preparingPostKey = nil
    }

    private func presentShareSheet(for fileURL: URL) {
        guard let presenter = Self.topViewController() else {
            Self.removeShareFolder(containing: fileURL)
            errorMessage = "Couldn't open the share sheet. Please try again."
            return
        }

        let controller = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            Self.removeShareFolder(containing: fileURL)
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
        let window = (activeScenes.isEmpty ? scenes : activeScenes)
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private static func fileBaseName(kind: MindLoomShareMediaKind, authorName: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleanedAuthor = String(authorName.unicodeScalars.filter { allowed.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let author = String(cleanedAuthor.prefix(40))
        let noun = kind.noun.capitalized
        return author.isEmpty ? "MindLoom \(noun)" : "MindLoom \(noun) - \(author)"
    }

    nonisolated private static func downloadToShareFolder(
        from remoteURL: URL,
        expectedType: UTType,
        fallbackExtension: String,
        baseName: String
    ) async throws -> URL {
        let (downloadedURL, response) = try await URLSession.shared.download(from: remoteURL)
        let fileManager = FileManager.default
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? fileManager.removeItem(at: downloadedURL)
            throw NSError(
                domain: "MindLoomMediaShare",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "The file couldn't be downloaded (HTTP \(http.statusCode))."]
            )
        }
        if Task.isCancelled {
            try? fileManager.removeItem(at: downloadedURL)
            throw CancellationError()
        }

        let fileExtension = resolvedExtension(
            remoteURL: remoteURL,
            mimeType: response.mimeType,
            expectedType: expectedType,
            fallbackExtension: fallbackExtension
        )
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("MindLoomShare", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        try fileManager.moveItem(at: downloadedURL, to: destination)
        return destination
    }

    nonisolated private static func resolvedExtension(
        remoteURL: URL,
        mimeType: String?,
        expectedType: UTType,
        fallbackExtension: String
    ) -> String {
        let pathExtension = remoteURL.pathExtension.lowercased()
        if !pathExtension.isEmpty,
           let type = UTType(filenameExtension: pathExtension),
           type.conforms(to: expectedType) {
            return pathExtension
        }
        if let mimeType,
           let type = UTType(mimeType: mimeType),
           type.conforms(to: expectedType),
           let preferred = type.preferredFilenameExtension {
            return preferred
        }
        return fallbackExtension
    }

    nonisolated private static func removeShareFolder(containing fileURL: URL) {
        try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
    }
}

struct MindLoomMediaShareAlertModifier: ViewModifier {
    @ObservedObject var controller: MindLoomMediaShareController

    func body(content: Content) -> some View {
        content
            .alert(
                "Share Failed",
                isPresented: Binding(
                    get: { controller.errorMessage != nil },
                    set: { if !$0 { controller.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(controller.errorMessage ?? "")
            }
            .onDisappear {
                controller.cancel()
            }
    }
}
