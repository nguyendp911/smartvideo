import Foundation
import CoreGraphics

// MARK: - Catalog types (the data itself is generated: MockupCatalogData.swift)

enum MockupCategory: String, CaseIterable, Identifiable, Codable {
    case lightShadow, natureShadow, photographyEffects, textureSurface, glassEffects
    case weatherEffects, retroEffects, background, frameMockup, productMockup

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .lightShadow: return "sun.max"
        case .natureShadow: return "leaf"
        case .photographyEffects: return "camera.aperture"
        case .textureSurface: return "square.grid.3x3.square"
        case .glassEffects: return "drop"
        case .weatherEffects: return "cloud.rain"
        case .retroEffects: return "film"
        case .background: return "photo.artframe"
        case .frameMockup: return "photo.on.rectangle"
        case .productMockup: return "shippingbox"
        }
    }

    var englishTitle: String { MockupCatalog.categoryTitles[self]?.english ?? rawValue }
    var title: String { MockupCatalog.categoryTitles[self]?.vietnamese ?? rawValue }
}

/// How a mockup is applied to the photo.
enum MockupKind: String, Codable, CaseIterable, Identifiable {
    /// Transparent layer composited on top (light, shadow, texture, weather...).
    case overlay
    /// Opaque backdrop; the photo becomes an inset card on top of it.
    case background
    /// Artwork with a transparent window; the photo is fitted into that window.
    case scene

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overlay: return "Lớp phủ"
        case .background: return "Nền"
        case .scene: return "Khung / Sản phẩm"
        }
    }
}

enum MockupFileType: String, Codable {
    case webp, png, jpg
    var fileExtension: String { rawValue }
}

/// Window (normalised, top-left origin) where the photo shows through a scene.
struct MockupSlot: Hashable, Codable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct MockupAsset: Identifiable, Hashable {
    let id: String
    let name: String
    let category: MockupCategory
    let kind: MockupKind
    let fileType: MockupFileType
    let tags: [String]
    let description: String
    let defaultOpacity: Double
    let defaultBlend: MockupBlend
    /// Reserved for a future store; the app currently ships no locked assets.
    let isPremium: Bool
    let slot: MockupSlot?
    let pixelWidth: Int
    let pixelHeight: Int

    var aspectRatio: Double { Double(pixelWidth) / Double(max(1, pixelHeight)) }
}

// MARK: - Catalog queries (pure)

enum MockupCatalog {
    static let all: [MockupAsset] = allAssets

    private static let index: [String: MockupAsset] = Dictionary(
        all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
    )

    static func asset(_ id: String) -> MockupAsset? { index[id] }

    static func assets(in category: MockupCategory) -> [MockupAsset] {
        all.filter { $0.category == category }
    }

    static func count(in category: MockupCategory) -> Int { assets(in: category).count }

    /// Lower-case, accent-free text so "den" finds "đèn" and "LIGHT" finds "light".
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "đ", with: "d")
    }

    /// Every word of `query` must appear in the name, tags, description or
    /// category. Name matches rank first; otherwise catalog order is kept.
    static func search(
        _ assets: [MockupAsset] = all,
        query: String,
        category: MockupCategory? = nil,
        kind: MockupKind? = nil
    ) -> [MockupAsset] {
        let tokens = fold(query).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var ranked: [(asset: MockupAsset, score: Int, order: Int)] = []
        for (order, asset) in assets.enumerated() {
            if let category, asset.category != category { continue }
            if let kind, asset.kind != kind { continue }
            if tokens.isEmpty { ranked.append((asset, 0, order)); continue }
            let name = fold(asset.name + " " + asset.id)
            let haystack = fold(([asset.name, asset.description, asset.category.title, asset.category.englishTitle,
                                  asset.kind.title] + asset.tags).joined(separator: " "))
            guard tokens.allSatisfy({ haystack.contains($0) }) else { continue }
            let inName = tokens.allSatisfy { name.contains($0) }
            ranked.append((asset, inName ? 1 : 0, order))
        }
        ranked.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return ranked.map(\.asset)
    }
}

/// Left-hand navigation of the studio.
enum MockupSidebarItem: Hashable, Identifiable {
    case all
    case favorites
    case recents
    case category(MockupCategory)

    var id: String {
        switch self {
        case .all: return "all"
        case .favorites: return "favorites"
        case .recents: return "recents"
        case .category(let c): return c.rawValue
        }
    }

    var title: String {
        switch self {
        case .all: return "Tất cả"
        case .favorites: return "Yêu thích"
        case .recents: return "Dùng gần đây"
        case .category(let c): return c.title
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .favorites: return "star"
        case .recents: return "clock"
        case .category(let c): return c.symbol
        }
    }

    static var allItems: [MockupSidebarItem] {
        [.all, .favorites, .recents] + MockupCategory.allCases.map { .category($0) }
    }
}
