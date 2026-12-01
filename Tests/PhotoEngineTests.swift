import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class PhotoEngineTests: XCTestCase {
    private func sample() throws -> Data {
        let im=UIGraphicsImageRenderer(size:CGSize(width:320,height:240)).image { c in
            UIColor(white:0.19,alpha:1).setFill(); c.fill(CGRect(x:0,y:0,width:320,height:240))
            UIColor(white:0.40,alpha:1).setFill(); c.fill(CGRect(x:80,y:45,width:160,height:150))
        }
        return try XCTUnwrap(im.jpegData(compressionQuality:1))
    }
    func testStrengthZero() {
        var s=PhotoSettings(); s.exposure=0.5; s.contrast=1.2; s.noise=0.3
        XCTAssertEqual(s.scaled(0),PhotoSettings())
    }
    func testAnalysisAndExport() throws {
        let data=try sample()
        let p=try IntelligentPhotoEngine.analyze(data)
        XCTAssertGreaterThanOrEqual(p.after.median,p.before.median)
        if !p.accepted { XCTAssertEqual(p.settings,PhotoSettings()) }
        XCTAssertLessThanOrEqual(p.after.clippedLight,p.before.clippedLight+0.012)
        let url=try IntelligentPhotoEngine.export(data,settings:p.settings,faces:p.faces,strength:1,format:"JPEG",limit:100000,quality:0.95)
        defer { try? FileManager.default.removeItem(at:url) }
        let source=try IntelligentPhotoEngine.image(data), output=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        XCTAssertEqual(source.extent.size,output.extent.size)
    }
    func testRejectsInvalidInput() { XCTAssertThrowsError(try IntelligentPhotoEngine.image(Data([1,2,3]))) }
    func testRejectsDarkeningAnUnderexposedImage() {
        let a=PhotoMetrics(median:0.1882,low:0.1,high:0.4,clippedDark:0,clippedLight:0,saturation:0.1,neutralRedBlue:0,neutralGreen:0,neutralCoverage:0.5,detail:0.1)
        let b=PhotoMetrics(median:0.1686,low:0.1,high:0.4,clippedDark:0,clippedLight:0,saturation:0.1,neutralRedBlue:0,neutralGreen:0,neutralCoverage:0.5,detail:0.1)
        XCTAssertFalse(IntelligentPhotoEngine.acceptable(before:a,after:b,night:false))
        XCTAssertFalse(IntelligentPhotoEngine.acceptable(before:a,after:b,night:true))
    }
    func testNightIsRestrained() {
        let m=PhotoMetrics(median:0.12,low:0.02,high:0.8,clippedDark:0.02,clippedLight:0,saturation:0.2,neutralRedBlue:0.06,neutralGreen:0.02,neutralCoverage:0.4,detail:0.1)
        let s=IntelligentPhotoEngine.propose(m,night:true,portrait:false,sunset:false)
        XCTAssertLessThanOrEqual(s.exposure,0.25)
        XCTAssertEqual(s.warmth,0)
    }
}
