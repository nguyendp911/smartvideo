import Foundation
import CoreImage
import UIKit
import Vision

struct HealingPoint: Codable, Equatable {
    var sx: Double; var sy: Double; var tx: Double; var ty: Double; var radius: Double
}

enum AdvancedPhotoEngine {
    static func subjectMask(_ source: CIImage) throws -> CIImage {
        try RenderCache.shared.value(source, "subject") { try computeSubjectMask(source) }
    }
    private static func computeSubjectMask(_ source: CIImage) throws -> CIImage {
        let sample = IntelligentPhotoEngine.resize(source, limit: 720)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: try IntelligentPhotoEngine.cgImage(sample), options: [:])
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw PhotoEngineError.noSubject }
        let buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
        let mask = CIImage(cvPixelBuffer: buffer)
        let r = source.extent
        return mask.transformed(by: CGAffineTransform(scaleX:r.width/mask.extent.width,y:r.height/mask.extent.height)).cropped(to:r)
    }

    static func selective(_ source:CIImage, graded:CIImage, subjectEV:Double, blur:Double, backgroundSat:Double) throws -> CIImage {
        guard subjectEV != 0 || blur > 0 || backgroundSat != 1 else { return graded }
        let mask = try subjectMask(source)
        let r = source.extent
        let feather = max(0.7, max(r.width,r.height)*0.001)
        let smooth = mask.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:feather]).cropped(to:r)
        var bg = graded.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:backgroundSat])
        if blur > 0 {
            bg = bg.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:Double(max(r.width,r.height))*0.018*blur]).cropped(to:r)
        }
        let fg = graded.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:subjectEV])
        return fg.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:bg,kCIInputMaskImageKey:smooth]).cropped(to:r)
    }

    static func portrait(_ source:CIImage,graded:CIImage,amount:Double)throws->CIImage {
        let faces:[CGRect]=try RenderCache.shared.value(source,"faces>0.6"){
            let req=VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cgImage:try IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.resize(source,limit:640)),options:[:]).perform([req])
            return (req.results ?? []).filter{$0.confidence>0.6}.prefix(5).map{$0.boundingBox}
        }
        guard !faces.isEmpty else{throw PhotoEngineError.noSubject}
        let r=source.extent
        let smooth=TexturePreserveEngine.retouch(graded,amount:amount,scale:min(r.width,r.height)*0.4)
        var out=graded
        for b in faces {
            guard let gradient=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:0,y:0),"inputRadius0":0.18,"inputRadius1":1.0,"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage else{continue}
            let mask=gradient.transformed(by:CGAffineTransform(a:b.width*r.width*0.50,b:0,c:0,d:b.height*r.height*0.52,tx:b.midX*r.width,ty:b.midY*r.height)).cropped(to:r)
            out=smooth.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:out,kCIInputMaskImageKey:mask]).cropped(to:r)
        }
        return out
    }

    static func healing(_ source:CIImage, points:[HealingPoint]) -> CIImage {
        let r=source.extent
        var result=source
        for p in points.prefix(40) {
            let dx=(p.tx-p.sx)*r.width,dy=(p.ty-p.sy)*r.height
            let radius=max(2,min(r.width,r.height)*p.radius)
            guard p.sx*r.width>=radius,(1-p.sx)*r.width>=radius,p.sy*r.height>=radius,(1-p.sy)*r.height>=radius,
                  let mask=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:p.tx*r.width,y:p.ty*r.height),"inputRadius0":radius*0.55,"inputRadius1":radius,"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to:r) else { continue }
            let patch=result.transformed(by:CGAffineTransform(translationX:dx,y:dy))
            result=patch.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:result,kCIInputMaskImageKey:mask]).cropped(to:r)
        }
        return result
    }

    static func horizon(_ data:Data) throws -> Double {
        let im=IntelligentPhotoEngine.resize(try IntelligentPhotoEngine.image(data),limit:640)
        let request=VNDetectHorizonRequest()
        try VNImageRequestHandler(cgImage:try IntelligentPhotoEngine.cgImage(im),options:[:]).perform([request])
        guard let obs=request.results?.first,obs.confidence>0.5 else { throw PhotoEngineError.noHorizon }
        return IntelligentPhotoEngine.clamp(Double(obs.angle)*180/Double.pi,-15,15)
    }

    static func compose(_ source:CIImage, angle:Double, ratio:Double, rect:CGRect?=nil) -> CIImage {
        let r=source.extent
        let a=CGFloat(angle*Double.pi/180)
        var out=source
        if abs(a)>0.0001 {
            let c=abs(cos(a)),s=abs(sin(a))
            // A centered crop of the original aspect with all four corners inside the rotated source.
            let scale=min(r.width/(c*r.width+s*r.height),r.height/(s*r.width+c*r.height))
            let transform=CGAffineTransform(translationX:-r.midX,y:-r.midY).concatenating(CGAffineTransform(rotationAngle:a)).concatenating(CGAffineTransform(translationX:r.midX,y:r.midY))
            let w=floor(r.width*scale),h=floor(r.height*scale)
            out=source.transformed(by:transform).cropped(to:CGRect(x:r.midX-w/2,y:r.midY-h/2,width:w,height:h))
        }
        let b=out.extent
        let unit=CGRect(x:0,y:0,width:1,height:1)
        if let rect,case let n=rect.intersection(unit),!n.isNull,n.width>0.001,n.height>0.001 {
            let c=CGRect(x:b.minX+n.minX*b.width,y:b.minY+n.minY*b.height,width:n.width*b.width,height:n.height*b.height)
            out=out.cropped(to:CGRect(x:c.minX.rounded(),y:c.minY.rounded(),width:max(1,floor(c.width)),height:max(1,floor(c.height))))
        } else if ratio>0 {
            let w=min(b.width,b.height*ratio),h=min(b.height,b.width/ratio)
            out=out.cropped(to:CGRect(x:b.midX-floor(w)/2,y:b.midY-floor(h)/2,width:max(1,floor(w)),height:max(1,floor(h))))
        }
        let e=out.extent
        return out.transformed(by:CGAffineTransform(translationX:-e.minX,y:-e.minY))
    }

    static func reference(_ source:Data, target:Data, existing:PhotoSettings) throws -> PhotoSettings {
        let a=try IntelligentPhotoEngine.inspect(IntelligentPhotoEngine.image(source))
        let b=try IntelligentPhotoEngine.inspect(IntelligentPhotoEngine.image(target))
        var s=existing
        s.exposure=IntelligentPhotoEngine.clamp(log2(max(0.08,b.median)/max(0.08,a.median))*0.55,-0.65,0.65)
        s.contrast=IntelligentPhotoEngine.clamp(1+(b.high-b.low-a.high+a.low)*0.35,0.85,1.16)
        s.saturation=IntelligentPhotoEngine.clamp(b.saturation/max(0.08,a.saturation),0.75,1.25)
        if min(a.neutralCoverage,b.neutralCoverage)>0.2 {
            s.warmth=IntelligentPhotoEngine.clamp((a.neutralRedBlue-b.neutralRedBlue)*1.2,-0.12,0.12)
            s.tint=IntelligentPhotoEngine.clamp((b.neutralGreen-a.neutralGreen)*0.8,-0.08,0.08)
        }
        return s
    }
}

