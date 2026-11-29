import SwiftUI
import AppKit

/// In-memory cache of decoded thumbnails keyed by file path.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var inFlight: [String: [(NSImage?) -> Void]] = [:]

    init() {
        cache.countLimit = 600
    }

    func cached(_ path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
    }

    func image(for path: String, completion: @escaping @Sendable (NSImage?) -> Void) {
        if let img = cached(path) { completion(img); return }
        lock.lock()
        if inFlight[path] != nil {
            inFlight[path]!.append(completion)
            lock.unlock()
            return
        }
        inFlight[path] = [completion]
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let img = NSImage(contentsOfFile: path)
            if let img { cache.setObject(img, forKey: path as NSString) }
            lock.lock()
            let waiters = inFlight.removeValue(forKey: path) ?? []
            lock.unlock()
            for w in waiters { w(img) }
        }
    }

    func invalidate(_ path: String) {
        cache.removeObject(forKey: path as NSString)
    }

    /// Pixel size of a cached image, or nil when not yet loaded.
    func pixelSize(_ path: String) -> CGSize? {
        guard let img = cached(path), let rep = img.representations.first else { return nil }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

/// Loads a thumbnail from disk off the main thread and shows it scaled to fill.
struct ThumbnailImage: View {
    let path: String
    var contentMode: ContentMode = .fill
    @State private var image: NSImage?
    @State private var loadedPath: String?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else {
                    Theme.surface
                }
            }
            .clipped()
        .task(id: path) {
            if let cached = ImageCache.shared.cached(path) {
                image = cached
                loadedPath = path
                return
            }
            let p = path
            let img: NSImage? = await withCheckedContinuation { cont in
                ImageCache.shared.image(for: p) { cont.resume(returning: $0) }
            }
            if !Task.isCancelled {
                image = img
                loadedPath = p
            }
        }
    }
}
