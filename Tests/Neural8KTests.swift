import XCTest
import UIKit
import CoreImage
@testable import ViePNPhoto

final class Neural8KTests:XCTestCase {
    func testOverlapPartitionsUnity(){
        let axis=NeuralTileBlend.Axis(length:937,core:416,overlap:64)
        for p in 0..<axis.length{
            var sum:Float=0
            for (i,start) in axis.starts.enumerated() where p>=start && p<start+axis.count(i){
                sum+=axis.weights(index:i,local:p-start,scale:1).weight
            }
            XCTAssertEqual(sum,1,accuracy:0.0001)
        }
    }
    func testTarget8KDimensions(){
        let a=Neural8KEngine.targetDimensions(width:1107,height:1476,longEdge:7680)
        XCTAssertEqual(a.width,5760);XCTAssertEqual(a.height,7680)
        let b=Neural8KEngine.targetDimensions(width:1920,height:1080,longEdge:7680)
        XCTAssertEqual(b.width,7680);XCTAssertEqual(b.height,4320)
    }
    func testDeJPEGActualInference()throws{
        XCTAssertTrue(Neural8KEngine.available)
        let url=try XCTUnwrap(Bundle(for:Self.self).url(forResource:"astronaut",withExtension:"png",subdirectory:"Fixtures"))
        let im=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        let src=try IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.resize(im,limit:440))
        let jpg=try XCTUnwrap(UIImage(cgImage:src).jpegData(compressionQuality:0.22))
        let input=try IntelligentPhotoEngine.cgImage(IntelligentPhotoEngine.image(jpg))
        let out=try Neural8KEngine.deJPEG(input)
        XCTAssertEqual(out.width,input.width);XCTAssertEqual(out.height,input.height)
        let delta=try IntelligentPhotoEngine.pixelDifference(input,out)
        XCTAssertGreaterThan(delta,0.0005)
        XCTAssertLessThan(delta,0.16)
        for (image,name) in [(input,"compressed-input"),(out,"actual-RealPLKSR-output")]{
            let attachment=XCTAttachment(image:UIImage(cgImage:image))
            attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
        }
    }
}
