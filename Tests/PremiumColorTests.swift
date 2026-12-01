import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class PremiumColorTests:XCTestCase {
    private func fixture()->CIImage {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let im=UIGraphicsImageRenderer(size:CGSize(width:240,height:160),format:format).image{c in
            UIColor(red:0.25,green:0.41,blue:0.62,alpha:1).setFill();c.fill(CGRect(x:0,y:0,width:240,height:160))
            UIColor(red:0.58,green:0.43,blue:0.34,alpha:1).setFill();c.fill(CGRect(x:25,y:25,width:90,height:110))
            UIColor(red:0.24,green:0.49,blue:0.29,alpha:1).setFill();c.fill(CGRect(x:130,y:70,width:90,height:80))
        }
        return CIImage(cgImage:im.cgImage!)
    }
    func testAllLooksProduceDistinctRenderedPixels() throws {
        let source=fixture(),original=try IntelligentPhotoEngine.cgImage(source)
        var renders:[CGImage]=[]
        for look in PremiumLook.allCases{
            let result=try IntelligentPhotoEngine.cgImage(PremiumColorStudio.apply(source,PremiumGrade(look:look,amount:1)))
            XCTAssertEqual(result.width,original.width)
            XCTAssertGreaterThan(try IntelligentPhotoEngine.pixelDifference(original,result),0.003,look.title)
            for previous in renders{XCTAssertGreaterThan(try IntelligentPhotoEngine.pixelDifference(previous,result),0.001,look.title)}
            renders.append(result)
            let attachment=XCTAttachment(image:UIImage(cgImage:result));attachment.name=look.title;attachment.lifetime = .keepAlways;add(attachment)
        }
    }
    func testZeroAmountIsIdentity() throws {
        let source=fixture(),a=try IntelligentPhotoEngine.cgImage(source)
        let b=try IntelligentPhotoEngine.cgImage(PremiumColorStudio.apply(source,PremiumGrade(look:.cinematic,amount:0)))
        XCTAssertEqual(try IntelligentPhotoEngine.pixelDifference(a,b),0)
    }
    func testMonochromeActuallyRemovesChroma() throws {
        let result=PremiumColorStudio.apply(fixture(),PremiumGrade(look:.monochrome,amount:1))
        XCTAssertLessThan(try IntelligentPhotoEngine.inspect(result).saturation,0.015)
    }
}
