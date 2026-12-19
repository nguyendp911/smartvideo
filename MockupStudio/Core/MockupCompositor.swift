import UIKit
import CoreImage

/// Core Image renderer for mockup layers. One code path serves the studio
/// canvas (preview resolution) and the final export (full resolution): every
/// size that depends on the canvas is expressed relative to it.
enum MockupCompositor {
    static let maxLayers = 12
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    /// True when the result no longer maps 1:1 onto the original photo pixels
    /// (a background inset or a scene window), so pixel-position tools are off.
    static func replacesFraming(_ layers: [MockupLayer]) -> Bool {
        layers.contains { layer in
            layer.visible && (MockupCatalog.asset(layer.assetID).map { $0.kind != .overlay } ?? false)
        }
    }

    /// Scene mockups change the canvas size.
    static func changesCanvasSize(_ layers: [MockupLayer]) -> Bool {
        layers.contains { layer in
            layer.visible && MockupCatalog.asset(layer.assetID)?.kind == .scene
        }
    }

    static func apply(_ image: CIImage, layers: [MockupLayer]) -> CIImage {
        let usable: [(layer: MockupLayer, asset: MockupAsset)] = layers.prefix(maxLayers).compactMap { layer in
            guard layer.visible, let asset = MockupCatalog.asset(layer.assetID) else { return nil }
            return (layer.sanitized(), asset)
        }
        guard !usable.isEmpty else { return image }
        let extent = image.extent
        guard extent.width > 1, extent.height > 1 else { return image }

        var canvas = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        if let scene = usable.last(where: { $0.asset.kind == .scene }) {
            canvas = composeScene(canvas, layer: scene.layer, asset: scene.asset)
        } else if let background = usable.last(where: { $0.asset.kind == .background }) {
            canvas = composeBackground(canvas, layer: background.layer, asset: background.asset)
        }
        for item in usable where item.asset.kind == .overlay {
            canvas = composeOverlay(canvas, layer: item.layer, asset: item.asset)
        }
        return canvas
    }

