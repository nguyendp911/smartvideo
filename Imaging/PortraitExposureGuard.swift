import CoreImage
import Foundation

/// Limit newly introduced channel clipping relative to original pixels, using
/// a smooth shoulder in perceptual RGB and a shared blend factor to preserve hue.
enum PortraitExposureGuard {
    private static let kernel=CIColorKernel(source:"""
        kernel vec4 portraitExposure(__sample src, __sample dst) {
            float a=src.a;
            vec3 o=clamp(src.rgb/max(a,0.00001),0.0,1.0);
            vec3 e=max(dst.rgb/max(dst.a,0.00001),vec3(0.0));
            vec3 p=pow(o,vec3(0.454545));
            vec3 q=pow(e,vec3(0.454545));
            float peak=max(p.r,max(p.g,p.b));
            float outPeak=max(q.r,max(q.g,q.b));
            float budget=0.11*(1.0-0.85*smoothstep(0.45,0.95,peak));
            float allowed=peak+budget*(1.0-smoothstep(0.94,1.0,peak));
            float gain=max(0.000001,outPeak-peak);
            float t=outPeak>allowed ? clamp((allowed-peak)/gain,0.0,1.0):1.0;
            vec3 result=mix(p,q,t);
            return vec4(pow(clamp(result,0.0,1.0),vec3(2.2))*a,a);
        }
        """)
    static var available:Bool{kernel != nil}
    static func apply(source:CIImage,edited:CIImage)->CIImage{
        guard let kernel else{return source}
        return kernel.apply(extent:source.extent,arguments:[source,edited])?.cropped(to:source.extent) ?? source
    }
}
