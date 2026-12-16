import Foundation
import CoreImage
import UIKit
import Vision
import ImageIO
import UniformTypeIdentifiers

struct PhotoSettings: Equatable, Codable {
    var exposure = 0.0
    var midtone:Double?=nil
    var adaptiveTone:AdaptiveTone?=nil
    var premiumGrade:PremiumGrade?=nil
    var autoFinish:AutoFinish?=nil
    var naturalPortrait:Bool?=nil
    var portraitRegions:[PortraitRegion]?=nil
    var bodyShape:[BodyShapeAnchor]?=nil
    var glassSpots:[GlassSpot]?=nil
    var autoRegions:[AutoRegionEdit]?=nil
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
    var hsl:HSLAdjust?=nil
    var curve:ToneCurve?=nil
    /// Free crop, normalized (y up) to the rotated image; overrides `cropRatio`.
    var cropRect:CGRect?=nil

    func scaled(_ strength: Double) -> Self {
        let t = min(1, max(0, strength))
        var s = self
        s.exposure *= t; s.midtone=midtone.map{$0*t}; s.adaptiveTone=adaptiveTone.map{$0.scaled(t)}; s.premiumGrade=premiumGrade.map{$0.scaled(t)}; s.autoFinish=autoFinish.map{$0.scaled(t)}; s.portraitRegions=portraitRegions.map{$0.map{$0.scaled(t)}}; s.bodyShape=bodyShape.map{$0.map{$0.scaled(t)}}; s.autoRegions=autoRegions.map{$0.map{$0.scaled(t)}}; s.contrast = 1 + (contrast - 1) * t
        s.saturation = 1 + (saturation - 1) * t
        s.warmth *= t; s.tint *= t; s.shadows *= t; s.highlights *= t
        s.vibrance *= t; s.noise *= t; s.sharpness *= t
        s.subjectEV *= t; s.backgroundBlur *= t; s.backgroundSat = 1+(backgroundSat-1)*t; s.dehaze *= t; s.portraitSoftness *= t; s.skyEV *= t; s.skySat=1+(skySat-1)*t; s.eyeLight *= t; s.lipColor *= t
        s.hsl=hsl.map{$0.scaled(t)}; s.curve=curve.map{$0.scaled(t)}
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
    var pixelChange:Double=0
    var aestheticBefore:Double?=nil
    var aestheticAfter:Double?=nil
}

enum PhotoEngineError: LocalizedError {
    case invalid, tooLarge, render, write, noSubject, noHorizon, modelUnavailable, modelInput, modelTooLarge
    var errorDescription: String? {
        switch self {
        case .invalid: return "Không đọc được ảnh."
        case .tooLarge: return "Ảnh vượt giới hạn 70 megapixel."
        case .render: return "Không thể xử lý ảnh."
        case .write: return "Không thể xuất ảnh."
        case .noSubject: return "Không tìm thấy người hoặc chủ thể đủ rõ trong ảnh."
        case .noHorizon: return "Không tìm được đường chân trời đủ tin cậy."
        case .modelUnavailable: return "Tính năng AI này chưa sẵn sàng trên máy."
        case .modelInput: return "Tính năng AI không xử lý được ảnh này."
        case .modelTooLarge: return "Ảnh quá lớn so với bộ nhớ của máy. Hãy chọn kích thước nhỏ hơn."
        }
    }
}

enum IntelligentPhotoEngine {
    private static let context = CIContext(options: [.cacheIntermediates: false, .workingFormat: CIFormat.RGBAh])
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

