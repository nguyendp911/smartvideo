import Foundation
import CoreImage
import UIKit

enum PremiumLook:String,CaseIterable,Codable,Identifiable {
    case natural, editorial, cinematic, golden, film, forest, ocean, nocturne, pastel, monochrome
    var id:String{rawValue}
    var title:String{
        switch self {
        case .natural:return "True Color"
        case .editorial:return "Portrait Editorial"
        case .cinematic:return "Cinema 35"
        case .golden:return "Golden Hour"
        case .film:return "Vintage Film"
        case .forest:return "Evergreen"
        case .ocean:return "Ocean Blue"
        case .nocturne:return "Night City"
        case .pastel:return "Soft Pastel"
        case .monochrome:return "Monochrome"
        }
    }
    var subtitle:String{
        switch self {
        case .natural:return "Màu trong, tương phản tự nhiên"
        case .editorial:return "Da dịu, ánh sáng thanh lịch"
        case .cinematic:return "Bóng xanh, sáng ấm"
        case .golden:return "Ánh nắng vàng"
        case .film:return "Đen nâng, màu phim"
        case .forest:return "Xanh lá sâu"
        case .ocean:return "Xanh biển trong"
        case .nocturne:return "Bóng lạnh, giữ đèn"
        case .pastel:return "Tông sáng, màu nhẹ"
        case .monochrome:return "Đen trắng có chiều sâu"
        }
    }
}
struct PremiumGrade:Codable,Equatable {
    let look:PremiumLook
    let amount:Double
    func scaled(_ t:Double)->Self {Self(look:look,amount:amount*t)}
}

