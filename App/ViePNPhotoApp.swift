import SwiftUI
import UIKit
import PhotosUI
import Photos

@main
struct ViePNPhotoApp: App {
    var body: some Scene { WindowGroup { PhotoStudio().preferredColorScheme(.dark) } }
}

struct PhotoStudio: View {
    @State private var selection: PhotosPickerItem?
    @State private var source: Data?
    @State private var original: UIImage?
    @State private var preview: UIImage?
    @State private var plan: PhotoPlan?
    @State private var settings = PhotoSettings()
    @State private var strength = 1.0
    @State private var requestedLook:PremiumLook?
    @State private var lookThumbnails:[PremiumLook:UIImage]=[:]
    @State private var localFaces = true
    @State private var compare = false
    @State private var busy = false
    @State private var exporting = false
    @State private var rendering = false
    @State private var error = ""
    @State private var output: URL?
    @State private var format = "PNG16"
    @State private var size = 100000
    @State private var tab = "AI"
    @State private var batch=false
    @State private var referenceItem:PhotosPickerItem?
    @State private var healingMode=false
    @State private var removalMode=false
    @State private var glassMode=false
    @State private var shapeMode=false
    @State private var shapePart:BodyShapePart = .chest
    @State private var shapeRadius=0.16
    @State private var shapeScanning=false
    @State private var glassRadius=0.07
    @State private var removalRadius=0.05
    @State private var healSource:CGPoint?
    @State private var healRadius=0.025
    @State private var neural=false
    @State private var neuralScale=2
    @State private var styleCount=PersonalStyle.load().count
    @State private var previewFailed=false
    @State private var fullResolutionReview=false
    @State private var reviewImage:UIImage?
    @State private var reviewBusy=false
    @State private var revision = UUID()
    @State private var mockupStudio=false
    @State private var mockupBase:UIImage?
    @State private var mockupLoading=false
    private struct EditSnapshot { let settings: PhotoSettings; let plan: PhotoPlan?; let strength: Double; let localFaces: Bool }
    @State private var undo: [EditSnapshot] = []
    private func remember() { undo.append(EditSnapshot(settings:settings,plan:plan,strength:strength,localFaces:localFaces)) }
    private let accent = Color(red:0.89,green:0.75,blue:0.49)
    private var faces: [FaceAdjustment] { localFaces ? (plan?.faces ?? []) : [] }
    private struct RenderKey: Equatable { let settings: PhotoSettings; let strength: Double; let faces: Bool; let revision: UUID }
    private var key: RenderKey { RenderKey(settings:settings,strength:strength,faces:localFaces,revision:revision) }

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                header
                ZStack {
                    Color.black
                    if let image = compare ? original : preview ?? original {
                        GeometryReader { geo in
                            let scale=min(geo.size.width/image.size.width,geo.size.height/image.size.height)
                            let fitted=CGSize(width:image.size.width*scale,height:image.size.height*scale)
                            Image(uiImage:image).resizable().frame(width:fitted.width,height:fitted.height)
                                .overlay {
                                    if (healingMode || removalMode || glassMode || shapeMode) && !compare {
                                        Color.clear.contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { value in
                                            guard fitted.width>0,fitted.height>0,settings.straighten==0,settings.cropRatio==0,!MockupCompositor.replacesFraming(settings.mockups ?? []),!busy,!rendering,!previewFailed,!exporting else{return}
                                            let p=CGPoint(x:min(1,max(0,value.location.x/fitted.width)),y:1-min(1,max(0,value.location.y/fitted.height)))
                                            if shapeMode {
                                                var anchors=settings.bodyShape ?? []
                                                guard anchors.count<BodyReshapeEngine.maximumAnchors else{error="Đã đạt giới hạn vùng. Xóa vùng cũ trước.";return}
                                                let v=anchors.first(where:{$0.part==shapePart})?.amount ?? 0
                                                remember()
                                                anchors.append(BodyReshapeEngine.manual(shapePart,x:Double(p.x),y:Double(p.y),radius:shapeRadius,amount:v))
                                                settings.bodyShape=anchors;error="";return
                                            }
                                            if glassMode {
                                                guard (settings.glassSpots?.count ?? 0)<12 else{error="Tối đa 12 vùng kính.";return}
                                                remember();var spots=settings.glassSpots ?? [];spots.append(GlassSpot(x:Double(p.x),y:Double(p.y),radius:glassRadius));settings.glassSpots=spots;return
                                            }
                                            if removalMode {
                                                guard settings.removal.count<12 else {error="Tối đa 12 vùng xóa mỗi ảnh.";return}
                                                remember();settings.removal.append(RemovalSpot(x:Double(p.x),y:Double(p.y),radius:removalRadius));return
                                            }
                                            if let a=healSource {
                                                guard settings.healing.count<40 else {error="Tối đa 40 điểm sửa.";return}
                                                remember();settings.healing.append(HealingPoint(sx:Double(a.x),sy:Double(a.y),tx:Double(p.x),ty:Double(p.y),radius:healRadius));healSource=nil
                                            }else{healSource=p}
                                        })
                                    }
                                }.overlay {
                                    if tab=="Hình thể" && !compare && settings.straighten==0 && settings.cropRatio==0 {
                                        ZStack{
                                            ForEach((settings.bodyShape ?? []).filter{$0.part==shapePart}){anchor in
                                                Ellipse().stroke(accent,style:StrokeStyle(lineWidth:1.3,dash:[5,4]))
                                                    .frame(width:2*anchor.rx*min(fitted.width,fitted.height),height:2*anchor.ry*min(fitted.width,fitted.height))
                                                    .rotationEffect(.radians(-anchor.angle))
                                                    .position(x:anchor.x*fitted.width,y:(1-anchor.y)*fitted.height)
                                            }
                                        }.frame(width:fitted.width,height:fitted.height).allowsHitTesting(false)
                                    }
                                }.position(x:geo.size.width/2,y:geo.size.height/2)
                        }
                    } else {
                        VStack(spacing:14) {
                            Image(systemName:"photo.on.rectangle.angled").font(.system(size:46,weight:.ultraLight)).foregroundStyle(accent)
                            Text("Bắt đầu từ một bức ảnh").font(.title3.weight(.semibold))
                            Text("Phân tích và chỉnh sửa trên iPhone").font(.caption).foregroundStyle(.secondary)
                            PhotosPicker(selection:$selection,matching:.images) { Label("Chọn ảnh",systemImage:"plus").font(.headline).padding(.horizontal,20).padding(.vertical,12).background(accent,in:Capsule()).foregroundStyle(.black) }
                        }
                    }
                    if busy { ProgressView("Đang phân tích…").padding(16).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16)) }
                }.frame(maxHeight:.infinity)
                .overlay(alignment:.topLeading){if source != nil {Text(compare ? "ẢNH GỐC":(rendering ? "ĐANG XỬ LÝ":"ẢNH ĐÃ CHỈNH")).font(.caption2.weight(.semibold)).padding(8).background(.black.opacity(0.7),in:Capsule()).padding(8).allowsHitTesting(false)}}
                if source != nil {
                    HStack {
                        Button { compare.toggle() } label: { Label(compare ? "Xem ảnh đã chỉnh" : "Xem ảnh gốc",systemImage:"rectangle.split.2x1") }.buttonStyle(.bordered).tint(accent)
                        Spacer()
                        if rendering || reviewBusy { ProgressView().controlSize(.small) }
                        Button{Task{await inspectFullResolution()}}label:{Image(systemName:"magnifyingglass").accessibilityLabel("Kiểm tra ảnh độ phân giải gốc")}.disabled(busy || rendering || reviewBusy || exporting || previewFailed)
                        Button { if let last = undo.popLast() { settings=last.settings; plan=last.plan; strength=last.strength; localFaces=last.localFaces; revision=UUID() } } label: { Image(systemName:"arrow.uturn.backward") }.disabled(undo.isEmpty || busy)
                        Button { remember(); settings=PhotoSettings(); plan=nil; localFaces=false; compare=false; strength=1; revision=UUID() } label: { Image(systemName:"arrow.counterclockwise") }.disabled(busy)
                    }.padding(12)
                    ScrollView(.horizontal,showsIndicators:false) { HStack(spacing:8) {
                        ForEach(["AI","Hình thể","Ánh sáng","Màu","Chi tiết","Vùng AI","Bố cục","Mockup","Xuất"],id:\.self) { item in
                            Button(item){tab=item;healingMode=false;removalMode=false;glassMode=false;shapeMode=false;healSource=nil;if item == "Hình thể",settings.bodyShape == nil {Task{await scanBody()}}}.font(.subheadline).padding(9).background(tab==item ? accent.opacity(0.2):Color.white.opacity(0.06),in:Capsule()).foregroundStyle(tab==item ? accent:Color.white)
                        }
                    }.padding(.horizontal,12) }
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            if tab == "AI" { aiPanel }
                            if tab == "Hình thể" { bodyShapePanel }
                            if tab == "Ánh sáng" {
                                control("Phơi sáng",value:$settings.exposure,range:-2...2)
                                control("Trung độ",value:Binding(get:{settings.midtone ?? 0},set:{settings.midtone=$0}),range:-0.8...1)
                                control("Tương phản",value:$settings.contrast,range:0.65...1.5)
                                control("Vùng sáng",value:$settings.highlights,range:-1...0)
                                control("Vùng tối",value:$settings.shadows,range:0...1)
                            }
                            if tab == "Màu" {
                                control("Bão hòa",value:$settings.saturation,range:0...2)
                                control("Nhiệt độ màu",value:$settings.warmth,range:-1...1)
                                control("Sắc thái",value:$settings.tint,range:-1...1)
                                control("Vibrance",value:$settings.vibrance,range:-1...1)
                                PhotosPicker(selection:$referenceItem,matching:.images){Label("Khớp màu từ ảnh mẫu",systemImage:"photo.on.photo")}
                            }
                            if tab == "Chi tiết" {
                                control("Khử nhiễu",value:$settings.noise,range:0...1)
                                control("Độ nét",value:$settings.sharpness,range:0...1)
                                control("Giảm mờ sương (tương phản)",value:$settings.dehaze,range:0...1)
                                control("Làm dịu chi tiết khuôn mặt",value:$settings.portraitSoftness,range:0...1)
                                Toggle("Giảm lóa kính",isOn:$glassMode).disabled(settings.cropRatio != 0 || settings.straighten != 0)
                                .onChange(of:glassMode){_,on in if on{healingMode=false;removalMode=false;healSource=nil}}
                                if glassMode {Text("Chạm vùng kính chói để giảm ánh phản xạ sáng.").font(.caption);control("Bán kính kính",value:$glassRadius,range:0.01...0.30)}
                                if !(settings.glassSpots ?? []).isEmpty{Button("Bỏ vùng kính đã chỉnh"){remember();settings.glassSpots=nil}}
                                Toggle("Xóa bóng phản chiếu nhỏ / vật thể · LaMa",isOn:$removalMode).disabled(!NeuralRegionEngine.available("LaMa") || settings.cropRatio != 0 || settings.straighten != 0)
                                .onChange(of:removalMode){_,on in if on{healingMode=false;glassMode=false;healSource=nil}}
                                if removalMode {Text("Chọn bán kính, chạm vào vật thể để AI lấp vùng ảnh.").font(.caption);control("Bán kính xóa",value:$removalRadius,range:0.01...0.18)}
                                if !settings.removal.isEmpty {Button("Bỏ tất cả vùng xóa AI"){remember();settings.removal=[]}}
                                Toggle("Sửa điểm bằng vùng ảnh nguồn",isOn:$healingMode).disabled(settings.cropRatio != 0 || settings.straighten != 0)
                                    .onChange(of:healingMode){_,on in if on{removalMode=false;glassMode=false}}
                                if healingMode { Text(healSource == nil ? "Chạm vùng ảnh sạch làm nguồn":"Chạm điểm cần sửa").font(.caption);control("Bán kính",value:$healRadius,range:0.01...0.08) }
                                if !settings.healing.isEmpty { Button("Xóa các điểm sửa"){remember();settings.healing=[];healSource=nil} }
                                Text("LaMa sinh nội dung trong vùng chọn; sửa điểm nguồn là sao chép mềm. Hai công cụ độc lập.").font(.caption).foregroundStyle(.secondary)
                            }
                            if tab == "Vùng AI" { regionPanel }
                            if tab == "Bố cục" { compositionPanel }
                            if tab == "Mockup" { mockupPanel }
                            if tab == "Xuất" { exportPanel }
                            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange) }
                        }.padding(16)
                    }.frame(height:260).disabled(busy || exporting)
                } else if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange).padding() }
            }.background(Color(red:0.07,green:0.08,blue:0.09))
            .toolbar(.hidden,for:.navigationBar)
        }
        .sheet(isPresented:$batch){BatchStudio()}
        .fullScreenCover(isPresented:$mockupStudio){
            if let mockupBase{
                MockupStudioView(base:mockupBase,layers:settings.mockups ?? [],onDone:{layers in
                    remember();settings.mockups=layers.isEmpty ? nil:layers;mockupStudio=false
                },onCancel:{mockupStudio=false})
            }
        }
        .sheet(isPresented:$fullResolutionReview){if let reviewImage{FullResolutionReview(image:reviewImage)} }
        .task(id:referenceItem){await matchReference()}
        .task(id:selection) {
            guard let selection else { return }
            let token=UUID(); revision=token; busy=true; source=nil; original=nil; preview=nil; requestedLook=nil; lookThumbnails=[:]; plan=nil; output=nil; error=""; settings=PhotoSettings(); undo=[]; strength=1; localFaces=true; compare=false; tab="AI"; referenceItem=nil; healingMode=false; removalMode=false; glassMode=false; shapeMode=false; shapeScanning=false; shapePart = .chest; healSource=nil; neural=false; previewFailed=false
            do {
                guard let data=try await selection.loadTransferable(type:Data.self) else { throw PhotoEngineError.invalid }
                let result=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.preview(data,settings:PhotoSettings(),faces:[],strength:1) }.value
                guard !Task.isCancelled,revision==token else { return }
                source=data; original=result; preview=result; busy=false; revision=UUID()
                await auto()
            } catch { if revision==token && !Task.isCancelled { self.error=error.localizedDescription; busy=false } }
        }
        .task(id:original.map{ObjectIdentifier($0)}) {
            guard let image=original else{return}
            let results=await Task.detached(priority:.utility){PremiumColorStudio.thumbnails(image)}.value
            if !Task.isCancelled,original === image{lookThumbnails=results}
        }
        .onChange(of:format) { _,v in output=nil;if v=="PNG16"{neural=false} }
        .onChange(of:size) { _,_ in output=nil }
        .onChange(of:neural) { _,_ in output=nil }
        .onChange(of:neuralScale) { _,_ in output=nil }
        .task(id:key) {
            output=nil
            guard let source else { rendering=false; return }
            let snapshot=key, f=faces
            rendering=true; previewFailed=false
            do {
                try await Task.sleep(for:.milliseconds(120))
                let result=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.preview(source,settings:snapshot.settings,faces:f,strength:snapshot.strength) }.value
                guard !Task.isCancelled,key==snapshot else { return }
                preview=result; rendering=false
            } catch { if !Task.isCancelled,key==snapshot { self.error=error.localizedDescription; rendering=false; previewFailed=true } }
        }
    }

    private var mockupPanel: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("MOCKUP STUDIO").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(accent)
            Text("71 mockup ánh sáng, bóng đổ, chất liệu, kính, thời tiết, retro, nền, khung ảnh và sản phẩm. Kéo thả lên ảnh, chỉnh blend, mask, xoay, thu phóng; áp dụng cho cả bản xuất.").font(.caption).foregroundStyle(.secondary)
            Button{openMockupStudio()}label:{
                HStack{if mockupLoading{ProgressView().controlSize(.small).tint(.black)}else{Image(systemName:"square.3.layers.3d")};Text(mockupLoading ? "Đang chuẩn bị ảnh…":"Mở Mockup Studio").fontWeight(.semibold);Spacer();Image(systemName:"arrow.right")}
                    .padding(12).foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))
            }.disabled(busy || rendering || exporting || mockupLoading || source == nil)
            if let layers=settings.mockups,!layers.isEmpty {
                Text("Đang áp dụng \(layers.count) lớp mockup.").font(.caption)
                Button("Gỡ toàn bộ mockup",role:.destructive){remember();settings.mockups=nil}
                if MockupCompositor.replacesFraming(layers) {Text("Nền/khung làm thay đổi bố cục ảnh nên các công cụ chạm điểm (sửa điểm, xóa AI, kính, hình thể) tạm tắt.").font(.caption2).foregroundStyle(.orange)}
            }
        }
    }

    private func openMockupStudio() {
        guard let source,!mockupLoading else{return}
        let bare=settings.withoutMockups(),f=faces,s=strength
        mockupLoading=true;error=""
        Task{
            do{
                let image=try await Task.detached(priority:.userInitiated){try IntelligentPhotoEngine.preview(source,settings:bare,faces:f,strength:s,limit:1400)}.value
                mockupBase=image;mockupStudio=true
            }catch{self.error=error.localizedDescription}
            mockupLoading=false
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment:.leading,spacing:3) {
                Text("ViePN Photo AI").font(.system(size:23,weight:.semibold,design:.serif))
                Text("INTELLIGENT PHOTO STUDIO").font(.system(size:9,weight:.medium,design:.monospaced)).tracking(2).foregroundStyle(accent)
            }
            Spacer()
            Button{batch=true}label:{Image(systemName:"square.stack").font(.title3).frame(width:40,height:44)}.tint(accent).disabled(busy || exporting)
            PhotosPicker(selection:$selection,matching:.images) { Image(systemName:"photo.on.rectangle").font(.title3).frame(width:44,height:44) }.tint(accent).disabled(exporting)
        }.padding(.horizontal,16).padding(.vertical,12)
    }

    private var aiPanel: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { Task { await auto() } } label: {
                HStack { Image(systemName:"wand.and.stars"); Text("AI Auto Pro").fontWeight(.semibold); Spacer(); Image(systemName:"arrow.right") }.padding(12).foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))
            }.disabled(busy)
            Text("PREMIUM COLLECTION").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(accent)
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:10){
                    Button{requestedLook=nil;Task{await auto()}}label:{
                        VStack(alignment:.leading,spacing:5){
                            ZStack{RoundedRectangle(cornerRadius:9).fill(accent.opacity(0.18));Image(systemName:"wand.and.stars").font(.title2).foregroundStyle(accent)}.frame(width:102,height:75)
                            Text("AI tự chọn").font(.caption.weight(.semibold))
                        }.foregroundStyle(requestedLook==nil ? accent:Color.white)
                    }.buttonStyle(.plain)
                    ForEach(PremiumLook.allCases){look in
                        Button{requestedLook=look;Task{await auto()}}label:{
                            VStack(alignment:.leading,spacing:5){
                                ZStack{
                                    RoundedRectangle(cornerRadius:9).fill(Color.white.opacity(0.08))
                                    if let thumbnail=lookThumbnails[look]{Image(uiImage:thumbnail).resizable().scaledToFill()}
                                    else{ProgressView().controlSize(.small)}
                                }.frame(width:102,height:75).clipShape(RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(requestedLook==look ? accent:Color.clear,lineWidth:2))
                                Text(look.title).font(.caption.weight(.semibold)).lineLimit(1)
                            }.foregroundStyle(requestedLook==look ? accent:Color.white)
                        }.buttonStyle(.plain).accessibilityLabel(look.title+", "+look.subtitle)
                    }
                }
            }.disabled(busy)
            if let look=requestedLook{Text(look.subtitle).font(.caption).foregroundStyle(.secondary)}
            if let grade=settings.premiumGrade {Text("Đang áp dụng: "+grade.look.title+" · "+grade.amount.formatted(.percent.precision(.fractionLength(0)))).font(.caption.weight(.medium)).foregroundStyle(accent)}
            else if requestedLook != nil && !busy{Text("Preset chưa vượt kiểm tra chất lượng trên ảnh này.").font(.caption).foregroundStyle(.orange)}
            control("Cường độ",value:$strength,range:0...1)
            if let plan {
                if let regions=settings.portraitRegions,!regions.isEmpty {
                    DisclosureGroup("Retouch theo vùng đã nhận diện") {
                        ForEach(PortraitPart.allCases.filter{part in regions.contains{$0.part==part}},id:\.self){part in
                            control(part.title,value:Binding(get:{settings.portraitRegions?.first(where:{$0.part==part})?.amount ?? 0},set:{v in settings.portraitRegions=settings.portraitRegions?.map{r in r.part==part ? PortraitRegion(part:r.part,mask:r.mask,x:r.x,y:r.y,width:r.width,height:r.height,amount:v):r}}),range:0...1)
                        }
                    }.tint(accent)
                }
                HStack { Text(plan.scene).font(.subheadline.weight(.medium)); Spacer(); Label(plan.accepted ? "Đã chỉnh ảnh" : "Không có đề xuất tốt hơn",systemImage:plan.accepted ? "checkmark.shield" : "shield").font(.caption).foregroundStyle(accent) }
                Text(plan.summary.isEmpty ? "Ảnh được giữ nguyên vì không tìm được phương án cải thiện an toàn. Bạn vẫn có thể chỉnh tay." : plan.summary.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                if let before=plan.aestheticBefore,let after=plan.aestheticAfter {Text(String(format:"Vision thẩm mỹ: %.2f → %.2f",before,after)).font(.caption).foregroundStyle(accent)}
                if plan.accepted {Text("Thay đổi RGB trung bình: \(plan.pixelChange.formatted(.percent.precision(.fractionLength(1))))").font(.caption.monospacedDigit()).foregroundStyle(accent)}
                HStack {
                    metric("Độ sáng",plan.before.median,plan.after.median)
                    metric("Sát trắng",plan.before.clippedLight,plan.after.clippedLight)
                    metric("Sát đen",plan.before.clippedDark,plan.after.clippedDark)
                }
                if !plan.faces.isEmpty { Toggle("Nâng sáng khuôn mặt",isOn:$localFaces).tint(accent) }
                Text("Chỉ số của đề xuất AI ban đầu, không phải điểm thẩm mỹ. Ảnh gốc không bị ghi đè.").font(.caption2).foregroundStyle(.secondary)
                Button("Ghi nhận chỉnh sửa này vào gu cá nhân"){PersonalStyle.save(StyleExample(scene:plan.scene,brightness:plan.before.median,settings:settings.scaled(strength)));styleCount=PersonalStyle.load().count}
                Button("Áp dụng gu cá nhân"){applyStyle()}.disabled(styleCount<3)
                HStack{Text("\(styleCount) mẫu · lưu thông số trên máy").font(.caption);Spacer();Button("Xóa gu",role:.destructive){PersonalStyle.clear();styleCount=0}.font(.caption)}
            } else { Text("Nhận diện cảnh, phân tích sáng tối và kiểm tra kết quả tự động. Hoạt động offline.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func metric(_ name:String,_ a:Double,_ b:Double) -> some View {
        VStack(alignment:.leading,spacing:4) { Text(name).font(.caption2).foregroundStyle(.secondary); Text(String(format:"%.0f%% → %.0f%%",a*100,b*100)).font(.caption.monospacedDigit()) }.frame(maxWidth:.infinity,alignment:.leading).padding(8).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
    }
    private func control(_ title:String,value:Binding<Double>,range:ClosedRange<Double>) -> some View {
        VStack(alignment:.leading,spacing:4) {
            HStack { Text(title).font(.subheadline); Spacer(); Text(value.wrappedValue.formatted(.number.precision(.fractionLength(2)))).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            Slider(value:value,in:range,onEditingChanged:{ editing in if editing { remember() } }).tint(accent)
        }
    }
    private var bodyShapePanel:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack{
                Text("BODY RESHAPE").font(.headline).foregroundStyle(accent)
                Spacer()
                Button{Task{await scanBody()}}label:{Label(shapeScanning ? "Đang nhận diện":"AI nhận diện",systemImage:"figure.stand")}.font(.caption).disabled(shapeScanning || busy)
            }
            Text("Thay đổi hình dáng thật trên ảnh: giảm / tăng kích thước từng vùng. Không phải chỉnh màu da.").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:76),spacing:6)],spacing:6) {
                ForEach(BodyShapePart.allCases){part in
                    Button{
                        shapePart=part
                        if !(settings.bodyShape ?? []).contains(where:{$0.part==part}){shapeMode=true;compare=false}
                    }label:{
                        VStack(spacing:5){
                            Text(part.title).font(.caption.weight(.medium)).lineLimit(1)
                            Text((settings.bodyShape ?? []).contains(where:{$0.part==part}) ? "Có vùng":"Chọn vùng").font(.system(size:9)).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(.vertical,10)
                            .background(shapePart==part ? accent.opacity(0.19):Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
                            .foregroundStyle(shapePart==part ? accent:Color.white)
                    }.buttonStyle(.plain)
                }
            }
            let anchors=settings.bodyShape ?? []
            let selected=anchors.filter{$0.part==shapePart}
            if !selected.isEmpty{
                control(shapePart.title+" · "+shapePart.axisTitle,value:Binding(get:{settings.bodyShape?.first(where:{$0.part==shapePart})?.amount ?? 0},set:{v in
                    settings.bodyShape=settings.bodyShape?.map{a in
                        var b=a;if b.part==shapePart{b.amount=v};return b
                    }
                }),range:-1...1)
                Text("−100% thu nhỏ · 0 giữ nguyên · +100% mở rộng (giới hạn biến dạng an toàn).").font(.caption2).foregroundStyle(.secondary)
                Button("Xóa vùng "+shapePart.title){remember();settings.bodyShape=anchors.filter{$0.part != shapePart};shapeMode=true}
                    .font(.caption)
            }else{
                Text("Chưa có vùng \(shapePart.title.lowercased()). Chạm lên vị trí tương ứng trong ảnh để chọn vùng.").font(.caption).foregroundStyle(accent)
            }
            Toggle("Chạm ảnh để thêm vùng",isOn:$shapeMode)
                .disabled(settings.cropRatio != 0 || settings.straighten != 0)
                .onChange(of:shapeMode){_,on in if on{compare=false;healingMode=false;removalMode=false;glassMode=false}}
            if shapeMode{
                control("Bán kính vùng chọn",value:$shapeRadius,range:0.04...0.40)
                Text("Mỗi lần chạm thêm một vùng. Có thể chọn cả hai tay hoặc hai chân.").font(.caption2).foregroundStyle(.secondary)
            }
            if settings.cropRatio != 0 || settings.straighten != 0{Text("Đặt lại cắt/xoay trước khi chọn vị trí mới.").font(.caption).foregroundStyle(.orange)}
            Button("Đặt lại toàn bộ hình thể"){remember();settings.bodyShape=anchors.map{var a=$0;a.amount=0;return a}}
                .font(.caption).disabled(anchors.isEmpty)
            Text("Đường nét nền gần vùng chỉnh cũng có thể thay đổi. Hãy dùng biểu tượng kính lúp để kiểm tra ảnh gốc kích thước đầy đủ.").font(.caption2).foregroundStyle(.secondary)
        }
    }
    @MainActor private func scanBody() async {
        guard let source,!busy,!shapeScanning else{return}
        let snapshot=revision
        shapeScanning=true;busy=true;error=""
        defer{if revision==snapshot{shapeScanning=false;busy=false}}
        do{
            let detected=try await Task.detached(priority:.userInitiated){try BodyReshapeEngine.detect(source)}.value
            guard revision==snapshot,!Task.isCancelled else{return}
            // Preserve any existing manual or adjusted regions.
            var merged=settings.bodyShape ?? []
            for anchor in detected where !merged.contains(where:{$0.part==anchor.part}){
                if merged.count<BodyReshapeEngine.maximumAnchors{merged.append(contentsOf:detected.filter{$0.part==anchor.part}.prefix(BodyReshapeEngine.maximumAnchors-merged.count))}
            }
            remember();settings.bodyShape=merged
            if merged.isEmpty{shapeMode=true;error="Không nhận diện đủ khớp. Chạm trực tiếp vào vùng muốn chỉnh."}
        }catch{if revision==snapshot{self.error=error.localizedDescription;shapeMode=true}}
    }

    private var regionPanel:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Chủ thể & hậu cảnh").font(.headline)
            control("Nâng sáng chủ thể",value:$settings.subjectEV,range:-0.5...0.8)
            control("Làm mờ hậu cảnh",value:$settings.backgroundBlur,range:0...1)
            control("Màu hậu cảnh",value:$settings.backgroundSat,range:0...1.5)
            if NeuralRegionEngine.available("SkySegSmall"){
                Text("Bầu trời · SkySegSmall").font(.headline)
                control("Sáng tối bầu trời",value:$settings.skyEV,range:-1...1)
                control("Màu bầu trời",value:$settings.skySat,range:0...1.5)
            }
            Text("Chi tiết chân dung · Vision Landmarks").font(.headline)
            control("Ánh sáng mắt",value:$settings.eyeLight,range:0...1)
            control("Màu môi",value:$settings.lipColor,range:-1...1)
            Button("Đặt lại vùng"){remember();settings.subjectEV=0;settings.backgroundBlur=0;settings.backgroundSat=1;settings.skyEV=0;settings.skySat=1;settings.eyeLight=0;settings.lipColor=0}
            Text("Apple Vision tách tiền cảnh; không có chủ thể thì báo lỗi thay vì sửa toàn ảnh.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var compositionPanel:some View {
        VStack(alignment:.leading,spacing:10) {
            Button("AI cân đường chân trời",systemImage:"level"){Task{await autoHorizon()}}
            control("Xoay cân bằng",value:$settings.straighten,range:-15...15)
            Picker("Tỷ lệ",selection:$settings.cropRatio){Text("Gốc").tag(0.0);Text("1:1").tag(1.0);Text("4:5").tag(0.8);Text("9:16").tag(9.0/16.0);Text("16:9").tag(16.0/9.0)}
            Text("Cắt giữa, tự bỏ mép trống khi xoay. Không mở rộng bằng ảnh sinh.").font(.caption).foregroundStyle(.secondary)
        }
    }
    @MainActor private func matchReference() async {
        guard let referenceItem,let source else{return}
        let snapshot=key;busy=true;error=""
        defer{if key.revision==snapshot.revision{busy=false}}
        do {
            guard let data=try await referenceItem.loadTransferable(type:Data.self) else{throw PhotoEngineError.invalid}
            let proposed=try await Task.detached(priority:.userInitiated){try AdvancedPhotoEngine.reference(source,target:data,existing:snapshot.settings)}.value
            guard !Task.isCancelled,key==snapshot else{return}
            remember();settings=proposed;busy=false
        }catch{if key==snapshot{self.error=error.localizedDescription}}
    }
    @MainActor private func autoHorizon() async {
        guard let source else{return};let snapshot=key;busy=true;error=""
        defer{if key.revision==snapshot.revision{busy=false}}
        do {
            let angle=try await Task.detached(priority:.userInitiated){try AdvancedPhotoEngine.horizon(source)}.value
            guard key==snapshot else{return};remember();settings.straighten=angle
        }catch{if key==snapshot{self.error=error.localizedDescription}}
    }
    @MainActor private func applyStyle(){
        guard let plan,let proposed=PersonalStyle.suggest(plan:plan,examples:PersonalStyle.load()) else{error="Cần ít nhất 3 mẫu cùng loại cảnh và độ sáng tương tự.";return}
        remember()
        settings.exposure=proposed.exposure;settings.midtone=proposed.midtone;settings.contrast=proposed.contrast;settings.saturation=proposed.saturation;settings.warmth=proposed.warmth;settings.tint=proposed.tint;settings.vibrance=proposed.vibrance;settings.shadows=proposed.shadows;settings.highlights=proposed.highlights
        error=""
    }
    private var exportPanel: some View {
        VStack(alignment:.leading,spacing:10) {
            Picker("Định dạng",selection:$format) { ForEach(["PNG16","PNG","JPEG","HEIC"],id:\.self) { Text($0=="PNG16" ? "PNG 16-bit":$0).tag($0) } }.pickerStyle(.segmented)
            Picker("Kích thước",selection:$size) { Text("Gốc").tag(100000); Text("4096 px").tag(4096); Text("2048 px").tag(2048); Text("1024 px").tag(1024) }
            Toggle("Neural Restoration · Khử ô vuông AI",isOn:$neural).disabled(!Neural8KEngine.available)
                .onChange(of:neural){_,on in if on && format=="PNG16"{format="PNG"}}
            if neural {
                Picker("Hệ số",selection:$neuralScale){Text("1× phục hồi").tag(1);Text("2×").tag(2);Text("4×").tag(4);Text("8K").tag(8)}.pickerStyle(.segmented)
                Text("RealPLKSR khử nén trước hậu kỳ · Real-ESRGAN tái tạo chi tiết · ghép ô chồng lấn. 8K: cạnh dài 7680 px; có thể kết hợp nội suy cuối. Giới hạn \(NeuralRestoration.maximumPixels()/1_000_000) MP.").font(.caption)
            }
            if !Neural8KEngine.available {Text("Mô hình phục hồi AI chưa có trong bản build này.").font(.caption).foregroundStyle(.orange)}
            Button { Task { await export() } } label: { Label(exporting ? "Đang xuất…" : "Tạo bản sao chất lượng cao",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black).disabled(exporting || busy || rendering || previewFailed)
            if let output {
                ShareLink(item:output) { Label("Chia sẻ / Lưu vào Tệp",systemImage:"square.and.arrow.up") }
                Button { Task { await save(output) } } label: { Label("Lưu vào ứng dụng Ảnh",systemImage:"square.and.arrow.down") }
            }
            Text(neural ? "PNG không nén mất dữ liệu được khuyên dùng cho phục hồi neural 8-bit. AI có thể tái tạo chi tiết khác nguồn.": "PNG 16-bit giữ chuyển sắc, không tạo chi tiết AI. Gốc giữ kích thước nguồn (trừ cắt ảnh).").font(.caption).foregroundStyle(.secondary)
        }
    }
    @MainActor private func inspectFullResolution() async {
        guard let source,!reviewBusy else{return}
        let snapshot=key,faces=faces,isOriginal=compare
        reviewBusy=true;error=""
        defer{reviewBusy=false}
        do {
            let image=try await Task.detached(priority:.userInitiated) {
                let im=try IntelligentPhotoEngine.image(source)
                // Keep memory bounded instead of silently downsampling the review.
                guard im.extent.width*im.extent.height<=Double(NeuralRestoration.maximumPixels()) else{throw PhotoEngineError.modelTooLarge}
                return try IntelligentPhotoEngine.preview(source,settings:isOriginal ? PhotoSettings():snapshot.settings,faces:isOriginal ? []:faces,strength:isOriginal ? 1:snapshot.strength,limit:100000)
            }.value
            guard key==snapshot,compare==isOriginal else{return}
            reviewImage=image;fullResolutionReview=true
        }catch{self.error=error.localizedDescription}
    }
    @MainActor private func auto() async {
        guard let source,!busy else { return }
        let token=revision,look=requestedLook,bodyShape=settings.bodyShape; busy=true; error=""
        do {
            let result=try await Task.detached(priority:.userInitiated) {
                var plan=try IntelligentPhotoEngine.analyze(source,preset:look)
                var updated=plan.settings;updated.bodyShape=bodyShape
                plan=PhotoPlan(settings:updated,faces:plan.faces,scene:plan.scene,before:plan.before,after:plan.after,summary:plan.summary,accepted:plan.accepted,pixelChange:plan.pixelChange,aestheticBefore:plan.aestheticBefore,aestheticAfter:plan.aestheticAfter)
                let rendered=try IntelligentPhotoEngine.preview(source,settings:plan.settings,faces:plan.faces,strength:1)
                return (plan,rendered)
            }.value
            guard !Task.isCancelled,token==revision else { return }
            remember(); plan=result.0; settings=result.0.settings; preview=result.1; localFaces=true; compare=false; strength=1; revision=UUID(); busy=false
        } catch { if token==revision { self.error=error.localizedDescription; busy=false } }
    }
    @MainActor private func export() async {
        guard let source,!exporting,!previewFailed,!rendering else { return }
        exporting=true; error=""; output=nil
        let snapshot=key,f=faces,fmt=format,sz=size,ai=neural,multiplier=neuralScale
        defer { exporting=false }
        do {
            let url=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.export(source,settings:snapshot.settings,faces:f,strength:snapshot.strength,format:fmt,limit:sz,quality:1.0,neural:ai,neuralScale:multiplier) }.value
            if key==snapshot && neural==ai && neuralScale==multiplier && size==sz && format==fmt { output=url } else { try? FileManager.default.removeItem(at:url) }
        } catch { self.error=error.localizedDescription }
    }
    @MainActor private func save(_ url:URL) async {
        let access=await PHPhotoLibrary.requestAuthorization(for:.addOnly)
        guard access == .authorized || access == .limited else { error="Chưa được cấp quyền lưu ảnh."; return }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL:url) }
            error="Đã lưu bản sao vào ứng dụng Ảnh."
        } catch { self.error=error.localizedDescription }
    }
}
