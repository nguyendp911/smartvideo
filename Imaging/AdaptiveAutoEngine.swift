import Foundation
import CoreImage
import UIKit

/// Scene-dependent luminance mapping in the Core Image linear working space.
struct AdaptiveTone: Codable, Equatable {
    var lift:Double
    var shoulder:Double
    var contrast:Double
    var color:Double
    func scaled(_ t:Double)->Self {Self(lift:lift*t,shoulder:shoulder*t,contrast:contrast*t,color:color*t)}
}
struct AutoRegionEdit: Codable, Equatable {
    enum Kind:String,Codable {case subject,sky}
    let kind:Kind
    // A small, source-specific grayscale mask. Never persist in the personal style profile.
    let mask:Data
    let lift:Double
    let shoulder:Double
    let color:Double
    func scaled(_ t:Double)->Self {Self(kind:kind,mask:mask,lift:lift*t,shoulder:shoulder*t,color:color*t)}
}

enum AdaptiveAutoEngine {
    private static let kernel=CIColorKernel(source:"""
        kernel vec4 adaptiveTone(__sample input, float lift, float shoulder, float contrast, float boost) {
            float alpha = input.a;
            vec3 rgb = input.rgb / max(alpha, 0.00001);
            vec3 weights = vec3(0.2126,0.7152,0.0722);
            float l = max(0.0,dot(rgb,weights));
            float x = pow(clamp(l,0.0,1.0),0.45454545);
            float dark = 4.0*x*(1.0-x)*(1.0-x)*(1.0-smoothstep(0.70,0.93,x));
            float bright = 4.0*x*x*(1.0-x);
            float curve = (x-0.5)*4.0*x*(1.0-x);
            float y = clamp(x+lift*dark-shoulder*bright+contrast*curve,0.0,1.0);
            float target = pow(y,2.2);
            vec3 chroma = rgb-vec3(l);
            float hueWarm = smoothstep(0.015,0.12,rgb.r-rgb.b) * smoothstep(-0.015,0.07,rgb.g-rgb.b) * (1.0-smoothstep(0.02,0.18,rgb.g-rgb.r));
            float chromaSize = max(rgb.r,max(rgb.g,rgb.b))-min(rgb.r,min(rgb.g,rgb.b));
            float selective = (1.0-smoothstep(0.15,0.65,chromaSize))*(1.0-0.75*hueWarm);
            float ratio = min(2.5,target/max(l,0.0001))*(1.0+boost*selective);
            vec3 d = chroma*ratio;
            float hi=max(d.r,max(d.g,d.b));
            float lo=min(d.r,min(d.g,d.b));
            float room=min(1.0,min((1.0-target)/max(hi,0.00001),target/max(-lo,0.00001)));
            vec3 out=vec3(target)+d*max(0.0,room);
            return vec4(clamp(out,0.0,1.0)*alpha,alpha);
        }
        """)
    static func tone(_ im:CIImage,_ profile:AdaptiveTone?)->CIImage {
        guard let p=profile,abs(p.lift)+abs(p.shoulder)+abs(p.contrast)+abs(p.color)>0.0001 else{return im}
        if let kernel,let result=kernel.apply(extent:im.extent,arguments:[im,Float(p.lift),Float(p.shoulder),Float(p.contrast),Float(p.color)]) {return result}
        // A functioning Core Image fallback if runtime kernel compilation is unavailable.
        let gamma=exp(-p.lift*2)
        let lift=im.applyingFilter("CIGammaAdjust",parameters:["inputPower":gamma])
        let mask=im.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:0]).applyingFilter("CIColorInvert")
        return lift.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:im,kCIInputMaskImageKey:mask])
            .applyingFilter("CIHighlightShadowAdjust",parameters:["inputHighlightAmount":1-p.shoulder,"inputShadowAmount":0])
            .applyingFilter("CIColorControls",parameters:[kCIInputContrastKey:1+p.contrast*0.4,kCIInputSaturationKey:1+p.color*0.35]).cropped(to:im.extent)
    }
    static func profiles(_ m:PhotoMetrics,night:Bool,portrait:Bool,sunset:Bool)->[AdaptiveTone] {
        let highKey=m.median>0.65 && m.low>0.43
        let target=night ? 0.32:highKey ? 0.68:0.49
        let gap=target-m.median
        let lift=IntelligentPhotoEngine.clamp(gap*1.12+(m.low<0.12 && gap>0 ? 0.055:0),-0.25,night ? 0.27:0.47)
        let shoulder=m.high>0.85 ? IntelligentPhotoEngine.clamp((m.high-0.85)*0.95+max(0,lift)*0.24,0,0.16):0
        let range=m.high-m.low
        let contrast=range>0.10 && range<0.56 && abs(gap)<0.17 ? min(0.13,(0.56-range)*0.37):0
        let color=m.saturation>0.06 && m.saturation<0.34 ? (portrait || night || sunset ? 0.08:0.20):0
        let full=AdaptiveTone(lift:lift,shoulder:shoulder,contrast:contrast,color:color)
        let safe=AdaptiveTone(lift:lift,shoulder:shoulder,contrast:0,color:0)
        let polish=AdaptiveTone(lift:lift*0.55,shoulder:shoulder*0.7,contrast:contrast,color:color*1.25)
        return [full,safe,polish].flatMap{p in [1.0,0.75,0.5].map{p.scaled($0)}}
    }

    static func regions(_ original:CIImage,graded:CIImage,night:Bool,sunset:Bool)->[AutoRegionEdit] {
        guard !night && !sunset else{return []}
        var edits:[AutoRegionEdit]=[]
        if let sky=try? NeuralRegionEngine.skyMask(original),let profile=regionEdit(mask:sky,graded:graded,kind:.sky) {edits.append(profile)}
        if let subject=try? AdvancedPhotoEngine.subjectMask(original),let profile=regionEdit(mask:subject,graded:graded,kind:.subject) {edits.append(profile)}
        return edits
    }
    static func regionEdit(mask:CIImage,graded:CIImage,kind:AutoRegionEdit.Kind)->AutoRegionEdit? {
        guard let maskCG=try? IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.resize(mask,limit:384)),
              let imageCG=try? IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.resize(graded,limit:384)),
              let m=try? IntelligentPhotoEngine.sampleRGB(maskCG),
              let rgb=try? IntelligentPhotoEngine.sampleRGB(imageCG) else{return nil}
        var sum=0.0,lum=0.0,saturation=0.0,nearWhite=0.0,confident=0.0
        for i in stride(from:0,to:m.count,by:4) {
            let weight=Double(m[i])/255
            if weight<0.65{continue}
            let r=Double(rgb[i])/255,g=Double(rgb[i+1])/255,b=Double(rgb[i+2])/255
            let y=0.2126*r+0.7152*g+0.0722*b
            sum+=weight;lum+=weight*y;saturation+=weight*(max(r,max(g,b))-min(r,min(g,b)))
            if y>0.92{nearWhite+=weight}
            if weight>0.85{confident+=1}
        }
        let total=Double(m.count/4),coverage=sum/total
        guard coverage>0.055,coverage<0.83,confident/total>0.035,sum>0 else{return nil}
        let avg=lum/sum,sat=saturation/sum
        let lift=kind == .subject ? IntelligentPhotoEngine.clamp((0.47-avg)*0.65,0,0.19):0
        let shoulder=kind == .sky ? IntelligentPhotoEngine.clamp((avg-0.66)*0.65+nearWhite/sum*0.06,0,0.13):0
        let color=kind == .sky && sat>0.07 && sat<0.36 ? 0.14:0
        guard lift>0.035 || shoulder>0.025 || color>0 else{return nil}
        guard let png=UIImage(cgImage:maskCG).pngData() else{return nil}
        return AutoRegionEdit(kind:kind,mask:png,lift:lift,shoulder:shoulder,color:color)
    }
    static func applyRegions(_ image:CIImage,_ edits:[AutoRegionEdit])->CIImage {
        var result=image
        for edit in edits {
            guard abs(edit.lift)+abs(edit.shoulder)+abs(edit.color)>0.0001,let raw=RenderCache.shared.mask(edit.mask) else{continue}
            let r=image.extent
            let mask=NeuralRegionEngine.fit(raw,to:r).clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(0.7,min(r.width,r.height)*0.0015)]).cropped(to:r)
            let changed=tone(result,AdaptiveTone(lift:edit.lift,shoulder:edit.shoulder,contrast:0,color:edit.color))
            result=changed.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:result,kCIInputMaskImageKey:mask]).cropped(to:r)
        }
        return result
    }
}
