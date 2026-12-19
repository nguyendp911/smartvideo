import CoreGraphics
import Foundation

/// Canvas geometry shared by selection overlays and hit testing. All values are
/// in canvas pixels with the origin at the top-left.
enum MockupGeometry {
    static func overlayFrame(_ layer: MockupLayer, asset: MockupAsset, canvas: CGSize)
        -> (center: CGPoint, size: CGSize) {
        let cover = max(canvas.width / CGFloat(max(1, asset.pixelWidth)),
                        canvas.height / CGFloat(max(1, asset.pixelHeight))) * CGFloat(layer.scale)
        return (CGPoint(x: canvas.width * CGFloat(layer.x), y: canvas.height * CGFloat(layer.y)),
                CGSize(width: CGFloat(asset.pixelWidth) * cover, height: CGFloat(asset.pixelHeight) * cover))
    }

    /// Whether `point` lies inside the (rotated) overlay rectangle.
    static func contains(_ point: CGPoint, layer: MockupLayer, asset: MockupAsset, canvas: CGSize) -> Bool {
        let frame = overlayFrame(layer, asset: asset, canvas: canvas)
        let angle = CGFloat(layer.rotation) * .pi / 180
        let dx = point.x - frame.center.x, dy = point.y - frame.center.y
        let lx = dx * cos(angle) + dy * sin(angle)
        let ly = -dx * sin(angle) + dy * cos(angle)
        return abs(lx) <= frame.size.width / 2 && abs(ly) <= frame.size.height / 2
    }

    /// Layers under `point`, top-most first (only visible, unlocked overlays).
    static func candidates(at point: CGPoint, layers: [MockupLayer], canvas: CGSize) -> [UUID] {
        layers.reversed().compactMap { layer in
            guard layer.visible, !layer.locked,
                  let asset = MockupCatalog.asset(layer.assetID), asset.kind == .overlay,
                  contains(point, layer: layer, asset: asset, canvas: canvas) else { return nil }
            return layer.id
        }
    }

    /// Next layer to select when tapping the same spot again (cycles through the stack).
    static func nextSelection(candidates: [UUID], current: UUID?) -> UUID? {
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(of: current) else { return candidates[0] }
        return candidates[(index + 1) % candidates.count]
    }

    /// Snap to the canvas centre within `tolerance` (0...1 units).
    static func snapped(_ value: Double, to target: Double = 0.5, tolerance: Double = 0.012) -> (value: Double, snapped: Bool) {
        abs(value - target) <= tolerance ? (target, true) : (value, false)
    }

    /// Snap an angle to multiples of 45 degrees within `tolerance` degrees.
    static func snappedAngle(_ degrees: Double, tolerance: Double = 2.5) -> (value: Double, snapped: Bool) {
        let nearest = (degrees / 45).rounded() * 45
        return abs(degrees - nearest) <= tolerance ? (nearest, true) : (degrees, false)
    }
}
