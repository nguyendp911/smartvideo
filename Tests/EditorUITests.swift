import XCTest
import SwiftUI
import UIKit
import CoreImage
import Metal
@testable import ViePNPhoto

final class EditorUITests: XCTestCase {
    // MARK: Slider scale

    func testCenteredScaleMapsNeutralToMiddle() {
        // Contrast: asymmetric range, neutral 1 must still sit in the middle.
        let s = SliderScale(0.65...1.5, neutral: 1)
        XCTAssertTrue(s.isCentered)
        XCTAssertEqual(s.position(1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.position(0.65), 0, accuracy: 1e-9)
        XCTAssertEqual(s.position(1.5), 1, accuracy: 1e-9)
        XCTAssertEqual(s.amount(1), 0)
        XCTAssertEqual(s.amount(1.5), 100)
        XCTAssertEqual(s.amount(0.65), -100)
        XCTAssertEqual(s.amount(1.25), 50)
        for t in stride(from: 0.0, through: 1.0, by: 0.05) {
            XCTAssertEqual(s.position(s.value(t)), t, accuracy: 1e-9)
        }
    }

    func testOneSidedScales() {
        let highlights = SliderScale(-1...0, neutral: 0)
        XCTAssertFalse(highlights.isCentered)
        XCTAssertEqual(highlights.neutralPosition, 1)
        XCTAssertEqual(highlights.amount(-0.5), -50)
        let shadows = SliderScale(0...1, neutral: 0)
        XCTAssertEqual(shadows.neutralPosition, 0)
        XCTAssertEqual(shadows.amount(0.3), 30)
        let size = SliderScale(0.01...0.18, neutral: nil)
        XCTAssertNil(size.neutralPosition)
        XCTAssertEqual(size.amount(0.18), 100)
        XCTAssertEqual(size.value(2), 0.18, accuracy: 1e-12, "Positions are clamped")
    }

    func testSliderLabels() {
        var v = 0.25
        let binding = Binding(get: { v }, set: { v = $0 })
        XCTAssertEqual(ProSlider(title: "Phơi sáng", value: binding, range: -2...2, neutral: 0).label, "+13")
        v = -1
        XCTAssertEqual(ProSlider(title: "Phơi sáng", value: binding, range: -2...2, neutral: 0).label, "−50")
        v = 0.4
        XCTAssertEqual(ProSlider(title: "Khử nhiễu", value: binding, range: 0...1, neutral: 0).label, "40")
        v = -2.5
        XCTAssertEqual(ProSlider(title: "Xoay", value: binding, range: -15...15, neutral: 0, unit: .degrees).label, "-2.5°")
    }

    func testSliderSnapsToNeutralAndResets() {
        let slider = ProUISlider(frame: CGRect(x: 0, y: 0, width: 300, height: 30))
        slider.neutralPosition = 0.5
        var changes: [Float] = []
        var editing: [Bool] = []
        var resets = 0
        slider.onChange = { changes.append($0) }
        slider.onEditing = { editing.append($0) }
        slider.onReset = { resets += 1 }
        slider.value = 0.506
        slider.sendActions(for: .valueChanged)
        XCTAssertEqual(changes.last, 0.5, "Values inside the detent snap to neutral")
        slider.value = 0.6
        slider.sendActions(for: .valueChanged)
        XCTAssertEqual(changes.last ?? 0, 0.6, accuracy: 1e-6)
        slider.sendActions(for: .touchDown)
        slider.sendActions(for: .touchUpInside)
        XCTAssertEqual(editing, [true, false])
        XCTAssertEqual(resets, 0)
    }

    // MARK: Canvas transform

    func testFitAndHitTesting() {
        let view = CGSize(width: 400, height: 600), image = CGSize(width: 1600, height: 1200)
        let rect = CanvasTransform().imageRect(image, in: view)
        XCTAssertEqual(rect, CGRect(x: 0, y: 150, width: 400, height: 300))
        // Engine coordinates are y-up.
        let p = CanvasTransform.normalized(CGPoint(x: 100, y: 225), in: rect)
        XCTAssertEqual(p?.x ?? -1, 0.25, accuracy: 1e-9)
        XCTAssertEqual(p?.y ?? -1, 0.75, accuracy: 1e-9)
        XCTAssertNil(CanvasTransform.normalized(CGPoint(x: 100, y: 100), in: rect), "Letterbox taps are ignored")
        let back = CanvasTransform.point(CGPoint(x: 0.25, y: 0.75), in: rect)
        XCTAssertEqual(back.x, 100, accuracy: 1e-9); XCTAssertEqual(back.y, 225, accuracy: 1e-9)
    }

    func testZoomKeepsAnchorAndClampsPan() {
        let view = CGSize(width: 400, height: 300), image = CGSize(width: 400, height: 300)
        let anchor = CGPoint(x: 300, y: 100)
        let before = CanvasTransform.normalized(anchor, in: CanvasTransform().imageRect(image, in: view))!
        let zoomed = CanvasTransform().zoomed(to: 2, around: anchor, image: image, in: view)
        let after = CanvasTransform.normalized(anchor, in: zoomed.imageRect(image, in: view))!
        XCTAssertEqual(before.x, after.x, accuracy: 1e-9)
        XCTAssertEqual(before.y, after.y, accuracy: 1e-9)
        // Panning past the edge is limited so the image always covers the view.
        let far = CanvasTransform(zoom: 2, pan: CGSize(width: 10_000, height: -10_000)).clamped(image, in: view)
        XCTAssertEqual(far.pan, CGSize(width: 200, height: -150))
        XCTAssertEqual(CanvasTransform(zoom: 0.2).clamped(image, in: view).zoom, 1)
        XCTAssertEqual(CanvasTransform(zoom: 50).clamped(image, in: view).zoom, CanvasTransform.maximumZoom)
    }

    // MARK: Zoomed GPU drawing

    func testMetalDrawerRendersZoomedRegion() throws {
        guard let drawer = MetalPreviewDrawer.shared else { throw XCTSkip("Metal unavailable") }
        // Four 100×100 quadrants, Core Image y-up: top-left red, top-right green,
        // bottom-left blue, bottom-right white.
        func quad(_ c: CIColor, _ x: CGFloat, _ y: CGFloat) -> CIImage { CIImage(color: c).cropped(to: CGRect(x: x, y: y, width: 100, height: 100)) }
        let image = quad(CIColor(red: 1, green: 0, blue: 0), 0, 100)
            .composited(over: quad(CIColor(red: 0, green: 1, blue: 0), 100, 100))
            .composited(over: quad(CIColor(red: 0, green: 0, blue: 1), 0, 0))
            .composited(over: quad(CIColor(red: 1, green: 1, blue: 1), 100, 0))
        let side = 200
        // Zoom 2× on the top-left quadrant: it fills the whole texture.
        let rect = CGRect(x: 0, y: 0, width: 400, height: 400)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        let texture = try XCTUnwrap(drawer.device.makeTexture(descriptor: descriptor))
        let bytesPerRow = side * 4
        let buffer = try XCTUnwrap(drawer.device.makeBuffer(length: bytesPerRow * side, options: .storageModeShared))
        let commands = try XCTUnwrap(drawer.queue.makeCommandBuffer())
        try drawer.encode(image, in: rect, to: texture, commandBuffer: commands)
        let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: side, height: side, depth: 1), to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * side)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        let pixels = buffer.contents().bindMemory(to: UInt8.self, capacity: bytesPerRow * side)
        for (x, y) in [(10, 10), (190, 10), (10, 190), (190, 190), (100, 100)] {
            let i = y * bytesPerRow + x * 4
            XCTAssertGreaterThan(pixels[i + 2], 200, "Red expected at \(x),\(y)")
            XCTAssertLessThan(pixels[i + 1], 60)
            XCTAssertLessThan(pixels[i], 60)
        }
    }
}
