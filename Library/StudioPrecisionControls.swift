import SwiftUI
import UIKit

struct StudioCurveEditor:View{
    @Binding var curve:ProCurve
    let tint:Color
    @State private var active:Int?=nil
    private var values:[Double]{[0,curve.low,curve.mid,curve.high,1]}
    var body:some View{
        GeometryReader{g in
            let inset:CGFloat=12,w=max(1,g.size.width-2*inset),h=max(1,g.size.height-2*inset)
            ZStack{
                Canvas{ctx,size in
                    var grid=Path()
                    for i in 0...4{
                        let x=inset+w*CGFloat(i)/4,y=inset+h*CGFloat(i)/4
                        grid.move(to:CGPoint(x:x,y:inset));grid.addLine(to:CGPoint(x:x,y:inset+h))
                        grid.move(to:CGPoint(x:inset,y:y));grid.addLine(to:CGPoint(x:inset+w,y:y))
                    }
                    ctx.stroke(grid,with:.color(.white.opacity(0.12)),lineWidth:1)
                    var diagonal=Path();diagonal.move(to:CGPoint(x:inset,y:inset+h));diagonal.addLine(to:CGPoint(x:inset+w,y:inset))
                    ctx.stroke(diagonal,with:.color(.white.opacity(0.25)),style:StrokeStyle(lineWidth:1,dash:[3,4]))
                    var line=Path()
                    for i in 0...128{
                        let x=Double(i)/128,p=CGPoint(x:inset+w*x,y:inset+h*(1-curve.value(x)))
                        if i==0{line.move(to:p)}else{line.addLine(to:p)}
                    }
                    ctx.stroke(line,with:.color(tint),lineWidth:2)
                }
                ForEach(1...3,id:\.self){i in
                    Circle().fill(tint).frame(width:active==i ? 17:12,height:active==i ? 17:12)
                        .overlay{Circle().stroke(.white,lineWidth:1)}
                        .position(x:inset+w*CGFloat(i)/4,y:inset+h*(1-values[i]))
                }
            }.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged{v in
                let i=active ?? max(1,min(3,Int(((v.startLocation.x-inset)/w*4).rounded())))
                active=i
                let value=Double(max(0,min(1,1-(v.location.y-inset)/h)))
                var next=curve;next.smoothInterpolation=true
                switch i{case 1:next.low=min(next.mid,value);case 2:next.mid=max(next.low,min(next.high,value));default:next.high=max(next.mid,value)}
                curve=next
            }.onEnded{_ in active=nil})
        }.frame(height:142).background(.black.opacity(0.45),in:RoundedRectangle(cornerRadius:10))
        .accessibilityLabel("Đường cong màu. Có thể dùng các thanh trượt bên dưới.")
    }
}
struct StudioGradeWheel:View{
    @Binding var wheel:ProGradeWheel
    var body:some View{
        GeometryReader{g in
            let size=min(g.size.width,g.size.height),radius=size/2-8
            let center=CGPoint(x:g.size.width/2,y:g.size.height/2)
            let angle=wheel.hue*2*Double.pi
            ZStack{
                Circle().fill(AngularGradient(colors:[.red,.yellow,.green,.cyan,.blue,.purple,.red],center:.center,startAngle:.degrees(0),endAngle:.degrees(360))).frame(width:radius*2,height:radius*2)
                Circle().fill(RadialGradient(colors:[Color(white:0.56),Color(white:0.56).opacity(0)],center:.center,startRadius:0,endRadius:radius)).frame(width:radius*2,height:radius*2)
                Circle().stroke(.white.opacity(0.25),lineWidth:1).frame(width:radius*2,height:radius*2)
                Circle().stroke(.white,lineWidth:2).background(Circle().fill(.black.opacity(0.25))).frame(width:18,height:18)
                    .position(x:center.x+cos(angle)*radius*wheel.amount,y:center.y+sin(angle)*radius*wheel.amount)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged{v in
                let dx=v.location.x-center.x,dy=v.location.y-center.y
                let h=atan2(Double(dy),Double(dx))/(2*Double.pi)
                var next=wheel;next.hue=h-floor(h);next.amount=min(1,Double(hypot(dx,dy)/max(1,radius)));wheel=next
            })
        }.frame(height:144).accessibilityLabel("Vòng chọn sắc độ và độ bão hòa")
    }
}
struct StudioHistogram{
    let red:[Int],green:[Int],blue:[Int]
    let nearBlack:Double,nearWhite:Double
    static func analyze(_ cg:CGImage)->Self?{
        let n=128
        var bytes=[UInt8](repeating:0,count:n*n*4)
        let ok=bytes.withUnsafeMutableBytes{p->Bool in
            guard let c=CGContext(data:p.baseAddress,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else{return false}
            c.draw(cg,in:CGRect(x:0,y:0,width:n,height:n));return true
        }
        guard ok else{return nil}
        var r=[Int](repeating:0,count:64),g=r,b=r,black=0,white=0,total=0
        for i in stride(from:0,to:bytes.count,by:4) where bytes[i+3]>250{
            let a=Int(bytes[i]),c=Int(bytes[i+1]),d=Int(bytes[i+2])
            r[a/4]+=1;g[c/4]+=1;b[d/4]+=1;total+=1
            if max(a,max(c,d))<=4{black+=1};if max(a,max(c,d))>=251{white+=1}
        }
        guard total>0 else{return nil}
        return Self(red:r,green:g,blue:b,nearBlack:Double(black)/Double(total),nearWhite:Double(white)/Double(total))
    }
}
struct StudioHistogramView:View{
    let image:UIImage
    @State private var data:StudioHistogram?
    var body:some View{
        VStack(spacing:3){
            if let data{
                Canvas{ctx,size in
                    let maxV=max(1,max(data.red.max() ?? 0,max(data.green.max() ?? 0,data.blue.max() ?? 0)))
                    for (values,color) in [(data.red,Color.red),(data.green,Color.green),(data.blue,Color.blue)]{
                        var path=Path();path.move(to:CGPoint(x:0,y:size.height))
                        for (i,v) in values.enumerated(){path.addLine(to:CGPoint(x:size.width*CGFloat(i)/63,y:size.height*(1-CGFloat(sqrt(Double(v)/Double(maxV))))))}
                        path.addLine(to:CGPoint(x:size.width,y:size.height));path.closeSubpath()
                        ctx.fill(path,with:.color(color.opacity(0.35)))
                    }
                }.frame(height:45).background(.black.opacity(0.4))
                HStack{Text("Sát đen \(data.nearBlack*100,specifier:"%.1f")%");Spacer();Text("Sát trắng \(data.nearWhite*100,specifier:"%.1f")%")}.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
        }.task{
            guard let cg=image.cgImage else{return}
            let next=await Task.detached(priority:.utility){StudioHistogram.analyze(cg)}.value
            if !Task.isCancelled{data=next}
        }
    }
}
struct PhotoEditJournal{
    private(set) var undo:[CreativeRecipe]=[]
    private(set) var redo:[CreativeRecipe]=[]
    private var last:Date?
    mutating func record(_ old:CreativeRecipe,at date:Date){
        if last.map({date.timeIntervalSince($0)>0.55}) ?? true{undo.append(old);if undo.count>12{undo.removeFirst()}}
        last=date;redo=[] 
    }
    mutating func stepBack(_ current:CreativeRecipe)->CreativeRecipe?{
        guard let previous=undo.popLast() else{return nil}
        redo.append(current);last=nil;return previous
    }
    mutating func stepForward(_ current:CreativeRecipe)->CreativeRecipe?{
        guard let next=redo.popLast() else{return nil}
        undo.append(current);last=nil;return next
    }
}
