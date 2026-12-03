import Foundation
import CoreML
import CoreGraphics
import UIKit
import CoreImage

enum NeuralRestoration {
    static var available:Bool { Bundle.main.url(forResource:"RealESRGAN",withExtension:"mlmodelc",subdirectory:"NeuralAssets") != nil }
    static func model() throws -> MLModel {
        guard let url=Bundle.main.url(forResource:"RealESRGAN",withExtension:"mlmodelc",subdirectory:"NeuralAssets") else { throw PhotoEngineError.modelUnavailable }
        let config=MLModelConfiguration(); config.computeUnits = .all
        return try MLModel(contentsOf:url,configuration:config)
    }

    static func bytes(_ cg:CGImage) throws -> [UInt8] {
        var bytes=[UInt8](repeating:0,count:cg.width*cg.height*4)
        let ok=bytes.withUnsafeMutableBytes { p -> Bool in
            guard let c=CGContext(data:p.baseAddress,width:cg.width,height:cg.height,bitsPerComponent:8,bytesPerRow:cg.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.draw(cg,in:CGRect(x:0,y:0,width:cg.width,height:cg.height));return true
        }
        guard ok else{throw PhotoEngineError.render};return bytes
    }
    private static func offset(_ strides:[Int],_ c:Int,_ y:Int,_ x:Int)->Int { c*strides[1]+y*strides[2]+x*strides[3] }
    private static func set(_ a:MLMultiArray,_ i:Int,_ x:Float) {
        switch a.dataType {
        case .float16:a.dataPointer.assumingMemoryBound(to:Float16.self)[i]=Float16(x)
        case .float32:a.dataPointer.assumingMemoryBound(to:Float.self)[i]=x
        case .double:a.dataPointer.assumingMemoryBound(to:Double.self)[i]=Double(x)
        default:break
        }
    }
    private static func get(_ a:MLMultiArray,_ i:Int)->Float {
        switch a.dataType {
        case .float16:return Float(a.dataPointer.assumingMemoryBound(to:Float16.self)[i])
        case .float32:return a.dataPointer.assumingMemoryBound(to:Float.self)[i]
        case .double:return Float(a.dataPointer.assumingMemoryBound(to:Double.self)[i])
        default:return 0
        }
    }
    static func maximumPixels(memory:UInt64=ProcessInfo.processInfo.physicalMemory)->Int {
        // Output canvas cap, not an input-edge cap. Keep headroom for iOS and the neural model.
        if memory >= 7_500_000_000 {return 64_000_000}
        if memory >= 5_500_000_000 {return 40_000_000}
        if memory >= 3_500_000_000 {return 24_000_000}
        return 16_000_000
    }
    static func upscale(_ cg:CGImage,scale:Int=4) throws -> CGImage {
        let w=cg.width,h=cg.height
        guard [1,2,4].contains(scale),w>0,h>0,w*h*scale*scale<=maximumPixels(),w*scale<=16384,h*scale<=16384 else {throw PhotoEngineError.modelTooLarge}
        let model=try model(), desc=model.modelDescription
        guard let pair=desc.inputDescriptionsByName.first(where:{$0.value.type == .multiArray}),
              let constraint=pair.value.multiArrayConstraint else{throw PhotoEngineError.modelInput}
        let shape=constraint.shape.map(\.intValue)
        guard shape.count==4,shape[0]==1,shape[1]==3,shape[2]==shape[3],shape[2]>=32,shape[2]<=512,
              [.float16,.float32,.double].contains(constraint.dataType) else {throw PhotoEngineError.modelInput}
        let tile=shape[2],pad=min(32,tile/4),core=tile-2*pad,down=4/scale
        let ax=NeuralTileBlend.Axis(length:w,core:core,overlap:min(32,core/4))
        let ay=NeuralTileBlend.Axis(length:h,core:core,overlap:min(32,core/4))
        let inputBytes=try bytes(cg),ow=w*scale,oh=h*scale
        var output=[UInt8](repeating:255,count:ow*oh*4)
        for (j,y) in ay.starts.enumerated() { for (i,x) in ax.starts.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let input=try MLMultiArray(shape:constraint.shape,dataType:constraint.dataType), strides=input.strides.map(\.intValue)
                for iy in 0..<tile {for ix in 0..<tile {
                    let sx=min(w-1,max(0,x+ix-pad)),sy=min(h-1,max(0,y+iy-pad)),idx=(sy*w+sx)*4
                    for c in 0..<3 {set(input,offset(strides,c,iy,ix),Float(inputBytes[idx+c])/255)}
                }}
                let provider=try MLDictionaryFeatureProvider(dictionary:[pair.key:MLFeatureValue(multiArray:input)])
                let prediction=try model.prediction(from:provider)
                guard let name=prediction.featureNames.first(where:{prediction.featureValue(for:$0)?.type == .multiArray}),
                      let result=prediction.featureValue(for:name)?.multiArrayValue,
                      result.shape.map(\.intValue)==[1,3,tile*4,tile*4],
                      [.float16,.float32,.double].contains(result.dataType) else{throw PhotoEngineError.modelInput}
                let st=result.strides.map(\.intValue)
                for py in 0..<(ay.count(j)*scale) {for px in 0..<(ax.count(i)*scale) {
                    let wx=ax.weights(index:i,local:px,scale:scale),wy=ay.weights(index:j,local:py,scale:scale)
                    let weight=wx.weight*wy.weight,prior=NeuralTileBlend.prior(x:wx,y:wy)
                    let idx=((y*scale+py)*ow+x*scale+px)*4
                    for c in 0..<3 {
                        var sum:Float=0
                        for dy in 0..<down {for dx in 0..<down {let v=get(result,offset(st,c,py*down+dy+pad*4,px*down+dx+pad*4));sum += v.isFinite ? v:0}}
                        let value=sum/Float(down*down)
                        output[idx+c]=NeuralTileBlend.merge(output[idx+c],value*255,weight:weight,prior:prior)
                    }
                }}
            }
        }}
        return try makeImage(output,width:ow,height:oh)
    }
    static func makeImage(_ pixels:[UInt8],width:Int,height:Int)throws->CGImage{
        guard pixels.count==width*height*4,
              let provider=CGDataProvider(data:Data(pixels) as CFData),
              let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue).union(.byteOrder32Big),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else{throw PhotoEngineError.render}
        return image
    }
}
