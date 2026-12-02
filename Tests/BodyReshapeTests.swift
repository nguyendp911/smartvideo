import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class BodyReshapeTests:XCTestCase {
    private func fixture()->CIImage{
        let fmt=UIGraphicsImageRendererFormat();fmt.scale=1
        let image=UIGraphicsImageRenderer(size:CGSize(width:240,height:240),format:fmt).image{c in
            UIColor.black.setFill();c.fill(CGRect(x:0,y:0,width:240,height:240))
            UIColor.white.setFill();c.fill(CGRect(x:102,y:55,width:36,height:130))
        }
        return CIImage(cgImage:image.cgImage!)
    }
    func testKernelCompilesAndZeroIsIdentity()throws{
        XCTAssertTrue(BodyReshapeEngine.available)
        let im=fixture(),a=BodyReshapeEngine.manual(.waist,x:0.5,y:0.5,radius:0.4,amount:0)
        let out=try BodyReshapeEngine.apply(im,anchors:[a])
        XCTAssertEqual(try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(im),IntelligentPhotoEngine.cgImage(out)),0)
    }
    func testExpansionAndContractionChangeSilhouette()throws{
        let im=fixture()
        let expand=try BodyReshapeEngine.apply(im,anchors:[BodyReshapeEngine.manual(.waist,x:0.5,y:0.5,radius:0.4,amount:1)])
        let shrink=try BodyReshapeEngine.apply(im,anchors:[BodyReshapeEngine.manual(.waist,x:0.5,y:0.5,radius:0.4,amount:-1)])
        let line=CGRect(x:60,y:118,width:120,height:4)
        func mean(_ im:CIImage)throws->Double{
            let cg=try IntelligentPhotoEngine.cgImage(im.cropped(to:line))
            let bytes=try IntelligentPhotoEngine.sampleRGB(cg)
            return stride(from:0,to:bytes.count,by:4).map{Double(bytes[$0])}.reduce(0,+)/Double(bytes.count/4)
        }
        XCTAssertGreaterThan(try mean(expand),try mean(im)+2)
        XCTAssertLessThan(try mean(shrink),try mean(im)-2)
        XCTAssertEqual(expand.extent,im.extent)
        let corner=CGRect(x:0,y:0,width:20,height:20)
        XCTAssertEqual(try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(im.cropped(to:corner)),IntelligentPhotoEngine.cgImage(expand.cropped(to:corner))),0)
    }
    func testPipelineUsesGeometry()throws{
        let im=fixture()
        var s=PhotoSettings()
        s.bodyShape=[BodyReshapeEngine.manual(.chest,x:0.5,y:0.5,radius:0.4,amount:1)]
        let out=try IntelligentPhotoEngine.processed(im,settings:s,faces:[],strength:1)
        XCTAssertEqual(out.extent,im.extent)
        XCTAssertGreaterThan(try IntelligentPhotoEngine.pixelDifference(IntelligentPhotoEngine.cgImage(im),IntelligentPhotoEngine.cgImage(out)),0.002)
    }
}
