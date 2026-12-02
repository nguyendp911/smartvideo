import XCTest
import CoreImage
@testable import ViePNPhoto

final class PortraitExposureGuardTests:XCTestCase{
    func testLimitsNewHighlightClipping()throws{
        XCTAssertTrue(PortraitExposureGuard.available)
        let r=CGRect(x:0,y:0,width:128,height:128)
        let source=CIImage(color:CIColor(red:0.78,green:0.48,blue:0.40)).cropped(to:r)
        let blown=source.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:1.5])
        let result=PortraitExposureGuard.apply(source:source,edited:blown)
        let pixels=try IntelligentPhotoEngine.sampleRGB(IntelligentPhotoEngine.cgImage(result))
        XCTAssertLessThan(pixels[0],UInt8(250))
        XCTAssertEqual(result.extent,r)
    }
    func testUnchangedPixelsRemainUnchanged()throws{
        let r=CGRect(x:0,y:0,width:64,height:64)
        let source=CIImage(color:CIColor(red:0.65,green:0.35,blue:0.2)).cropped(to:r)
        let result=PortraitExposureGuard.apply(source:source,edited:source)
        XCTAssertLessThan(try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(source),IntelligentPhotoEngine.cgImage(result)),0.005)
    }
}
