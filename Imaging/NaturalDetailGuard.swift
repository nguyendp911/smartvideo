import Foundation
import CoreImage

/// Reconstruct the grade as a smooth correction on the source pixels, rather
/// than replacing source microtexture with a low-frequency beauty result.
/// No hallucinated detail, no synthetic pores, and no additional sharpening.
enum NaturalDetailGuard {
    private static let kernel=CIColorKernel(source:"""
        kernel vec4 preserveDetail(__sample source, __sample graded, __sample sourceLow, __sample gradedLow, float amount) {
            float a=source.a;
            vec3 orig=source.rgb/max(a,0.00001);
            vec3 edit=graded.rgb/max(graded.a,0.00001);
            vec3 lo=sourceLow.rgb/max(sourceLow.a,0.00001);
            vec3 elo=gradedLow.rgb/max(gradedLow.a,0.00001);
            vec3 delta=edit-orig;
            vec3 lowDelta=elo-lo;
            // At strong edges, keep the original pixel-aligned grade instead of
            // spreading low-frequency correction across a lip, lash or hairline.
            float edge=smoothstep(0.018,0.10,length(orig-lo));
            vec3 residual=clamp(lowDelta-delta,vec3(-0.07),vec3(0.07));
            vec3 result=edit+amount*(1.0-0.85*edge)*residual;
            return vec4(clamp(result,0.0,1.0)*a,a);
        }
        """)
    static var available:Bool{kernel != nil}
    static func apply(original:CIImage,graded:CIImage,amount:Double)->CIImage{
        guard amount>0.001,let kernel else{return graded}
        let r=original.extent
        guard r==graded.extent else{return graded}
        // Pixel-scale, not percentage of full image: preserves microcontrast
        // at actual export resolution without a giant blur on large images.
        let radius:CGFloat=2.2
        let a=original.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius]).cropped(to:r)
        let b=graded.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:radius]).cropped(to:r)
        return kernel.apply(extent:r,arguments:[original,graded,a,b,Float(min(1,max(0,amount)))])?.cropped(to:r) ?? graded
    }
}
