import XCTest
import UIKit
import CoreImage
import CoreML
import Vision
@testable import ViePNPhoto

final class TextureBodyTests:XCTestCase {
    func testTextureContrastSurvives()throws{
        let fmt=UIGraphicsImageRendererFormat();fmt.scale=1
        let image=UIGraphicsImageRenderer(size:CGSize(width:256,height:256),format:fmt).image{c in
            for y in 0..<128{for x in 0..<128{
                let v:CGFloat=(x+y)%2==0 ? 0.78:0.84
                UIColor(white:v,alpha:1).setFill();c.fill(CGRect(x:x*2,y:y*2,width:2,height:2))
            }}
        }
        let input=CIImage(cgImage:try XCTUnwrap(image.cgImage))
        let output=TexturePreserveEngine.retouch(input,amount:1,scale:256)
        func contrast(_ im:CIImage)throws->Double{
            let a=try IntelligentPhotoEngine.inspect(im.cropped(to:CGRect(x:100,y:100,width:2,height:2))).median
            let b=try IntelligentPhotoEngine.inspect(im.cropped(to:CGRect(x:102,y:100,width:2,height:2))).median
            return abs(a-b)
        }
        XCTAssertGreaterThan(try contrast(output),try contrast(input)*0.75)
        XCTAssertEqual(output.extent,input.extent)
    }
    func testBodyClassDecoder()throws{
        let a=try MLMultiArray(shape:[1,2,2,6],dataType:.float32)
        for i in 0..<a.count{a[i]=NSNumber(value:0.01)}
        a[2]=NSNumber(value:0.95);a[6+4]=NSNumber(value:0.95)
        let m=try BodySkinEngine.decode(a)
        XCTAssertEqual(m.classes[0],2);XCTAssertGreaterThan(m.skin[0],0)
        XCTAssertEqual(m.classes[1],4);XCTAssertEqual(m.skin[1],0)
    }
    func testBodyModelActuallyPredicts()throws{
        XCTAssertTrue(BodySkinEngine.available)
        let url=try XCTUnwrap(Bundle(for:Self.self).url(forResource:"astronaut",withExtension:"png",subdirectory:"Fixtures"))
        let input=try IntelligentPhotoEngine.image(Data(contentsOf:url))
        let result=try BodySkinEngine.predict(input)
        XCTAssertEqual(result.classes.count,result.width*result.height)
        XCTAssertTrue(result.classes.contains(3),"Real portrait should contain facial skin")
    }
    func testPoseSeparatesArmAndLeg(){
        let skeleton=BodySkinEngine.Skeleton(joints:[.leftShoulder:CGPoint(x:100,y:250),.rightShoulder:CGPoint(x:180,y:250),.leftElbow:CGPoint(x:65,y:195),.leftWrist:CGPoint(x:45,y:150),.leftHip:CGPoint(x:115,y:140),.leftKnee:CGPoint(x:110,y:70),.leftAnkle:CGPoint(x:105,y:10)])
        XCTAssertEqual(BodySkinEngine.part(CGPoint(x:76,y:210),skeletons:[skeleton],scale:300),.arms)
        XCTAssertEqual(BodySkinEngine.part(CGPoint(x:112,y:55),skeletons:[skeleton],scale:300),.legs)
    }
}