struct StyleExample: Codable {
    let scene:String
    let brightness:Double
    let settings:PhotoSettings
}
enum PersonalStyle {
    private static let key="ViePNPhoto.StyleExamples.v2"
    static func load() -> [StyleExample] {
        guard let d=UserDefaults.standard.data(forKey:key) else { return [] }
        return (try? JSONDecoder().decode([StyleExample].self,from:d)) ?? []
    }
    static func save(_ example:StyleExample) {
        var all=load(); var s=example.settings; s.healing=[]; s.autoRegions=nil; s.adaptiveTone=nil; s.premiumGrade=nil; s.autoFinish=nil; s.portraitRegions=nil; s.bodyShape=nil; s.glassSpots=nil; s.removal=[]; s.skyEV=0; s.skySat=1; s.eyeLight=0; s.lipColor=0; s.cropRatio=0; s.cropRect=nil; s.straighten=0; s.subjectEV=0; s.backgroundBlur=0; s.backgroundSat=1; s.portraitSoftness=0; all.append(StyleExample(scene:example.scene,brightness:example.brightness,settings:s))
        if let d=try? JSONEncoder().encode(Array(all.suffix(100))) { UserDefaults.standard.set(d,forKey:key) }
    }
    static func clear() { UserDefaults.standard.removeObject(forKey:key) }
    static func suggest(plan:PhotoPlan,examples:[StyleExample]) -> PhotoSettings? {
        let near=examples.filter{$0.scene==plan.scene && abs($0.brightness-plan.before.median)<0.22}.sorted{abs($0.brightness-plan.before.median)<abs($1.brightness-plan.before.median)}.prefix(8)
        guard near.count>=3 else{return nil}
        let count=Double(near.count)
        func avg(_ kp:KeyPath<PhotoSettings,Double>)->Double{near.reduce(0){$0+$1.settings[keyPath:kp]}/count}
        var s=plan.settings
        s.exposure=0.6*s.exposure+0.4*avg(\.exposure)
        s.midtone=0.6*(s.midtone ?? 0)+0.4*near.reduce(0.0){$0+($1.settings.midtone ?? 0)}/count
        s.contrast=0.6*s.contrast+0.4*avg(\.contrast)
        s.saturation=0.6*s.saturation+0.4*avg(\.saturation)
        s.warmth=0.6*s.warmth+0.4*avg(\.warmth)
        s.tint=0.6*s.tint+0.4*avg(\.tint)
        s.vibrance=0.6*s.vibrance+0.4*avg(\.vibrance)
        s.shadows=0.6*s.shadows+0.4*avg(\.shadows)
        s.highlights=0.6*s.highlights+0.4*avg(\.highlights)
        return s
    }
}
