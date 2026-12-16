import Foundation
import CoreImage
import ImageIO

/// Memoizes expensive per-image work (Vision requests, Core ML masks, LaMa fills,
/// decoded PNG masks) so interactive preview renders only rebuild the cheap
/// Core Image filter graph.
///
/// Entries are keyed by the identity of the source `CIImage` plus a tag that
/// encodes every other input. The cache holds a strong reference to the key
/// image, so an identifier can never be reused by a different image while the
/// entry is alive. Only preview-sized sources are cached; full-resolution
/// export keeps computing everything fresh and never pins large buffers.
final class RenderCache {
    static let shared = RenderCache()
    /// Largest source (in pixels) whose results are memoized. Covers the
    /// 1600 px interactive preview and the 640 px analysis images.
    static let maximumCachedPixels: CGFloat = 2_700_000

    private struct Entry { let source: CIImage; let tag: String; let value: Any }
    private let lock = NSLock()
    private var entries: [Entry] = []
    private var masks: [Data: CIImage] = [:]
    private var maskOrder: [Data] = []
    private let capacity: Int
    private let maskCapacity: Int

    init(capacity: Int = 24, maskCapacity: Int = 48) {
        self.capacity = capacity
        self.maskCapacity = maskCapacity
    }

    static func cacheable(_ source: CIImage) -> Bool {
        let r = source.extent
        return r.width.isFinite && r.height.isFinite && r.width * r.height <= maximumCachedPixels
    }

    /// Returns the cached value for `(source, tag)` or computes and stores it.
    /// Errors are not cached, so a failed request is retried next time.
    func value<T>(_ source: CIImage, _ tag: String, _ compute: () throws -> T) rethrows -> T {
        guard Self.cacheable(source) else { return try compute() }
        lock.lock()
        if let index = entries.firstIndex(where: { $0.source === source && $0.tag == tag }), let hit = entries[index].value as? T {
            // Move to the back (most recently used).
            let entry = entries.remove(at: index)
            entries.append(entry)
            lock.unlock()
            return hit
        }
        lock.unlock()
        let computed = try compute()
        lock.lock()
        entries.removeAll { $0.source === source && $0.tag == tag }
        entries.append(Entry(source: source, tag: tag, value: computed))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        lock.unlock()
        return computed
    }

    /// Decodes a stored PNG mask once and reuses the bitmap, instead of letting
    /// Core Image re-decode the PNG on every render.
    func mask(_ data: Data) -> CIImage? {
        lock.lock()
        if let hit = masks[data] { lock.unlock(); return hit }
        lock.unlock()
        let decoded: CIImage?
        if let src = CGImageSourceCreateWithData(data as CFData, nil),
           let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            decoded = CIImage(cgImage: cg)
        } else {
            decoded = CIImage(data: data)
        }
        guard let decoded else { return nil }
        lock.lock()
        if masks[data] == nil {
            masks[data] = decoded
            maskOrder.append(data)
            if maskOrder.count > maskCapacity {
                let evicted = maskOrder.removeFirst()
                masks[evicted] = nil
            }
        }
        lock.unlock()
        return decoded
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        masks.removeAll()
        maskOrder.removeAll()
        lock.unlock()
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return entries.count }
}
