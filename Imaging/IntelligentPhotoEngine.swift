import Foundation
import CoreImage
import UIKit
import Vision
import ImageIO
import UniformTypeIdentifiers

struct PhotoSettings: Equatable, Codable {
    var exposure = 0.0
    var contrast = 1.0
    var saturation = 1.0
    var warmth = 0.0
    var tint = 0.0
    var shadows = 0.0
    var highlights = 0.0
    var vibrance = 0.0
    var noise = 0.0
    var sharpness = 0.0
    var subjectEV = 0.0
    var backgroundBlur = 0.0
    var backgroundSat = 1.0
    var dehaze = 0.0
    var portraitSoftness = 0.0
    var straighten = 0.0
    var cropRatio = 0.0
    var healing: [HealingPoint] = []
    var removal:[RemovalSpot]=[]
    var skyEV=0.0
    var skySat=1.0
    var eyeLight=0.0
    var lipColor=0.0

    func scaled(_ strength: Double) -> Self {
        let t = min(1, max(0, strength))
        var s = self
        s.exposure *= t; s.contrast = 1 + (contrast - 1) * t
        s.saturation = 1 + (saturation - 1) * t
        s.warmth *= t; s.tint *= t; s.shadows *= t; s.highlights *= t
        s.vibrance *= t; s.noise *= t; s.sharpness *= t
        s.subjectEV *= t; s.backgroundBlur *= t; s.backgroundSat = 1+(backgroundSat-1)*t; s.dehaze *= t; s.portraitSoftness *= t; s.skyEV *= t; s.skySat=1+(skySat-1)*t; s.eyeLight *= t; s.lipColor *= t
        return s
    }
}

struct PhotoMetrics: Equatable {
    let median: Double
    let low: Double
    let high: Double
    let clippedDark: Double
    let clippedLight: Double
    let saturation: Double
    let neutralRedBlue: Double
    let neutralGreen: Double
    let neutralCoverage: Double
    let detail: Double
}

struct FaceAdjustment {
    let box: CGRect
    let exposure: Double
}

struct PhotoPlan {
    let settings: PhotoSettings
    let faces: [FaceAdjustment]
    let scene: String
    let before: PhotoMetrics
    let after: PhotoMetrics
    let summary: [String]
    let accepted: Bool
}

enum PhotoEngineError: LocalizedError {
    case invalid, tooLarge, render, write, noSubject, noHorizon, modelUnavailable, modelInput, modelTooLarge
    var errorDescription: String? {
        switch self {
        case .invalid: return "Không đọc được ảnh."
        case .tooLarge: return "Ảnh vượt giới hạn 70 megapixel."
        case .render: return "Không thể xử lý ảnh."
        case .write: return "Không thể xuất ảnh."
        case .noSubject: return "Không nhận diện được chủ thể đủ rõ."
        case .noHorizon: return "Không tìm được đường chân trời đủ tin cậy."
        case .modelUnavailable: return "Mô hình Core ML chưa khả dụng trên thiết bị."
        case .modelInput: return "Định dạng tensor của mô hình không tương thích."
        case .modelTooLarge: return "Đầu ra vượt ngân sách pixel an toàn của thiết bị. Hãy chọn 1×, 2× hoặc kích thước nhỏ hơn."
        }
    }
}

