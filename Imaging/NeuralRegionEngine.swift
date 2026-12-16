import Foundation
import UIKit
import CoreImage
import CoreML
import CoreVideo
import Vision

struct RemovalSpot: Codable, Equatable {
    var x:Double; var y:Double; var radius:Double
}
enum NeuralRegionEngine {
    private static let context=CIContext(options:[.cacheIntermediates:false])
    private static let color=CGColorSpace(name:CGColorSpace.sRGB)!
    private static let lock=NSLock()
    static func available(_ name:String)->Bool { Bundle.main.url(forResource:name,withExtension:"mlmodelc",subdirectory:"NeuralAssets") != nil }
    static func model(_ name:String)throws->MLModel {
        guard let url=Bundle.main.url(forResource:name,withExtension:"mlmodelc",subdirectory:"NeuralAssets") else {throw PhotoEngineError.modelUnavailable}
        let config=MLModelConfiguration();config.computeUnits = .all
        return try MLModel(contentsOf:url,configuration:config)
    }
    static func fit(_ image:CIImage,to r:CGRect)->CIImage {
        let b=image.extent
        return image.transformed(by:CGAffineTransform(translationX:-b.minX,y:-b.minY)).transformed(by:CGAffineTransform(scaleX:r.width/b.width,y:r.height/b.height)).transformed(by:CGAffineTransform(translationX:r.minX,y:r.minY)).cropped(to:r)
    }
    static func pixel(_ image:CIImage,n:Int,gray:Bool=false)throws->CVPixelBuffer {
        var p:CVPixelBuffer?
        let attrs:[String:Any]=[kCVPixelBufferCGImageCompatibilityKey as String:true,kCVPixelBufferCGBitmapContextCompatibilityKey as String:true,kCVPixelBufferIOSurfacePropertiesKey as String:[:]]
        let fmt=gray ? kCVPixelFormatType_OneComponent8:kCVPixelFormatType_32BGRA
        guard CVPixelBufferCreate(nil,n,n,fmt,attrs as CFDictionary,&p)==kCVReturnSuccess,let p else{throw PhotoEngineError.render}
        let r=CGRect(x:0,y:0,width:n,height:n)
        if gray {
            let cg=try IntelligentPhotoEngine.cgImage(fit(image,to:r))
            CVPixelBufferLockBaseAddress(p,[])
            defer{CVPixelBufferUnlockBaseAddress(p,[])}
            guard let c=CGContext(data:CVPixelBufferGetBaseAddress(p),width:n,height:n,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(p),space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{throw PhotoEngineError.render}
            c.draw(cg,in:r)
        }else{context.render(fit(image,to:r),to:p,bounds:r,colorSpace:color)}
        return p
    }
    static func mono(_ bytes:[UInt8],w:Int,h:Int)throws->CIImage {
        guard let provider=CGDataProvider(data:Data(bytes) as CFData),let cg=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGBitmapInfo(rawValue:0),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else{throw PhotoEngineError.modelInput}
        return CIImage(cgImage:cg)
    }
    private static let skyModel:MLModel?=try? model("SkySegSmall")
    static func skyMask(_ im:CIImage)throws->CIImage {
        try RenderCache.shared.value(im,"sky"){try computeSkyMask(im)}
    }
    private static func computeSkyMask(_ im:CIImage)throws->CIImage {
        guard let m=skyModel else{throw PhotoEngineError.modelUnavailable}
        let out=try m.prediction(from:MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(pixelBuffer:try pixel(im,n:384))]))
        guard let val=out.featureValue(for:"sky") else{throw PhotoEngineError.modelInput}
        let mask:CIImage
        if let p=val.imageBufferValue {mask=CIImage(cvPixelBuffer:p)}
        else if let a=val.multiArrayValue {
            let dims=a.shape.map(\.intValue)
            guard dims.count>=2,let w=dims.last else{throw PhotoEngineError.modelInput}
            let h=dims[dims.count-2]
            guard w>0,h>0,w*h<=4_000_000 else{throw PhotoEngineError.modelInput}
            var bytes=[UInt8](repeating:0,count:w*h)
            for y in 0..<h {for x in 0..<w {
                var idx=Array(repeating:NSNumber(value:0),count:dims.count)
                idx[dims.count-2]=NSNumber(value:y);idx[dims.count-1]=NSNumber(value:x)
                let v=a[idx].doubleValue
                bytes[y*w+x]=UInt8((min(1,max(0,v.isFinite ? v:0))*255).rounded())
            }}
            mask=try mono(bytes,w:w,h:h)
        }else{throw PhotoEngineError.modelInput}
        return fit(mask,to:im.extent)
    }
    static func sky(_ source:CIImage,graded:CIImage,ev:Double,sat:Double)throws->CIImage {
        guard ev != 0 || sat != 1 else{return graded}
        let r=source.extent,mask=try skyMask(source)
        let changed=graded.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:ev]).applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:sat])
        return changed.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:graded,kCIInputMaskImageKey:mask]).cropped(to:r)
    }
    static func eyeLipMask(_ source:CIImage,lips:Bool)throws->CIImage {
        try RenderCache.shared.value(source,lips ? "lips":"eyes"){try computeEyeLipMask(source,lips:lips)}
    }
    private static func computeEyeLipMask(_ source:CIImage,lips:Bool)throws->CIImage {
        let sample=IntelligentPhotoEngine.resize(source,limit:640)
        let cg=try IntelligentPhotoEngine.cgImage(sample)
        let req=VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage:cg,options:[:]).perform([req])
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        let w=CGFloat(cg.width),h=CGFloat(cg.height)
        var found=false
        let mask=UIGraphicsImageRenderer(size:CGSize(width:w,height:h),format:format).image { c in
            let ctx=c.cgContext;ctx.setFillColor(UIColor.black.cgColor);ctx.fill(CGRect(x:0,y:0,width:w,height:h))
            for face in (req.results ?? []).prefix(5) {
                let b=face.boundingBox
                func fill(_ region:VNFaceLandmarkRegion2D?,_ color:UIColor) {
                    guard let p=region?.normalizedPoints,p.count>=3 else{return}
                    let pts=p.map{CGPoint(x:(b.minX+$0.x*b.width)*w,y:(1-b.minY-$0.y*b.height)*h)}
                    ctx.setFillColor(color.cgColor);ctx.beginPath();ctx.move(to:pts[0])
                    for pt in pts.dropFirst(){ctx.addLine(to:pt)};ctx.closePath();ctx.fillPath();found=true
                }
                if lips {fill(face.landmarks?.outerLips,.white);fill(face.landmarks?.innerLips,.black)}
                else{fill(face.landmarks?.leftEye,.white);fill(face.landmarks?.rightEye,.white)}
            }
        }
        guard found,let cg=mask.cgImage else{throw PhotoEngineError.noSubject}
        return fit(CIImage(cgImage:cg),to:source.extent)
    }
    static func detail(_ source:CIImage,graded:CIImage,eyes:Double,lips:Double)throws->CIImage {
        var out=graded;let r=source.extent
        for isLips in [false,true] {
            let amount=isLips ? lips:eyes
            if amount==0{continue}
            let mask=try eyeLipMask(source,lips:isLips).clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(0.5,min(r.width,r.height)*0.0006)]).cropped(to:r)
            let edit=isLips ? out.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:1+amount*0.3]):out.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:amount*0.22])
            out=edit.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:out,kCIInputMaskImageKey:mask]).cropped(to:r)
        }
        return out
    }
    static func erase(_ original:CIImage,spots:[RemovalSpot])throws->CIImage {
        guard !spots.isEmpty else{return original}
        // Same source and spots give the same fill; reuse it so later renders
        // keep a stable image identity for the downstream mask caches.
        return try RenderCache.shared.value(original,"lama:\(Array(spots.prefix(12)))"){try computeErase(original,spots:spots)}
    }
    private static func computeErase(_ original:CIImage,spots:[RemovalSpot])throws->CIImage {
        lock.lock();defer{lock.unlock()}
        let m=try model("LaMa"), bounds=original.extent
        var result=original
        for p in spots.prefix(12) {
            result=try autoreleasepool {
                let radius=max(2,min(bounds.width,bounds.height)*p.radius)
                let center=CGPoint(x:bounds.minX+p.x*bounds.width,y:bounds.minY+p.y*bounds.height)
                let side=min(max(bounds.width,bounds.height),max(96,radius*5))
                let roi=CGRect(x:center.x-side/2,y:center.y-side/2,width:side,height:side).integral
                guard let mask=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(cgPoint:center),"inputRadius0":radius,"inputRadius1":radius+max(0.5,radius*0.015),"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to:roi) else{throw PhotoEngineError.render}
                let crop=result.clampedToExtent().cropped(to:roi)
                let input=try MLDictionaryFeatureProvider(dictionary:["image":MLFeatureValue(pixelBuffer:try pixel(crop,n:800)),"mask":MLFeatureValue(pixelBuffer:try pixel(mask,n:800,gray:true))])
                let output=try m.prediction(from:input)
                guard let p=output.featureValue(for:"output")?.imageBufferValue else{throw PhotoEngineError.modelInput}
                let filled=fit(CIImage(cvPixelBuffer:p),to:roi)
                let soft=mask.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(0.5,radius*0.025)]).cropped(to:roi)
                let patch=filled.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:crop,kCIInputMaskImageKey:soft]).cropped(to:roi)
                let rendered=try IntelligentPhotoEngine.cgImage(patch)
                let placed=CIImage(cgImage:rendered).transformed(by:CGAffineTransform(translationX:roi.minX,y:roi.minY))
                return placed.composited(over:result).cropped(to:bounds)
            }
        }
        return result
    }
}