    /// 16-bit sRGB bitmap; used for the long-lived preview base so later grading
    /// does not band on an 8-bit intermediate.
    static func cgImage16(_ im: CIImage) throws -> CGImage {
        guard let cg = context.createCGImage(im, from: im.extent.integral, format: .RGBA16, colorSpace: color) else { throw PhotoEngineError.render }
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
        var out = AdaptiveAutoEngine.tone(source,s.adaptiveTone)
        if s.exposure != 0 { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey:s.exposure]) }
        if let mid=s.midtone,mid != 0 {out=out.applyingFilter("CIGammaAdjust",parameters:["inputPower":exp(-mid)])}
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
        out = ColorTools.hsl(ColorTools.curve(out, s.curve), s.hsl)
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
        let local=AdaptiveAutoEngine.applyRegions(out,s.autoRegions ?? [])
        let finished=ProfessionalAutoFinish.apply(PremiumColorStudio.apply(local,s.premiumGrade),s.autoFinish)
        let retouched=PortraitGlassEngine.apply(finished,regions:s.portraitRegions ?? [],spots:[],strength:strength).cropped(to:bounds)
        // Guard only automatic portrait results; respect explicit manual noise
        // reduction, sharpening and targeted glare correction.
        let guarded:CIImage
        if s.naturalPortrait==true && s.noise==0 && s.sharpness==0 && strength>0 {
            guarded=NaturalDetailGuard.apply(original:source,graded:retouched,amount:0.82)
        }else{guarded=retouched}
        let protected = s.naturalPortrait == true ? PortraitExposureGuard.apply(source:source,edited:guarded) : guarded
        return PortraitGlassEngine.apply(protected,regions:[],spots:s.glassSpots ?? [],strength:strength).cropped(to:bounds)
    }

    static func acceptable(before a: PhotoMetrics, after b: PhotoMetrics, night: Bool) -> Bool {
        guard b.clippedLight <= a.clippedLight + 0.012, b.clippedDark <= a.clippedDark + 0.012,
              b.saturation <= a.saturation + 0.10, b.detail >= a.detail * 0.77 else { return false }
        let target = night ? 0.32 : (a.median>0.65 && a.low>0.43 ? 0.68:0.46)
        if a.median < target-0.08 && b.median < a.median { return false }
        if a.median > target+0.15 && b.median > a.median { return false }
        if abs(a.median-target) > 0.10 && abs(b.median-target) > abs(a.median-target)+0.005 { return false }
        return true
    }

    // Evaluate real rendered RGB, not the magnitude of slider values.
    static func sampleRGB(_ cg:CGImage)throws->[UInt8] {
        let n=64
        var bytes=[UInt8](repeating:0,count:n*n*4)
        let ok=bytes.withUnsafeMutableBytes{ p -> Bool in
            guard let c=CGContext(data:p.baseAddress,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:color,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.draw(cg,in:CGRect(x:0,y:0,width:n,height:n));return true
        }
        guard ok else{throw PhotoEngineError.render}
        return bytes
    }
    static func pixelDifference(_ a:CGImage,_ b:CGImage)throws->Double {
        let x=try sampleRGB(a),y=try sampleRGB(b)
        var sum=0.0
        for i in stride(from:0,to:x.count,by:4){for c in 0..<3{sum+=Double(abs(Int(x[i+c])-Int(y[i+c])))}}
        return sum/(Double(x.count/4)*3*255)
    }
    static func loss(_ m:PhotoMetrics,reference a:PhotoMetrics,night:Bool,portrait:Bool)->Double {
        let target=night ? 0.30:(a.median>0.65 && a.low>0.43 ? 0.68:0.46)
        let range=m.high-m.low, originalRange=a.high-a.low
        let targetRange=originalRange>0.10 ? min(0.66,max(originalRange+0.07,0.43)):originalRange
        let targetSat=a.saturation>0.055 ? min(0.30,a.saturation+(portrait || night ? 0.025:0.07)):a.saturation
        let tone=abs(m.median-target)*1.6
        let shadowLoss=night ? 0:max(0,min(0.16,a.low+0.055)-m.low)*0.75
        let highlightLoss=max(0,m.high-max(0.89,a.high))*0.65
        let rangeLoss=max(0,targetRange-range)*0.48
        let colorLoss=abs(m.saturation-targetSat)*0.40
        let clipping=max(0,m.clippedLight-a.clippedLight)*5+max(0,m.clippedDark-a.clippedDark)*5
        let detailLoss=max(0,a.detail-m.detail)*0.4
        return tone+rangeLoss+colorLoss+clipping+detailLoss+shadowLoss+highlightLoss
    }
    static func candidates(_ a:PhotoMetrics,night:Bool,portrait:Bool,sunset:Bool)->[PhotoSettings] {
        let target=night ? 0.30:0.46
        let gap=target-a.median
        let base=propose(a,night:night,portrait:portrait,sunset:sunset)
        var tone=PhotoSettings()
        // Gamma lifts midtones without requiring a contrast increase that cancels exposure.
        tone.midtone=clamp(gap*2.2,-0.55,0.82)
        tone.exposure=clamp(gap*0.85,-0.35,night ? 0.25:0.45)
        if a.high>0.91{tone.exposure*=0.35}
        if a.saturation>0.055 && a.saturation<0.32{tone.vibrance=portrait || night ? 0.11:0.23;tone.saturation=portrait ? 1.035:1.08}
        if a.saturation>0.42{tone.saturation=0.94}
        tone.sharpness=portrait ? 0:(a.detail>0.015 ? 0.15:0.03)
        if a.neutralCoverage>0.27 && !portrait && !night && !sunset {tone.warmth=base.warmth;tone.tint=base.tint}
        var clean=tone;clean.vibrance=0;clean.saturation=1;clean.sharpness=0;clean.warmth=0;clean.tint=0
        var gamma=clean;gamma.exposure=0
        var exposure=PhotoSettings();exposure.exposure=clamp(log2(target/max(0.035,a.median))*1.25,-1.1,night ? 0.65:1.65)
        if a.high>0.92{exposure.exposure*=0.5}
        var colorOnly=PhotoSettings()
        if a.saturation>0.055 && a.saturation<0.32{colorOnly.saturation=portrait ? 1.05:1.12;colorOnly.vibrance=portrait ? 0.12:0.25}
        else if a.saturation>0.42{colorOnly.saturation=0.92}
        colorOnly.sharpness=portrait ? 0:(a.detail>0.015 ? 0.15:0.04)
        if a.median>0.34 && a.median<0.60 && a.high-a.low<0.62 && a.high-a.low>0.13{colorOnly.contrast=1.09}
        var polished=tone
        if abs(gap)<0.13 && a.high-a.low<0.62 && a.high-a.low>0.13{polished.contrast=1.10}
        let adaptive=AdaptiveAutoEngine.profiles(a,night:night,portrait:portrait,sunset:sunset).map{p -> PhotoSettings in var s=PhotoSettings();s.adaptiveTone=p;s.sharpness=portrait ? 0:(a.detail>0.015 ? 0.12:0);return s}
        return adaptive+[polished,tone,clean,gamma,exposure,base,colorOnly].flatMap{ s in [1.0,0.72,0.42].map{s.scaled($0)}}
    }
    static func analyze(_ data: Data, preset:PremiumLook?=nil) throws -> PhotoPlan {
        let source=resize(try image(data),limit:640)
        let cg=try cgImage(source),before=try metrics(cg)
        let detect=VNDetectFaceRectanglesRequest(),classify=VNClassifyImageRequest()
        let handler=VNImageRequestHandler(cgImage:cg,options:[:])
        try? handler.perform([detect,classify])
        let labels=(classify.results ?? []).filter{$0.confidence>0.25}.prefix(5).map{$0.identifier.lowercased()}.joined(separator:" ")
        let night=labels.contains("night") || labels.contains("neon")
        let sunset=labels.contains("sunset") || labels.contains("sunrise") || labels.contains("dusk")
        let boxes=(detect.results ?? []).filter{$0.confidence>=0.65}.prefix(5).map{$0.boundingBox}
        let scene=night ? "Phố đêm":sunset ? "Hoàng hôn":!boxes.isEmpty ? "Chân dung":"Ảnh tự nhiên"
        let darkScene=night || sunset,portrait = !boxes.isEmpty
        let baseline=loss(before,reference:before,night:darkScene,portrait:portrait)
        var best:PhotoPlan?,bestScore=0.0
        for candidate in candidates(before,night:darkScene,portrait:portrait,sunset:sunset) {
            var s=candidate
            if portrait {s=s.scaled(0.45);s.naturalPortrait=true;s.noise=0;s.sharpness=0}
            try autoreleasepool {
                let global=apply(source,settings:s)
                var faces:[FaceAdjustment]=[]
                for box in boxes {
                    let r=CGRect(x:box.minX*source.extent.width,y:box.minY*source.extent.height,width:box.width*source.extent.width,height:box.height*source.extent.height).intersection(source.extent).integral
                    guard r.width>5,r.height>5,let m=try? inspect(global.cropped(to:r)) else{continue}
                    let ev=clamp((0.43-m.median)*0.65,0,0.12)
                    if ev>0.04{faces.append(FaceAdjustment(box:box,exposure:ev))}
                }
                let out=try cgImage(apply(source,settings:s,faces:faces)),after=try metrics(out)
                guard acceptable(before:before,after:after,night:darkScene) else{return}
                let delta=try pixelDifference(cg,out)
                guard delta>=0.009 else{return}
                let improvement=baseline-loss(after,reference:before,night:darkScene,portrait:portrait)
                // Prefer meaningful objective improvement; don't force aggressive changes on already balanced photos.
                guard improvement>0.003 else{return}
                let score=improvement+min(0.05,delta)*0.12
                guard score>bestScore else{return}
                var summary:[String]=[]
                if s.adaptiveTone != nil {summary.append("Cân bằng sáng tối")}
                if abs(s.exposure)>0.02{summary.append("Phơi sáng")}
                if abs(s.midtone ?? 0)>0.02{summary.append("Nâng tông trung")}
                if s.shadows>0.02{summary.append("Nâng vùng tối")}
                if s.highlights < -0.02{summary.append("Giảm vùng sáng gắt")}
                if abs(s.contrast-1)>0.01{summary.append("Tương phản")}
                if abs(s.warmth)>0.01 || abs(s.tint)>0.01{summary.append("Cân bằng màu")}
                if s.vibrance>0.01 || s.saturation != 1{summary.append("Màu sắc")}
                if s.sharpness>0.03{summary.append("Chi tiết")}
                if !faces.isEmpty{summary.append("Ánh sáng khuôn mặt")}
                best=PhotoPlan(settings:s,faces:faces,scene:scene,before:before,after:after,summary:summary,accepted:true,pixelChange:delta)
                bestScore=score
            }
        }
        // Refine only the winning global recipe using actual segmented regions. Keep the
        // same masks for preview and full-resolution export, avoiding inconsistent segmentation.
        var neutral=PhotoSettings();neutral.naturalPortrait=portrait
        let global=best ?? PhotoPlan(settings:neutral,faces:[],scene:scene,before:before,after:before,summary:[],accepted:false)
        let graded=apply(source,settings:global.settings,faces:global.faces)
        let edits=AdaptiveAutoEngine.regions(source,graded:graded,night:darkScene,sunset:sunset)
        if !edits.isEmpty {
            var s=global.settings;s.autoRegions=edits
            let out=try cgImage(apply(source,settings:s,faces:global.faces)),after=try metrics(out)
            let delta=try pixelDifference(cg,out)
            let regionalDelta=try pixelDifference(cgImage(graded),out)
            if acceptable(before:before,after:after,night:darkScene),delta>=0.009,regionalDelta>=0.004,
               loss(after,reference:before,night:darkScene,portrait:portrait)<=loss(global.after,reference:before,night:darkScene,portrait:portrait)+0.012 {
                let summary=global.summary+edits.map{$0.kind == .sky ? "Tối ưu riêng bầu trời":"Cân sáng riêng chủ thể"}
                let refined=PhotoPlan(settings:s,faces:global.faces,scene:scene,before:before,after:after,summary:summary,accepted:true,pixelChange:delta)
                return PortraitGlassEngine.refine(source,plan:ProfessionalAutoFinish.finish(source,plan:refined,requested:preset),boxes:boxes)
            }
        }
        return PortraitGlassEngine.refine(source,plan:ProfessionalAutoFinish.finish(source,plan:global,requested:preset),boxes:boxes)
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
        out=try BodyReshapeEngine.apply(out,anchors:s.bodyShape ?? [])
        return AdvancedPhotoEngine.compose(out.cropped(to:im.extent),angle:settings.straighten,ratio:settings.cropRatio,rect:settings.cropRect)
    }

    static func preview(_ data: Data, settings: PhotoSettings, faces: [FaceAdjustment], strength: Double, limit: Int = 1600) throws -> UIImage {
        let im = resize(try image(data), limit:limit)
        return UIImage(cgImage:try cgImage(processed(im,settings:settings,faces:faces,strength:strength)))
    }

    static func export(_ data: Data, settings: PhotoSettings, faces: [FaceAdjustment], strength: Double, format: String, limit: Int, quality: Double, neural: Bool = false, neuralScale:Int = 4) throws -> URL {
        let original=try image(data)
        let target8K=neural && neuralScale==8
        var im=resize(original,limit:limit)
        if neural {
            // JPEG artifact removal precedes color/portrait edits; don't amplify
            // compression blocks by enhancing the already heavily graded image.
            let restored=try Neural8KEngine.deJPEG(cgImage(im))
            im=CIImage(cgImage:restored)
        }
        let final=try processed(im,settings:settings,faces:faces,strength:strength)
        let highPrecision=format=="PNG16" && !neural
        let cg:CGImage
        if highPrecision {
            guard let image=context.createCGImage(final,from:final.extent.integral,format:.RGBA16,colorSpace:color) else{throw PhotoEngineError.render}
            cg=image
        }else{
            let rendered=try cgImage(final)
            cg=neural ? try NeuralRestoration.upscale(rendered,scale:neuralScale) : rendered
        }
        let png=format=="PNG" || format=="PNG16"
        // A neural reconstruction is 8-bit; do not claim it is a 16-bit original.
        guard !(format=="PNG16" && neural) else{throw PhotoEngineError.modelInput}
        let type:UTType=png ? .png:format=="HEIC" ? .heic:.jpeg
        let ext=png ? "png":format=="HEIC" ? "heic":"jpg"
        let url=FileManager.default.temporaryDirectory.appendingPathComponent("ViePN-"+UUID().uuidString).appendingPathExtension(ext)
        guard let dest=CGImageDestinationCreateWithURL(url as CFURL,type.identifier as CFString,1,nil) else{throw PhotoEngineError.write}
        var tags:[String:Any]=[kCGImagePropertyOrientation as String:1]
        if !png{tags[kCGImageDestinationLossyCompressionQuality as String]=clamp(quality,0.5,1)}
        CGImageDestinationAddImage(dest,cg,tags as CFDictionary)
        guard CGImageDestinationFinalize(dest) else{try? FileManager.default.removeItem(at:url);throw PhotoEngineError.write}
        // Verify the actual encoded file, not a preview or an intermediate bitmap.
        guard let encoded=CGImageSourceCreateWithURL(url as CFURL,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(encoded,0,nil) as? [String:Any],
              (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue==cg.width,
              (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue==cg.height,
              !highPrecision || (props[kCGImagePropertyDepth as String] as? NSNumber)?.intValue==16
        else{try? FileManager.default.removeItem(at:url);throw PhotoEngineError.write}
        return url
    }
}
