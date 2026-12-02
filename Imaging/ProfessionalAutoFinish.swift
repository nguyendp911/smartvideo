import Foundation
import UIKit
import CoreImage
import Vision

struct AutoFinish:Codable,Equatable {
    let localContrast:Double
    let detail:Double
    let denoise:Double
    let castR:Double
    let castB:Double
    func scaled(_ t:Double)->Self {Self(localContrast:localContrast*t,detail:detail*t,denoise:denoise*t,castR:castR*t,castB:castB*t)}
}
enum ProfessionalAutoFinish {
    private static let kernel=CIColorKernel(source:"""
        kernel vec4 localFinish(__sample input, __sample base, float amount) {
            float a=input.a;
            vec3 rgb=input.rgb/max(a,0.00001);
            vec3 smoothRGB=base.rgb/max(base.a,0.00001);
            vec3 w=vec3(0.2126,0.7152,0.0722);
            float y=max(0.0001,dot(rgb,w));
            float s=max(0.0001,dot(smoothRGB,w));
            float v=pow(clamp(y,0.0,1.0),0.45454545);
            float b=pow(clamp(s,0.0,1.0),0.45454545);
            float difference=v-b;
            float guardEdge=1.0-smoothstep(0.12,0.28,abs(difference));
            float mid=smoothstep(0.07,0.24,v)*(1.0-smoothstep(0.77,0.98,v));
            float target=pow(clamp(v+amount*difference*guardEdge*mid,0.0,1.0),2.2);
            vec3 chroma=(rgb-vec3(y))*min(1.8,target/y);
            float hi=max(chroma.r,max(chroma.g,chroma.b));
            float lo=min(chroma.r,min(chroma.g,chroma.b));
            float room=min(1.0,min((1.0-target)/max(hi,0.00001),target/max(-lo,0.00001)));
            return vec4(clamp(vec3(target)+chroma*max(0.0,room),0.0,1.0)*a,a);
        }
        """)
    static func apply(_ image:CIImage,_ f:AutoFinish?)->CIImage {
        guard let f else{return image}
        let r=image.extent
        var out=image
        if abs(f.castR)+abs(f.castB)>0.001 {
            out=out.applyingFilter("CIColorMatrix",parameters:[
                "inputRVector":CIVector(x:1+f.castR,y:0,z:0,w:0),
                "inputGVector":CIVector(x:0,y:1,z:0,w:0),
                "inputBVector":CIVector(x:0,y:0,z:1+f.castB,w:0)])
        }
        if f.denoise>0.001 {
            out=out.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":f.denoise*0.035,"inputSharpness":0.35])
        }
        if f.localContrast>0.001 {
            let radius=max(1,min(r.width,r.height)*0.025)
            let blurred=out.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius]).cropped(to:r)
            if let kernel,let result=kernel.apply(extent:r,arguments:[out,blurred,Float(f.localContrast)]){out=result}
            else {out=out.clampedToExtent().applyingFilter("CIUnsharpMask",parameters:[kCIInputRadiusKey:radius,kCIInputIntensityKey:f.localContrast*0.35]).cropped(to:r)}
        }
        if f.detail>0.001 {
            out=out.applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:f.detail*0.55])
        }
        return out.cropped(to:r)
    }
    // Estimate high-frequency noise on relatively flat 3x3 neighborhoods of the original,
    // not the 64-pixel thumbnail used for brightness metrics.
    static func noiseEstimate(_ image:CIImage)->Double {
        guard let cg=try? IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.resize(image,limit:512)) else{return 0}
        let w=cg.width,h=cg.height
        guard w>8,h>8 else{return 0}
        var bytes=[UInt8](repeating:0,count:w*h*4)
        let valid=bytes.withUnsafeMutableBytes{p -> Bool in
            guard let c=CGContext(data:p.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.draw(cg,in:CGRect(x:0,y:0,width:w,height:h));return true
        }
        guard valid else{return 0}
        func y(_ p:Int)->Double{let i=p*4;return (0.2126*Double(bytes[i])+0.7152*Double(bytes[i+1])+0.0722*Double(bytes[i+2]))/255}
        var residuals:[Double]=[]
        for j in stride(from:2,to:h-2,by:3){for i in stride(from:2,to:w-2,by:3){
            let p=j*w+i,center=y(p),left=y(p-1),right=y(p+1),up=y(p-w),down=y(p+w)
            guard center>0.06,center<0.65,abs(left-right)+abs(up-down)<0.045 else{continue}
            residuals.append(abs(center-(left+right+up+down)*0.25))
        }}
        guard residuals.count>80 else{return 0}
        residuals.sort()
        return residuals[residuals.count/2]
    }
    static func aesthetics(_ cg:CGImage)->Double? {
        if #available(iOS 18.0,*) {
            let request=VNCalculateImageAestheticsScoresRequest()
            let handler=VNImageRequestHandler(cgImage:cg,options:[:])
            guard (try? handler.perform([request])) != nil,let score=request.results?.first?.overallScore,score.isFinite else{return nil}
            return Double(score)
        }
        return nil
    }
    static func finish(_ source:CIImage,plan:PhotoPlan,requested:PremiumLook?)->PhotoPlan {
        let original=plan.before
        let portrait=plan.settings.naturalPortrait==true || plan.scene=="Chân dung",night=plan.scene=="Phố đêm",sunset=plan.scene=="Hoàng hôn"
        let lowLight=night || sunset
        let noise=noiseEstimate(source)
        let flat=original.high-original.low<0.57
        let local=portrait ? 0.01:(flat ? 0.35:0.24)
        let denoise=portrait ? 0:IntelligentPhotoEngine.clamp((noise-0.010)*18,0,0.30)
        let detail=denoise>0.20 ? 0.10:(portrait ? 0:0.20)
        // Correct only confidently near-neutral scenes, never intentional sunset/night hues.
        let neutral=original.neutralCoverage>0.34 && !lowLight && !portrait
        let r=neutral ? IntelligentPhotoEngine.clamp(-original.neutralRedBlue*0.75,-0.07,0.07):0
        let b=neutral ? -r:0
        let profile=AutoFinish(localContrast:local,detail:detail,denoise:denoise,castR:r,castB:b)
        guard let originalCG=try? IntelligentPhotoEngine.cgImage(source) else{return plan}
        let baseline=portrait ? plan:PremiumColorStudio.choose(source,plan:plan,requested:requested)
        let initialLook=baseline.settings.premiumGrade?.look ?? PremiumColorStudio.recommended(scene:plan.scene,metrics:original)
        let looks:[PremiumLook]=requested.map{[$0]} ?? (portrait ? [.editorial,.natural] : night ? [.nocturne,.natural] : sunset ? [.golden,.natural] : [.natural,.cinematic,.editorial])
        var shortlist:[(PhotoPlan,CGImage,Double)]=[]
        func consider(_ settings:PhotoSettings,_ summary:[String]) {
            autoreleasepool {
                let result=IntelligentPhotoEngine.apply(source,settings:settings,faces:plan.faces)
                guard let cg=try? IntelligentPhotoEngine.cgImage(result),
                      let m=try? IntelligentPhotoEngine.metrics(cg),
                      let delta=try? IntelligentPhotoEngine.pixelDifference(originalCG,cg),
                      delta>=0.009 else{return}
                // Relative to the already-corrected baseline. Artistic choices may alter color,
                // but must not introduce substantial new clipping or flatten the image.
                let before=baseline.after
                guard m.clippedLight<=before.clippedLight+0.012,m.clippedDark<=before.clippedDark+0.012,
                      m.detail>=before.detail*(portrait ? 0.91:0.75),abs(m.median-before.median)<(portrait && requested==nil ? 0.055:0.10),
                      (requested != nil || m.saturation<=before.saturation+0.08) else{return}
                let cost=IntelligentPhotoEngine.loss(m,reference:original,night:lowLight,portrait:portrait)
                let score = -cost + min(0.045,max(0,m.detail-before.detail))*0.75
                let candidate=PhotoPlan(settings:settings,faces:plan.faces,scene:plan.scene,before:original,after:m,summary:summary,accepted:true,pixelChange:delta)
                shortlist.append((candidate,cg,score))
                shortlist.sort{$0.2>$1.2}
                if shortlist.count>4{shortlist.removeLast()}
            }
        }
        // Keep the current safe result in the shortlist as an explicit comparison.
        if baseline.accepted {consider(baseline.settings,baseline.summary)}
        for look in looks {
            for amount in (requested != nil ? (portrait ? [0.55,0.35]:[1.0,0.72]):portrait ? [0.12,0.06]:[0.82,0.55]) {
                var s=plan.settings;s.premiumGrade=PremiumGrade(look:look,amount:amount);s.autoFinish=profile
                consider(s,plan.summary+["Hoàn thiện tương phản cục bộ","Premium · "+look.title])
            }
        }
        var safe=baseline.settings;safe.autoFinish=profile.scaled(0.65)
        if safe.premiumGrade==nil && requested != nil {safe.premiumGrade=PremiumGrade(look:initialLook,amount:0.45)}
        consider(safe,baseline.summary+["Hoàn thiện chi tiết"])
        guard !shortlist.isEmpty else{return baseline}
        // iOS 18's on-device learned aesthetics score breaks ties among technically safe
        // candidates. If unavailable (including some simulators), use technical ranking.
        guard let originalAesthetic=aesthetics(originalCG) else{return shortlist[0].0}
        var best=shortlist[0].0,bestScore = -Double.infinity
        for (var candidate,cg,technical) in shortlist {
            guard let aesthetic=aesthetics(cg) else{continue}
            let score=technical+0.40*(aesthetic-originalAesthetic)
            if score>bestScore{
                candidate.aestheticBefore=originalAesthetic;candidate.aestheticAfter=aesthetic
                best=candidate;bestScore=score
            }
        }
        return best
    }
}