enum IntelligentPhotoEngine {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let color = CGColorSpace(name: CGColorSpace.sRGB)!
    static func clamp(_ x: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, x)) }

    static func image(_ data: Data) throws -> CIImage {
        guard let im = CIImage(data: data, options: [.applyOrientationProperty: true]) else { throw PhotoEngineError.invalid }
        let r = im.extent.integral
        guard r.width.isFinite, r.height.isFinite, r.width > 0, r.height > 0 else { throw PhotoEngineError.invalid }
        guard r.width * r.height <= 70_000_000 else { throw PhotoEngineError.tooLarge }
        return im.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    static func resize(_ im: CIImage, limit: Int) -> CIImage {
        let r = im.extent
        let s = min(1, CGFloat(max(1, limit)) / max(r.width, r.height))
        let normalized = im.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
        guard s < 1 else { return normalized }
        return normalized.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: s, kCIInputAspectRatioKey: 1])
            .cropped(to: CGRect(x: 0, y: 0, width: max(1, floor(r.width * s)), height: max(1, floor(r.height * s))))
    }

    static func cgImage(_ im: CIImage) throws -> CGImage {
        guard let cg = context.createCGImage(im, from: im.extent.integral, format: .RGBA8, colorSpace: color) else { throw PhotoEngineError.render }
        return cg
    }

    static func metrics(_ cg: CGImage) throws -> PhotoMetrics {
        let n = 96, count = 96 * 96
        var bytes = [UInt8](repeating: 0, count: count * 4)
        let ok = bytes.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: color, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { throw PhotoEngineError.render }
        var histogram = [Int](repeating: 0, count: 256), luma = [Double](), sat = 0.0, nr = 0.0, ng = 0.0, neutral = 0, black = 0, white = 0
        luma.reserveCapacity(count)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let r = Double(bytes[i]) / 255, g = Double(bytes[i+1]) / 255, b = Double(bytes[i+2]) / 255
            let y = 0.2126*r + 0.7152*g + 0.0722*b
            let hi = max(r, max(g,b)), lo = min(r, min(g,b)), c = hi-lo
            histogram[min(255, max(0, Int(y*255)))] += 1
            luma.append(y); sat += c
            if hi < 0.018 { black += 1 }; if lo > 0.982 { white += 1 }
            if y > 0.22 && y < 0.82 && c < 0.13 {
                nr += r-b; ng += g-(r+b)/2; neutral += 1
            }
        }
        func percentile(_ q: Double) -> Double {
            var sum = 0
            for (i,v) in histogram.enumerated() { sum += v; if sum >= Int(Double(count)*q) { return Double(i)/255 } }
            return 1
        }
        var edge = 0.0
        for y in 1..<n { for x in 1..<n {
            let i = y*n+x
            edge += abs(luma[i]-luma[i-1]) + abs(luma[i]-luma[i-n])
        }}
        let d = Double(count), k = Double(max(1, neutral))
        return PhotoMetrics(median: percentile(0.5), low: percentile(0.1), high: percentile(0.95), clippedDark: Double(black)/d, clippedLight: Double(white)/d, saturation: sat/d, neutralRedBlue: nr/k, neutralGreen: ng/k, neutralCoverage: Double(neutral)/d, detail: edge/d)
    }

    static func inspect(_ image: CIImage) throws -> PhotoMetrics { try metrics(cgImage(resize(image, limit: 640))) }

    static func propose(_ m: PhotoMetrics, night: Bool, portrait: Bool, sunset: Bool) -> PhotoSettings {
        var s = PhotoSettings()
        let target = night ? 0.32 : 0.46
        if m.median < target - 0.055 {
            s.exposure = clamp(log2(target / max(0.045,m.median)) * 0.46, 0, night ? 0.25 : 0.72)
            if m.high > 0.92 { s.exposure *= 0.42 }
        } else if m.median > 0.65 && m.high > 0.93 {
            s.exposure = clamp(log2(0.65/m.median)*0.48, -0.4, 0)
        }
        if m.low < 0.17 && !night { s.shadows = clamp((0.17-m.low)*1.6,0,0.24) }
        if m.high > 0.87 { s.highlights = -clamp((m.high-0.87)*2.5,0,0.28) }
        let range = m.high-m.low
        if range < 0.42 && range > 0.12 && m.clippedDark+m.clippedLight < 0.04 { s.contrast = 1 + clamp((0.42-range)*0.2,0,0.07) }
        if m.saturation > 0.36 { s.saturation = 0.96 }
        else if m.saturation > 0.055 && !portrait && !night { s.vibrance = clamp((0.22-m.saturation)*0.7,0,0.12) }
        // Gray-world correction is only a conservative heuristic; preserve intentional warm light.
        if m.neutralCoverage > 0.27 && !sunset && !night && !portrait {
            s.warmth = abs(m.neutralRedBlue) > 0.025 ? clamp(m.neutralRedBlue * 1.1,-0.08,0.08) : 0
            s.tint = abs(m.neutralGreen) > 0.025 ? clamp(-m.neutralGreen * 0.7,-0.06,0.06) : 0
        }
        return s
    }

    static func apply(_ source: CIImage, settings s: PhotoSettings, faces: [FaceAdjustment] = [], strength: Double = 1) -> CIImage {
        let s = s.scaled(strength), bounds = source.extent
        var out = source
        if s.exposure != 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey:s.exposure]) }
        if s.contrast != 1 || s.saturation != 1 {
            out = out.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey:s.contrast,kCIInputSaturationKey:s.saturation])
        }
        if s.shadows != 0 || s.highlights != 0 {
            out = out.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount":s.shadows,"inputHighlightAmount":1+s.highlights])
        }
        if s.warmth != 0 || s.tint != 0 {
            out = out.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral":CIVector(x:6500,y:0),"inputTargetNeutral":CIVector(x:6500+s.warmth*2000,y:s.tint*100)])
        }
        if s.vibrance != 0 { out = out.applyingFilter("CIVibrance", parameters: ["inputAmount":s.vibrance]) }
        if s.noise > 0 { out = out.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel":s.noise*0.075,"inputSharpness":0.12]) }
        if s.sharpness > 0 { out = out.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey:s.sharpness*0.65]) }
        let base = out
        for face in faces.prefix(5) where face.exposure > 0 && strength > 0 {
            let b = face.box
            let rx = max(1,b.width*bounds.width*0.75), ry = max(1,b.height*bounds.height*0.75)
            guard let gradient = CIFilter(name:"CIRadialGradient", parameters: ["inputCenter":CIVector(x:0,y:0),"inputRadius0":0.22,"inputRadius1":1.0,"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage else { continue }
            let mask = gradient.transformed(by:CGAffineTransform(a:rx,b:0,c:0,d:ry,tx:bounds.minX+b.midX*bounds.width,ty:bounds.minY+b.midY*bounds.height)).cropped(to:bounds)
            let lit = base.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:face.exposure*strength])
            out = lit.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:out,kCIInputMaskImageKey:mask])
        }
        return out.cropped(to:bounds)
    }

    static func acceptable(before a: PhotoMetrics, after b: PhotoMetrics, night: Bool) -> Bool {
        guard b.clippedLight <= a.clippedLight + 0.012, b.clippedDark <= a.clippedDark + 0.012,
              b.saturation <= a.saturation + 0.055, b.detail >= a.detail * 0.77 else { return false }
        let target = night ? 0.32 : 0.46
        if a.median < target-0.08 && b.median < a.median { return false }
        if a.median > target+0.15 && b.median > a.median { return false }
        if abs(a.median-target) > 0.10 && abs(b.median-target) > abs(a.median-target)+0.005 { return false }
        return true
    }

    static func analyze(_ data: Data) throws -> PhotoPlan {
        let source = resize(try image(data), limit: 720)
        let cg = try cgImage(source), before = try metrics(cg)
        let detect = VNDetectFaceRectanglesRequest(), classify = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([detect, classify])
        let labels = (classify.results ?? []).filter { $0.confidence > 0.16 }.prefix(8).map { $0.identifier.lowercased() }.joined(separator:" ")
        let night = labels.contains("night") || labels.contains("neon")
        let sunset = labels.contains("sunset") || labels.contains("sunrise") || labels.contains("dusk")
        let boxes = (detect.results ?? []).filter { $0.confidence >= 0.65 }.prefix(5).map { $0.boundingBox }
        let scene = night ? "Phố đêm" : sunset ? "Hoàng hôn" : !boxes.isEmpty ? "Chân dung" : "Ảnh tự nhiên"
        let proposed = propose(before, night:night || sunset, portrait:!boxes.isEmpty, sunset:sunset)
        var local: [FaceAdjustment] = []
        for box in boxes {
            let r = CGRect(x:box.minX*source.extent.width,y:box.minY*source.extent.height,width:box.width*source.extent.width,height:box.height*source.extent.height).intersection(source.extent).integral
            guard r.width > 5, r.height > 5, let m = try? inspect(source.cropped(to:r)) else { continue }
            let ev = clamp((0.42-m.median)*0.65-proposed.exposure*0.35,0,0.20)
            if ev > 0.025 { local.append(FaceAdjustment(box:box,exposure:ev)) }
        }
        for factor in [1.0, 0.65, 0.35] {
            let s = proposed.scaled(factor)
            let faces = local.map { FaceAdjustment(box:$0.box, exposure:$0.exposure*factor) }
            let after = try inspect(apply(source,settings:s,faces:faces))
            if acceptable(before:before,after:after,night:night || sunset) {
                var summary: [String] = []
                if abs(s.exposure)>0.02 { summary.append("Cân bằng phơi sáng") }
                if s.shadows>0.02 { summary.append("Nâng vùng tối") }
                if s.highlights < -0.02 { summary.append("Giảm vùng sáng gắt") }
                if abs(s.contrast-1)>0.01 { summary.append("Tối ưu tương phản") }
                if abs(s.warmth)>0.01 || abs(s.tint)>0.01 { summary.append("Cân bằng màu trung tính") }
                if s.vibrance>0.01 || s.saturation != 1 { summary.append("Điều chỉnh màu có giới hạn") }
                if !faces.isEmpty { summary.append("Nâng sáng cục bộ khuôn mặt") }
                return PhotoPlan(settings:s,faces:faces,scene:scene,before:before,after:after,summary:summary,accepted:true)
            }
        }
        return PhotoPlan(settings:PhotoSettings(),faces:[],scene:scene,before:before,after:before,summary:[],accepted:false)
    }

    static func processed(_ im:CIImage,settings:PhotoSettings,faces:[FaceAdjustment],strength:Double)throws->CIImage {
        let s=settings.scaled(strength)
        let removed=try NeuralRegionEngine.erase(im,spots:settings.removal)
        let healed=AdvancedPhotoEngine.healing(removed,points:settings.healing)
        var out=apply(healed,settings:settings,faces:faces,strength:strength)
        if s.portraitSoftness>0 {out=try AdvancedPhotoEngine.portrait(im,graded:out,amount:s.portraitSoftness)}
        if s.dehaze>0 { out=out.applyingFilter("CIColorControls",parameters:[kCIInputContrastKey:1+s.dehaze*0.16,kCIInputSaturationKey:1+s.dehaze*0.08]).applyingFilter("CIHighlightShadowAdjust",parameters:["inputHighlightAmount":1.0,"inputShadowAmount":-s.dehaze*0.08]) }
        out=try AdvancedPhotoEngine.selective(im,graded:out,subjectEV:s.subjectEV,blur:s.backgroundBlur,backgroundSat:s.backgroundSat)
        out=try NeuralRegionEngine.sky(removed,graded:out,ev:s.skyEV,sat:s.skySat)
        out=try NeuralRegionEngine.detail(removed,graded:out,eyes:s.eyeLight,lips:s.lipColor)
        return AdvancedPhotoEngine.compose(out.cropped(to:im.extent),angle:settings.straighten,ratio:settings.cropRatio)
    }

    static func preview(_ data: Data, settings: PhotoSettings, faces: [FaceAdjustment], strength: Double, limit: Int = 1600) throws -> UIImage {
        let im = resize(try image(data), limit:limit)
        return UIImage(cgImage:try cgImage(processed(im,settings:settings,faces:faces,strength:strength)))
    }

    static func export(_ data: Data, settings: PhotoSettings, faces: [FaceAdjustment], strength: Double, format: String, limit: Int, quality: Double, neural: Bool = false, neuralScale:Int = 4) throws -> URL {
        let im = resize(try image(data),limit:limit)
        let rendered = try cgImage(processed(im,settings:settings,faces:faces,strength:strength))
        let cg = neural ? try NeuralRestoration.upscale(rendered,scale:neuralScale) : rendered
        let type: UTType = format == "PNG" ? .png : format == "HEIC" ? .heic : .jpeg
        let ext = format == "PNG" ? "png" : format == "HEIC" ? "heic" : "jpg"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ViePN-"+UUID().uuidString).appendingPathExtension(ext)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL,type.identifier as CFString,1,nil) else { throw PhotoEngineError.write }
        let tags: [String:Any] = [kCGImagePropertyOrientation as String:1,kCGImageDestinationLossyCompressionQuality as String:clamp(quality,0.5,1)]
        CGImageDestinationAddImage(dest,cg,tags as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { try? FileManager.default.removeItem(at:url); throw PhotoEngineError.write }
        return url
    }
}
