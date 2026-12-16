import XCTest
import UIKit
import CoreImage
import Metal
@testable import ViePNPhoto

final class LivePreviewTests: XCTestCase {
    private func sample(width: CGFloat = 640, height: CGFloat = 480) throws -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let im = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { c in
            UIColor(red: 0.20, green: 0.22, blue: 0.26, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor(red: 0.55, green: 0.42, blue: 0.33, alpha: 1).setFill(); c.fill(CGRect(x: width * 0.25, y: height * 0.2, width: width * 0.5, height: height * 0.6))
            UIColor(red: 0.30, green: 0.50, blue: 0.36, alpha: 1).setFill(); c.fill(CGRect(x: width * 0.05, y: height * 0.7, width: width * 0.2, height: height * 0.2))
        }
        return try XCTUnwrap(im.jpegData(compressionQuality: 1))
    }

    private func graded() -> PhotoSettings {
        var s = PhotoSettings()
        s.exposure = 0.45; s.contrast = 1.12; s.saturation = 1.1; s.warmth = 0.2; s.shadows = 0.2; s.vibrance = 0.15
        return s
    }

    // MARK: RenderCache

    func testCacheComputesOncePerSourceAndTag() {
        let cache = RenderCache(capacity: 8)
        let source = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
        var calls = 0
        let a = cache.value(source, "mask") { () -> Int in calls += 1; return 7 }
        let b = cache.value(source, "mask") { () -> Int in calls += 1; return 8 }
        XCTAssertEqual(a, 7); XCTAssertEqual(b, 7); XCTAssertEqual(calls, 1)
        _ = cache.value(source, "other") { () -> Int in calls += 1; return 1 }
        XCTAssertEqual(calls, 2, "A different tag must not reuse the entry")
        // Same pixels, different object: identity keyed, so it is recomputed.
        let twin = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240))
        _ = cache.value(twin, "mask") { () -> Int in calls += 1; return 9 }
        XCTAssertEqual(calls, 3)
    }

    func testCacheDoesNotStoreErrorsOrFullResolutionSources() {
        let cache = RenderCache(capacity: 8)
        let small = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        var calls = 0
        for _ in 0..<2 {
            XCTAssertThrowsError(try cache.value(small, "fail") { () throws -> Int in calls += 1; throw PhotoEngineError.noSubject })
        }
        XCTAssertEqual(calls, 2, "Failures are retried, not cached")
        let large = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4000, height: 3000))
        for _ in 0..<2 { _ = cache.value(large, "mask") { () -> Int in calls += 1; return 0 } }
        XCTAssertEqual(calls, 4, "Export-sized sources must not be pinned in memory")
        XCTAssertEqual(cache.count, 0)
    }

    func testCacheEvictsLeastRecentlyUsed() {
        let cache = RenderCache(capacity: 2)
        let images = (0..<3).map { _ in CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10)) }
        var calls = 0
        for im in images { _ = cache.value(im, "t") { () -> Int in calls += 1; return 0 } }
        XCTAssertEqual(cache.count, 2)
        _ = cache.value(images[2], "t") { () -> Int in calls += 1; return 0 }
        XCTAssertEqual(calls, 3, "Most recent entry is still cached")
        _ = cache.value(images[0], "t") { () -> Int in calls += 1; return 0 }
        XCTAssertEqual(calls, 4, "Oldest entry was evicted")
    }

    func testDecodedMaskMatchesCoreImageDecoding() throws {
        let png = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { c in
            UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            UIColor(white: 0.7, alpha: 1).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 8, y: 12, width: 40, height: 30))
        }.pngData())
        let cache = RenderCache()
        let cached = try XCTUnwrap(cache.mask(png))
        XCTAssertTrue(cache.mask(png) === cached, "Second lookup reuses the decoded mask")
        let reference = try XCTUnwrap(CIImage(data: png))
        XCTAssertEqual(cached.extent, reference.extent)
        let diff = try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(cached), IntelligentPhotoEngine.cgImage(reference))
        XCTAssertLessThan(diff, 0.002)
    }

    // MARK: Preview pipeline equivalence

    func testPreviewBaseMatchesLegacyPreviewPath() throws {
        let data = try sample(width: 2400, height: 1800)
        let base = try PreviewBase.make(data)
        XCTAssertEqual(max(base.image.extent.width, base.image.extent.height), CGFloat(PreviewBase.limit))
        let s = graded()
        let live = try IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.processed(base.image, settings: s, faces: [], strength: 0.8))
        let legacy = try XCTUnwrap(IntelligentPhotoEngine.preview(data, settings: s, faces: [], strength: 0.8).cgImage)
        XCTAssertEqual(live.width, legacy.width); XCTAssertEqual(live.height, legacy.height)
        XCTAssertLessThan(try IntelligentPhotoEngine.pixelDifference(live, legacy), 0.004, "Live preview must look like the old preview")
    }

    func testLaMaFillIsReusedAcrossRenders() throws {
        guard NeuralRegionEngine.available("LaMa") else { throw XCTSkip("LaMa model not bundled") }
        let base = try PreviewBase.make(try sample())
        let spots = [RemovalSpot(x: 0.15, y: 0.2, radius: 0.05)]
        let first = try NeuralRegionEngine.erase(base.image, spots: spots)
        let started = Date()
        let second = try NeuralRegionEngine.erase(base.image, spots: spots)
        XCTAssertTrue(first === second, "Same photo and spots must reuse the inpainted image")
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.05)
        let moved = try NeuralRegionEngine.erase(base.image, spots: [RemovalSpot(x: 0.8, y: 0.2, radius: 0.05)])
        XCTAssertFalse(first === moved)
    }

    // MARK: Renderer

    @MainActor
    func testRendererKeepsOnlyTheLatestRequest() async throws {
        let base = try PreviewBase.make(try sample())
        let renderer = PreviewRenderer()
        renderer.reset(base)
        XCTAssertTrue(renderer.output === base.image)
        var last = PhotoSettings()
        for step in 1...30 {
            last.exposure = Double(step) * 0.03
            renderer.request(settings: last, faces: [], strength: 1)
        }
        let deadline = Date().addingTimeInterval(10)
        while !renderer.isIdle && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(renderer.isIdle)
        XCTAssertNil(renderer.failure)
        XCTAssertFalse(renderer.slow)
        let shown = try IntelligentPhotoEngine.cgImage(XCTUnwrap(renderer.output))
        let expected = try IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.processed(base.image, settings: last, faces: [], strength: 1))
        XCTAssertLessThan(try IntelligentPhotoEngine.pixelDifference(shown, expected), 0.001, "Final frame must reflect the last slider value")
    }

    @MainActor
    func testRendererReportsFailureAndRecovers() async throws {
        let base = try PreviewBase.make(try sample())
        let renderer = PreviewRenderer()
        renderer.reset(base)
        var broken = PhotoSettings()
        broken.portraitSoftness = 0.5 // no face in the fixture -> noSubject
        renderer.request(settings: broken, faces: [], strength: 1)
        var deadline = Date().addingTimeInterval(10)
        while !renderer.isIdle && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(renderer.failure)
        renderer.request(settings: graded(), faces: [], strength: 1)
        deadline = Date().addingTimeInterval(10)
        while !renderer.isIdle && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(renderer.failure)
    }

    // MARK: Metal drawing

    func testMetalDrawerKeepsOrientationAndLetterboxes() throws {
        guard let drawer = MetalPreviewDrawer.shared else { throw XCTSkip("Metal unavailable") }
        // 100×200 portrait image: top half red, bottom half blue (Core Image y-up).
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 100, width: 100, height: 100))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 100))
        let image = red.composited(over: blue)
        let side = 200
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        let texture = try XCTUnwrap(drawer.device.makeTexture(descriptor: descriptor))
        let bytesPerRow = side * 4
        let buffer = try XCTUnwrap(drawer.device.makeBuffer(length: bytesPerRow * side, options: .storageModeShared))
        let commands = try XCTUnwrap(drawer.queue.makeCommandBuffer())
        try drawer.encode(image, to: texture, commandBuffer: commands)
        let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: side, height: side, depth: 1), to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * side)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        let pixels = buffer.contents().bindMemory(to: UInt8.self, capacity: bytesPerRow * side)
        func bgra(_ x: Int, _ y: Int) -> (b: UInt8, g: UInt8, r: UInt8) {
            let i = y * bytesPerRow + x * 4
            return (pixels[i], pixels[i + 1], pixels[i + 2])
        }
        // Texture row 0 is the top of the screen.
        let top = bgra(100, 20), bottom = bgra(100, 180), side1 = bgra(10, 100), side2 = bgra(190, 100)
        XCTAssertGreaterThan(top.r, 200); XCTAssertLessThan(top.b, 60)
        XCTAssertGreaterThan(bottom.b, 200); XCTAssertLessThan(bottom.r, 60)
        for p in [side1, side2] { XCTAssertLessThan(Int(p.r) + Int(p.g) + Int(p.b), 30, "Letterbox must be black") }
    }
}
