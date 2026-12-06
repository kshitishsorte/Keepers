import AppKit
import ImageIO

/// Decodes images off the main thread, caches them, and skips work that is no longer wanted
/// (e.g. when arrowing quickly through many photos).
final class ImageCache {
    private let cache = NSCache<NSString, CGImage>()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var waiters: [String: [(CGImage?) -> Void]] = [:]
    private var wanted: Set<String> = []
    private let maxPixel: () -> Int?   // nil = full resolution

    init(countLimit: Int, concurrency: Int, maxPixel: @escaping () -> Int?) {
        cache.countLimit = countLimit
        queue.maxConcurrentOperationCount = concurrency
        queue.qualityOfService = .userInitiated
        self.maxPixel = maxPixel
    }

    func cached(_ key: String) -> CGImage? { cache.object(forKey: key as NSString) }

    /// Keys that are still worth decoding. Anything else queued is dropped.
    func setWanted(_ keys: Set<String>) {
        lock.lock(); wanted = keys; lock.unlock()
    }

    func addWanted(_ keys: [String]) {
        lock.lock(); wanted.formUnion(keys); lock.unlock()
    }

    /// Completion runs on the main thread.
    func load(key: String, url: URL, completion: ((CGImage?) -> Void)? = nil) {
        if let img = cached(key) { completion?(img); return }
        lock.lock()
        let isInflight = waiters[key] != nil
        waiters[key, default: []].append(completion ?? { _ in })
        lock.unlock()
        if isInflight { return }

        queue.addOperation { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillWanted = self.wanted.contains(key)
            self.lock.unlock()
            let img = stillWanted ? Self.decode(url, maxPixel: self.maxPixel()) : nil
            if let img { self.cache.setObject(img, forKey: key as NSString) }
            self.lock.lock()
            let cbs = self.waiters.removeValue(forKey: key) ?? []
            self.lock.unlock()
            DispatchQueue.main.async { cbs.forEach { $0(img) } }
        }
    }

    func image(key: String, url: URL) async -> CGImage? {
        await withCheckedContinuation { c in
            DispatchQueue.main.async { self.load(key: key, url: url) { c.resume(returning: $0) } }
        }
    }

    static func decode(_ url: URL, maxPixel: Int?) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var size = maxPixel ?? 0
        if size == 0, let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            size = max(w, h)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // respects camera rotation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

enum Images {
    static var screenPixels: Int {
        let s = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3000
        return Int(s)
    }
    /// Screen-sized version, shown when not zoomed.
    static let display = ImageCache(countLimit: 14, concurrency: 3, maxPixel: { screenPixels })
    /// Full resolution, loaded when you start pinching.
    static let full = ImageCache(countLimit: 3, concurrency: 1, maxPixel: { nil })
    /// Small thumbnails for the strip.
    static let thumb = ImageCache(countLimit: 800, concurrency: 4, maxPixel: { 220 })
}
