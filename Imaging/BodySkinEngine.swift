import Foundation
import UIKit
import CoreML
import CoreImage
import Vision

/// MediaPipe Selfie Multiclass: class 2 exposed body skin, class 3 facial skin.
/// Anatomy is estimated using pose joints only inside the model's body-skin mask.
enum BodySkinEngine {
    private static let lock=NSLock()
    private static let model:MLModel?=try? NeuralRegionEngine.model("BodySkin")
    static var available:Bool{NeuralRegionEngine.available("BodySkin")}
    private static func value(_ a:MLMultiArray,_ i:Int)throws->Double{
        switch a.dataType{
        case .float16:return Double(a.dataPointer.assumingMemoryBound(to:Float16.self)[i])
        case .float32:return Double(a.dataPointer.assumingMemoryBound(to:Float.self)[i])
        case .double:return a.dataPointer.assumingMemoryBound(to:Double.self)[i]
        case .int32:return Double(a.dataPointer.assumingMemoryBound(to:Int32.self)[i])
        default:throw PhotoEngineError.modelInput
        }
    }
    private static func write(_ a:MLMultiArray,_ i:Int,_ v:Float)throws{
        switch a.dataType{
        case .float16:a.dataPointer.assumingMemoryBound(to:Float16.self)[i]=Float16(v)
        case .float32:a.dataPointer.assumingMemoryBound(to:Float.self)[i]=v
        case .double:a.dataPointer.assumingMemoryBound(to:Double.self)[i]=Double(v)
        default:throw PhotoEngineError.modelInput
        }
    }
    // Accept explicit Core ML image or 3-channel NHWC/NCHW tensor contracts.
    // Raw tensor preprocessing follows the upstream MediaPipe [-1,1] convention.
    private static func input(_ im:CIImage,_ d:MLFeatureDescription)throws->MLFeatureValue {
        if d.type == .image,let c=d.imageConstraint,c.pixelsWide==c.pixelsHigh {
            return MLFeatureValue(pixelBuffer:try NeuralRegionEngine.pixel(im,n:c.pixelsWide))
        }
        guard let c=d.multiArrayConstraint else{throw PhotoEngineError.modelInput}
        let dims=c.shape.map(\.intValue),n=dims.count
        guard n==3 || n==4,n==3 || dims.first==1 else{throw PhotoEngineError.modelInput}
        let last=dims[n-1]==3
        let ci=last ? n-1:n-3,yi=last ? n-3:n-2,xi=last ? n-2:n-1
        let w=dims[xi],h=dims[yi]
        guard dims[ci]==3,w==h,w>0,w<=1024 else{throw PhotoEngineError.modelInput}
        let cg=try IntelligentPhotoEngine.cgImage(NeuralRegionEngine.fit(im,to:CGRect(x:0,y:0,width:w,height:h)))
        var rgba=[UInt8](repeating:0,count:w*h*4)
        let ok=rgba.withUnsafeMutableBytes{p -> Bool in
            guard let ctx=CGContext(data:p.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h));return true
        }
        guard ok else{throw PhotoEngineError.render}
        let a=try MLMultiArray(shape:c.shape,dataType:c.dataType),s=a.strides.map(\.intValue)
        for y in 0..<h{for x in 0..<w{for k in 0..<3{
            try write(a,y*s[yi]+x*s[xi]+k*s[ci],Float(rgba[(y*w+x)*4+k])/127.5-1)
        }}}
        return MLFeatureValue(multiArray:a)
    }
    struct Map {
        let width:Int;let height:Int;let classes:[UInt8]
        let skin:[UInt8]
    }
    static func decode(_ a:MLMultiArray)throws->Map {
        let d=a.shape.map(\.intValue),s=a.strides.map(\.intValue),n=d.count
        guard n==3 || n==4,n==3 || d.first==1 else{throw PhotoEngineError.modelInput}
        let last=d[n-1]==6
        let ci=last ? n-1:n-3,yi=last ? n-3:n-2,xi=last ? n-2:n-1
        let w=d[xi],h=d[yi]
        guard d[ci]==6,w>0,h>0,w*h<=1_048_576 else{throw PhotoEngineError.modelInput}
        var classes=[UInt8](repeating:0,count:w*h),skin=classes
        for y in 0..<h{for x in 0..<w{
            let offset=y*s[yi]+x*s[xi]
            var logits=[Double]();logits.reserveCapacity(6)
            for k in 0..<6{logits.append(try value(a,offset+k*s[ci]))}
            guard logits.allSatisfy({$0.isFinite}),let winner=logits.indices.max(by:{logits[$0]<logits[$1]}) else{continue}
            classes[y*w+x]=UInt8(winner)
            // Handle both normalized probability maps and raw logits.
            let sum=logits.reduce(0,+),prob:Double
            if logits.allSatisfy({$0>=0 && $0<=1}),abs(sum-1)<0.08{prob=logits[winner]}
            else{let maxV=logits[winner];prob=1/logits.reduce(0){$0+exp($1-maxV)}}
            if winner==2 && prob>=0.65{skin[y*w+x]=UInt8(min(255,(prob*255).rounded()))}
        }}
        return Map(width:w,height:h,classes:classes,skin:skin)
    }
    static func predict(_ im:CIImage)throws->Map{
        guard let model else{throw PhotoEngineError.modelUnavailable}
        lock.lock();defer{lock.unlock()}
        guard model.modelDescription.inputDescriptionsByName.count==1,let entry=model.modelDescription.inputDescriptionsByName.first else{throw PhotoEngineError.modelInput}
        let result=try model.prediction(from:MLDictionaryFeatureProvider(dictionary:[entry.key:try input(im,entry.value)]))
        for name in result.featureNames.sorted(){
            if let a=result.featureValue(for:name)?.multiArrayValue,let map=try? decode(a){return map}
        }
        throw PhotoEngineError.modelInput
    }
    struct Skeleton {
        let joints:[VNHumanBodyPoseObservation.JointName:CGPoint]
        func point(_ j:VNHumanBodyPoseObservation.JointName)->CGPoint?{joints[j]}
    }
    private static func skeletons(_ im:CIImage)throws->[Skeleton]{
        let req=VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cgImage:try IntelligentPhotoEngine.cgImage(im),options:[:]).perform([req])
        return (req.results ?? []).prefix(4).compactMap{obs in
            guard let points=try? obs.recognizedPoints(.all) else{return nil}
            let r=im.extent
            let joints=points.filter{$0.value.confidence>=0.45}.mapValues{CGPoint(x:$0.location.x*r.width,y:$0.location.y*r.height)}
            return joints.isEmpty ? nil:Skeleton(joints:joints)
        }
    }
    private static func distance(_ p:CGPoint,_ a:CGPoint,_ b:CGPoint)->CGFloat{
        let dx=b.x-a.x,dy=b.y-a.y
        let t=min(1,max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/max(1,dx*dx+dy*dy)))
        return hypot(p.x-a.x-t*dx,p.y-a.y-t*dy)
    }
    static func part(_ p:CGPoint,skeletons:[Skeleton],scale:CGFloat)->PortraitPart? {
        var best:(PortraitPart,CGFloat)?
        func offer(_ part:PortraitPart,_ distance:CGFloat,_ radius:CGFloat){
            guard radius>0,distance<=radius else{return}
            let normalized=distance/radius
            if best==nil || normalized<best!.1{best=(part,normalized)}
        }
        for s in skeletons {
            let ls=s.point(.leftShoulder),rs=s.point(.rightShoulder)
            let shoulderWidth:CGFloat
            if let ls,let rs{shoulderWidth=max(scale*0.06,hypot(ls.x-rs.x,ls.y-rs.y))}
            else{shoulderWidth=scale*0.15}
            typealias Joint = VNHumanBodyPoseObservation.JointName
            let limbs: [(Joint,Joint,Joint,Joint,Joint,Joint)] = [(.leftShoulder,.leftElbow,.leftWrist,.leftHip,.leftKnee,.leftAnkle),(.rightShoulder,.rightElbow,.rightWrist,.rightHip,.rightKnee,.rightAnkle)]
            for (sh,el,wr,hip,knee,ankle) in limbs {
                if let a=s.point(sh){offer(.shoulders,hypot(p.x-a.x,p.y-a.y),shoulderWidth*0.27)}
                if let a=s.point(sh),let b=s.point(el){offer(.arms,distance(p,a,b),shoulderWidth*0.24)}
                if let a=s.point(el),let b=s.point(wr){offer(.arms,distance(p,a,b),shoulderWidth*0.19)}
                if let a=s.point(wr){offer(.hands,hypot(p.x-a.x,p.y-a.y),shoulderWidth*0.19)}
                if let a=s.point(hip),let b=s.point(knee){offer(.legs,distance(p,a,b),shoulderWidth*0.36)}
                if let a=s.point(knee),let b=s.point(ankle){offer(.legs,distance(p,a,b),shoulderWidth*0.27)}
                if let a=s.point(ankle){offer(.legs,hypot(p.x-a.x,p.y-a.y),shoulderWidth*0.23)}
            }
            if let ls,let rs{
                let center=CGPoint(x:(ls.x+rs.x)/2,y:(ls.y+rs.y)/2)
                let bottom=CGPoint(x:center.x,y:center.y-shoulderWidth*0.60)
                // Upper chest/shoulder region only, never infer anatomy beneath clothes.
                offer(.chest,distance(p,center,bottom),shoulderWidth*0.40)
                if let lh=s.point(.leftHip),let rh=s.point(.rightHip){
                    let hips=CGPoint(x:(lh.x+rh.x)/2,y:(lh.y+rh.y)/2)
                    offer(.torso,distance(p,bottom,hips),shoulderWidth*0.40)
                }
            }
        }
        return best?.0
    }
    static func regions(_ im:CIImage,exclude:[CGRect])->[PortraitRegion]{
        guard let map=try? predict(im),let poses=try? skeletons(im),!poses.isEmpty else{return []}
        let r=im.extent,w=map.width,h=map.height
        let parts:[PortraitPart]=[.chest,.shoulders,.arms,.hands,.legs,.torso]
        var buffers=Dictionary(uniqueKeysWithValues:parts.map{($0,[UInt8](repeating:0,count:w*h))})
        for y in 0..<h{for x in 0..<w{
            let i=y*w+x,confidence=map.skin[i]
            guard confidence>0 else{continue}
            let p=CGPoint(x:(CGFloat(x)+0.5)/CGFloat(w)*r.width,y:(1-(CGFloat(y)+0.5)/CGFloat(h))*r.height)
            guard !exclude.contains(where:{$0.contains(p)}),let part=part(p,skeletons:poses,scale:min(r.width,r.height)) else{continue}
            buffers[part]?[i]=confidence
        }}
        var results:[PortraitRegion]=[]
        for part in parts {
            guard let bytes=buffers[part],bytes.filter({$0>0}).count>max(20,w*h/1800),
                  let mask=try? NeuralRegionEngine.mono(bytes,w:w,h:h),
                  let cg=try? IntelligentPhotoEngine.cgImage(mask),let data=UIImage(cgImage:cg).pngData() else{continue}
            results.append(PortraitRegion(part:part,mask:data,x:0,y:0,width:1,height:1,amount:part == .hands ? 0.46:0.58))
        }
        return results
    }
}
