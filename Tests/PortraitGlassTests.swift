import XCTest
import CoreImage
import UIKit
@testable import ViePNPhoto

final class PortraitGlassTests:XCTestCase {
    func testGlareSuppressionChangesBrightNotDark()throws{
        let bright=CIImage(color:CIColor(red:0.91,green:0.91,blue:0.91)).cropped(to:CGRect(x:0,y:0,width:128,height:128))
        let dark=CIImage(color:CIColor(red:0.15,green:0.15,blue:0.15)).cropped(to:bright.extent)
        let b=try IntelligentPhotoEngine.inspect(bright),d=try IntelligentPhotoEngine.inspect(dark)
        XCTAssertLessThan(try IntelligentPhotoEngine.inspect(PortraitGlassEngine.suppress(bright,amount:1)).median,b.median-0.01)
        XCTAssertEqual(try IntelligentPhotoEngine.inspect(PortraitGlassEngine.suppress(dark,amount:1)).median,d.median,accuracy:0.015)
    }
    func testSelectedGlassRegion()throws{
        let im=CIImage(color:CIColor(red:0.94,green:0.94,blue:0.94)).cropped(to:CGRect(x:0,y:0,width:200,height:200))
        let result=PortraitGlassEngine.apply(im,regions:[],spots:[GlassSpot(x:0.5,y:0.5,radius:0.25)])
        let center=CGRect(x:90,y:90,width:20,height:20),corner=CGRect(x:0,y:0,width:20,height:20)
        XCTAssertLessThan(try IntelligentPhotoEngine.inspect(result.cropped(to:center)).median,try IntelligentPhotoEngine.inspect(im.cropped(to:center)).median-0.01)
        XCTAssertEqual(try IntelligentPhotoEngine.inspect(result.cropped(to:corner)).median,try IntelligentPhotoEngine.inspect(im.cropped(to:corner)).median,accuracy:0.01)
    }
    func testActualFaceParsing()throws{
        XCTAssertTrue(PortraitGlassEngine.available)
        let url=try XCTUnwrap(Bundle(for:Self.self).url(forResource:"astronaut",withExtension:"png",subdirectory:"Fixtures"))
        let source=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        let map=try PortraitGlassEngine.parse(source.cropped(to:CGRect(x:120,y:245,width:180,height:180)))
        XCTAssertEqual(map.bytes.count,map.width*map.height)
        XCTAssertTrue(map.bytes.allSatisfy{$0<=18})
        XCTAssertTrue(map.bytes.contains(1))
    }
}
