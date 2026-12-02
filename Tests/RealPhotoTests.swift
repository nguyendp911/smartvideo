import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class RealPhotoTests:XCTestCase {
    private func fixture(_ name:String,_ ext:String)throws->CIImage {
        let url=try XCTUnwrap(Bundle(for:Self.self).url(forResource:name,withExtension:ext,subdirectory:"Fixtures"))
        return try IntelligentPhotoEngine.image(Data(contentsOf:url))
    }
    private func attach(_ im:CIImage,_ name:String)throws{
        let attachment=XCTAttachment(image:UIImage(cgImage:try IntelligentPhotoEngine.cgImage(im)))
        attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
    }
    func testActualPhotographs() throws {
        for (name,ext) in [("astronaut","png"),("rocket","jpg")] {
            let ref=try fixture(name,ext)
            let input=ref.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:-1.0]).applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:0.76])
            let data=try XCTUnwrap(UIImage(cgImage:try IntelligentPhotoEngine.cgImage(input)).pngData())
            let plan=try IntelligentPhotoEngine.analyze(data)
            let out=try IntelligentPhotoEngine.processed(try IntelligentPhotoEngine.image(data),settings:plan.settings,faces:plan.faces,strength:1)
            try attach(ref,name+"-reference")
            try attach(input,name+"-degraded-input")
            try attach(out,name+"-actual-auto-output")
            XCTAssertEqual(out.extent.size,input.extent.size)
            XCTAssertLessThanOrEqual(plan.after.clippedLight,plan.before.clippedLight+0.025)
            let originalCG=try IntelligentPhotoEngine.cgImage(input),outputCG=try IntelligentPhotoEngine.cgImage(out)
            let delta=try IntelligentPhotoEngine.pixelDifference(originalCG,outputCG)
            print("REAL_PHOTO \(name): RGB delta=\(delta), median \(plan.before.median) -> \(plan.after.median), aesthetics \(String(describing:plan.aestheticBefore)) -> \(String(describing:plan.aestheticAfter))")
            if plan.accepted{XCTAssertGreaterThan(delta,0.008)}
        }
    }
    func testLocalFinishDoesNotCrushUniformWhite()throws{
        let im=CIImage(color:CIColor(red:0.92,green:0.92,blue:0.92)).cropped(to:CGRect(x:0,y:0,width:120,height:120))
        let out=ProfessionalAutoFinish.apply(im,AutoFinish(localContrast:0.5,detail:0.2,denoise:0,castR:0,castB:0))
        XCTAssertEqual(try IntelligentPhotoEngine.inspect(out).median,try IntelligentPhotoEngine.inspect(im).median,accuracy:0.015)
    }
}
