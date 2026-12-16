import Foundation
import UIKit

/// In-memory cache for decoded remote images with in-flight request deduplication.
/// Backed by `URLCache.shared` for disk caching across launches.
@MainActor
final class ImageCache {
    static let shared = ImageCache()

    private let cache = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        cache.totalCostLimit = 256 * 1024 * 1024
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL) async -> UIImage? {
        if let cached = image(for: url) {
            return cached
        }
        if let existing = inFlight[url] {
            return await existing.value
        }

        let task = Task.detached(priority: .utility) { () -> UIImage? in
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let image = UIImage(data: data) else {
                return nil
            }
            // Force bitmap decode off the main actor so the first frame doesn't hitch.
            _ = image.cgImage
            return image
        }
        inFlight[url] = task
        let loaded = await task.value
        inFlight[url] = nil

        if let loaded {
            let pixels = loaded.size.width * loaded.scale * loaded.size.height * loaded.scale
            cache.setObject(loaded, forKey: url as NSURL, cost: Int(pixels * 4))
        }
        return loaded
    }
}
