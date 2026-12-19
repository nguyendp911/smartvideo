import Foundation
import CoreGraphics

// MARK: - Mask math (pure)

/// Alpha of a layer mask at a canvas position. Coordinates are 0...1 with the
/// origin at the top-left. The same function is rasterised for Core Image, so
/// the editor, the preview and the export all show the same mask.
enum MockupMaskMath {
    static func smoothstep(_ t: Double) -> Double {
        let c = min(1, max(0, t))
        return c * c * (3 - 2 * c)
    }

    static func alpha(_ mask: MockupMask, x: Double, y: Double) -> Double {
        guard mask.isActive else { return 1 }
        let feather = max(0.001, mask.feather)
        let value: Double
        switch mask.kind {
        case .none:
            value = 1
        case .fadeTop:
            value = smoothstep((y - mask.size) / feather)
        case .fadeBottom:
            value = smoothstep(((1 - y) - mask.size) / feather)
        case .fadeLeft:
            value = smoothstep((x - mask.size) / feather)
        case .fadeRight:
            value = smoothstep(((1 - x) - mask.size) / feather)
        case .radialKeep:
            let r = (pow(x - 0.5, 2) + pow(y - 0.5, 2)).squareRoot() * 2
            value = 1 - smoothstep((r - mask.size) / feather)
        case .radialHole:
            let r = (pow(x - 0.5, 2) + pow(y - 0.5, 2)).squareRoot() * 2
            value = smoothstep((r - mask.size) / feather)
        case .edgeFrame:
            let d = min(min(x, 1 - x), min(y, 1 - y)) * 2
            value = 1 - smoothstep((d - mask.size) / feather)
        }
        return mask.invert ? 1 - value : value
    }

    /// `side` x `side` grey bitmap (row 0 = top), 255 = fully visible.
    static func bitmap(_ mask: MockupMask, side: Int = 128) -> [UInt8] {
        let n = max(2, side)
        var out = [UInt8](repeating: 255, count: n * n)
        for row in 0..<n {
            for col in 0..<n {
                let a = alpha(mask, x: (Double(col) + 0.5) / Double(n), y: (Double(row) + 0.5) / Double(n))
                out[row * n + col] = UInt8(max(0, min(255, (a * 255).rounded())))
            }
        }
        return out
    }
}

// MARK: - Undo / redo (pure)

struct UndoStack<Value: Equatable> {
    private(set) var past: [Value] = []
    private(set) var future: [Value] = []
    var limit = 100

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Call BEFORE changing `current` (start of a drag / slider / discrete edit).
    mutating func checkpoint(_ current: Value) {
        if past.last != current {
            past.append(current)
            if past.count > limit { past.removeFirst(past.count - limit) }
        }
        future.removeAll()
    }

    mutating func undo(current: Value) -> Value? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    mutating func redo(current: Value) -> Value? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }

    mutating func removeAll() { past.removeAll(); future.removeAll() }
}

// MARK: - Favourites and recents (pure + persisted)

struct MockupUsage: Codable, Equatable {
    var favorites: [String] = []
    var recents: [String] = []
    static let recentLimit = 12

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    mutating func toggleFavorite(_ id: String) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) }
        else { favorites.insert(id, at: 0) }
    }

    /// Most recent first, no duplicates, capped.
    mutating func markUsed(_ id: String) {
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        if recents.count > Self.recentLimit { recents.removeLast(recents.count - Self.recentLimit) }
    }

    /// Drop ids that no longer exist in the catalog.
    func pruned(valid: (String) -> Bool) -> MockupUsage {
        MockupUsage(favorites: favorites.filter(valid), recents: recents.filter(valid))
    }

    private static let key = "ViePN.MockupStudio.Usage.v1"

    static func load(_ defaults: UserDefaults = .standard) -> MockupUsage {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(MockupUsage.self, from: data) else { return MockupUsage() }
        return value.pruned { MockupCatalog.asset($0) != nil }
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Saved layouts

struct MockupLayout: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var layers: [MockupLayer]
    var savedAt = Date()
}

enum MockupLayoutStore {
    static let limit = 20
    private static let key = "ViePN.MockupStudio.Layouts.v1"

    static func load(_ defaults: UserDefaults = .standard) -> [MockupLayout] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([MockupLayout].self, from: data) else { return [] }
        return list.map { layout in
            var copy = layout
            copy.layers = layout.layers.filter { MockupCatalog.asset($0.assetID) != nil }.map { $0.sanitized() }
            return copy
        }
    }

    static func save(_ list: [MockupLayout], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(limit))) { defaults.set(data, forKey: key) }
    }

    /// Adds (or replaces a same-named) layout, newest first.
    static func upserting(_ layout: MockupLayout, into list: [MockupLayout]) -> [MockupLayout] {
        var out = list.filter { $0.name.caseInsensitiveCompare(layout.name) != .orderedSame }
        out.insert(layout, at: 0)
        return Array(out.prefix(limit))
    }
}
