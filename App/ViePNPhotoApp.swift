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
    @StateObject private var renderer = PreviewRenderer()
    @State private var plan: PhotoPlan?
    @State private var settings = PhotoSettings()
    @State private var strength = 1.0
    @State private var requestedLook:PremiumLook?
    @State private var lookThumbnails:[PremiumLook:UIImage]=[:]
    @State private var localFaces = true
    @State private var compare = false
    @State private var busy = false
    @State private var exporting = false
    @State private var error = ""
    @State private var output: URL?
    @State private var format = "PNG16"
    @State private var size = 100000
    @State private var tab: EditorTab = .ai
    @State private var batch=false
    @State private var referenceItem:PhotosPickerItem?
    @State private var retouchTool: RetouchTool = .none
    @State private var shapeMode=false
    @State private var shapePart:BodyShapePart = .chest
    @State private var shapeRadius=0.16
    @State private var shapeScanning=false
    @State private var glassRadius=0.07
    @State private var removalRadius=0.05
    @State private var healSource:CGPoint?
    @State private var healRadius=0.025
    @State private var brushPreview=false
    @State private var neural=false
    @State private var neuralScale=2
    @State private var styleCount=PersonalStyle.load().count
    @State private var fullResolutionReview=false
    @State private var reviewImage:UIImage?
    @State private var reviewBusy=false
    @State private var revision = UUID()
    private struct EditSnapshot { let settings: PhotoSettings; let plan: PhotoPlan?; let strength: Double; let localFaces: Bool }
    @State private var undo: [EditSnapshot] = []
    @State private var redo: [EditSnapshot] = []
    private let accent = Theme.accent
    private var faces: [FaceAdjustment] { localFaces ? (plan?.faces ?? []) : [] }
    /// Only true when building the edit takes noticeably long (model inference).
    private var rendering: Bool { renderer.slow }
    private var previewFailed: Bool { renderer.failure != nil }
    private var message: String { renderer.failure ?? error }
    /// Tap tools work in source coordinates, so they need an uncropped, unrotated image.
    private var geometryEdited: Bool { settings.straighten != 0 || settings.cropRatio != 0 }
    private struct RenderKey: Equatable { let settings: PhotoSettings; let strength: Double; let faces: Bool; let revision: UUID }
    private var key: RenderKey { RenderKey(settings:settings,strength:strength,faces:localFaces,revision:revision) }

    // MARK: Undo / redo

    private var snapshot: EditSnapshot { EditSnapshot(settings:settings,plan:plan,strength:strength,localFaces:localFaces) }
    private func remember() {
        undo.append(snapshot)
        if undo.count > 80 { undo.removeFirst(undo.count - 80) }
        redo.removeAll()
    }
    private func restore(_ s: EditSnapshot) { settings=s.settings; plan=s.plan; strength=s.strength; localFaces=s.localFaces; healSource=nil; revision=UUID() }
    private func undoEdit() { guard let last=undo.popLast() else{return}; redo.append(snapshot); restore(last) }
    private func redoEdit() { guard let next=redo.popLast() else{return}; undo.append(snapshot); restore(next) }
    private func resetAll() { remember(); settings=PhotoSettings(); plan=nil; localFaces=false; compare=false; strength=1; healSource=nil; revision=UUID() }

    // MARK: Layout

    var body: some View {
        NavigationStack {
            Group {
                if let base = renderer.base, source != nil { editor(base) } else { welcome }
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden,for:.navigationBar)
        }
        .sheet(isPresented:$batch){BatchStudio()}
        .sheet(isPresented:$fullResolutionReview){if let reviewImage{FullResolutionReview(image:reviewImage)} }
        .task(id:referenceItem){await matchReference()}
        .task(id:selection) {
            guard let selection else { return }
            let token=UUID(); revision=token; busy=true; source=nil; original=nil; renderer.reset(nil); RenderCache.shared.removeAll(); requestedLook=nil; lookThumbnails=[:]; plan=nil; output=nil; error=""; settings=PhotoSettings(); undo=[]; redo=[]; strength=1; localFaces=true; compare=false; tab = .ai; referenceItem=nil; retouchTool = .none; shapeMode=false; shapeScanning=false; shapePart = .chest; healSource=nil; neural=false
            do {
                guard let data=try await selection.loadTransferable(type:Data.self) else { throw PhotoEngineError.invalid }
                // Decode and downscale once; every later edit renders from this base.
                let base=try await Task.detached(priority:.userInitiated) { try PreviewBase.make(data) }.value
                guard !Task.isCancelled,revision==token else { return }
                source=data; original=base.thumbnail; renderer.reset(base); busy=false; revision=UUID()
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
        // Every slider tick requests a new frame; the renderer keeps only the
        // latest request, so the canvas follows the finger without a debounce.
        .onChange(of:key) { _,_ in
            output=nil
            guard source != nil else { return }
            renderer.request(settings:settings,faces:faces,strength:strength)
        }
    }

    private var welcome: some View {
        VStack(spacing:18) {
            Spacer()
            Image(systemName:"camera.aperture").font(.system(size:54,weight:.ultraLight)).foregroundStyle(accent)
            VStack(spacing:6) {
                Text("ViePN Photo AI").font(.system(size:30,weight:.semibold,design:.serif))
                Text("INTELLIGENT PHOTO STUDIO").font(.system(size:10,weight:.medium,design:.monospaced)).tracking(3).foregroundStyle(accent)
            }
            if busy {
                ProgressView("Đang mở ảnh…").padding(.top,8)
            } else {
                PhotosPicker(selection:$selection,matching:.images) {
                    Label("Chọn ảnh",systemImage:"photo.on.rectangle").font(.headline).frame(maxWidth:260).padding(.vertical,14).background(accent,in:Capsule()).foregroundStyle(.black)
                }
                Button{batch=true}label:{Label("Chỉnh hàng loạt",systemImage:"square.stack").font(.subheadline)}.tint(.white.opacity(0.8))
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center).padding(.horizontal) }
            Spacer()
            Text("Xử lý hoàn toàn trên iPhone · ảnh gốc không bị ghi đè").font(.caption2).foregroundStyle(.secondary).padding(.bottom,12)
        }.frame(maxWidth:.infinity)
    }

    private func editor(_ base: PreviewBase) -> some View {
        VStack(spacing:0) {
            topBar
            ZStack {
                EditorCanvas(edited:renderer.output ?? base.image,original:base.image,forceOriginal:compare,marks:canvasMarks,tapEnabled:tapEnabled,onTap:handleTap)
                if busy { ProgressView("Đang phân tích…").padding(16).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)) }
                if rendering || reviewBusy {
                    ProgressView().controlSize(.small).padding(12)
                        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topTrailing).allowsHitTesting(false)
                }
            }
            .frame(maxHeight:.infinity)
            .background(Color.black)
            toolPanel
            toolBar
        }
    }

    private var topBar: some View {
        HStack(spacing:2) {
            PhotosPicker(selection:$selection,matching:.images) { BarIcon(symbol:"photo.on.rectangle",label:"Chọn ảnh khác") }.disabled(exporting)
            Button{batch=true}label:{BarIcon(symbol:"square.stack",label:"Chỉnh hàng loạt")}.disabled(busy || exporting)
            Spacer()
            Button{undoEdit()}label:{BarIcon(symbol:"arrow.uturn.backward",label:"Hoàn tác")}.disabled(undo.isEmpty || busy)
            Button{redoEdit()}label:{BarIcon(symbol:"arrow.uturn.forward",label:"Làm lại")}.disabled(redo.isEmpty || busy)
            BarIcon(symbol:compare ? "square.split.2x1.fill":"square.split.2x1",label:"Giữ để xem ảnh gốc")
                .foregroundStyle(compare ? accent:Color.white.opacity(0.9))
                .gesture(DragGesture(minimumDistance:0).onChanged{_ in if !compare{compare=true}}.onEnded{_ in compare=false})
                .accessibilityAddTraits(.isButton)
                .accessibilityAction{compare.toggle()}
            Button{Task{await inspectFullResolution()}}label:{BarIcon(symbol:"plus.magnifyingglass",label:"Kiểm tra ảnh độ phân giải gốc")}
                .disabled(busy || rendering || reviewBusy || exporting || previewFailed)
            Menu {
                Button(role:.destructive){resetAll()}label:{Label("Đặt lại tất cả chỉnh sửa",systemImage:"arrow.counterclockwise")}
            } label: { BarIcon(symbol:"ellipsis.circle",label:"Tùy chọn khác") }.disabled(busy)
            Button{selectTab(.export)}label:{
                Text("Xuất").font(.system(size:14,weight:.semibold)).padding(.horizontal,14).padding(.vertical,7).background(accent,in:Capsule()).foregroundStyle(.black)
            }.padding(.leading,6).disabled(busy)
        }
        .tint(.white.opacity(0.9))
        .padding(.horizontal,8)
        .frame(height:48)
    }

    private var toolPanel: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                switch tab {
                case .ai: aiPanel
                case .light: lightPanel
                case .color: colorPanel
                case .detail: detailPanel
                case .retouch: retouchPanel
                case .regions: regionPanel
                case .body: bodyShapePanel
                case .crop: compositionPanel
                case .export: exportPanel
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.orange) }
            }
            .padding(.horizontal,18).padding(.vertical,14)
            .frame(maxWidth:.infinity,alignment:.leading)
        }
        .frame(height:236)
        .background(Theme.panel)
        .disabled(busy || exporting)
    }

    private var toolBar: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:0) {
                ForEach(EditorTab.allCases) { item in
                    Button{selectTab(item)}label:{
                        VStack(spacing:4) {
                            Image(systemName:item.icon).font(.system(size:19,weight:tab==item ? .semibold:.regular)).frame(height:22)
                            Text(item.title).font(.system(size:10,weight:.medium)).lineLimit(1)
                        }
                        .frame(width:68,height:54)
                        .foregroundStyle(tab==item ? accent:Color.white.opacity(0.55))
                        .overlay(alignment:.top){ if tab==item { Capsule().fill(accent).frame(width:18,height:2) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab==item ? .isSelected:[])
                }
            }.padding(.horizontal,6)
        }
        .frame(height:58)
        .background(Theme.bar)
    }

    private func selectTab(_ item: EditorTab) {
        guard item != tab else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        tab=item; retouchTool = .none; shapeMode=false; healSource=nil; brushPreview=false
        if item == .body, settings.bodyShape == nil { Task{await scanBody()} }
    }

    // MARK: Canvas interaction

    private var tapEnabled: Bool { !compare && ((tab == .retouch && retouchTool != .none) || (tab == .body && shapeMode)) }

    private var activeBrushRadius: Double? {
        switch retouchTool {
        case .none: return nil
        case .remove: return removalRadius
        case .heal: return healRadius
        case .glass: return glassRadius
        }
    }

    private var canvasMarks: CanvasMarks {
        guard !geometryEdited else { return .empty }
        var m = CanvasMarks()
        if tab == .retouch {
            for spot in settings.removal { m.spots.append(CanvasMarks.Spot(center:CGPoint(x:spot.x,y:spot.y),radius:CGFloat(spot.radius),style:.removal)) }
            for spot in settings.glassSpots ?? [] { m.spots.append(CanvasMarks.Spot(center:CGPoint(x:spot.x,y:spot.y),radius:CGFloat(spot.radius),style:.glass)) }
            for h in settings.healing {
                let from=CGPoint(x:h.sx,y:h.sy), to=CGPoint(x:h.tx,y:h.ty)
                m.links.append(CanvasMarks.Link(from:from,to:to))
                m.spots.append(CanvasMarks.Spot(center:from,radius:CGFloat(h.radius),style:.healSource))
                m.spots.append(CanvasMarks.Spot(center:to,radius:CGFloat(h.radius),style:.healTarget))
            }
            if let s=healSource { m.spots.append(CanvasMarks.Spot(center:s,radius:CGFloat(healRadius),style:.pending)) }
            if brushPreview, let r=activeBrushRadius { m.spots.append(CanvasMarks.Spot(center:CGPoint(x:0.5,y:0.5),radius:CGFloat(r),style:.brush)) }
        }
        if tab == .body {
            m.ellipses=(settings.bodyShape ?? []).filter{$0.part==shapePart}
            if brushPreview { m.spots.append(CanvasMarks.Spot(center:CGPoint(x:0.5,y:0.5),radius:CGFloat(shapeRadius),style:.brush)) }
        }
        return m
    }

    /// `p` is in engine coordinates (0…1, y up).
    private func handleTap(_ p: CGPoint) {
        guard !geometryEdited,!busy,!rendering,!previewFailed,!exporting else{return}
        let haptic=UIImpactFeedbackGenerator(style:.light)
        if tab == .body && shapeMode {
            var anchors=settings.bodyShape ?? []
            guard anchors.count<BodyReshapeEngine.maximumAnchors else{error="Đã đạt giới hạn vùng. Xóa vùng cũ trước.";return}
            let v=anchors.first(where:{$0.part==shapePart})?.amount ?? 0
            remember()
            anchors.append(BodyReshapeEngine.manual(shapePart,x:Double(p.x),y:Double(p.y),radius:shapeRadius,amount:v))
            settings.bodyShape=anchors;error="";haptic.impactOccurred();return
        }
        switch retouchTool {
        case .none:
            return
        case .glass:
            guard (settings.glassSpots?.count ?? 0)<12 else{error="Tối đa 12 vùng kính.";return}
            remember();var spots=settings.glassSpots ?? [];spots.append(GlassSpot(x:Double(p.x),y:Double(p.y),radius:glassRadius));settings.glassSpots=spots
        case .remove:
            guard settings.removal.count<12 else {error="Tối đa 12 vùng xóa mỗi ảnh.";return}
            remember();settings.removal.append(RemovalSpot(x:Double(p.x),y:Double(p.y),radius:removalRadius))
        case .heal:
            if let a=healSource {
                guard settings.healing.count<40 else {error="Tối đa 40 điểm sửa.";return}
                remember();settings.healing.append(HealingPoint(sx:Double(a.x),sy:Double(a.y),tx:Double(p.x),ty:Double(p.y),radius:healRadius));healSource=nil
            }else{healSource=p}
        }
        haptic.impactOccurred()
    }

    // MARK: Panels

    private func control(_ title:String,value:Binding<Double>,range:ClosedRange<Double>,neutral:Double?=nil,reset:Double?=nil,unit:ProSlider.Unit = .signed) -> some View {
        ProSlider(title:title,value:value,range:range,neutral:neutral,reset:reset,unit:unit,onEditing:{ editing in if editing { remember() } })
    }
    /// Brush size: not part of the edit (no undo step); shows a ring on the photo while dragging.
    private func brush(_ title:String,value:Binding<Double>,range:ClosedRange<Double>) -> some View {
        ProSlider(title:title,value:value,range:range,unit:.percent,onEditing:{ brushPreview=$0 })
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
            control("Cường độ",value:$strength,range:0...1,reset:1,unit:.percent)
            if let plan {
                if let regions=settings.portraitRegions,!regions.isEmpty {
                    DisclosureGroup("Retouch theo vùng đã nhận diện") {
                        ForEach(PortraitPart.allCases.filter{part in regions.contains{$0.part==part}},id:\.self){part in
                            control(part.title,value:Binding(get:{settings.portraitRegions?.first(where:{$0.part==part})?.amount ?? 0},set:{v in settings.portraitRegions=settings.portraitRegions?.map{r in r.part==part ? PortraitRegion(part:r.part,mask:r.mask,x:r.x,y:r.y,width:r.width,height:r.height,amount:v):r}}),range:0...1,neutral:0)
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

    private var lightPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            control("Phơi sáng",value:$settings.exposure,range:-2...2,neutral:0)
            control("Trung độ",value:Binding(get:{settings.midtone ?? 0},set:{settings.midtone=$0}),range:-0.8...1,neutral:0)
            control("Tương phản",value:$settings.contrast,range:0.65...1.5,neutral:1)
            control("Vùng sáng",value:$settings.highlights,range:-1...0,neutral:0)
            control("Vùng tối",value:$settings.shadows,range:0...1,neutral:0)
        }
    }

    private var colorPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            control("Bão hòa",value:$settings.saturation,range:0...2,neutral:1)
            control("Nhiệt độ màu",value:$settings.warmth,range:-1...1,neutral:0)
            control("Sắc thái",value:$settings.tint,range:-1...1,neutral:0)
            control("Vibrance",value:$settings.vibrance,range:-1...1,neutral:0)
            PhotosPicker(selection:$referenceItem,matching:.images){Label("Khớp màu từ ảnh mẫu",systemImage:"photo.on.photo").font(.subheadline)}.tint(accent)
        }
    }

    private var detailPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            control("Khử nhiễu",value:$settings.noise,range:0...1,neutral:0)
            control("Độ nét",value:$settings.sharpness,range:0...1,neutral:0)
            control("Giảm mờ sương (tương phản)",value:$settings.dehaze,range:0...1,neutral:0)
            control("Làm dịu chi tiết khuôn mặt",value:$settings.portraitSoftness,range:0...1,neutral:0)
        }
    }

    private var availableRetouchTools: [RetouchTool] {
        RetouchTool.allCases.filter { $0 != .remove || NeuralRegionEngine.available("LaMa") }
    }

    private var retouchPanel: some View {
        VStack(alignment:.leading,spacing:12) {
            Picker("Công cụ",selection:$retouchTool) {
                ForEach(availableRetouchTools) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(geometryEdited)
            .onChange(of:retouchTool){_,_ in healSource=nil;compare=false}
            if geometryEdited {
                Text("Đặt lại cắt/xoay ở mục Bố cục để dùng công cụ chạm.").font(.caption).foregroundStyle(.orange)
            }
            switch retouchTool {
            case .none:
                Text("Chọn công cụ rồi chạm lên ảnh. Chụm hai ngón để phóng to vùng cần sửa.").font(.caption).foregroundStyle(.secondary)
            case .remove:
                Text("Chạm vào vật thể để AI lấp vùng ảnh.").font(.caption).foregroundStyle(.secondary)
                brush("Kích thước cọ",value:$removalRadius,range:0.01...0.18)
            case .heal:
                Text(healSource == nil ? "Chạm vùng ảnh sạch làm nguồn.":"Chạm điểm cần sửa.").font(.caption).foregroundStyle(accent)
                brush("Kích thước cọ",value:$healRadius,range:0.01...0.08)
            case .glass:
                Text("Chạm vùng kính chói để giảm ánh phản xạ sáng.").font(.caption).foregroundStyle(.secondary)
                brush("Kích thước cọ",value:$glassRadius,range:0.01...0.30)
            }
            HStack(spacing:16) {
                if !settings.removal.isEmpty { Button("Bỏ \(settings.removal.count) vùng xóa"){remember();settings.removal=[]} }
                if !settings.healing.isEmpty { Button("Bỏ \(settings.healing.count) điểm sửa"){remember();settings.healing=[];healSource=nil} }
                if !(settings.glassSpots ?? []).isEmpty { Button("Bỏ vùng kính"){remember();settings.glassSpots=nil} }
            }.font(.caption).tint(accent)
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
                }),range:-1...1,neutral:0)
                Text("−100 thu nhỏ · 0 giữ nguyên · +100 mở rộng (giới hạn biến dạng an toàn).").font(.caption2).foregroundStyle(.secondary)
                Button("Xóa vùng "+shapePart.title){remember();settings.bodyShape=anchors.filter{$0.part != shapePart};shapeMode=true}
                    .font(.caption)
            }else{
                Text("Chưa có vùng \(shapePart.title.lowercased()). Chạm lên vị trí tương ứng trong ảnh để chọn vùng.").font(.caption).foregroundStyle(accent)
            }
            Toggle("Chạm ảnh để thêm vùng",isOn:$shapeMode)
                .tint(accent)
                .disabled(geometryEdited)
                .onChange(of:shapeMode){_,on in if on{compare=false}}
            if shapeMode{
                brush("Bán kính vùng chọn",value:$shapeRadius,range:0.04...0.40)
                Text("Mỗi lần chạm thêm một vùng. Có thể chọn cả hai tay hoặc hai chân.").font(.caption2).foregroundStyle(.secondary)
            }
            if geometryEdited{Text("Đặt lại cắt/xoay trước khi chọn vị trí mới.").font(.caption).foregroundStyle(.orange)}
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
        VStack(alignment:.leading,spacing:12) {
            sectionHeader("Chủ thể & hậu cảnh")
            control("Nâng sáng chủ thể",value:$settings.subjectEV,range:-0.5...0.8,neutral:0)
            control("Làm mờ hậu cảnh",value:$settings.backgroundBlur,range:0...1,neutral:0)
            control("Màu hậu cảnh",value:$settings.backgroundSat,range:0...1.5,neutral:1)
            if NeuralRegionEngine.available("SkySegSmall"){
                sectionHeader("Bầu trời · SkySegSmall")
                control("Sáng tối bầu trời",value:$settings.skyEV,range:-1...1,neutral:0)
                control("Màu bầu trời",value:$settings.skySat,range:0...1.5,neutral:1)
            }
            sectionHeader("Chi tiết chân dung · Vision Landmarks")
            control("Ánh sáng mắt",value:$settings.eyeLight,range:0...1,neutral:0)
            control("Màu môi",value:$settings.lipColor,range:-1...1,neutral:0)
            Button("Đặt lại vùng"){remember();settings.subjectEV=0;settings.backgroundBlur=0;settings.backgroundSat=1;settings.skyEV=0;settings.skySat=1;settings.eyeLight=0;settings.lipColor=0}.font(.caption).tint(accent)
            Text("Apple Vision tách tiền cảnh; không có chủ thể thì báo lỗi thay vì sửa toàn ảnh.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var compositionPanel:some View {
        VStack(alignment:.leading,spacing:12) {
            Button("AI cân đường chân trời",systemImage:"level"){Task{await autoHorizon()}}.tint(accent)
            control("Xoay cân bằng",value:$settings.straighten,range:-15...15,neutral:0,unit:.degrees)
            Picker("Tỷ lệ",selection:$settings.cropRatio){Text("Gốc").tag(0.0);Text("1:1").tag(1.0);Text("4:5").tag(0.8);Text("9:16").tag(9.0/16.0);Text("16:9").tag(16.0/9.0)}.pickerStyle(.segmented)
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
            Toggle("Neural Restoration · Khử ô vuông AI",isOn:$neural).tint(accent).disabled(!Neural8KEngine.available)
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

    // MARK: Actions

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
                let plan=try IntelligentPhotoEngine.analyze(source,preset:look)
                var updated=plan.settings;updated.bodyShape=bodyShape
                return PhotoPlan(settings:updated,faces:plan.faces,scene:plan.scene,before:plan.before,after:plan.after,summary:plan.summary,accepted:plan.accepted,pixelChange:plan.pixelChange,aestheticBefore:plan.aestheticBefore,aestheticAfter:plan.aestheticAfter)
            }.value
            guard !Task.isCancelled,token==revision else { return }
            remember(); plan=result; settings=result.settings; localFaces=true; compare=false; strength=1; revision=UUID(); busy=false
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
