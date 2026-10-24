import SwiftUI
import UIKit
import ImageIO

final class DateHubImageLoader: @unchecked Sendable {
    static let shared = DateHubImageLoader()

    /// Full-screen gallery quality; profile photos are often 12MP camera originals.
    nonisolated private static let maxPixelSize: CGFloat = 1600

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 96 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    func cachedImage(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString.trimmingCharacters(in: .whitespacesAndNewlines) as NSString)
    }

    func loadImage(from urlString: String) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let cached = cachedImage(for: trimmed) {
            return cached
        }
        guard let url = DateHubPresentationSupport.resolveDisplayURL(trimmed) else { return nil }

        let data: Data
        if let cachedResponse = session.configuration.urlCache?.cachedResponse(for: URLRequest(url: url)) {
            data = cachedResponse.data
        } else {
            do {
                let (fetched, response) = try await session.data(from: url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                session.configuration.urlCache?.storeCachedResponse(
                    CachedURLResponse(response: response, data: fetched),
                    for: URLRequest(url: url)
                )
                data = fetched
            } catch {
                return nil
            }
        }

        guard let image = await Self.downsample(data) else { return nil }
        cache.setObject(image, forKey: trimmed as NSString, cost: Self.memoryCost(of: image))
        return image
    }

    private static func downsample(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return UIImage(cgImage: cgImage)
        }.value
    }

    private static func memoryCost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 1 }
        return cgImage.bytesPerRow * cgImage.height
    }
}

struct DateHubCachedRemoteImage: View {
    let urlString: String
    var contentMode: ContentMode = .fill
    var accessibilityLabel: String = "Photo"

    @State private var image: UIImage?
    @State private var loadedURL: String?
    @State private var failed = false

    var body: some View {
        Group {
            if let image, loadedURL == urlString {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .accessibilityLabel(accessibilityLabel)
            } else if failed {
                photoFallback
            } else {
                ZStack {
                    photoFallback
                    ProgressView()
                }
            }
        }
        // Lives on the container so a reused view reloads when it is handed a different URL.
        .task(id: urlString) {
            await load()
        }
    }

    private var photoFallback: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: "person.fill")
                .foregroundStyle(.secondary)
        }
        .accessibilityLabel(accessibilityLabel)
    }

    private func load() async {
        let requested = urlString
        failed = false
        if let cached = DateHubImageLoader.shared.cachedImage(for: requested) {
            image = cached
            loadedURL = requested
            return
        }
        let loaded = await DateHubImageLoader.shared.loadImage(from: requested)
        guard !Task.isCancelled, requested == urlString else { return }
        if let loaded {
            image = loaded
            loadedURL = requested
        } else {
            failed = true
        }
    }
}
