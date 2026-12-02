import SwiftUI
import UIKit

struct FullResolutionReview:View {
    @Environment(\.dismiss) private var dismiss
    let image:UIImage
    var body:some View {
        NavigationStack{
            PixelZoomView(image:image).background(.black)
                .navigationTitle("\(image.cgImage?.width ?? 0) × \(image.cgImage?.height ?? 0) px")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("Xong"){dismiss()}}
                .safeAreaInset(edge:.bottom){Text("Chụm để zoom · chạm đúp để chuyển vừa màn hình / 100% pixel").font(.caption).padding().frame(maxWidth:.infinity).background(.ultraThinMaterial)}
        }
    }
}
private struct PixelZoomView:UIViewRepresentable {
    let image:UIImage
    func makeCoordinator()->Coordinator{Coordinator(image:image)}
    func makeUIView(context:Context)->UIScrollView{
        let view=UIScrollView()
        view.delegate=context.coordinator;view.backgroundColor = .black
        view.maximumZoomScale=4;view.minimumZoomScale=0.01
        let iv=context.coordinator.imageView
        view.addSubview(iv);view.contentSize=iv.bounds.size
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.toggle(_:)));tap.numberOfTapsRequired=2;view.addGestureRecognizer(tap)
        return view
    }
    func updateUIView(_ uiView:UIScrollView,context:Context){
        DispatchQueue.main.async{
            guard uiView.bounds.width>0,uiView.bounds.height>0 else{return}
            let iv=context.coordinator.imageView
            let fit=min(uiView.bounds.width/iv.bounds.width,uiView.bounds.height/iv.bounds.height)
            if !context.coordinator.initialized{
                context.coordinator.initialized=true
                uiView.minimumZoomScale=fit
                uiView.maximumZoomScale=max(2,fit*5)
                uiView.zoomScale=fit
                context.coordinator.center(uiView)
            }
        }
    }
    final class Coordinator:NSObject,UIScrollViewDelegate{
        let imageView:UIImageView
        var initialized=false
        init(image:UIImage){
            imageView=UIImageView(image:image);imageView.frame=CGRect(origin:.zero,size:image.size)
        }
        func viewForZooming(in scrollView:UIScrollView)->UIView?{imageView}
        func scrollViewDidZoom(_ scrollView:UIScrollView){center(scrollView)}
        func center(_ s:UIScrollView){
            let x=max(0,(s.bounds.width-s.contentSize.width)/2),y=max(0,(s.bounds.height-s.contentSize.height)/2)
            s.contentInset=UIEdgeInsets(top:y,left:x,bottom:y,right:x)
        }
        @objc func toggle(_ tap:UITapGestureRecognizer){
            guard let s=tap.view as? UIScrollView else{return}
            let actual=max(s.minimumZoomScale,1/(s.window?.screen.scale ?? UIScreen.main.scale))
            if s.zoomScale>s.minimumZoomScale*1.05{s.setZoomScale(s.minimumZoomScale,animated:true)}
            else{s.setZoomScale(actual,animated:true)}
        }
    }
}
