import Foundation
import CoreGraphics

// MARK: - Blend modes

/// The eleven blend modes the studio exposes. Each maps 1:1 to a Core Image
/// blend filter, so the preview, the editor canvas and the exported file agree.
enum MockupBlend: String, Codable, CaseIterable, Identifiable {
    case normal, multiply, screen, overlay, softLight, hardLight
    case darken, lighten, colorDodge, colorBurn, difference

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft Light"
        case .hardLight: return "Hard Light"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "Color Dodge"
        case .colorBurn: return "Color Burn"
        case .difference: return "Difference"
        }
    }

    var coreImageFilter: String {
        switch self {
        case .normal: return "CISourceOverCompositing"
        case .multiply: return "CIMultiplyBlendMode"
        case .screen: return "CIScreenBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .softLight: return "CISoftLightBlendMode"
        case .hardLight: return "CIHardLightBlendMode"
        case .darken: return "CIDarkenBlendMode"
        case .lighten: return "CILightenBlendMode"
        case .colorDodge: return "CIColorDodgeBlendMode"
        case .colorBurn: return "CIColorBurnBlendMode"
        case .difference: return "CIDifferenceBlendMode"
        }
    }
}

// MARK: - Mask

enum MockupMaskKind: String, Codable, CaseIterable, Identifiable {
    case none
    case fadeTop, fadeBottom, fadeLeft, fadeRight
    case radialKeep, radialHole, edgeFrame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Không mask"
        case .fadeTop: return "Mờ dần từ trên"
        case .fadeBottom: return "Mờ dần từ dưới"
        case .fadeLeft: return "Mờ dần từ trái"
        case .fadeRight: return "Mờ dần từ phải"
        case .radialKeep: return "Giữ vùng tròn giữa"
        case .radialHole: return "Khoét lỗ tròn giữa"
        case .edgeFrame: return "Chỉ giữ viền"
        }
    }
}

struct MockupMask: Codable, Equatable {
    var kind: MockupMaskKind = .none
    /// Fraction of the canvas that is fully hidden (fade kinds) or kept (radial / frame).
    var size = 0.35
    /// Width of the soft transition, as a fraction of the canvas.
    var feather = 0.35
    var invert = false

    var isActive: Bool { kind != .none }
}

// MARK: - Layer

/// One mockup placed on the photo. Positions are normalised to the canvas with
/// the origin at the TOP-LEFT, so the same layer renders identically at preview
/// size and at the full export resolution.
struct MockupLayer: Identifiable, Codable, Equatable {
    var id = UUID()
    var assetID: String
    var opacity = 0.8
    var blend = MockupBlend.normal
    var x = 0.5
    var y = 0.5
    /// Overlay: size multiplier. Background: photo inset. Scene: photo zoom.
    var scale = 1.0
    var rotation = 0.0            // degrees, clockwise
    var flipHorizontal = false
    var flipVertical = false
    var blur = 0.0                // per 1000 px of canvas
    var brightness = 0.0          // -1...1
    var contrast = 1.0            // 0.5...2
    var saturation = 1.0          // 0...2
    var mask = MockupMask()
    var visible = true
    var locked = false

    static let scaleRange = 0.1...4.0
    static let backgroundInsetRange = 0.4...1.0
    static let sceneZoomRange = 1.0...4.0

    /// The layer a user gets when picking `asset`.
    static func make(from asset: MockupAsset) -> MockupLayer {
        var layer = MockupLayer(assetID: asset.id)
        layer.opacity = asset.defaultOpacity
        layer.blend = asset.defaultBlend
        switch asset.kind {
        case .overlay: layer.scale = 1
        case .background: layer.scale = 0.78
        case .scene: layer.scale = 1
        }
        return layer
    }

    /// Back to the asset's own defaults (keeps identity, lock and visibility).
    func reset(for asset: MockupAsset?) -> MockupLayer {
        var fresh = asset.map(MockupLayer.make(from:)) ?? MockupLayer(assetID: assetID)
        fresh.id = id
        fresh.visible = visible
        fresh.locked = locked
        return fresh
    }

    // Tolerant decoding: a layer saved by another build still opens.
    private enum CodingKeys: String, CodingKey {
        case id, assetID, opacity, blend, x, y, scale, rotation, flipHorizontal, flipVertical
        case blur, brightness, contrast, saturation, mask, visible, locked
    }

    init(assetID: String) { self.assetID = assetID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        assetID = try c.decode(String.self, forKey: .assetID)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.8
        blend = try c.decodeIfPresent(MockupBlend.self, forKey: .blend) ?? .normal
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0.5
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0.5
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        flipHorizontal = try c.decodeIfPresent(Bool.self, forKey: .flipHorizontal) ?? false
        flipVertical = try c.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        mask = try c.decodeIfPresent(MockupMask.self, forKey: .mask) ?? MockupMask()
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
    }

    /// Clamp every field into its legal range (also repairs NaN/inf).
    func sanitized() -> MockupLayer {
        func fix(_ v: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            v.isFinite ? min(range.upperBound, max(range.lowerBound, v)) : fallback
        }
        var l = self
        l.opacity = fix(opacity, 0...1, 0.8)
        l.x = fix(x, -0.5...1.5, 0.5)
        l.y = fix(y, -0.5...1.5, 0.5)
        l.scale = fix(scale, 0.1...4, 1)
        l.rotation = fix(rotation, -360...360, 0)
        l.blur = fix(blur, 0...60, 0)
        l.brightness = fix(brightness, -1...1, 0)
        l.contrast = fix(contrast, 0.5...2, 1)
        l.saturation = fix(saturation, 0...2, 1)
        l.mask.size = fix(mask.size, 0...1, 0.35)
        l.mask.feather = fix(mask.feather, 0...1, 0.35)
        return l
    }
}
