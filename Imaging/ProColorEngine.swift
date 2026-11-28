import Foundation
import CoreImage
import UIKit

struct ProRGB:Codable,Equatable{
    var r:Double
    var g:Double
    var b:Double
    var hue:Double{
        let hi=max(r,max(g,b)),lo=min(r,min(g,b)),d=hi-lo
        guard d>0.00001 else{return 0}
        let h:Double
        if hi==r{h=(g-b)/d/6}else if hi==g{h=((b-r)/d+2)/6}else{h=((r-g)/d+4)/6}
        return h-floor(h)
    }
}
struct ProColorBand:Codable,Equatable{
    var hue=0.0
    var width=0.10
    var shift=0.0
    var saturation=0.0
    var luminance=0.0
}
struct ProCurve:Codable,Equatable{
    var low=0.25
    var mid=0.5
    var high=0.75
    var smoothInterpolation:Bool?=nil
    static let identity=Self()
    // Monotonic, piecewise linear interpolation: never overshoot adjacent control points.
    func value(_ x:Double)->Double{
        let t=min(1,max(0,x))*4
        let i=min(3,Int(t)),f=t-Double(i)
        let a=min(1,max(0,low)),b=max(a,min(1,mid)),c=max(b,min(1,high))
        let points=[0.0,a,b,c,1.0]
        guard smoothInterpolation==true else{return points[i]+(points[i+1]-points[i])*f}
        // Monotone cubic Hermite: harmonic mean tangents prevent overshoot.
        let slopes=(0..<4).map{points[$0+1]-points[$0]}
        func tangent(_ j:Int)->Double{
            if j==0{return slopes[0]};if j==4{return slopes[3]}
            let a=slopes[j-1],b=slopes[j]
            return a*b>0 ? 2*a*b/(a+b):0
        }
        let f2=f*f,f3=f2*f
        return min(points[i+1],max(points[i],(2*f3-3*f2+1)*points[i]+(f3-2*f2+f)*tangent(i)+(-2*f3+3*f2)*points[i+1]+(f3-f2)*tangent(i+1)))
    }
}
struct ProColorStatistics:Codable,Equatable{
    var mean:ProRGB
    var deviation:ProRGB
    var black:Double
    var white:Double
    var edge:Double
    var toneQuantiles:[Double]?=nil
    static func analyze(_ image:CGImage)->Self?{
        let n=96
        var bytes=[UInt8](repeating:0,count:n*n*4)
        let ok=bytes.withUnsafeMutableBytes{p->Bool in
            guard let c=CGContext(data:p.baseAddress,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.draw(image,in:CGRect(x:0,y:0,width:n,height:n));return true
        }
        guard ok else{return nil}
        var sum=[Double](repeating:0,count:3),sq=sum,gray=[Double](),black=0,white=0
        for i in stride(from:0,to:bytes.count,by:4){
            let r=Double(bytes[i])/255,g=Double(bytes[i+1])/255,b=Double(bytes[i+2])/255
            for (j,v) in [r,g,b].enumerated(){sum[j]+=v;sq[j]+=v*v}
            let y=0.2126*r+0.7152*g+0.0722*b;gray.append(y)
            if max(r,max(g,b))<=0.015{black+=1}
            if max(r,max(g,b))>=0.985{white+=1}
        }
        let count=Double(n*n),m=sum.map{$0/count}
        let dev=sq.enumerated().map{j,v in sqrt(max(0,v/count-m[j]*m[j]))}
        var edge=0.0
        for y in 1..<n{for x in 1..<n{let i=y*n+x;edge+=abs(gray[i]-gray[i-1])+abs(gray[i]-gray[i-n])}}
        let sorted=gray.sorted()
        let quantiles=[0.05,0.25,0.5,0.75,0.95].map{sorted[Int(Double(sorted.count-1)*$0)]}
        return Self(mean:ProRGB(r:m[0],g:m[1],b:m[2]),deviation:ProRGB(r:dev[0],g:dev[1],b:dev[2]),black:Double(black)/count,white:Double(white)/count,edge:edge/count,toneQuantiles:quantiles)
    }
    static func url(_ url:URL)->Self?{
        guard let bytes=try? Data(contentsOf:url,options:.mappedIfSafe),let cg=PhotoEngine.thumb(bytes,limit:512) else{return nil}
        return analyze(cg)
    }
}
struct ProReference:Codable,Equatable{
    var source:ProColorStatistics
    var target:ProColorStatistics
    var strength=0.5
}
struct ProGradeWheel:Codable,Equatable{
    var hue=0.0
    var amount=0.0
    var luminance=0.0
    var active:Bool{amount>0 || luminance != 0}
}
struct ProColorRecipe:Codable,Equatable{
    var bands:[ProColorBand]=[]
    var master=ProCurve()
    var red=ProCurve()
    var green=ProCurve()
    var blue=ProCurve()
    var reference:ProReference?=nil
    var shadowColor=0.0
    var midColor=0.0
    var highlightColor=0.0
    var perceptualHSL:Bool?=nil
    var shadowWheel:ProGradeWheel?=nil
    var midWheel:ProGradeWheel?=nil
    var highlightWheel:ProGradeWheel?=nil
    var skinSmooth=0.0
    var skinRadius=0.004
    var colorOnly:Bool{skinSmooth<=0}
    var hasColor:Bool{!bands.isEmpty || master != .identity || red != .identity || green != .identity || blue != .identity || reference != nil || shadowColor != 0 || midColor != 0 || highlightColor != 0 || shadowWheel?.active==true || midWheel?.active==true || highlightWheel?.active==true}
}
enum ProColorEngine{
    static func clamp(_ v:Double)->Double{max(0,min(1,v))}
    static func smooth(_ x:Double)->Double{let v=clamp(x);return v*v*(3-2*v)}
    static func rgb(_ h:Double,_ s:Double,_ v:Double)->ProRGB{
        let h=(h-floor(h))*6,i=Int(h),f=h-Double(i),a=v*(1-s),b=v*(1-s*f),c=v*(1-s*(1-f))
        switch i%6{case 0:return ProRGB(r:v,g:c,b:a);case 1:return ProRGB(r:b,g:v,b:a);case 2:return ProRGB(r:a,g:v,b:c);case 3:return ProRGB(r:a,g:b,b:v);case 4:return ProRGB(r:c,g:a,b:v);default:return ProRGB(r:v,g:a,b:b)}
    }
    static func hslRGB(_ hue:Double,_ saturation:Double,_ lightness:Double)->ProRGB{
        let l=clamp(lightness),s=clamp(saturation),chroma=(1-abs(2*l-1))*s
        let v=l+chroma/2
        return rgb(hue,v>0 ? chroma/v:0,v)
    }
    static func quantileTone(_ y:Double,source:[Double],target:[Double])->Double{
        guard source.count==5,target.count==5,source.allSatisfy({$0.isFinite}),target.allSatisfy({$0.isFinite}) else{return y}
        let x=[0.0]+source+[1.0],t=[0.0]+target+[1.0]
        for i in 0..<6 where y<=x[i+1]{
            let f=clamp((y-x[i])/max(0.015,x[i+1]-x[i]))
            return clamp(y+max(-0.14,min(0.14,t[i]+f*(t[i+1]-t[i])-y)))
        }
        return y
    }
    static func grade(_ input:ProRGB,recipe:ProColorRecipe)->ProRGB{
        var c=input
        if let ref=recipe.reference{
            let a=clamp(ref.strength)
            func match(_ v:Double,_ sm:Double,_ sd:Double,_ tm:Double,_ td:Double)->Double{
                let ratio=max(0.75,min(1.30,td/max(0.035,sd)))
                let offset=max(-0.16,min(0.16,tm-sm))
                return clamp(v+a*((v-sm)*(ratio-1)+offset))
            }
            c=ProRGB(r:match(c.r,ref.source.mean.r,ref.source.deviation.r,ref.target.mean.r,ref.target.deviation.r),g:match(c.g,ref.source.mean.g,ref.source.deviation.g,ref.target.mean.g,ref.target.deviation.g),b:match(c.b,ref.source.mean.b,ref.source.deviation.b,ref.target.mean.b,ref.target.deviation.b))
        }
        if let ref=recipe.reference,let source=ref.source.toneQuantiles,let target=ref.target.toneQuantiles{
            let originalY=0.2126*input.r+0.7152*input.g+0.0722*input.b
            let mapped=quantileTone(originalY,source:source,target:target)
            let editedY=0.2126*c.r+0.7152*c.g+0.0722*c.b
            let delta=(originalY+(mapped-originalY)*clamp(ref.strength)-editedY)*0.65
            c=ProRGB(r:clamp(c.r+delta),g:clamp(c.g+delta),b:clamp(c.b+delta))
        }
        let maxv=max(c.r,max(c.g,c.b)),minv=min(c.r,min(c.g,c.b)),d=maxv-minv
        if d>0.00001,maxv>0{
            let h=c.hue,s=d/maxv
            var shift=0.0,sat=0.0,lum=0.0
            for band in recipe.bands.prefix(9){
                let diff=abs(h-(band.hue-floor(band.hue))),distance=min(diff,1-diff)
                let weight=smooth(1-distance/max(0.025,min(0.5,band.width)))*smooth(d/0.12)
                shift+=band.shift*weight;sat+=band.saturation*weight;lum+=band.luminance*weight
            }
            if recipe.perceptualHSL==true{
                let l=(maxv+minv)/2,hs=d/max(0.00001,1-abs(2*l-1))
                c=hslRGB(h+max(-0.5,min(0.5,shift)),clamp(hs+sat*hs*(sat>0 ? 1-hs:1)),clamp(l+lum*0.25))
            }else{
                c=rgb(h+max(-0.5,min(0.5,shift)),clamp(s+sat*s*(sat>0 ? 1-s:1)),clamp(maxv+lum*0.35))
            }
        }
        let y=0.2126*c.r+0.7152*c.g+0.0722*c.b
        let warm=0.10*(recipe.shadowColor*(1-smooth(y/0.5))+recipe.midColor*(1-abs(2*y-1))+recipe.highlightColor*smooth((y-0.5)/0.5))
        c=ProRGB(r:clamp(c.r+warm),g:clamp(c.g-warm*0.12),b:clamp(c.b-warm))
        // Three independent hue/saturation wheels, with normalized tonal weights.
        let sw=1-smooth(y/0.5),hw=smooth((y-0.5)/0.5),mw=max(0,1-sw-hw)
        for (wheel,weight) in [(recipe.shadowWheel,sw),(recipe.midWheel,mw),(recipe.highlightWheel,hw)]{
            guard let wheel,wheel.active else{continue}
            let rgb=Self.rgb(wheel.hue,1,1),l=0.2126*rgb.r+0.7152*rgb.g+0.0722*rgb.b
            let a=clamp(wheel.amount)*weight*0.22,ev=max(-1,min(1,wheel.luminance))*weight*0.15
            c=ProRGB(r:clamp(c.r+(rgb.r-l)*a+ev),g:clamp(c.g+(rgb.g-l)*a+ev),b:clamp(c.b+(rgb.b-l)*a+ev))
        }
        return ProRGB(r:recipe.red.value(recipe.master.value(c.r)),g:recipe.green.value(recipe.master.value(c.g)),b:recipe.blue.value(recipe.master.value(c.b)))
    }
    private static let cache=NSCache<NSData,NSData>()
    static func cube(_ recipe:ProColorRecipe,dimension:Int=32)->Data{
        var keyRecipe=recipe;keyRecipe.skinSmooth=0;keyRecipe.skinRadius=0
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        var encoded=(try? encoder.encode(keyRecipe)) ?? Data()
        encoded.append(contentsOf:String(dimension).utf8)
        let key=encoded as NSData
        if let cached=cache.object(forKey:key){return cached as Data}
        let n=Double(dimension-1)
        var values=[Float]();values.reserveCapacity(dimension*dimension*dimension*4)
        for b in 0..<dimension{for g in 0..<dimension{for r in 0..<dimension{
            let c=grade(ProRGB(r:Double(r)/n,g:Double(g)/n,b:Double(b)/n),recipe:recipe)
            values.append(contentsOf:[Float(c.r),Float(c.g),Float(c.b),1])
        }}}
        let data=values.withUnsafeBytes{Data($0)}
        cache.totalCostLimit=12*1024*1024;cache.countLimit=18;cache.setObject(data as NSData,forKey:key,cost:data.count)
        return data
    }
    static func apply(_ image:CIImage,recipe:ProColorRecipe?)->CIImage{
        guard let recipe,recipe.hasColor else{return image}
        return image.applyingFilter("CIColorCubeWithColorSpace",parameters:["inputCubeDimension":32,"inputCubeData":cube(recipe),"inputColorSpace":CGColorSpace(name:CGColorSpace.sRGB)!]).cropped(to:image.extent)
    }
    // Recombine the high-frequency residual with a gently smoothed low-frequency
    // layer, only inside an explicitly chosen face/brush mask. No generative skin.
    private static let separation=CIColorKernel(source:"""
        kernel vec4 retouch(__sample source, __sample low, __sample even, float amount){
            vec3 high=source.rgb-low.rgb;
            return vec4(source.rgb + (even.rgb-low.rgb)*amount,source.a);
        }
        """)
    static func retouch(_ image:CIImage,mask:CIImage,amount:Double,radius:Double)->CIImage?{
        guard amount>0 else{return image}
        let rect=image.extent
        let r=max(1,min(32,min(rect.width,rect.height)*max(0.001,min(0.012,radius))))
        let low=image.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:r]).cropped(to:rect)
        let even=low.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:r*2]).cropped(to:rect)
        guard let kernel=separation,let refined=kernel.apply(extent:rect,arguments:[image,low,even,Float(clamp(amount)*0.65)]) else{return nil}
        return refined.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:image,kCIInputMaskImageKey:mask]).cropped(to:rect)
    }
    static func sample(_ image:CGImage,x:Double,y:Double)->ProRGB?{
        let px=min(image.width-1,max(0,Int(clamp(x)*Double(image.width)))),py=min(image.height-1,max(0,Int(clamp(y)*Double(image.height))))
        guard let patch=image.cropping(to:CGRect(x:px,y:py,width:1,height:1)) else{return nil}
        var bytes=[UInt8](repeating:0,count:4)
        let ok=bytes.withUnsafeMutableBytes{p->Bool in
            guard let ctx=CGContext(data:p.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            ctx.draw(patch,in:CGRect(x:0,y:0,width:1,height:1));return true
        }
        return ok ? ProRGB(r:Double(bytes[0])/255,g:Double(bytes[1])/255,b:Double(bytes[2])/255):nil
    }
}
