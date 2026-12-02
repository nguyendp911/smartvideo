import XCTest
import UIKit
import CoreImage
import ImageIO
@testable import ViePNPhoto

final class NaturalDetailExportTests:XCTestCase {
    private func fixture()->CIImage{
        let fmt=UIGraphicsImageRendererFormat();fmt.scale=1
        let ui=UIGraphicsImageRenderer(size:CGSize(width:512,height:384),format:fmt).image{ctx in
            UIColor(red:0.71,green:0.49,blue:0.42,alpha:1).setFill()
            ctx.fill(CGRect(x:0,y:0,width:512,height:384))
            for y in 0..<192{for x in 0..<256{
                let d:CGFloat=(x+y)%2==0 ? 0.035:0
                UIColor(red:0.71+d,green:0.49+d,blue:0.42+d,alpha:1).setFill()
                ctx.fill(CGRect(x:x*2,y:y*2,width:2,height:2))
            }}
        }
        return CIImage(cgImage:ui.cgImage!)
    }
    private func nativeContrast(_ im:CIImage)throws->Double{
        let a=try IntelligentPhotoEngine.inspect(im.cropped(to:CGRect(x:100,y:100,width:2,height:2))).median
        let b=try IntelligentPhotoEngine.inspect(im.cropped(to:CGRect(x:102,y:100,width:2,height:2))).median
        return abs(a-b)
    }
    func testNativePixelDetailRetention()throws{
        XCTAssertTrue(NaturalDetailGuard.available)
        let source=fixture()
        let blurred=source.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:2.2]).cropped(to:source.extent)
        let grade=blurred.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:0.15])
        let out=NaturalDetailGuard.apply(original:source,graded:grade,amount:0.82)
        XCTAssertGreaterThan(try nativeContrast(out),try nativeContrast(grade)+0.008)
        XCTAssertGreaterThan(try nativeContrast(out),try nativeContrast(source)*0.50)
        XCTAssertEqual(out.extent,source.extent)
        let same=NaturalDetailGuard.apply(original:source,graded:source,amount:0.82)
        XCTAssertEqual(try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(source),IntelligentPhotoEngine.cgImage(same)),0,accuracy:0.001)
    }
    func testActualPNG16Export()throws{
        let im=fixture()
        let data=try XCTUnwrap(UIImage(cgImage:try IntelligentPhotoEngine.cgImage(im)).pngData())
        var s=PhotoSettings();s.naturalPortrait=true;s.exposure=0.10
        let url=try IntelligentPhotoEngine.export(data,settings:s,faces:[],strength:1,format:"PNG16",limit:100000,quality:1)
        defer{try? FileManager.default.removeItem(at:url)}
        let input=try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL,nil))
        let properties=try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(input,0,nil) as? [String:Any])
        XCTAssertEqual((properties[kCGImagePropertyDepth as String] as? NSNumber)?.intValue,16)
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,512)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,384)
        let result=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        XCTAssertGreaterThan(try nativeContrast(result),try nativeContrast(im)*0.65)
        let attachment=XCTAttachment(contentsOfFile:url)
        attachment.name="Actual-16bit-export";attachment.lifetime = .keepAlways;add(attachment)
    }
}
