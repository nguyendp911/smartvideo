import Foundation
import CoreImage
import UIKit

/// Low-frequency correction with a bounded additive residual; the original
/// high-frequency signal is never replaced by a smoothed image.
enum TexturePreserveEngine {
    private static let kernel=CIColorKernel(source:"""
        kernel vec4 textureRetouch(__sample src, __sample local, __sample broad, float amount) {
            float a=src.a;
            vec3 rgb=src.rgb/max(a,0.00001);
            vec3 lo=local.rgb/max(local.a,0.00001);
            vec3 base=broad.rgb/max(broad.a,0.00001);
            vec3 w=vec3(0.2126,0.7152,0.0722);
            float lum=dot(lo,w);
            float bright=smoothstep(0.45,0.88,lum);
            float dark=smoothstep(0.08,0.22,lum)*(1.0-smoothstep(0.30,0.58,lum));
            float gate=1.0-smoothstep(0.08,0.22,length(lo-base));
            vec3 balance=clamp(base-lo,vec3(-0.045),vec3(0.045))*0.36*gate;
            vec3 delta=amount*(balance+vec3(0.025*dark-0.085*bright));
            // Apply the same low-frequency shift to the unfiltered source. Respect
            // gamut headroom and preserve already-existing pores and fine hairs.
            vec3 out=clamp(rgb+delta,0.0,1.0);
            return vec4(out*a,a);
        }
        """)
    static func retouch(_ im:CIImage,amount:Double,scale:CGFloat)->CIImage {
        guard amount>0.001,let kernel else{return im}
        let r=im.extent
        let radius=max(0.8,scale*0.012)
        let padded=im.clampedToExtent()
        let local=padded.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius]).cropped(to:r)
        let broad=padded.applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius*3.0]).cropped(to:r)
        return kernel.apply(extent:r,arguments:[im,local,broad,Float(min(1,amount))])?.cropped(to:r) ?? im
    }
    static func safeMask(_ raw:CIImage,to rect:CGRect,bounds:CGRect)->CIImage{
        // Erode in the native segmentation resolution before enlargement, then use
        // only a narrow feather. A conservative interior avoids recoloring hair/clothes.
        let eroded=raw.clampedToExtent().applyingFilter("CIMorphologyMinimum",parameters:[kCIInputRadiusKey:1.0]).cropped(to:raw.extent)
        let padded=NeuralRegionEngine.fit(eroded,to:rect).composited(over:CIImage(color:.black).cropped(to:bounds)).cropped(to:bounds)
        return padded.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:max(0.45,min(rect.width,rect.height)*0.0015)]).cropped(to:bounds)
    }
}
