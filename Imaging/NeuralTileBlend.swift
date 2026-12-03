import Foundation
import CoreGraphics

enum NeuralTileBlend {
    struct Axis {
        let length:Int
        let core:Int
        let overlap:Int
        let starts:[Int]
        init(length:Int,core:Int,overlap:Int) {
            self.length=length;self.core=core;self.overlap=min(max(0,overlap),max(0,core/3))
            var positions=[0]
            let step=max(1,core-self.overlap)
            while let last=positions.last,last+core<length {positions.append(last+step)}
            starts=positions
        }
        func count(_ index:Int)->Int{min(core,length-starts[index])}
        private func smooth(_ x:Float)->Float{let t=min(1,max(0,x));return t*t*(3-2*t)}
        // Current contribution and fraction attributable to the preceding tile.
        func weights(index:Int,local:Int,scale:Int)->(weight:Float,previous:Float){
            let o=overlap*scale
            guard o>0 else{return (1,0)}
            let t=Float(local)+0.5
            if index>0 && local<o {
                let w=smooth(t/Float(o))
                return (w,1-w)
            }
            if index+1<starts.count && local>=(core-overlap)*scale {
                let w=1-smooth((t-Float((core-overlap)*scale))/Float(o))
                return (w,0)
            }
            return (1,0)
        }
    }
    static func prior(x:(weight:Float,previous:Float),y:(weight:Float,previous:Float))->Float {
        y.previous + y.weight*x.previous
    }
    static func merge(_ old:UInt8,_ new:Float,weight:Float,prior:Float)->UInt8{
        let v=min(255,max(0,new.isFinite ? new:Float(old)))
        guard prior>0 else{return UInt8(v.rounded())}
        let t=weight/max(0.000001,prior+weight)
        return UInt8(min(255,max(0,(Float(old)+(v-Float(old))*t).rounded())))
    }
}
