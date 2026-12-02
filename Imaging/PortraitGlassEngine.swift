import Foundation
import UIKit
import CoreML
import CoreImage
import Vision
import CoreVideo

enum PortraitPart:String,Codable,CaseIterable {
    case skin,eyes,brows,nose,lips,hair,neck,glasses,body
    var title:String {
        switch self {
        case .skin:return "Da mặt"
        case .eyes:return "Mắt"
        case .brows:return "Lông mày"
        case .nose:return "Mũi"
        case .lips:return "Môi"
        case .hair:return "Tóc"
        case .neck:return "Cổ"
        case .glasses:return "Giảm lóa kính mắt"
        case .body:return "Ánh sáng cơ thể"
        }
    }
    var classes:Set<UInt8>{
        switch self {
        case .skin:return [1,7,8]
        case .brows:return [2,3]
        case .eyes:return [4,5]
        case .glasses:return [6]
        case .nose:return [10]
        case .lips:return [12,13]
        case .neck:return [14]
        case .hair:return [17]
        case .body:return []
        }
    }
}
struct PortraitRegion:Codable,Equatable {
    let part:PortraitPart
    let mask:Data
    let x:Double;let y:Double;let width:Double;let height:Double
    let amount:Double
    func scaled(_ t:Double)->Self {Self(part:part,mask:mask,x:x,y:y,width:width,height:height,amount:amount*t)}
}
struct GlassSpot:Codable,Equatable {
    let x:Double;let y:Double;let radius:Double
}
enum PortraitGlassEngine {
    private static let lock=NSLock()
    private static let parser:MLModel?=try? NeuralRegionEngine.model("FaceParsing")
    static var available:Bool{NeuralRegionEngine.available("FaceParsing")}
    static func labels(_ a:MLMultiArray)throws->(bytes:[UInt8],width:Int,height:Int){
        let dims=a.shape.map(\.intValue),strides=a.strides.map(\.intValue)
        guard dims.count>=2,dims.count<=4,let w=dims.last else{throw PhotoEngineError.modelInput}
        let h=dims[dims.count-2],sy=strides[dims.count-2],sx=strides[dims.count-1]
        guard w>0,h>0,w*h<=1_048_576,dims.dropLast(2).allSatisfy({$0==1}) else{throw PhotoEngineError.modelInput}
        var result=[UInt8](repeating:0,count:w*h)
        for y in 0..<h{for x in 0..<w{
            let i=y*sy+x*sx
            let v:Double
            switch a.dataType {
            case .float16:v=Double(a.dataPointer.assumingMemoryBound(to:Float16.self)[i])
            case .float32:v=Double(a.dataPointer.assumingMemoryBound(to:Float.self)[i])
            case .double:v=a.dataPointer.assumingMemoryBound(to:Double.self)[i]
            case .int32:v=Double(a.dataPointer.assumingMemoryBound(to:Int32.self)[i])
            default:throw PhotoEngineError.modelInput
            }
            guard v.isFinite,v>=0,v<=18,abs(v-v.rounded())<0.01 else{throw PhotoEngineError.modelInput}
            result[y*w+x]=UInt8(v.rounded())
        }}
        return (result,w,h)
    }
    static func parse(_ face:CIImage)throws->(bytes:[UInt8],width:Int,height:Int){
        guard let model=parser else{throw PhotoEngineError.modelUnavailable}
        lock.lock();defer{lock.unlock()}
        let pixel=try NeuralRegionEngine.pixel(face,n:512)
        let output=try model.prediction(from:MLDictionaryFeatureProvider(dictionary:["input":MLFeatureValue(pixelBuffer:pixel)]))
        guard let map=output.featureValue(for:"argmax_out")?.multiArrayValue else{throw PhotoEngineError.modelInput}
        return try labels(map)
    }
    private static func png(_ im:CIImage)throws->Data{
        let cg=try IntelligentPhotoEngine.cgImage(im)
        guard let data=UIImage(cgImage:cg).pngData() else{throw PhotoEngineError.render}
        return data
    }
    private static func make(_ part:PortraitPart,mask:CIImage,rect:CGRect,bounds:CGRect,amount:Double)throws->PortraitRegion{
        PortraitRegion(part:part,mask:try png(mask),x:(rect.minX-bounds.minX)/bounds.width,y:(rect.minY-bounds.minY)/bounds.height,width:rect.width/bounds.width,height:rect.height/bounds.height,amount:amount)
    }
    static func detect(_ source:CIImage,boxes:[CGRect])throws->[PortraitRegion]{
        guard !boxes.isEmpty else{return []}
        let bounds=source.extent
        var results:[PortraitRegion]=[],heads:[CGRect]=[]
        for box in boxes.prefix(4){
            let w=box.width*bounds.width,h=box.height*bounds.height
            guard w>=38,h>=38 else{continue}
            let center=CGPoint(x:bounds.minX+box.midX*bounds.width,y:bounds.minY+box.midY*bounds.height)
            let size=max(w,h)*1.8
            let rect=CGRect(x:center.x-size/2,y:center.y-size*0.54,width:size,height:size).integral
            let map=try parse(source.clampedToExtent().cropped(to:rect))
            guard map.bytes.filter({$0==1}).count>map.bytes.count/50 else{continue}
            heads.append(rect)
            for part in PortraitPart.allCases where part != .body {
                let classes=part.classes
                let bytes=map.bytes.map{classes.contains($0) ? UInt8(255):UInt8(0)}
                guard bytes.filter({$0==255}).count>max(16,map.bytes.count/1500) else{continue}
                let mask=try NeuralRegionEngine.mono(bytes,w:map.width,h:map.height)
                let amount:Double
                switch part {
                case .skin:amount=0.64
                case .eyes:amount=0.52
                case .brows:amount=0.34
                case .nose:amount=0.48
                case .lips:amount=0.56
                case .hair:amount=0.50
                case .neck:amount=0.42
                case .glasses:amount=0.78
                case .body:amount=0.35
                }
                results.append(try make(part,mask:mask,rect:rect,bounds:bounds,amount:amount))
            }
        }
        // Person segmentation; body is not a skin mask. Exclude the detected head crops.
        if !heads.isEmpty {
            let request=VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .accurate
            request.outputPixelFormat=kCVPixelFormatType_OneComponent8
            let handler=VNImageRequestHandler(cgImage:try IntelligentPhotoEngine.cgImage(source),options:[:])
            if (try? handler.perform([request])) != nil,let pixel=request.results?.first?.pixelBuffer {
                var mask=NeuralRegionEngine.fit(CIImage(cvPixelBuffer:pixel),to:bounds)
                for head in heads {
                    let black=CIImage(color:.black).cropped(to:head.intersection(bounds))
                    mask=black.composited(over:mask).cropped(to:bounds)
                }
                let small=IntelligentPhotoEngine.resize(mask,limit:384)
                results.append(try make(.body,mask:small,rect:bounds,bounds:bounds,amount:0.35))
            }
        }
        return results
    }
    // Suppress specular/veiling glare, preserving dark details. Not blind layer separation.
    private static let glareKernel=CIColorKernel(source:"""
        kernel vec4 suppressGlare(__sample src, __sample local, float amount) {
            float a=src.a;
            vec3 rgb=src.rgb/max(a,0.00001);
            vec3 avg=local.rgb/max(local.a,0.00001);
            vec3 w=vec3(0.2126,0.7152,0.0722);
            float y=max(0.00001,dot(rgb,w));
            float localY=max(0.00001,dot(avg,w));
            float bright=smoothstep(0.30,0.80,y);
            float peak=smoothstep(0.015,0.20,y-localY);
            float chroma=max(rgb.r,max(rgb.g,rgb.b))-min(rgb.r,min(rgb.g,rgb.b));
            float white=1.0-smoothstep(0.05,0.35,chroma);
            float strength=amount*bright*(0.38+0.62*peak)*(0.45+0.55*white);
            float target=y*(1.0-0.34*strength);
            vec3 out=rgb*(target/y);
            return vec4(clamp(out,0.0,1.0)*a,a);
        }
        """)
    static func suppress(_ image:CIImage,amount:Double)->CIImage{
        guard amount>0.001 else{return image}
        let r=image.extent
        let local=image.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(1,min(r.width,r.height)*0.012)]).cropped(to:r)
        if let glareKernel,let result=glareKernel.apply(extent:r,arguments:[image,local,Float(amount)]){return result}
        return AdaptiveAutoEngine.tone(image,AdaptiveTone(lift:0,shoulder:amount*0.16,contrast:0,color:0))
    }
    static func blend(_ edited:CIImage,over image:CIImage,mask:CIImage)->CIImage {
        edited.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:image,kCIInputMaskImageKey:mask]).cropped(to:image.extent)
    }
    static func apply(_ source:CIImage,regions:[PortraitRegion],spots:[GlassSpot],strength:Double=1)->CIImage{
        let bounds=source.extent
        var out=source
        for region in regions where region.amount>0.001{
            guard let raw=CIImage(data:region.mask) else{continue}
            let rect=CGRect(x:bounds.minX+region.x*bounds.width,y:bounds.minY+region.y*bounds.height,width:region.width*bounds.width,height:region.height*bounds.height)
            let roi=rect.intersection(bounds)
            guard roi.width>0,roi.height>0 else{continue}
            let padded=NeuralRegionEngine.fit(raw,to:rect).composited(over:CIImage(color:.black).cropped(to:bounds)).cropped(to:bounds)
            let mask=padded.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(0.5,min(rect.width,rect.height)*0.004)]).cropped(to:bounds)
            let v=region.amount
            // Avoid changing facial proportions. All operations are confined to parsed masks.
            let edited:CIImage
            switch region.part {
            case .skin:
                let soft=out.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":v*0.028,"inputSharpness":0.65])
                edited=AdaptiveAutoEngine.tone(soft,AdaptiveTone(lift:v*0.095,shoulder:v*0.09,contrast:0,color:0))
            case .eyes:
                edited=out.applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:v*0.25]).applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:v*0.15])
            case .brows:
                edited=AdaptiveAutoEngine.tone(out,AdaptiveTone(lift:0,shoulder:0,contrast:v*0.13,color:0))
            case .nose:
                edited=suppress(out,amount:v*0.65)
            case .lips:
                edited=out.applyingFilter("CIVibrance",parameters:["inputAmount":v*0.23]).applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:1+v*0.15])
            case .hair:
                edited=AdaptiveAutoEngine.tone(out,AdaptiveTone(lift:v*0.12,shoulder:v*0.03,contrast:v*0.08,color:0))
            case .neck,.body:
                edited=AdaptiveAutoEngine.tone(out,AdaptiveTone(lift:v*0.10,shoulder:v*0.07,contrast:0,color:0))
            case .glasses:
                edited=suppress(out,amount:v)
            }
            out=blend(edited,over:out,mask:mask)
        }
        for spot in spots.prefix(12) where strength>0.001{
            let center=CIVector(x:bounds.minX+spot.x*bounds.width,y:bounds.minY+spot.y*bounds.height)
            let radius=max(2,spot.radius*min(bounds.width,bounds.height))
            guard let mask=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":center,"inputRadius0":radius*0.65,"inputRadius1":radius,"inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to:bounds) else{continue}
            out=blend(suppress(out,amount:strength),over:out,mask:mask)
        }
        return out
    }
    static func refine(_ source:CIImage,plan:PhotoPlan,boxes:[CGRect])->PhotoPlan {
        guard let regions=try? detect(source,boxes:boxes),!regions.isEmpty,
              let original=try? IntelligentPhotoEngine.cgImage(source) else{return plan}
        for scale in [1.0,0.65,0.40]{
            var settings=plan.settings
            settings.portraitRegions=regions.map{$0.scaled(scale)}
            guard let result=try? IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.apply(source,settings:settings,faces:plan.faces)),
                  let after=try? IntelligentPhotoEngine.metrics(result),
                  let delta=try? IntelligentPhotoEngine.pixelDifference(original,result) else{continue}
            guard after.clippedLight<=plan.after.clippedLight+0.012,after.clippedDark<=plan.after.clippedDark+0.012,
                  after.detail>=plan.after.detail*0.80,delta>=0.009 else{continue}
            let names=PortraitPart.allCases.filter{part in regions.contains{$0.part==part}}.map(\.title)
            var refined=PhotoPlan(settings:settings,faces:plan.faces,scene:plan.scene,before:plan.before,after:after,summary:plan.summary+["BiSeNet: "+names.joined(separator:", ")],accepted:true,pixelChange:delta)
            refined.aestheticBefore=plan.aestheticBefore;refined.aestheticAfter=ProfessionalAutoFinish.aesthetics(result)
            return refined
        }
        return plan
    }
}
