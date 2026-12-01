import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class AdaptiveAutoTests:XCTestCase {
    private func solid(_ x:CGFloat)->CIImage {CIImage(color:CIColor(red:x,green:x,blue:x)).cropped(to:CGRect(x:0,y:0,width:96,height:96))}
    func testAdaptiveToneLiftsDarkAndProtectsWhite() throws {
        let p=AdaptiveTone(lift:0.24,shoulder:0.09,contrast:0,color:0)
        let dark=solid(0.2),white=solid(0.95)
        let a=try IntelligentPhotoEngine.inspect(dark)
        let b=try IntelligentPhotoEngine.inspect(AdaptiveAutoEngine.tone(dark,p))
        XCTAssertGreaterThan(b.median,a.median+0.04)
        let c=try IntelligentPhotoEngine.inspect(white)
        let d=try IntelligentPhotoEngine.inspect(AdaptiveAutoEngine.tone(white,p))
        XCTAssertLessThanOrEqual(d.clippedLight,c.clippedLight+0.01)
        XCTAssertLessThan(d.median,c.median+0.01)
    }
    func testAutomaticRegionUsesOnlyMask() throws {
        let rect=CGRect(x:0,y:0,width:128,height:128)
        let source=CIImage(color:CIColor(red:0.22,green:0.22,blue:0.22)).cropped(to:rect)
        let mask=CIImage(color:.white).cropped(to:CGRect(x:0,y:0,width:64,height:128)).composited(over:CIImage(color:.black).cropped(to:rect))
        let png=try XCTUnwrap(UIImage(cgImage:IntelligentPhotoEngine.cgImage(mask)).pngData())
        let result=AdaptiveAutoEngine.applyRegions(source,[AutoRegionEdit(kind:.subject,mask:png,lift:0.24,shoulder:0,color:0)])
        let left=try IntelligentPhotoEngine.inspect(result.cropped(to:CGRect(x:8,y:12,width:40,height:80)))
        let right=try IntelligentPhotoEngine.inspect(result.cropped(to:CGRect(x:80,y:12,width:40,height:80)))
        let before=try IntelligentPhotoEngine.inspect(source)
        XCTAssertGreaterThan(left.median,before.median+0.04)
        XCTAssertEqual(right.median,before.median,accuracy:0.01)
    }
    func testBacklightHasMeaningfulImprovement() throws {
        let renderer=UIGraphicsImageRenderer(size:CGSize(width:240,height:160))
        let image=renderer.image{c in
            UIColor(white:0.88,alpha:1).setFill();c.fill(CGRect(x:0,y:0,width:240,height:160))
            UIColor(red:0.15,green:0.19,blue:0.23,alpha:1).setFill();c.fill(CGRect(x:0,y:65,width:240,height:95))
        }
        let data=try XCTUnwrap(image.jpegData(compressionQuality:1))
        let p=try IntelligentPhotoEngine.analyze(data)
        XCTAssertTrue(p.accepted)
        XCTAssertGreaterThan(p.after.median,p.before.median+0.025)
        XCTAssertLessThanOrEqual(p.after.clippedLight,p.before.clippedLight+0.012)
        let result=try IntelligentPhotoEngine.preview(data,settings:p.settings,faces:p.faces,strength:1)
        let a=XCTAttachment(image:image);a.name="Backlit-before";a.lifetime = .keepAlways;add(a)
        let b=XCTAttachment(image:result);b.name="Backlit-after";b.lifetime = .keepAlways;add(b)
    }
}
