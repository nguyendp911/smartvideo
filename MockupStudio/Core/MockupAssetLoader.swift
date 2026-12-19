import UIKit
import ImageIO
import CoreImage

/// Loads the shipped WebP files. Decoding is cached with hard memory limits so
/// browsing all 71 assets never holds more than a handful of 6 MB textures.
enum MockupAssetLoader {
    private final class BundleToken {}
    static var bundle: Bundle { Bundle(for: BundleToken.self) }

    private final class TextureBox { let image: CGImage; init(_ image: CGImage) { self.image = image } }

    private static let textures: NSCache<NSString, TextureBox> = {
        let cache = NSCache<NSString, TextureBox>()
        cache.countLimit = 8
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 160
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    static func url(for asset: MockupAsset, thumbnail: Bool = false) -> URL? {
        bundle.url(forResource: "ms_\(asset.id)" + (thumbnail ? "_thumb" : ""),
                   withExtension: asset.fileType.fileExtension)
    }

    static func cgImage(for asset: MockupAsset) -> CGImage? {
        let key = asset.id as NSString
        if let hit = textures.object(forKey: key) { return hit.image }
        guard let url = url(for: asset),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        textures.setObject(TextureBox(image), forKey: key, cost: image.width * image.height * 4)
        return image
    }

    /// Texture as a Core Image image with its origin at (0, 0).
    static func texture(for asset: MockupAsset) -> CIImage? {
        cgImage(for: asset).map { CIImage(cgImage: $0) }
    }

    static func thumbnail(for asset: MockupAsset) -> UIImage? {
        let key = asset.id as NSString
        if let hit = thumbnails.object(forKey: key) { return hit }
        guard let url = url(for: asset, thumbnail: true),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        thumbnails.setObject(image, forKey: key, cost: cg.width * cg.height * 4)
        return image
    }
}
