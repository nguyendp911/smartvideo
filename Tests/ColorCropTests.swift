import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class ColorCropTests: XCTestCase {
    private func solid(_ color: UIColor, width: CGFloat = 64, height: CGFloat = 64) throws -> CIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let cg = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { c in
            color.setFill(); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }.cgImage)
        return CIImage(cgImage: cg)
    }

    private func firstPixel(_ image: CIImage) throws -> (Double, Double, Double) {
        let bytes = try IntelligentPhotoEngine.sampleRGB(IntelligentPhotoEngine.cgImage(image))
        return (Double(bytes[0]) / 255, Double(bytes[1]) / 255, Double(bytes[2]) / 255)
    }

    // MARK: HSL

    func testBandWeightsAreAPartitionOfUnity() {
        for h in stride(from: -30.0, through: 390, by: 7.5) {
            let w = HSLAdjust.weights(hue: h)
            XCTAssertEqual(w.reduce(0, +), 1, accuracy: 1e-9, "hue \(h)")
            XCTAssertTrue(w.allSatisfy { $0 >= 0 })
        }
        XCTAssertEqual(HSLAdjust.weights(hue: 240)[ColorBand.blue.rawValue], 1, accuracy: 1e-9)
    }

    func testIdentityAdjustLeavesColorsAlone() {
        let a = HSLAdjust()
        XCTAssertTrue(a.isIdentity)
        for (r, g, b) in [(0.9, 0.2, 0.1), (0.1, 0.5, 0.8), (0.5, 0.5, 0.5), (0.3, 0.7, 0.2)] {
            let out = a.transform(r: r, g: g, b: b)
            XCTAssertEqual(out.0, r, accuracy: 1e-9); XCTAssertEqual(out.1, g, accuracy: 1e-9); XCTAssertEqual(out.2, b, accuracy: 1e-9)
        }
    }

    func testRedBandOnlyTouchesReds() throws {
        var a = HSLAdjust()
        a.saturation[ColorBand.red.rawValue] = -1
        let red = a.transform(r: 0.9, g: 0.1, b: 0.1)
        XCTAssertLessThan(abs(red.0 - red.1), 0.02, "Desaturated red becomes gray")
        let blue = a.transform(r: 0.1, g: 0.2, b: 0.9)
        XCTAssertEqual(blue.0, 0.1, accuracy: 1e-6); XCTAssertEqual(blue.2, 0.9, accuracy: 1e-6)

        var settings = PhotoSettings(); settings.hsl = a
        let redOut = try firstPixel(IntelligentPhotoEngine.apply(solid(UIColor(red: 0.85, green: 0.12, blue: 0.1, alpha: 1)), settings: settings))
        XCTAssertLessThan(abs(redOut.0 - redOut.1), 0.06, "Rendered red is desaturated")
        let blueOut = try firstPixel(IntelligentPhotoEngine.apply(solid(UIColor(red: 0.1, green: 0.2, blue: 0.85, alpha: 1)), settings: settings))
        XCTAssertGreaterThan(blueOut.2 - blueOut.0, 0.6, "Blue is untouched")
    }

    func testHueShiftMovesTowardNeighbour() {
        var a = HSLAdjust()
        a.hue[ColorBand.red.rawValue] = 1
        let out = a.transform(r: 0.9, g: 0.1, b: 0.1)
        XCTAssertGreaterThan(out.1, 0.4, "Red shifted toward orange/yellow gains green")
        XCTAssertTrue(a.scaled(0).isIdentity)
    }

    // MARK: Curve

    func testCurveBrightensAndIdentityIsNoOp() throws {
        let gray = try solid(UIColor(white: 0.45, alpha: 1))
        var settings = PhotoSettings()
        settings.curve = ToneCurve()
        let same = try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(gray), IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.apply(gray, settings: settings)))
        XCTAssertLessThan(same, 0.002)
        settings.curve = ToneCurve(points: [0, 0.35, 0.68, 0.85, 1])
        let before = try firstPixel(gray).0, after = try firstPixel(IntelligentPhotoEngine.apply(gray, settings: settings)).0
        XCTAssertGreaterThan(after, before + 0.1)
        XCTAssertTrue(ToneCurve(points: [0.1, 0.4, 0.8, 0.9, 0.95]).scaled(0).isIdentity)
    }

    // MARK: Crop

    func testFreeCropRect() throws {
        let image = try solid(.gray, width: 400, height: 300)
        let out = AdvancedPhotoEngine.compose(image, angle: 0, ratio: 0, rect: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(out.extent, CGRect(x: 0, y: 0, width: 200, height: 150))
        // A free crop wins over the legacy ratio.
        let both = AdvancedPhotoEngine.compose(image, angle: 0, ratio: 1, rect: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertEqual(both.extent.size, CGSize(width: 400, height: 150))
        var s = PhotoSettings(); s.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.4)
        let processed = try IntelligentPhotoEngine.processed(image, settings: s, faces: [], strength: 1)
        XCTAssertEqual(processed.extent.size, CGSize(width: 200, height: 120))
    }

    func testCropGeometry() {
        let image = CGRect(x: 10, y: 20, width: 400, height: 300)
        let crop = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        let v = CropGeometry.viewRect(crop, in: image)
        XCTAssertEqual(v, CGRect(x: 110, y: 95, width: 200, height: 75))
        let back = CropGeometry.normalized(v, in: image)
        XCTAssertEqual(back.minX, crop.minX, accuracy: 1e-9); XCTAssertEqual(back.minY, crop.minY, accuracy: 1e-9)
        XCTAssertEqual(back.width, crop.width, accuracy: 1e-9); XCTAssertEqual(back.height, crop.height, accuracy: 1e-9)

        // Moving is clamped inside the image.
        let moved = CropGeometry.adjust(v, handle: .move, translation: CGSize(width: 1000, height: -1000), bounds: image, aspect: nil)
        XCTAssertEqual(moved, CGRect(x: 210, y: 20, width: 200, height: 75))
        // Corner drag keeps the aspect ratio and the opposite corner.
        let square = CropGeometry.adjust(v, handle: .bottomTrailing, translation: CGSize(width: 60, height: 10), bounds: image, aspect: 1)
        XCTAssertEqual(square.width, square.height, accuracy: 1e-9)
        XCTAssertEqual(square.minX, v.minX); XCTAssertEqual(square.minY, v.minY)
        XCTAssertLessThanOrEqual(square.maxX, image.maxX); XCTAssertLessThanOrEqual(square.maxY, image.maxY)
        // Corners cannot collapse below the minimum size.
        let tiny = CropGeometry.adjust(v, handle: .topLeading, translation: CGSize(width: 500, height: 500), bounds: image, aspect: nil)
        XCTAssertEqual(tiny.width, 44); XCTAssertEqual(tiny.height, 44)
        XCTAssertEqual(tiny.maxX, v.maxX); XCTAssertEqual(tiny.maxY, v.maxY)

        let fitted = CropGeometry.fit(aspect: 1, imageAspect: 4.0 / 3.0)
        XCTAssertEqual(fitted.width, 0.75, accuracy: 1e-9); XCTAssertEqual(fitted.height, 1)
        XCTAssertEqual(fitted.minX, 0.125, accuracy: 1e-9)
    }

    // MARK: Histogram

    func testHistogramOfBlackAndWhite() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let cg = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { c in
            UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 50, height: 100))
        }.cgImage)
        let h = try XCTUnwrap(HistogramEngine.compute(CIImage(cgImage: cg)))
        XCTAssertEqual(h.luma.count, Histogram.bins)
        XCTAssertEqual(h.luma.first ?? 0, 0.5, accuracy: 0.03)
        XCTAssertEqual(h.luma.last ?? 0, 0.5, accuracy: 0.03)
        XCTAssertEqual(h.red.reduce(0, +), 1, accuracy: 0.02)
    }

    // MARK: Settings compatibility

    func testNewFieldsAreOptionalInSavedSettings() throws {
        let json = try JSONEncoder().encode(PhotoSettings())
        let text = String(decoding: json, as: UTF8.self)
        XCTAssertFalse(text.contains("\"hsl\""))
        XCTAssertFalse(text.contains("\"cropRect\""))
        XCTAssertEqual(try JSONDecoder().decode(PhotoSettings.self, from: json), PhotoSettings())
        var s = PhotoSettings(); s.hsl = HSLAdjust(); s.hsl?.luminance[2] = 0.4; s.curve = ToneCurve(points: [0, 0.3, 0.5, 0.7, 1]); s.cropRect = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        XCTAssertEqual(try JSONDecoder().decode(PhotoSettings.self, from: JSONEncoder().encode(s)), s)
    }
}
