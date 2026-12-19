import SwiftUI
import UIKit
import CoreImage

/// Single source of truth for the studio. Views only call these methods; the
/// canvas image is always produced by `MockupCompositor` on a background task.
@MainActor
final class MockupStudioStore: ObservableObject {
    // Document
    @Published private(set) var layers: [MockupLayer] { didSet { scheduleRender() } }
    @Published var selectedID: UUID?
    @Published private(set) var history = UndoStack<[MockupLayer]>()

    // Library
    @Published var sidebar: MockupSidebarItem = .all
    @Published var query = ""
    @Published var kindFilter: MockupKind?
    @Published private(set) var usage: MockupUsage
    /// Asset previewed on the canvas before it is added (pointer hover or the eye button).
    @Published var ghostAssetID: String? { didSet { scheduleRender() } }
    @Published private(set) var layouts: [MockupLayout]

    // Output
    @Published private(set) var canvasImage: UIImage?
    @Published private(set) var isRendering = false
    @Published var message: String?

    let base: CIImage
    let baseSize: CGSize
    /// Small copy of the photo for card previews.
    let previewBase: CIImage

    private var renderTask: Task<Void, Never>?
    private var renderGeneration = 0
    private let initialLayers: [MockupLayer]

    init(baseImage: UIImage, layers: [MockupLayer]) {
        let cleaned = layers.filter { MockupCatalog.asset($0.assetID) != nil }.map { $0.sanitized() }
        let ci = baseImage.cgImage.map { CIImage(cgImage: $0) } ?? CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        self.base = ci
        self.baseSize = ci.extent.size
        let longSide = max(ci.extent.width, ci.extent.height)
        let shrink = min(1, 420 / max(1, longSide))
        self.previewBase = shrink < 1
            ? ci.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink))
            : ci
        self.layers = cleaned
        self.initialLayers = cleaned
        self.usage = MockupUsage.load()
        self.layouts = MockupLayoutStore.load()
        self.canvasImage = baseImage
        self.selectedID = cleaned.last?.id
        scheduleRender()
    }

    // MARK: Derived

    var selectedLayer: MockupLayer? { layers.first { $0.id == selectedID } }
    var selectedAsset: MockupAsset? { selectedLayer.flatMap { MockupCatalog.asset($0.assetID) } }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var hasChanges: Bool { layers != initialLayers }

    func asset(for layer: MockupLayer) -> MockupAsset? { MockupCatalog.asset(layer.assetID) }

    var visibleAssets: [MockupAsset] {
        var pool = MockupCatalog.all
        var category: MockupCategory?
        switch sidebar {
        case .all: break
        case .favorites: pool = usage.favorites.compactMap(MockupCatalog.asset)
        case .recents: pool = usage.recents.compactMap(MockupCatalog.asset)
        case .category(let value): category = value
        }
        return MockupCatalog.search(pool, query: query, category: category, kind: kindFilter)
    }

    func count(for item: MockupSidebarItem) -> Int {
        switch item {
        case .all: return MockupCatalog.all.count
        case .favorites: return usage.favorites.count
        case .recents: return usage.recents.count
        case .category(let value): return MockupCatalog.count(in: value)
        }
    }

    private var effectiveLayers: [MockupLayer] {
        guard let ghostAssetID, let asset = MockupCatalog.asset(ghostAssetID) else { return layers }
        return layers + [MockupLayer.make(from: asset)]
    }

    // MARK: Rendering

    private func scheduleRender() {
        renderTask?.cancel()
        renderGeneration += 1
        let generation = renderGeneration
        let snapshot = effectiveLayers
        let image = base
        isRendering = true
        renderTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000)
            guard !Task.isCancelled else { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                MockupCompositor.render(image, layers: snapshot)
            }.value
            guard !Task.isCancelled, let self, self.renderGeneration == generation else { return }
            if let rendered { self.canvasImage = rendered }
            self.isRendering = false
        }
    }

    // MARK: Editing

    /// Call once at the start of a drag, pinch or slider interaction.
    func beginEdit() { history.checkpoint(layers) }

    func select(_ id: UUID?) { selectedID = id }

    func selectLayer(at point: CGPoint, canvas: CGSize) {
        let hits = MockupGeometry.candidates(at: point, layers: layers, canvas: canvas)
        selectedID = MockupGeometry.nextSelection(candidates: hits, current: selectedID)
    }

    func add(_ asset: MockupAsset, at normalizedPoint: CGPoint? = nil) {
        var next = layers
        // Only one backdrop / scene is meaningful at a time: replace it.
        if asset.kind != .overlay {
            next.removeAll { MockupCatalog.asset($0.assetID)?.kind == asset.kind }
        }
        guard next.count < MockupCompositor.maxLayers else {
            message = "Tối đa \(MockupCompositor.maxLayers) lớp mockup cho mỗi ảnh. Hãy xóa bớt một lớp."
            return
        }
        var layer = MockupLayer.make(from: asset)
        if asset.kind == .overlay, let point = normalizedPoint {
            layer.x = min(1.2, max(-0.2, Double(point.x)))
            layer.y = min(1.2, max(-0.2, Double(point.y)))
        }
        history.checkpoint(layers)
        next.append(layer)
        layers = next
        selectedID = layer.id
        ghostAssetID = nil
        usage.markUsed(asset.id)
        usage.save()
    }

    func update(_ id: UUID, _ change: (inout MockupLayer) -> Void) {
        guard let index = layers.firstIndex(where: { $0.id == id }), !layers[index].locked else { return }
        var layer = layers[index]
        change(&layer)
        layer = layer.sanitized()
        if layer != layers[index] { layers[index] = layer }
    }

    func duplicate(_ id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              let asset = MockupCatalog.asset(layers[index].assetID) else { return }
        guard asset.kind == .overlay else {
            message = "Nền và khung chỉ dùng một lớp; hãy thêm lớp phủ nếu muốn nhân bản."
            return
        }
        guard layers.count < MockupCompositor.maxLayers else {
            message = "Tối đa \(MockupCompositor.maxLayers) lớp mockup cho mỗi ảnh."
            return
        }
        history.checkpoint(layers)
        var copy = layers[index]
        copy.id = UUID()
        copy.locked = false
        copy.x += 0.04
        copy.y += 0.04
        layers.insert(copy.sanitized(), at: index + 1)
        selectedID = copy.id
    }

    func delete(_ id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        history.checkpoint(layers)
        layers.remove(at: index)
        if selectedID == id { selectedID = layers.indices.contains(index) ? layers[index].id : layers.last?.id }
    }

    func move(_ id: UUID, by delta: Int) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard layers.indices.contains(target) else { return }
        history.checkpoint(layers)
        layers.swapAt(index, target)
    }

    func toggleVisible(_ id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        history.checkpoint(layers)
        layers[index].visible.toggle()
    }

    func toggleLocked(_ id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return }
        history.checkpoint(layers)
        layers[index].locked.toggle()
    }

    func reset(_ id: UUID) {
        guard let index = layers.firstIndex(where: { $0.id == id }), !layers[index].locked else { return }
        history.checkpoint(layers)
        layers[index] = layers[index].reset(for: MockupCatalog.asset(layers[index].assetID))
    }

    func removeAll() {
        guard !layers.isEmpty else { return }
        history.checkpoint(layers)
        layers = []
        selectedID = nil
    }

    func undo() {
        guard let previous = history.undo(current: layers) else { return }
        layers = previous
        if !layers.contains(where: { $0.id == selectedID }) { selectedID = layers.last?.id }
    }

    func redo() {
        guard let next = history.redo(current: layers) else { return }
        layers = next
        if !layers.contains(where: { $0.id == selectedID }) { selectedID = layers.last?.id }
    }

    // MARK: Library state

    func toggleFavorite(_ assetID: String) {
        usage.toggleFavorite(assetID)
        usage.save()
    }

    func toggleGhost(_ assetID: String) {
        ghostAssetID = ghostAssetID == assetID ? nil : assetID
    }

    // MARK: Saved layouts

    func saveLayout(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !layers.isEmpty else {
            message = layers.isEmpty ? "Chưa có lớp nào để lưu." : "Hãy đặt tên cho bố cục."
            return
        }
        layouts = MockupLayoutStore.upserting(MockupLayout(name: clean, layers: layers), into: layouts)
        MockupLayoutStore.save(layouts)
        message = "Đã lưu bố cục “\(clean)”."
    }

    func applyLayout(_ layout: MockupLayout) {
        history.checkpoint(layers)
        // New identities, so applying a layout twice never collides.
        layers = layout.layers.map { var copy = $0; copy.id = UUID(); return copy }
        selectedID = layers.last?.id
    }

    func deleteLayout(_ layout: MockupLayout) {
        layouts.removeAll { $0.id == layout.id }
        MockupLayoutStore.save(layouts)
    }
}
