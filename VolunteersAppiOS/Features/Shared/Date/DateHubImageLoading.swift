import SwiftUI
import UIKit

final class DateHubImageLoader {
    static let shared = DateHubImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession

    private init() {
        cache.countLimit = 200
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 128 * 1024 * 1024
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    func cachedImage(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString as NSString)
    }

    func loadImage(from urlString: String) async -> UIImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let cached = cachedImage(for: trimmed) {
            return cached
        }
        guard let url = DateHubPresentationSupport.resolveDisplayURL(trimmed) else { return nil }

        if let cachedResponse = session.configuration.urlCache?.cachedResponse(for: URLRequest(url: url)),
           let image = UIImage(data: cachedResponse.data) {
            cache.setObject(image, forKey: trimmed as NSString)
            return image
        }

        do {
            let (data, response) = try await session.data(from: url)
            guard let image = UIImage(data: data) else { return nil }
            let cached = CachedURLResponse(response: response, data: data)
            session.configuration.urlCache?.storeCachedResponse(cached, for: URLRequest(url: url))
            cache.setObject(image, forKey: trimmed as NSString)
            return image
        } catch {
            return nil
        }
    }
}

struct DateHubCachedRemoteImage: View {
    let urlString: String
    var contentMode: ContentMode = .fill
    var accessibilityLabel: String = "Photo"

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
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
                .task(id: urlString) {
                    await load()
                }
            }
        }
    }

    private var photoFallback: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: "person.fill")
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        failed = false
        if let cached = DateHubImageLoader.shared.cachedImage(for: urlString) {
            image = cached
            return
        }
        let loaded = await DateHubImageLoader.shared.loadImage(from: urlString)
        if let loaded {
            image = loaded
        } else {
            failed = true
        }
    }
}
