import Foundation
import CoreImage
import UIKit
import Vision

enum BodyShapePart:String,Codable,CaseIterable,Identifiable {
    case chest,shoulders,waist,hips,arms,hands,legs,neck
    var id:String{rawValue}
    var title:String{
        switch self{
        case .chest:return "Vòng ngực"
        case .shoulders:return "Vai"
        case .waist:return "Vòng eo"
        case .hips:return "Vòng hông"
        case .arms:return "Cánh tay"
        case .hands:return "Bàn tay"
        case .legs:return "Chân"
        case .neck:return "Cổ"
        }
    }
    var axisTitle:String{self == .chest ? "Giảm / tăng độ đầy":"Thu nhỏ / mở rộng"}
}
struct BodyShapeAnchor:Codable,Equatable,Identifiable {
    var id=UUID()
    var part:BodyShapePart
    // Center is normalized to the source, radii to its shorter side.
    var x:Double;var y:Double
    var rx:Double;var ry:Double
    var angle:Double
    var amount:Double=0
    func scaled(_ t:Double)->Self{var a=self;a.amount*=t;return a}
}

enum BodyReshapeEngine {
    static let maximumAnchors=12
    // Compose compact inverse deformation fields before sampling. Thus each output
    // pixel samples the full-resolution original once, rather than resampling after
    // each slider. The squared falloff is zero with zero slope at the boundary.
    private static func makeKernel()->CIWarpKernel? {
        let names=(0..<maximumAnchors).map{"vec4 r\($0), vec4 p\($0)"}.joined(separator:", ")
        let blocks=(0..<maximumAnchors).map{i in """
            {
                vec4 r=r\(i); vec4 p=p\(i);
                vec2 d=q-r.xy;
                vec2 axis=p.xy;
                vec2 perpendicular=vec2(-axis.y,axis.x);
                vec2 local=vec2(dot(d,axis),dot(d,perpendicular));
                vec2 normalized=local/max(r.zw,vec2(1.0));
                float falloff=max(0.0,1.0-dot(normalized,normalized));
                falloff=falloff*falloff;
                vec2 shift=local*p.zw*falloff;
                q=q-axis*shift.x-perpendicular*shift.y;
            }
            """}.joined(separator:"\n")
        return CIWarpKernel(source:"kernel vec2 reshapeBody(\(names)){vec2 q=destCoord(); \(blocks) return q;}")
    }
    private static let kernel=makeKernel()
    static var available:Bool{kernel != nil}
    static func apply(_ image:CIImage,anchors:[BodyShapeAnchor])throws->CIImage{
        let active=Array(anchors.filter{abs($0.amount)>0.0001}.prefix(maximumAnchors))
        guard !active.isEmpty else{return image}
        guard let kernel else{throw PhotoEngineError.render}
        let r=image.extent,short=min(r.width,r.height)
        var args:[Any]=[],padding:CGFloat=3
        for a in active{
            let rx=max(1,min(0.6,max(0.015,a.rx))*short)
            let ry=max(1,min(0.6,max(0.015,a.ry))*short)
            let amount=min(1,max(-1,a.amount))
            // Conservative bounds to prevent folding and keep geometry natural.
            let horizontal=amount*(a.part == .chest ? 0.31:0.30)
            let vertical=a.part == .chest ? amount*0.22:0.0
            args.append(CIVector(x:r.minX+a.x*r.width,y:r.minY+a.y*r.height,z:rx,w:ry))
            args.append(CIVector(x:cos(a.angle),y:sin(a.angle),z:horizontal,w:vertical))
            padding+=max(rx,ry)*CGFloat(max(abs(horizontal),abs(vertical)))
        }
        for _ in active.count..<maximumAnchors{
            args.append(CIVector(x:0,y:0,z:1,w:1))
            args.append(CIVector(x:1,y:0,z:0,w:0))
        }
        let margin=padding
        guard let result=kernel.apply(extent:r,roiCallback:{_,rect in rect.insetBy(dx:-margin,dy:-margin).intersection(r)},image:image.clampedToExtent(),arguments:args) else{throw PhotoEngineError.render}
        return result.cropped(to:r)
    }

    static func manual(_ part:BodyShapePart,x:Double,y:Double,radius:Double,amount:Double)->BodyShapeAnchor{
        let radius=min(0.45,max(0.03,radius))
        let aspect:Double
        switch part{
        case .arms,.legs:aspect=1.65
        case .shoulders,.waist,.hips:aspect=0.75
        case .neck:aspect=0.90
        default:aspect=1.0
        }
        return BodyShapeAnchor(part:part,x:x,y:y,rx:radius,ry:min(0.6,radius*aspect),angle:0,amount:amount)
    }