    static func render(_ image: CIImage, layers: [MockupLayer]) -> UIImage? {
        let output = apply(image, layers: layers)
        let rect = output.extent.integral
        guard rect.width > 0, rect.height > 0, rect.width < 20_000, rect.height < 20_000,
              let cg = context.createCGImage(output, from: rect, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: Overlay

    private static func composeOverlay(_ canvas: CIImage, layer: MockupLayer, asset: MockupAsset) -> CIImage {
        guard let texture = MockupAssetLoader.texture(for: asset) else { return canvas }
        let area = canvas.extent
        let size = texture.extent.size
        let cover = max(area.width / size.width, area.height / size.height) * CGFloat(layer.scale)

        var transform = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
        transform = transform.concatenating(CGAffineTransform(
            scaleX: layer.flipHorizontal ? -cover : cover,
            y: layer.flipVertical ? -cover : cover
        ))
        // The model rotates clockwise; Core Image's y axis points up.
        transform = transform.concatenating(CGAffineTransform(rotationAngle: -CGFloat(layer.rotation) * .pi / 180))
        transform = transform.concatenating(CGAffineTransform(
            translationX: area.width * CGFloat(layer.x),
            y: area.height * (1 - CGFloat(layer.y))
        ))

        var art = styled(texture.transformed(by: transform), layer: layer, canvas: area)
        art = art.cropped(to: area)
        if layer.mask.isActive, let mask = maskImage(layer.mask, canvas: area) {
            art = art.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: area),
                kCIInputMaskImageKey: mask
            ]).cropped(to: area)
        }
        return art.applyingFilter(layer.blend.coreImageFilter, parameters: [
            kCIInputBackgroundImageKey: canvas
        ]).cropped(to: area)
    }

    // MARK: Background (photo becomes an inset card)

    private static func composeBackground(_ canvas: CIImage, layer: MockupLayer, asset: MockupAsset) -> CIImage {
        guard let texture = MockupAssetLoader.texture(for: asset) else { return canvas }
        let area = canvas.extent
        let size = texture.extent.size
        let cover = max(area.width / size.width, area.height / size.height)
        var backdrop = texture
            .transformed(by: CGAffineTransform(scaleX: cover, y: cover))
        let backdropSize = backdrop.extent.size
        backdrop = backdrop.transformed(by: CGAffineTransform(
            translationX: (area.width - backdropSize.width) / 2,
            y: (area.height - backdropSize.height) / 2
        )).cropped(to: area)
        backdrop = styled(backdrop, layer: layer, canvas: area, applyOpacity: false).cropped(to: area)

        let inset = CGFloat(min(MockupLayer.backgroundInsetRange.upperBound,
                                max(MockupLayer.backgroundInsetRange.lowerBound, layer.scale)))
        let width = area.width * inset, height = area.height * inset
        let cx = min(area.width - width / 2, max(width / 2, area.width * CGFloat(layer.x)))
        let cy = min(area.height - height / 2, max(height / 2, area.height * (1 - CGFloat(layer.y))))
        let rect = CGRect(x: cx - width / 2, y: cy - height / 2, width: width, height: height)

        let photo = canvas
            .transformed(by: CGAffineTransform(scaleX: inset, y: inset))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        let radius = min(width, height) * 0.035
        guard let roundedRect = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            kCIInputExtentKey: CIVector(cgRect: rect),
            "inputRadius": radius,
            kCIInputColorKey: CIColor.white
        ])?.outputImage?.cropped(to: rect) else { return backdrop }

        let clear = CIImage(color: .clear).cropped(to: area)
        let card = photo.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: clear,
            kCIInputMaskImageKey: roundedRect
        ]).cropped(to: area)

        let shadowBlur = min(area.width, area.height) * 0.022
        let shadow = roundedRect
            .transformed(by: CGAffineTransform(translationX: 0, y: -min(area.width, area.height) * 0.012))
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: shadowBlur])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.4)
            ])
            .cropped(to: area)

        return card.composited(over: shadow.composited(over: backdrop)).cropped(to: area)
    }

    // MARK: Scene (artwork with a window for the photo)

    private static func composeScene(_ canvas: CIImage, layer: MockupLayer, asset: MockupAsset) -> CIImage {
        guard let slot = asset.slot, let texture = MockupAssetLoader.texture(for: asset) else { return canvas }
        let source = canvas.extent
        let longSide = max(source.width, source.height)
        let aspect = texture.extent.width / texture.extent.height
        let outWidth = aspect >= 1 ? longSide : longSide * aspect
        let outHeight = aspect >= 1 ? longSide / aspect : longSide
        let output = CGRect(x: 0, y: 0, width: outWidth.rounded(), height: outHeight.rounded())

        // Slot in Core Image coordinates (origin bottom-left).
        let window = CGRect(
            x: CGFloat(slot.x) * output.width,
            y: (1 - CGFloat(slot.y) - CGFloat(slot.height)) * output.height,
            width: CGFloat(slot.width) * output.width,
            height: CGFloat(slot.height) * output.height
        )

        // Fill the window ("cover"), then let the user zoom and pan inside it.
        let zoom = CGFloat(min(MockupLayer.sceneZoomRange.upperBound,
                               max(MockupLayer.sceneZoomRange.lowerBound, layer.scale)))
        let fill = max(window.width / source.width, window.height / source.height) * zoom
        let scaledWidth = source.width * fill, scaledHeight = source.height * fill
        let overflowX = max(0, scaledWidth - window.width)
        let overflowY = max(0, scaledHeight - window.height)
        let panX = CGFloat(min(1, max(0, layer.x)))
        let panY = CGFloat(min(1, max(0, layer.y)))
        let originX = window.minX - overflowX * panX
        let originY = (window.maxY - scaledHeight) + overflowY * panY

        let photo = canvas
            .transformed(by: CGAffineTransform(scaleX: fill, y: fill))
            .transformed(by: CGAffineTransform(translationX: originX, y: originY))
            .cropped(to: window)

        let paper = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: output)
        var art = texture.transformed(by: CGAffineTransform(
            scaleX: output.width / texture.extent.width,
            y: output.height / texture.extent.height
        ))
        art = styled(art, layer: layer, canvas: output).cropped(to: output)
        return art.composited(over: photo.composited(over: paper)).cropped(to: output)
    }

    // MARK: Shared

    /// Colour controls, blur and opacity, in that order.
    private static func styled(_ input: CIImage, layer: MockupLayer, canvas: CGRect, applyOpacity: Bool = true) -> CIImage {
        var art = input
        if abs(layer.brightness) > 0.001 || abs(layer.contrast - 1) > 0.001 || abs(layer.saturation - 1) > 0.001 {
            art = art.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: layer.brightness,
                kCIInputContrastKey: layer.contrast,
                kCIInputSaturationKey: layer.saturation
            ])
        }
        let radius = CGFloat(layer.blur) * max(canvas.width, canvas.height) / 1000
        if radius > 0.05 {
            let region = canvas.insetBy(dx: -radius * 3, dy: -radius * 3)
            art = art.cropped(to: region)
                .clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                .cropped(to: region)
        }
        if applyOpacity, layer.opacity < 0.999 {
            art = art.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(layer.opacity))
            ])
        }
        return art
    }

    /// Grey mask, bilinearly scaled to the canvas. Colour management is turned
    /// off so the grey values reach the blend untouched.
    static func maskImage(_ mask: MockupMask, canvas: CGRect, side: Int = 128) -> CIImage? {
        let pixels = MockupMaskMath.bitmap(mask, side: side)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(scaleX: canvas.width / CGFloat(side), y: canvas.height / CGFloat(side)))
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
    }
}
