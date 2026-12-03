import Foundation
import CoreML
import CoreImage
import CoreGraphics
import UIKit

enum Neural8KEngine {
    static var available:Bool{NeuralRestoration.available && NeuralRegionEngine.available("DeJPEG")}
    private static let side=512
    private static let pad=48
    // 1x RealPLKSR, not a smoothing filter. Inference stays on the original grid.
    static func deJPEG(_ cg:CGImage,amount:Double=0.78)throws->CGImage{
        let w=cg.width,h=cg.height
        guard w>0,h>0,w*h<=NeuralRestoration.maximumPixels() else{throw PhotoEngineError.modelTooLarge}
        let model=try NeuralRegionEngine.model("DeJPEG")
        let description=model.modelDescription
        guard let input=description.inputDescriptionsByName["image"]?.imageConstraint,
              input.pixelsWide==side,input.pixelsHigh==side,
              let output=description.outputDescriptionsByName["upscaled"]?.imageConstraint,
              output.pixelsWide==side,output.pixelsHigh==side else{throw PhotoEngineError.modelInput}
        let original=try NeuralRestoration.bytes(cg)
        let core=side-pad*2
        let ax=NeuralTileBlend.Axis(length:w,core:core,overlap:64)
        let ay=NeuralTileBlend.Axis(length:h,core:core,overlap:64)
        var canvas=[UInt8](repeating:255,count:w*h*4)
        let mix=Float(min(1,max(0,amount)))
        for (j,y) in ay.starts.enumerated(){for (i,x) in ax.starts.enumerated(){
            try Task.checkCancellation()
            try autoreleasepool {
                var tile=[UInt8](repeating:255,count:side*side*4)
                for py in 0..<side{for px in 0..<side{
                    let sx=min(w-1,max(0,x+px-pad)),sy=min(h-1,max(0,y+py-pad))
                    let src=(sy*w+sx)*4,dst=(py*side+px)*4
                    tile[dst]=original[src];tile[dst+1]=original[src+1];tile[dst+2]=original[src+2]
                }}
                let image=try NeuralRestoration.makeImage(tile,width:side,height:side)
                let feature=try MLFeatureValue(cgImage:image,pixelsWide:side,pixelsHigh:side,pixelFormatType:kCVPixelFormatType_32BGRA,options:nil)
                let provider=try MLDictionaryFeatureProvider(dictionary:["image":feature])
                let result=try model.prediction(from:provider)
                guard let buffer=result.featureValue(for:"upscaled")?.imageBufferValue else{throw PhotoEngineError.modelInput}
                let restored=try NeuralRestoration.bytes(IntelligentPhotoEngine.cgImage(CIImage(cvPixelBuffer:buffer)))
                guard restored.count==tile.count else{throw PhotoEngineError.modelInput}
                for py in 0..<ay.count(j){for px in 0..<ax.count(i){
                    let wx=ax.weights(index:i,local:px,scale:1),wy=ay.weights(index:j,local:py,scale:1)
                    let weight=wx.weight*wy.weight,prior=NeuralTileBlend.prior(x:wx,y:wy)
                    let dst=((y+py)*w+x+px)*4,src=((py+pad)*side+px+pad)*4
                    for c in 0..<3{
                        // Partial source blending limits hallucinated details and preserves identity.
                        let value=Float(original[dst+c])*(1-mix)+Float(restored[src+c])*mix
                        canvas[dst+c]=NeuralTileBlend.merge(canvas[dst+c],value,weight:weight,prior:prior)
                    }
                }}
            }
        }}
        return try NeuralRestoration.makeImage(canvas,width:w,height:h)
    }
    static func targetDimensions(width:Int,height:Int,longEdge:Int)->(width:Int,height:Int){
        let ratio=Double(longEdge)/Double(max(1,max(width,height)))
        return (max(1,Int((Double(width)*ratio).rounded())),max(1,Int((Double(height)*ratio).rounded())))
    }
    static func scaleImage(_ image:CIImage,width:Int,height:Int)->CIImage{
        let r=image.extent,s=CGFloat(height)/r.height,a=CGFloat(width)/r.width/s
        return image.transformed(by:CGAffineTransform(translationX:-r.minX,y:-r.minY))
            .applyingFilter("CILanczosScaleTransform",parameters:[kCIInputScaleKey:s,kCIInputAspectRatioKey:a])
            .cropped(to:CGRect(x:0,y:0,width:width,height:height))
    }
    static func upscale(_ cg:CGImage,scale:Int,targetEdge:Int?=nil)throws->CGImage{
        guard let edge=targetEdge else{return try NeuralRestoration.upscale(cg,scale:scale)}
        let dims=targetDimensions(width:cg.width,height:cg.height,longEdge:edge)
        guard dims.width*dims.height<=NeuralRestoration.maximumPixels() else{throw PhotoEngineError.modelTooLarge}
        let native=max(cg.width,cg.height)
        // Use neural 4x for small originals, 2x for medium originals, 1x for
        // large inputs. Keep intermediate canvas within the memory budget.
        let factor=native<=edge/2 ? 4:native<=edge ? 2:1
        let working=IntelligentPhotoEngine.resize(CIImage(cgImage:cg),limit:max(1,edge/factor))
        let input=try IntelligentPhotoEngine.cgImage(working)
        let enhanced=try NeuralRestoration.upscale(input,scale:factor)
        if enhanced.width==dims.width && enhanced.height==dims.height{return enhanced}
        return try IntelligentPhotoEngine.cgImage(scaleImage(CIImage(cgImage:enhanced),width:dims.width,height:dims.height))
    }
}