    static func detect(_ data:Data)throws->[BodyShapeAnchor]{
        let sample=IntelligentPhotoEngine.resize(try IntelligentPhotoEngine.image(data),limit:900)
        let req=VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cgImage:try IntelligentPhotoEngine.cgImage(sample),options:[:]).perform([req])
        let observations=req.results ?? []
        let possible=observations.compactMap{try? $0.recognizedPoints(.all)}
        guard let points=possible.max(by:{a,b in a.values.filter{$0.confidence>0.35}.count < b.values.filter{$0.confidence>0.35}.count}) else{return []}
        let width=sample.extent.width,height=sample.extent.height,short=min(width,height)
        func point(_ j:VNHumanBodyPoseObservation.JointName)->CGPoint?{
            guard let p=points[j],p.confidence>=0.35 else{return nil}
            return CGPoint(x:p.location.x*width,y:p.location.y*height)
        }
        func midpoint(_ a:CGPoint,_ b:CGPoint)->CGPoint{CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)}
        func distance(_ a:CGPoint,_ b:CGPoint)->CGFloat{hypot(a.x-b.x,a.y-b.y)}
        var anchors:[BodyShapeAnchor]=[]
        func add(_ part:BodyShapePart,_ c:CGPoint,_ rx:CGFloat,_ ry:CGFloat,_ angle:CGFloat=0){
            guard c.x>0,c.x<width,c.y>0,c.y<height,rx>=3,ry>=3 else{return}
            anchors.append(BodyShapeAnchor(part:part,x:c.x/width,y:c.y/height,rx:min(0.55,max(0.025,rx/short)),ry:min(0.55,max(0.025,ry/short)),angle:angle))
        }
        let ls=point(.leftShoulder),rs=point(.rightShoulder),lh=point(.leftHip),rh=point(.rightHip)
        let span:CGFloat
        if let ls,let rs{span=max(short*0.055,distance(ls,rs))}
        else{span=short*0.15}
        if let ls,let rs{
            let center=midpoint(ls,rs),a=atan2(rs.y-ls.y,rs.x-ls.x)
            let ux=cos(a),uy=sin(a)
            // Orient the shoulder-normal towards hips (or lower image).
            var dx = -uy,dy=ux
            if let lh,let rh{
                let hips=midpoint(lh,rh)
                if dx*(hips.x-center.x)+dy*(hips.y-center.y)<0{dx = -dx;dy = -dy}
            }else if dy>0{dx = -dx;dy = -dy}
            func below(_ d:CGFloat)->CGPoint{CGPoint(x:center.x+dx*d,y:center.y+dy*d)}
            add(.shoulders,center,span*0.86,span*0.37,a)
            add(.chest,below(span*0.34),span*0.69,span*0.52,a)
            if let lh,let rh{
                let hips=midpoint(lh,rh)
                let waist=CGPoint(x:center.x*0.33+hips.x*0.67,y:center.y*0.33+hips.y*0.67)
                add(.waist,waist,span*0.72,span*0.50,a)
                add(.hips,hips,max(span*0.65,distance(lh,rh)*0.9),span*0.57,a)
            }
            if let neck=point(.neck){add(.neck,neck,span*0.32,span*0.23,a)}
        }
        typealias J=VNHumanBodyPoseObservation.JointName
        let limbs:[(BodyShapePart,J,J,J)]=[(.arms,.leftShoulder,.leftElbow,.leftWrist),(.arms,.rightShoulder,.rightElbow,.rightWrist),(.legs,.leftHip,.leftKnee,.leftAnkle),(.legs,.rightHip,.rightKnee,.rightAnkle)]
        for (part,start,mid,end) in limbs{
            // Two limb segments are preferable to one wide ellipse on bent limbs.
            // Limit total anchors, and use the most visible segment if both exist.
            let p=point(start),q=point(mid),z=point(end)
            let segments=[(p,q),(q,z)].compactMap{pair -> (CGPoint,CGPoint)? in
                if let a=pair.0,let b=pair.1{return (a,b)};return nil
            }
            if let segment=segments.max(by:{distance($0.0,$0.1)<distance($1.0,$1.1)}){
                let a=segment.0,b=segment.1,length=distance(a,b)
                add(part,midpoint(a,b),span*(part == .legs ? 0.41:0.27),max(length*0.74,span*0.25),atan2(b.y-a.y,b.x-a.x)+CGFloat.pi/2)
            }
        }
        for joint in [J.leftWrist,J.rightWrist]{
            if let wrist=point(joint){add(.hands,wrist,span*0.23,span*0.28)}
        }
        return Array(anchors.prefix(maximumAnchors))
    }
}
