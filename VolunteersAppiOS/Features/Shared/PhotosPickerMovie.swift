import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// File-backed URL for a `PhotosPicker` video (`matching: .videos`), used with `loadTransferable`.
struct PhotosPickerMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: UTType.movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.lowercased()
            let suffix = ext.isEmpty ? "mov" : ext
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("photos_picker_video_\(UUID().uuidString).\(suffix)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PhotosPickerMovie(url: dest)
        }
    }
}
