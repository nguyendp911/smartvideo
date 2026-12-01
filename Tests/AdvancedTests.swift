import XCTest
import CoreImage
import UIKit
@testable import ViePNPhoto

final class AdvancedTests:XCTestCase {
    func testCrop() {
        let im=CIImage(color:.white).cropped(to:CGRect(x:0,y:0,width:400,height:300))
        let out=AdvancedPhotoEngine.compose(im,angle:0,ratio:1)
        XCTAssertEqual(out.extent.size,CGSize(width:300,height:300))
    }
    func testExportUsesCrop() throws {
        let im=UIGraphicsImageRenderer(size:CGSize(width:80,height:60)).image{c in UIColor.gray.setFill(); c.fill(CGRect(x:0,y:0,width:80,height:60))}
        let data=try XCTUnwrap(im.jpegData(compressionQuality:0.95))
        var settings=PhotoSettings();settings.cropRatio=1
        let url=try IntelligentPhotoEngine.export(data,settings:settings,faces:[],strength:1,format:"PNG",limit:10000,quality:1)
        defer{try? FileManager.default.removeItem(at:url)}
        let result=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        XCTAssertEqual(result.extent.width,result.extent.height)
    }
    func testStyleRequiresExamples() {
        let m=PhotoMetrics(median:0.4,low:0.1,high:0.8,clippedDark:0,clippedLight:0,saturation:0.2,neutralRedBlue:0,neutralGreen:0,neutralCoverage:0,detail:0.1)
        let p=PhotoPlan(settings:PhotoSettings(),faces:[],scene:"Test",before:m,after:m,summary:[],accepted:true)
        XCTAssertNil(PersonalStyle.suggest(plan:p,examples:[]))
    }
    func testSkyModelBundledAndPredicts() throws {
        XCTAssertTrue(NeuralRegionEngine.available("SkySegSmall"))
        let im=CIImage(color:CIColor(red:0.2,green:0.6,blue:0.9)).cropped(to:CGRect(x:0,y:0,width:120,height:80))
        let mask=try NeuralRegionEngine.skyMask(im)
        XCTAssertEqual(mask.extent,im.extent)
        _ = try IntelligentPhotoEngine.cgImage(mask)
    }
    func testLaMaBundledContract() throws {
        XCTAssertTrue(NeuralRegionEngine.available("LaMa"))
        let model=try NeuralRegionEngine.model("LaMa")
        XCTAssertEqual(model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint?.pixelsWide,800)
        XCTAssertEqual(model.modelDescription.inputDescriptionsByName["mask"]?.imageConstraint?.pixelsWide,800)
        XCTAssertEqual(model.modelDescription.outputDescriptionsByName["output"]?.imageConstraint?.pixelsWide,800)
    }
    func testLaMaInference() throws {
        let base=CIImage(color:CIColor(red:0.25,green:0.5,blue:0.7)).cropped(to:CGRect(x:0,y:0,width:128,height:128))
        let spot=CIImage(color:.white).cropped(to:CGRect(x:59,y:59,width:10,height:10)).composited(over:base)
        let output=try NeuralRegionEngine.erase(spot,spots:[RemovalSpot(x:0.5,y:0.5,radius:0.09)])
        XCTAssertEqual(output.extent,spot.extent)
        _ = try IntelligentPhotoEngine.cgImage(output)
    }
    func testModelBundledAndPredicts() throws {
        XCTAssertTrue(NeuralRestoration.available)
        let cg=try IntelligentPhotoEngine.cgImage(CIImage(color:CIColor(red:0.4,green:0.5,blue:0.6)).cropped(to:CGRect(x:0,y:0,width:24,height:20)))
        let out=try NeuralRestoration.upscale(cg)
        XCTAssertEqual(out.width,96);XCTAssertEqual(out.height,80)
        for scale in [1,2] {let result=try NeuralRestoration.upscale(cg,scale:scale);XCTAssertEqual(result.width,24*scale);XCTAssertEqual(result.height,20*scale)}
    }
}
