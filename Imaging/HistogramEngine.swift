import Foundation
import CoreImage

/// RGB and luminance histogram of gamma-encoded values (what the eye sees),
/// each bin a fraction of the image's pixels.
struct Histogram: Equatable {
    static let bins = 64
    var red: [Float]
    var green: [Float]
    var blue: [Float]
    var luma: [Float]
}

enum HistogramEngine {
    private static let context = CIContext(options: [.workingFormat: CIFormat.RGBAf, .cacheIntermediates: false])

    static func compute(_ image: CIImage, bins: Int = Histogram.bins) -> Histogram? {
        let e = image.extent
        guard bins > 1, e.width >= 1, e.height >= 1, e.width.isFinite, e.height.isFinite else { return nil }
        let encoded = IntelligentPhotoEngine.resize(image, limit: 256).applyingFilter("CILinearToSRGBToneCurve")
        let weights = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        let luma = encoded.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": weights, "inputGVector": weights, "inputBVector": weights,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        guard let rgb = histogram(encoded, bins: bins), let y = histogram(luma, bins: bins) else { return nil }
        return Histogram(
            red: stride(from: 0, to: rgb.count, by: 4).map { rgb[$0] },
            green: stride(from: 1, to: rgb.count, by: 4).map { rgb[$0] },
            blue: stride(from: 2, to: rgb.count, by: 4).map { rgb[$0] },
            luma: stride(from: 0, to: y.count, by: 4).map { y[$0] })
    }

    private static func histogram(_ image: CIImage, bins: Int) -> [Float]? {
        let r = image.extent
        guard r.width >= 1, r.height >= 1 else { return nil }
        let h = image.applyingFilter("CIAreaHistogram", parameters: [
            kCIInputExtentKey: CIVector(cgRect: r), "inputCount": bins, "inputScale": 1.0
        ])
        var data = [Float](repeating: 0, count: bins * 4)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(h, toBitmap: base, rowBytes: bins * 4 * MemoryLayout<Float>.size,
                           bounds: CGRect(x: 0, y: 0, width: bins, height: 1), format: .RGBAf, colorSpace: nil)
        }
        return data.allSatisfy({ $0.isFinite }) ? data : nil
    }
}
