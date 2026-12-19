import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class MockupStudioTests: XCTestCase {
    // MARK: Helpers

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGSize = CGSize(width: 300, height: 300)) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// RGBA8 pixels of a rendered image, row 0 = top.
    private func pixels(_ image: UIImage) -> (data: [UInt8], width: Int, height: Int) {
        let cg = image.cgImage!
        let width = cg.width, height = cg.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (data, width, height)
    }

    private func pixel(_ p: (data: [UInt8], width: Int, height: Int), x: Double, y: Double) -> (r: Int, g: Int, b: Int, a: Int) {
        let px = min(p.width - 1, max(0, Int(x * Double(p.width)))), py = min(p.height - 1, max(0, Int(y * Double(p.height))))
        let i = (py * p.width + px) * 4
        return (Int(p.data[i]), Int(p.data[i + 1]), Int(p.data[i + 2]), Int(p.data[i + 3]))
    }

    private func meanLuma(_ p: (data: [UInt8], width: Int, height: Int)) -> Double {
        var sum = 0.0
        for i in stride(from: 0, to: p.data.count, by: 4) {
            sum += 0.2126 * Double(p.data[i]) + 0.7152 * Double(p.data[i + 1]) + 0.0722 * Double(p.data[i + 2])
        }
        return sum / Double(p.data.count / 4)
    }

    private func layer(_ id: String, _ change: (inout MockupLayer) -> Void = { _ in }) -> MockupLayer {
        var l = MockupLayer.make(from: MockupCatalog.asset(id)!)
        change(&l)
        return l
    }

    // MARK: Catalog

    func testCatalogCoversEveryRequestedMockup() {
        let wanted = ["Window Shadow", "Window Frame Shadow", "Sunlight Rays", "Natural Light", "Blind Shadows", "Hard Light",
                      "Soft Light", "Long Shadow", "Floating Shadow", "Product Shadow", "Palm Leaf Shadow", "Plant Shadow",
                      "Tree Branch Shadow", "Flower Shadow", "Tropical Leaf Shadow", "Film Grain", "Light Leak", "Lens Flare",
                      "Haze", "Glow", "Vignette", "Dust", "Scratches", "Bokeh", "Chromatic Aberration", "Paper Texture",
                      "Torn Paper", "Folded Paper", "Crumpled Paper", "Concrete Texture", "Plaster Wall", "Linen Texture",
                      "Canvas Texture", "Vintage Texture", "Frosted Glass", "Glass Reflection", "Glass Blur", "Glass Distortion",
                      "Water Droplets", "Rain", "Snow", "Fog", "Mist", "Sun Flare", "Water Reflection", "VHS", "Halftone",
                      "Duotone", "Film Burn", "Vintage Film", "Analog Noise", "Minimal Background", "Studio Background",
                      "Gradient Background", "Abstract Background", "Beige Background", "Paper Background", "Polaroid Frame",
                      "Film Frame", "Vintage Frame", "Photo Frame", "Magazine Frame", "Cosmetic Packaging", "Perfume Bottle",
                      "Skincare Bottle", "Product Box", "Shopping Bag", "Poster", "Business Card", "Magazine Cover", "Book Cover"]
        let names = Set(MockupCatalog.all.map(\.name))
        XCTAssertEqual(MockupCatalog.all.count, wanted.count)
        for name in wanted { XCTAssertTrue(names.contains(name), "missing \(name)") }
        XCTAssertEqual(Set(MockupCatalog.all.map(\.id)).count, MockupCatalog.all.count, "ids must be unique")
        for category in MockupCategory.allCases { XCTAssertGreaterThan(MockupCatalog.count(in: category), 0, category.rawValue) }
    }

    func testSceneSlotsAreValidAndOnlyScenesHaveThem() {
        for asset in MockupCatalog.all {
            if asset.kind == .scene {
                let slot = try! XCTUnwrap(asset.slot, asset.id)
                XCTAssertGreaterThan(slot.width, 0.2, asset.id); XCTAssertGreaterThan(slot.height, 0.1, asset.id)
                XCTAssertGreaterThanOrEqual(slot.x, 0, asset.id); XCTAssertGreaterThanOrEqual(slot.y, 0, asset.id)
                XCTAssertLessThanOrEqual(slot.x + slot.width, 1.0001, asset.id)
                XCTAssertLessThanOrEqual(slot.y + slot.height, 1.0001, asset.id)
            } else {
                XCTAssertNil(asset.slot, asset.id)
            }
        }
    }

    func testSearchIgnoresCaseAndAccentsAndRanksNameFirst() {
        XCTAssertEqual(MockupCatalog.search(query: "").count, MockupCatalog.all.count)
        XCTAssertEqual(MockupCatalog.search(query: "polaroid").first?.id, "polaroid-frame")
        XCTAssertEqual(MockupCatalog.search(query: "POLAROID").first?.id, "polaroid-frame")
        // "nắng" is a Vietnamese tag of the window shadow; typing without accents must find it.
        XCTAssertTrue(MockupCatalog.search(query: "nang").contains { $0.id == "window-shadow" })
        XCTAssertTrue(MockupCatalog.search(query: "kính").contains { $0.id == "frosted-glass" })
        XCTAssertTrue(MockupCatalog.search(query: "zzzz-nothing").isEmpty)
        let scenes = MockupCatalog.search(query: "", kind: .scene)
        XCTAssertEqual(scenes.count, 14)
        XCTAssertTrue(scenes.allSatisfy { $0.kind == .scene })
        let glass = MockupCatalog.search(query: "", category: .glassEffects)
        XCTAssertEqual(glass.count, 5)
        // Several words must all match.
        XCTAssertEqual(MockupCatalog.search(query: "giấy rách").first?.id, "torn-paper")
    }

    // MARK: Mask math

    func testMaskMath() {
        func a(_ kind: MockupMaskKind, _ x: Double, _ y: Double, invert: Bool = false) -> Double {
            MockupMaskMath.alpha(MockupMask(kind: kind, size: 0.35, feather: 0.35, invert: invert), x: x, y: y)
        }
        XCTAssertEqual(a(.none, 0.1, 0.1), 1)
        XCTAssertEqual(a(.fadeTop, 0.5, 0), 0, accuracy: 0.001)
        XCTAssertEqual(a(.fadeTop, 0.5, 1), 1, accuracy: 0.001)
        XCTAssertEqual(a(.fadeBottom, 0.5, 1), 0, accuracy: 0.001)
        XCTAssertEqual(a(.fadeLeft, 0, 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(a(.fadeRight, 1, 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(a(.radialKeep, 0.5, 0.5), 1, accuracy: 0.001)
        XCTAssertEqual(a(.radialKeep, 0, 0), 0, accuracy: 0.001)
        XCTAssertEqual(a(.radialHole, 0.5, 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(a(.radialHole, 0, 0), 1, accuracy: 0.001)
        XCTAssertEqual(a(.edgeFrame, 0.5, 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(a(.edgeFrame, 0.0, 0.5), 1, accuracy: 0.001)
        XCTAssertEqual(a(.fadeTop, 0.5, 0, invert: true), 1, accuracy: 0.001)
        // Monotone ramp across the feather band.
        var last = -1.0
        for step in 0...20 {
            let v = a(.fadeTop, 0.5, 0.35 + 0.35 * Double(step) / 20)
            XCTAssertGreaterThanOrEqual(v, last - 1e-9); last = v
        }
        let bitmap = MockupMaskMath.bitmap(MockupMask(kind: .fadeTop, size: 0.3, feather: 0.2), side: 64)
        XCTAssertEqual(bitmap.count, 64 * 64)
        XCTAssertEqual(bitmap[32], 0)                       // first row (top) hidden
        XCTAssertEqual(bitmap[63 * 64 + 32], 255)           // last row visible
    }

    // MARK: Undo, usage, layouts, geometry, layer model

    func testUndoStackSemantics() {
        var stack = UndoStack<Int>()
        var value = 1
        stack.checkpoint(value); value = 2
        stack.checkpoint(value); value = 3
        XCTAssertTrue(stack.canUndo); XCTAssertFalse(stack.canRedo)
        value = stack.undo(current: value)!; XCTAssertEqual(value, 2)
        value = stack.undo(current: value)!; XCTAssertEqual(value, 1)
        XCTAssertNil(stack.undo(current: value))
        value = stack.redo(current: value)!; XCTAssertEqual(value, 2)
        stack.checkpoint(value); value = 9                  // a new edit drops the redo branch
        XCTAssertFalse(stack.canRedo)
        var small = UndoStack<Int>(); small.limit = 3
        for i in 0..<10 { small.checkpoint(i) }
        XCTAssertEqual(small.past.count, 3)
    }

    func testFavoritesAndRecents() {
        var usage = MockupUsage()
        usage.toggleFavorite("rain"); usage.toggleFavorite("snow")
        XCTAssertEqual(usage.favorites, ["snow", "rain"])
        usage.toggleFavorite("snow")
        XCTAssertFalse(usage.isFavorite("snow"))
        for id in MockupCatalog.all.prefix(20).map(\.id) { usage.markUsed(id) }
        XCTAssertEqual(usage.recents.count, MockupUsage.recentLimit)
        usage.markUsed(MockupCatalog.all[5].id)
        XCTAssertEqual(usage.recents.first, MockupCatalog.all[5].id)
        XCTAssertEqual(Set(usage.recents).count, usage.recents.count)
        let pruned = MockupUsage(favorites: ["rain", "gone"], recents: ["gone"]).pruned { MockupCatalog.asset($0) != nil }
        XCTAssertEqual(pruned.favorites, ["rain"]); XCTAssertTrue(pruned.recents.isEmpty)

        let defaults = UserDefaults(suiteName: "MockupStudioTests-\(UUID().uuidString)")!
        usage.save(defaults)
        XCTAssertEqual(MockupUsage.load(defaults), usage.pruned { MockupCatalog.asset($0) != nil })
    }

    func testLayoutStoreReplacesSameNameAndLimits() {
        let a = MockupLayout(name: "Sáng", layers: [layer("rain")])
        let b = MockupLayout(name: "sáng", layers: [layer("snow")])
        let merged = MockupLayoutStore.upserting(b, into: MockupLayoutStore.upserting(a, into: []))
        XCTAssertEqual(merged.count, 1); XCTAssertEqual(merged.first?.layers.first?.assetID, "snow")
        var list: [MockupLayout] = []
        for i in 0..<30 { list = MockupLayoutStore.upserting(MockupLayout(name: "L\(i)", layers: []), into: list) }
        XCTAssertEqual(list.count, MockupLayoutStore.limit)
        XCTAssertEqual(list.first?.name, "L29")
    }

    func testHitTestingRotationAndCycling() {
        let canvas = CGSize(width: 400, height: 400)
        let asset = MockupCatalog.asset("floating-shadow")!
        var small = layer("floating-shadow") { $0.scale = 0.25 }       // 100x100 px box at the centre
        XCTAssertTrue(MockupGeometry.contains(CGPoint(x: 200, y: 200), layer: small, asset: asset, canvas: canvas))
        XCTAssertFalse(MockupGeometry.contains(CGPoint(x: 20, y: 20), layer: small, asset: asset, canvas: canvas))
        small.x = 0.2; small.y = 0.2
        XCTAssertTrue(MockupGeometry.contains(CGPoint(x: 80, y: 80), layer: small, asset: asset, canvas: canvas))
        // A wide box rotated 90 degrees swaps its extents.
        let sceneLike = layer("rain") { $0.scale = 1 }
        let rainAsset = MockupCatalog.asset("rain")!
        var tall = sceneLike; tall.rotation = 90
        XCTAssertEqual(MockupGeometry.contains(CGPoint(x: 5, y: 395), layer: tall, asset: rainAsset, canvas: canvas),
                       MockupGeometry.contains(CGPoint(x: 5, y: 395), layer: sceneLike, asset: rainAsset, canvas: canvas))

        let first = layer("rain"), second = layer("snow"), locked = layer("fog") { $0.locked = true }
        let hits = MockupGeometry.candidates(at: CGPoint(x: 200, y: 200), layers: [first, locked, second], canvas: canvas)
        XCTAssertEqual(hits, [second.id, first.id], "top-most first, locked layers are skipped")
        XCTAssertEqual(MockupGeometry.nextSelection(candidates: hits, current: nil), second.id)
        XCTAssertEqual(MockupGeometry.nextSelection(candidates: hits, current: second.id), first.id)
        XCTAssertEqual(MockupGeometry.nextSelection(candidates: hits, current: first.id), second.id)
        XCTAssertNil(MockupGeometry.nextSelection(candidates: [], current: nil))
        XCTAssertTrue(MockupGeometry.snapped(0.505).snapped); XCTAssertFalse(MockupGeometry.snapped(0.6).snapped)
        XCTAssertEqual(MockupGeometry.snappedAngle(44).value, 45); XCTAssertEqual(MockupGeometry.snappedAngle(20).value, 20)
    }

    func testLayerCodableIsTolerantAndSanitized() throws {
        let minimal = try JSONDecoder().decode(MockupLayer.self, from: Data(#"{"assetID":"vhs"}"#.utf8))
        XCTAssertEqual(minimal.assetID, "vhs"); XCTAssertEqual(minimal.opacity, 0.8); XCTAssertTrue(minimal.visible)
        var original = layer("light-leak") {
            $0.rotation = 30; $0.blur = 4; $0.saturation = 1.4; $0.mask = MockupMask(kind: .radialKeep, size: 0.5, feather: 0.2, invert: true)
        }
        original.locked = true
        let decoded = try JSONDecoder().decode(MockupLayer.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        var broken = original; broken.opacity = .nan; broken.scale = 99; broken.contrast = -4; broken.x = .infinity
        let clean = broken.sanitized()
        XCTAssertEqual(clean.opacity, 0.8); XCTAssertEqual(clean.scale, 4); XCTAssertEqual(clean.contrast, 0.5); XCTAssertEqual(clean.x, 0.5)
        let reset = original.reset(for: MockupCatalog.asset("light-leak"))
        XCTAssertEqual(reset.id, original.id); XCTAssertEqual(reset.rotation, 0); XCTAssertTrue(reset.locked)
        XCTAssertEqual(reset.blend, MockupCatalog.asset("light-leak")!.defaultBlend)

        var settings = PhotoSettings(); settings.mockups = [original]
        let roundTrip = try JSONDecoder().decode(PhotoSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(roundTrip, settings)
        XCTAssertNil(settings.withoutMockups().mockups)
        XCTAssertNil(try JSONDecoder().decode(PhotoSettings.self, from: JSONEncoder().encode(PhotoSettings())).mockups)
    }

    // MARK: Shipped files

    func testEveryAssetShipsDecodableFilesWithTheRightTransparency() throws {
        for asset in MockupCatalog.all {
            XCTAssertNotNil(MockupAssetLoader.url(for: asset), "missing image for \(asset.id)")
            XCTAssertNotNil(MockupAssetLoader.url(for: asset, thumbnail: true), "missing thumbnail for \(asset.id)")
            let cg = try XCTUnwrap(MockupAssetLoader.cgImage(for: asset), asset.id)
            XCTAssertEqual(cg.width, asset.pixelWidth, asset.id); XCTAssertEqual(cg.height, asset.pixelHeight, asset.id)
            let thumb = try XCTUnwrap(MockupAssetLoader.thumbnail(for: asset), asset.id)
            XCTAssertEqual(Int(thumb.size.width * thumb.scale), 256, asset.id)
            let p = pixels(UIImage(cgImage: cg))
            switch asset.kind {
            case .background:
                XCTAssertEqual(pixel(p, x: 0.5, y: 0.5).a, 255, "\(asset.id) must be opaque")
            case .scene:
                let slot = try XCTUnwrap(asset.slot)
                XCTAssertEqual(pixel(p, x: slot.x + slot.width / 2, y: slot.y + slot.height / 2).a, 0, "\(asset.id) window must be transparent")
                XCTAssertEqual(pixel(p, x: 0.01, y: 0.01).a, 255, "\(asset.id) surround must be opaque")
            case .overlay:
                // Light and shadow overlays are meant to be mostly see-through.
                let shadowIDs: Set<String> = ["window-shadow", "window-frame-shadow", "blind-shadows", "long-shadow", "floating-shadow", "product-shadow"]
                if asset.category == .natureShadow || shadowIDs.contains(asset.id) {
                    var transparent = 0
                    for i in stride(from: 3, to: p.data.count, by: 4 * 97) where p.data[i] < 8 { transparent += 1 }
                    XCTAssertGreaterThan(transparent, 5, "\(asset.id) should have transparent areas")
                }
            }
        }
    }

    // MARK: Renderer pixels

    func testMultiplyOverlayDarkensAndNormalizedPositionMovesIt() throws {
        let base = solid(0.7, 0.7, 0.7)
        let plain = try XCTUnwrap(MockupCompositor.render(base, layers: []))
        let shaded = try XCTUnwrap(MockupCompositor.render(base, layers: [layer("floating-shadow") { $0.opacity = 1 }]))
        XCTAssertLessThan(meanLuma(pixels(shaded)), meanLuma(pixels(plain)) - 0.5, "multiply must darken")

        func darkCentroidY(_ y: Double) throws -> Double {
            let image = try XCTUnwrap(MockupCompositor.render(base, layers: [layer("floating-shadow") { $0.opacity = 1; $0.y = y }]))
            let p = pixels(image)
            var weight = 0.0, sum = 0.0
            for row in 0..<p.height {
                for col in stride(from: 0, to: p.width, by: 3) {
                    let darkness = max(0, 178 - Double(p.data[(row * p.width + col) * 4]))
                    weight += darkness; sum += darkness * Double(row)
                }
            }
            return sum / max(1, weight) / Double(p.height)
        }
        let low = try darkCentroidY(0.5), high = try darkCentroidY(0.2)
        XCTAssertLessThan(high, low - 0.1, "smaller y must move the shadow toward the top")
    }

    func testOpacityRotationAndFlipActuallyChangePixels() throws {
        let base = solid(0.6, 0.6, 0.6)
        func render(_ change: (inout MockupLayer) -> Void) throws -> [UInt8] {
            try pixels(XCTUnwrap(MockupCompositor.render(base, layers: [layer("window-shadow", change)]))).data
        }
        let full = try render { $0.opacity = 1 }
        let half = try render { $0.opacity = 0.5 }
        let rotated = try render { $0.opacity = 1; $0.rotation = 90 }
        let flipped = try render { $0.opacity = 1; $0.flipHorizontal = true }
        func diff(_ a: [UInt8], _ b: [UInt8]) -> Double { zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count) }
        XCTAssertGreaterThan(diff(full, half), 1)
        XCTAssertGreaterThan(diff(full, rotated), 1)
        XCTAssertGreaterThan(diff(full, flipped), 1)
        let photo = solid(0.8, 0.3, 0.2)
        let untouched = try pixels(XCTUnwrap(MockupCompositor.render(photo, layers: []))).data
        let invisible = try pixels(XCTUnwrap(MockupCompositor.render(photo, layers: [layer("duotone") { $0.opacity = 0 }]))).data
        XCTAssertLessThan(diff(untouched, invisible), 0.5, "opacity 0 leaves the photo unchanged")
    }

    func testMaskHidesTheMaskedRegionOnly() throws {
        let base = solid(0.7, 0.7, 0.7)
        let unmasked = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [layer("window-shadow") { $0.opacity = 1 }])))
        let masked = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [layer("window-shadow") {
            $0.opacity = 1; $0.mask = MockupMask(kind: .fadeTop, size: 0.5, feather: 0.05)
        }])))
        let reference = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [])))
        // Top quarter fully hidden => equals the untouched photo; bottom still shaded like before.
        XCTAssertEqual(pixel(masked, x: 0.5, y: 0.1).r, pixel(reference, x: 0.5, y: 0.1).r, accuracy: 2)
        XCTAssertLessThan(pixel(unmasked, x: 0.85, y: 0.1).r, pixel(reference, x: 0.85, y: 0.1).r - 20, "control: the window shadow is dark up there")
        XCTAssertEqual(pixel(masked, x: 0.85, y: 0.9).r, pixel(unmasked, x: 0.85, y: 0.9).r, accuracy: 3)
    }

    func testSceneFitsThePhotoIntoItsWindowAndChangesTheCanvas() throws {
        let asset = try XCTUnwrap(MockupCatalog.asset("polaroid-frame"))
        let slot = try XCTUnwrap(asset.slot)
        let base = solid(0.9, 0.05, 0.05, size: CGSize(width: 400, height: 300))
        let image = try XCTUnwrap(MockupCompositor.render(base, layers: [layer("polaroid-frame")]))
        let ratio = Double(image.size.width / image.size.height)
        XCTAssertEqual(ratio, asset.aspectRatio, accuracy: 0.01)
        let p = pixels(image)
        let centre = pixel(p, x: slot.x + slot.width / 2, y: slot.y + slot.height / 2)
        XCTAssertGreaterThan(centre.r, 180); XCTAssertLessThan(centre.g, 80); XCTAssertLessThan(centre.b, 80)
        let corner = pixel(p, x: slot.x + slot.width / 2, y: 0.97)          // polaroid card margin / table, not the photo
        XCTAssertFalse(corner.r > 180 && corner.g < 80 && corner.b < 80)
        XCTAssertTrue(MockupCompositor.changesCanvasSize([layer("polaroid-frame")]))
        XCTAssertTrue(MockupCompositor.replacesFraming([layer("polaroid-frame")]))
        XCTAssertFalse(MockupCompositor.replacesFraming([layer("rain")]))
    }

    func testBackgroundInsetKeepsCanvasSizeAndShowsBackdropAroundThePhoto() throws {
        let base = solid(0.9, 0.05, 0.05)
        let image = try XCTUnwrap(MockupCompositor.render(base, layers: [layer("gradient-background") { $0.scale = 0.6 }]))
        XCTAssertEqual(Int(image.size.width), 300); XCTAssertEqual(Int(image.size.height), 300)
        let p = pixels(image)
        let centre = pixel(p, x: 0.5, y: 0.5), edge = pixel(p, x: 0.03, y: 0.5)
        XCTAssertGreaterThan(centre.r, 180); XCTAssertLessThan(centre.g, 80)
        XCTAssertFalse(edge.r > 180 && edge.g < 80, "the margin must show the backdrop, not the photo")
        // A smaller inset exposes more backdrop.
        let tight = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [layer("gradient-background") { $0.scale = 0.95 }])))
        XCTAssertTrue(pixel(tight, x: 0.1, y: 0.5).r > 180 && pixel(tight, x: 0.1, y: 0.5).g < 80)
    }

    func testHiddenLayersAndLayerCapAreRespected() throws {
        let base = solid(0.5, 0.5, 0.5)
        let hidden = layer("floating-shadow") { $0.visible = false; $0.opacity = 1 }
        let a = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [hidden])))
        let b = pixels(try XCTUnwrap(MockupCompositor.render(base, layers: [])))
        XCTAssertEqual(a.data, b.data)
        let many = (0..<20).map { _ in layer("vignette") }
        XCTAssertNotNil(MockupCompositor.render(base, layers: many))
    }

    // MARK: Engine integration (preview + export share the same pipeline)

    func testPreviewAndExportIncludeMockups() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 240), format: format).image { c in
            UIColor(red: 0.35, green: 0.5, blue: 0.7, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
            UIColor(red: 0.8, green: 0.6, blue: 0.3, alpha: 1).setFill(); c.fill(CGRect(x: 60, y: 50, width: 120, height: 110))
        }
        let data = try XCTUnwrap(photo.pngData())
        let plain = try IntelligentPhotoEngine.preview(data, settings: PhotoSettings(), faces: [], strength: 1)
        var withShadow = PhotoSettings(); withShadow.mockups = [layer("window-shadow") { $0.opacity = 1 }]
        let shaded = try IntelligentPhotoEngine.preview(data, settings: withShadow, faces: [], strength: 1)
        XCTAssertEqual(shaded.size, plain.size)
        XCTAssertLessThan(meanLuma(pixels(shaded)), meanLuma(pixels(plain)) - 2)

        var scene = PhotoSettings(); scene.mockups = [layer("photo-frame")]
        let framed = try IntelligentPhotoEngine.preview(data, settings: scene, faces: [], strength: 1)
        XCTAssertEqual(Double(framed.size.width / framed.size.height), MockupCatalog.asset("photo-frame")!.aspectRatio, accuracy: 0.02)

        let url = try IntelligentPhotoEngine.export(data, settings: scene, faces: [], strength: 1, format: "PNG", limit: 600, quality: 0.9)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let w = try XCTUnwrap((props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.doubleValue)
        let h = try XCTUnwrap((props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.doubleValue)
        XCTAssertEqual(w / h, MockupCatalog.asset("photo-frame")!.aspectRatio, accuracy: 0.02)
    }

    // MARK: Store

    @MainActor
    func testStoreEditsHistoryAndRulesEndToEnd() throws {
        let store = MockupStudioStore(baseImage: UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { c in
            UIColor.gray.setFill(); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        }, layers: [])
        XCTAssertFalse(store.canUndo); XCTAssertTrue(store.layers.isEmpty)
        let rain = try XCTUnwrap(MockupCatalog.asset("rain")), snow = try XCTUnwrap(MockupCatalog.asset("snow"))
        store.add(rain, at: CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(store.layers.count, 1); XCTAssertEqual(store.layers[0].x, 0.25, accuracy: 0.001)
        XCTAssertEqual(store.selectedID, store.layers[0].id)
        XCTAssertEqual(store.usage.recents.first, "rain")
        store.add(snow)
        let id = store.layers[1].id
        store.beginEdit(); store.update(id) { $0.opacity = 0.3 }
        XCTAssertEqual(store.layers[1].opacity, 0.3, accuracy: 0.001)
        store.undo(); XCTAssertEqual(store.layers[1].opacity, snow.defaultOpacity, accuracy: 0.001)
        store.redo(); XCTAssertEqual(store.layers[1].opacity, 0.3, accuracy: 0.001)

        store.toggleLocked(id)
        store.update(id) { $0.opacity = 1 }
        XCTAssertEqual(store.layers[1].opacity, 0.3, accuracy: 0.001, "locked layers ignore edits")
        store.toggleLocked(id)

        store.duplicate(id); XCTAssertEqual(store.layers.count, 3)
        store.move(store.layers[2].id, by: -1); store.toggleVisible(id)
        XCTAssertFalse(store.layers.first { $0.id == id }!.visible)
        store.delete(store.layers[0].id); XCTAssertEqual(store.layers.count, 2)

        // A second backdrop/scene replaces the first instead of stacking.
        store.add(MockupCatalog.asset("beige-background")!); store.add(MockupCatalog.asset("paper-background")!)
        XCTAssertEqual(store.layers.filter { MockupCatalog.asset($0.assetID)?.kind == .background }.count, 1)
        store.add(MockupCatalog.asset("poster")!); store.add(MockupCatalog.asset("book-cover")!)
        XCTAssertEqual(store.layers.filter { MockupCatalog.asset($0.assetID)?.kind == .scene }.count, 1)

        // Cap.
        while store.layers.count < MockupCompositor.maxLayers { store.add(rain) }
        let before = store.layers.count
        store.add(snow)
        XCTAssertEqual(store.layers.count, before); XCTAssertNotNil(store.message)

        let target = store.layers.first { MockupCatalog.asset($0.assetID)?.kind == .overlay }!
        store.update(target.id) { $0.rotation = 40; $0.mask.kind = .radialKeep }
        store.reset(target.id)
        XCTAssertEqual(store.layers.first { $0.id == target.id }?.rotation, 0)
        XCTAssertEqual(store.layers.first { $0.id == target.id }?.mask.kind, MockupMaskKind.none)

        store.query = "polaroid"; XCTAssertEqual(store.visibleAssets.first?.id, "polaroid-frame")
        store.query = ""; store.sidebar = .recents; XCTAssertFalse(store.visibleAssets.isEmpty)
        store.toggleFavorite("vhs"); store.sidebar = .favorites; XCTAssertTrue(store.visibleAssets.map(\.id).contains("vhs"))
        store.toggleFavorite("vhs")

        store.removeAll(); XCTAssertTrue(store.layers.isEmpty); store.undo(); XCTAssertFalse(store.layers.isEmpty)
    }
}
