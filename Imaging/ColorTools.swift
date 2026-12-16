import Foundation
import CoreImage

/// Eight hue bands for per-color adjustment (HSL / color mixer).
enum ColorBand: Int, CaseIterable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: Int { rawValue }
    /// Band center in degrees on the hue circle.
    var center: Double { [0, 30, 60, 120, 180, 240, 270, 300][rawValue] }
    var title: String { ["Đỏ", "Cam", "Vàng", "Lục", "Ngọc", "Lam", "Tím", "Hồng"][rawValue] }
}

struct HSLAdjust: Codable, Equatable {
    /// Per band, −1…1: hue shift (±30°), saturation and lightness.
    var hue: [Double] = Array(repeating: 0, count: ColorBand.allCases.count)
    var saturation: [Double] = Array(repeating: 0, count: ColorBand.allCases.count)
    var luminance: [Double] = Array(repeating: 0, count: ColorBand.allCases.count)

    var isIdentity: Bool { (hue + saturation + luminance).allSatisfy { abs($0) < 0.0001 } }

    func scaled(_ t: Double) -> Self {
        Self(hue: hue.map { $0 * t }, saturation: saturation.map { $0 * t }, luminance: luminance.map { $0 * t })
    }

    /// Band weights for a hue (degrees). Neighbouring bands cross-fade
    /// linearly, so the weights always sum to one and edits blend smoothly.
    static func weights(hue: Double) -> [Double] {
        let centers = ColorBand.allCases.map(\.center)
        var w = Array(repeating: 0.0, count: centers.count)
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        for i in centers.indices {
            let a = centers[i], b = i + 1 < centers.count ? centers[i + 1] : centers[0] + 360
            let x = h >= a ? h : h + 360
            if x >= a && x < b {
                let f = (x - a) / (b - a)
                w[i] = 1 - f
                w[(i + 1) % centers.count] = f
                break
            }
        }
        return w
    }

    /// Applies the adjustment to one sRGB-encoded color (0…1).
    func transform(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let maxC = max(r, g, b), minC = min(r, g, b), delta = maxC - minC
        var l = (maxC + minC) / 2
        guard delta > 0.0001 else { return (r, g, b) }
        var s = l > 0.5 ? delta / (2 - maxC - minC) : delta / (maxC + minC)
        var h: Double
        if maxC == r { h = (g - b) / delta + (g < b ? 6 : 0) }
        else if maxC == g { h = (b - r) / delta + 2 }
        else { h = (r - g) / delta + 4 }
        h *= 60
        let w = Self.weights(hue: h)
        var dh = 0.0, ds = 0.0, dl = 0.0
        for i in w.indices where w[i] > 0 {
            dh += w[i] * hue[i]; ds += w[i] * saturation[i]; dl += w[i] * luminance[i]
        }
        // Near-neutral colors have no reliable hue: fade the edit out.
        let chroma = min(1, delta / 0.12)
        h += dh * 30 * chroma
        s = min(1, max(0, s * (1 + ds * chroma)))
        l = min(1, max(0, l + dl * 0.22 * chroma * s))
        return Self.rgb(h: h, s: s, l: l)
    }

    private static func rgb(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let hh = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360
        guard s > 0 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func channel(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return (channel(hh + 1.0 / 3), channel(hh), channel(hh - 1.0 / 3))
    }
}

/// Five-point tone curve at fixed inputs 0, ¼, ½, ¾, 1 (outputs editable).
struct ToneCurve: Codable, Equatable {
    static let inputs: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var points: [Double] = ToneCurve.inputs

    var isIdentity: Bool { zip(points, Self.inputs).allSatisfy { abs($0 - $1) < 0.0001 } }

    func scaled(_ t: Double) -> Self {
        Self(points: zip(points, Self.inputs).map { y, x in x + (y - x) * t })
    }
}

enum ColorTools {
    private static let dimension = 25
    private static let lock = NSLock()
    private static var cached: (HSLAdjust, Data)?

    static func cube(_ adjust: HSLAdjust) -> Data {
        lock.lock()
        if let cached, cached.0 == adjust { lock.unlock(); return cached.1 }
        lock.unlock()
        let n = dimension
        var values = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let (r, g, b) = adjust.transform(r: Double(ri) / Double(n - 1), g: Double(gi) / Double(n - 1), b: Double(bi) / Double(n - 1))
                    values[i] = Float(r); values[i + 1] = Float(g); values[i + 2] = Float(b); values[i + 3] = 1
                    i += 4
                }
            }
        }
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.lock(); cached = (adjust, data); lock.unlock()
        return data
    }

    static func hsl(_ image: CIImage, _ adjust: HSLAdjust?) -> CIImage {
        guard let adjust, !adjust.isIdentity, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension, "inputCubeData": cube(adjust), "inputColorSpace": space
        ]).cropped(to: image.extent)
    }

    /// Applies the curve on gamma-encoded values so the editor's grid matches
    /// what the eye sees (Core Image works in linear light).
    static func curve(_ image: CIImage, _ curve: ToneCurve?) -> CIImage {
        guard let curve, !curve.isIdentity, curve.points.count == ToneCurve.inputs.count else { return image }
        var parameters: [String: Any] = [:]
        for (i, x) in ToneCurve.inputs.enumerated() {
            parameters["inputPoint\(i)"] = CIVector(x: CGFloat(x), y: CGFloat(min(1, max(0, curve.points[i]))))
        }
        return image.applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIToneCurve", parameters: parameters)
            .applyingFilter("CISRGBToneCurveToLinear")
            .cropped(to: image.extent)
    }
}