enum PremiumColorStudio {
    private struct Recipe {
        var contrast:Double;var lift:Double;var toe:Double;var shoulder:Double
        var saturation:Double;var vibrance:Double;var greens:Double;var blues:Double
        var shadowR:Double;var shadowG:Double;var shadowB:Double
        var lightR:Double;var lightG:Double;var lightB:Double
        var skin:Double
    }
    private static func recipe(_ look:PremiumLook)->Recipe{
        switch look{
        case .natural:return Recipe(contrast:0.17,lift:0.008,toe:0.005,shoulder:0.045,saturation:1.07,vibrance:0.14,greens:0.04,blues:0.06,shadowR:-0.006,shadowG:0,shadowB:0.007,lightR:0.012,lightG:0.003,lightB:-0.008,skin:0.8)
        case .editorial:return Recipe(contrast:0.10,lift:0.025,toe:0.018,shoulder:0.07,saturation:0.97,vibrance:0.12,greens:-0.14,blues:-0.08,shadowR:0.008,shadowG:-0.002,shadowB:0.010,lightR:0.025,lightG:0.008,lightB:-0.015,skin:0.90)
        case .cinematic:return Recipe(contrast:0.36,lift:-0.012,toe:0.017,shoulder:0.09,saturation:0.92,vibrance:0.10,greens:-0.19,blues:0.18,shadowR:-0.065,shadowG:0.024,shadowB:0.060,lightR:0.055,lightG:0.014,lightB:-0.045,skin:0.82)
        case .golden:return Recipe(contrast:0.20,lift:0.014,toe:0.013,shoulder:0.08,saturation:1.04,vibrance:0.17,greens:-0.08,blues:-0.15,shadowR:0.018,shadowG:-0.009,shadowB:-0.008,lightR:0.069,lightG:0.030,lightB:-0.061,skin:0.78)
        case .film:return Recipe(contrast:0.22,lift:0.006,toe:0.058,shoulder:0.13,saturation:0.84,vibrance:0.05,greens:-0.25,blues:-0.13,shadowR:0.025,shadowG:0.007,shadowB:-0.013,lightR:0.037,lightG:0.023,lightB:-0.025,skin:0.65)
        case .forest:return Recipe(contrast:0.30,lift:-0.014,toe:0.008,shoulder:0.08,saturation:1.01,vibrance:0.17,greens:0.30,blues:-0.10,shadowR:-0.020,shadowG:0.028,shadowB:-0.010,lightR:0.014,lightG:0.012,lightB:-0.020,skin:0.85)
        case .ocean:return Recipe(contrast:0.25,lift:0.008,toe:0.006,shoulder:0.10,saturation:1.06,vibrance:0.19,greens:-0.08,blues:0.33,shadowR:-0.038,shadowG:0.018,shadowB:0.047,lightR:-0.012,lightG:0.016,lightB:0.030,skin:0.86)
        case .nocturne:return Recipe(contrast:0.31,lift:-0.009,toe:0.009,shoulder:0.13,saturation:0.95,vibrance:0.16,greens:-0.20,blues:0.21,shadowR:-0.035,shadowG:-0.010,shadowB:0.059,lightR:0.037,lightG:0.008,lightB:-0.021,skin:0.83)
        case .pastel:return Recipe(contrast:-0.11,lift:0.048,toe:0.045,shoulder:0.10,saturation:0.78,vibrance:0.06,greens:-0.12,blues:-0.10,shadowR:0.026,shadowG:0.011,shadowB:0.020,lightR:0.014,lightG:0.004,lightB:0.008,skin:0.72)
        case .monochrome:return Recipe(contrast:0.43,lift:0.006,toe:0.012,shoulder:0.075,saturation:0,vibrance:0,greens:0,blues:0,shadowR:0,shadowG:0,shadowB:0,lightR:0,lightG:0,lightB:0,skin:0)
        }
    }
    private static func clamp(_ x:Double)->Double {min(1,max(0,x))}
    private static func smooth(_ a:Double,_ b:Double,_ x:Double)->Double{let t=clamp((x-a)/(b-a));return t*t*(3-2*t)}
    private static let dimension=33
    // 33^3 RGB lattice in sRGB. Each look has its own tonal and selective color recipe.
    private static let cubes:[PremiumLook:Data]=Dictionary(uniqueKeysWithValues:PremiumLook.allCases.map{look in
        let p=recipe(look),n=dimension
        var out=[Float]();out.reserveCapacity(n*n*n*4)
        for z in 0..<n{for y in 0..<n{for x in 0..<n{
            let r=Double(x)/Double(n-1),g=Double(y)/Double(n-1),b=Double(z)/Double(n-1)
            let lum=0.2126*r+0.7152*g+0.0722*b
            let mx=max(r,max(g,b)),mn=min(r,min(g,b)),chroma=mx-mn
            let skin=smooth(0.025,0.18,r-b)*smooth(-0.015,0.10,g-b)*(1-smooth(0.04,0.22,g-r))*smooth(0.10,0.35,lum)
            let green=smooth(0.015,0.17,g-max(r,b)),blue=smooth(0.015,0.18,b-r)
            let shadow=pow(1-lum,2)*smooth(0,0.12,lum),light=lum*lum*(1-smooth(0.93,1,lum))
            let mid=4*lum*(1-lum)
            let curve=(lum-0.5)*mid
            let target=clamp(lum+p.contrast*curve+p.lift*mid+p.toe*pow(1-lum,3)-p.shoulder*lum*lum*mid)
            let sat=p.saturation+p.vibrance*(1-smooth(0.15,0.60,chroma))+p.greens*green+p.blues*blue
            let protection=1-skin*p.skin
            let effective=look == .monochrome ? 0:1+(sat-1)*protection
            let rr=target+(r-lum)*effective+(p.shadowR*shadow+p.lightR*light)*protection
            let gg=target+(g-lum)*effective+(p.shadowG*shadow+p.lightG*light)*protection
            let bb=target+(b-lum)*effective+(p.shadowB*shadow+p.lightB*light)*protection
            out.append(Float(clamp(rr)));out.append(Float(clamp(gg)));out.append(Float(clamp(bb)));out.append(1)
        }}}
        return (look,out.withUnsafeBufferPointer{Data(buffer:$0)})
    })
    static func apply(_ im:CIImage,_ grade:PremiumGrade?)->CIImage {
        guard let grade,grade.amount>0.0001,let cube=cubes[grade.look],
              let color=CGColorSpace(name:CGColorSpace.sRGB) else{return im}
        let graded=im.applyingFilter("CIColorCubeWithColorSpace",parameters:["inputCubeDimension":dimension,"inputCubeData":cube,"inputColorSpace":color]).cropped(to:im.extent)
        let v=clamp(grade.amount)
        if v>=0.999{return graded}
        let mask=CIImage(color:CIColor(red:v,green:v,blue:v)).cropped(to:im.extent)
        return graded.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:im,kCIInputMaskImageKey:mask]).cropped(to:im.extent)
    }
    static func recommended(scene:String,metrics:PhotoMetrics)->PremiumLook {
        if scene=="Chân dung"{return .editorial}
        if scene=="Phố đêm"{return .nocturne}
        if scene=="Hoàng hôn"{return .golden}
        return .natural
    }
    static func choose(_ source:CIImage,plan:PhotoPlan,requested:PremiumLook?)->PhotoPlan {
        let look=requested ?? recommended(scene:plan.scene,metrics:plan.before)
        let graded=IntelligentPhotoEngine.apply(source,settings:plan.settings,faces:plan.faces)
        guard let baseCG=try? IntelligentPhotoEngine.cgImage(graded),
              let originalCG=try? IntelligentPhotoEngine.cgImage(source) else{return plan}
        let explicit=requested != nil
        for amount in (explicit ? [1.0,0.80,0.60,0.40,0.25]:[0.72,0.52,0.32]) {
            var settings=plan.settings;settings.premiumGrade=PremiumGrade(look:look,amount:amount)
            let out=IntelligentPhotoEngine.apply(source,settings:settings,faces:plan.faces)
            guard let cg=try? IntelligentPhotoEngine.cgImage(out),let after=try? IntelligentPhotoEngine.metrics(cg),
                  let added=try? IntelligentPhotoEngine.pixelDifference(baseCG,cg),
                  let delta=try? IntelligentPhotoEngine.pixelDifference(originalCG,cg) else{continue}
            let base=plan.after
            guard after.clippedLight<=base.clippedLight+0.012,after.clippedDark<=base.clippedDark+0.012,
                  after.detail>=base.detail*0.70,abs(after.median-base.median)<(explicit ? 0.15:0.065),
                  added>=0.004,delta>=0.009 else{continue}
            if !explicit && after.saturation>base.saturation+0.075{continue}
            return PhotoPlan(settings:settings,faces:plan.faces,scene:plan.scene,before:plan.before,after:after,summary:plan.summary+["Premium · "+look.title],accepted:true,pixelChange:delta)
        }
        return plan
    }
    static func thumbnails(_ image:UIImage)->[PremiumLook:UIImage]{
        guard let cg=image.cgImage else{return [:]}
        let source=IntelligentPhotoEngine.resize(CIImage(cgImage:cg),limit:220)
        var result:[PremiumLook:UIImage]=[:]
        for look in PremiumLook.allCases {
            if let rendered=try? IntelligentPhotoEngine.cgImage(apply(source,PremiumGrade(look:look,amount:1))){
                result[look]=UIImage(cgImage:rendered)
            }
        }
        return result
    }
}
