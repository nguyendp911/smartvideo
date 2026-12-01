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
    @State private var localFaces = true
    @State private var compare = false
    @State private var busy = false
    @State private var exporting = false
    @State private var rendering = false
    @State private var error = ""
    @State private var output: URL?
    @State private var format = "JPEG"
    @State private var size = 100000
    @State private var tab = "AI"
    @State private var revision = UUID()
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
                        Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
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
                if source != nil {
                    HStack {
                        Button { compare.toggle() } label: { Label(compare ? "Ảnh gốc" : "Đã chỉnh",systemImage:"rectangle.split.2x1") }.buttonStyle(.bordered).tint(accent)
                        Spacer()
                        if rendering { ProgressView().controlSize(.small) }
                        Button { if let last = undo.popLast() { settings=last.settings; plan=last.plan; strength=last.strength; localFaces=last.localFaces; revision=UUID() } } label: { Image(systemName:"arrow.uturn.backward") }.disabled(undo.isEmpty || busy)
                        Button { remember(); settings=PhotoSettings(); plan=nil; localFaces=false; compare=false; strength=1; revision=UUID() } label: { Image(systemName:"arrow.counterclockwise") }.disabled(busy)
                    }.padding(12)
                    Picker("Công cụ",selection:$tab) { ForEach(["AI","Ánh sáng","Màu","Chi tiết","Xuất"],id:\.self) { Text($0).tag($0) } }.pickerStyle(.segmented).padding(.horizontal,12)
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            if tab == "AI" { aiPanel }
                            if tab == "Ánh sáng" {
                                control("Phơi sáng",value:$settings.exposure,range:-2...2)
                                control("Tương phản",value:$settings.contrast,range:0.65...1.5)
                                control("Vùng sáng",value:$settings.highlights,range:-1...0)
                                control("Vùng tối",value:$settings.shadows,range:0...1)
                            }
                            if tab == "Màu" {
                                control("Bão hòa",value:$settings.saturation,range:0...2)
                                control("Nhiệt độ màu",value:$settings.warmth,range:-1...1)
                                control("Sắc thái",value:$settings.tint,range:-1...1)
                                control("Vibrance",value:$settings.vibrance,range:-1...1)
                            }
                            if tab == "Chi tiết" {
                                control("Khử nhiễu",value:$settings.noise,range:0...1)
                                control("Độ nét",value:$settings.sharpness,range:0...1)
                                Text("Khử nhiễu và tăng nét bằng Core Image; không tái tạo chi tiết bằng mô hình sinh ảnh.").font(.caption).foregroundStyle(.secondary)
                            }
                            if tab == "Xuất" { exportPanel }
                            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange) }
                        }.padding(16)
                    }.frame(height:260).disabled(busy || exporting)
                } else if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange).padding() }
            }.background(Color(red:0.07,green:0.08,blue:0.09))
            .toolbar(.hidden,for:.navigationBar)
        }
        .task(id:selection) {
            guard let selection else { return }
            let token=UUID(); revision=token; busy=true; source=nil; original=nil; preview=nil; plan=nil; output=nil; error=""; settings=PhotoSettings(); undo=[]; strength=1; localFaces=true; compare=false; tab="AI"
            do {
                guard let data=try await selection.loadTransferable(type:Data.self) else { throw PhotoEngineError.invalid }
                let result=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.preview(data,settings:PhotoSettings(),faces:[],strength:1) }.value
                guard !Task.isCancelled,revision==token else { return }
                source=data; original=result; preview=result; busy=false; revision=UUID()
                await auto()
            } catch { if revision==token && !Task.isCancelled { self.error=error.localizedDescription; busy=false } }
        }
        .onChange(of:format) { _,_ in output=nil }
        .onChange(of:size) { _,_ in output=nil }
        .task(id:key) {
            output=nil
            guard let source else { rendering=false; return }
            let snapshot=key, f=faces
            rendering=true
            do {
                try await Task.sleep(for:.milliseconds(120))
                let result=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.preview(source,settings:snapshot.settings,faces:f,strength:snapshot.strength) }.value
                guard !Task.isCancelled,key==snapshot else { return }
                preview=result; rendering=false
            } catch { if !Task.isCancelled,key==snapshot { self.error=error.localizedDescription; rendering=false } }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment:.leading,spacing:3) {
                Text("ViePN Photo AI").font(.system(size:23,weight:.semibold,design:.serif))
                Text("INTELLIGENT PHOTO STUDIO").font(.system(size:9,weight:.medium,design:.monospaced)).tracking(2).foregroundStyle(accent)
            }
            Spacer()
            PhotosPicker(selection:$selection,matching:.images) { Image(systemName:"photo.on.rectangle").font(.title3).frame(width:44,height:44) }.tint(accent).disabled(exporting)
        }.padding(.horizontal,16).padding(.vertical,12)
    }

    private var aiPanel: some View {
        VStack(alignment:.leading,spacing:10) {
            Button { Task { await auto() } } label: {
                HStack { Image(systemName:"wand.and.stars"); Text("AI Auto Pro").fontWeight(.semibold); Spacer(); Image(systemName:"arrow.right") }.padding(12).foregroundStyle(.black).background(accent,in:RoundedRectangle(cornerRadius:12))
            }.disabled(busy)
            control("Cường độ",value:$strength,range:0...1)
            if let plan {
                HStack { Text(plan.scene).font(.subheadline.weight(.medium)); Spacer(); Label(plan.accepted ? "Đạt kiểm tra kỹ thuật" : "Giữ nguyên ảnh",systemImage:plan.accepted ? "checkmark.shield" : "shield").font(.caption).foregroundStyle(accent) }
                Text(plan.summary.isEmpty ? "Không có chỉnh sửa tự động đáng kể." : plan.summary.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                HStack {
                    metric("Độ sáng",plan.before.median,plan.after.median)
                    metric("Sát trắng",plan.before.clippedLight,plan.after.clippedLight)
                    metric("Sát đen",plan.before.clippedDark,plan.after.clippedDark)
                }
                if !plan.faces.isEmpty { Toggle("Nâng sáng khuôn mặt",isOn:$localFaces).tint(accent) }
                Text("Chỉ số của đề xuất AI ban đầu, không phải điểm thẩm mỹ. Ảnh gốc không bị ghi đè.").font(.caption2).foregroundStyle(.secondary)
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
    private var exportPanel: some View {
        VStack(alignment:.leading,spacing:10) {
            Picker("Định dạng",selection:$format) { ForEach(["JPEG","HEIC","PNG"],id:\.self) { Text($0) } }.pickerStyle(.segmented)
            Picker("Kích thước",selection:$size) { Text("Gốc").tag(100000); Text("4096 px").tag(4096); Text("2048 px").tag(2048) }
            Button { Task { await export() } } label: { Label(exporting ? "Đang xuất…" : "Tạo bản sao chất lượng cao",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black).disabled(exporting || busy || rendering)
            if let output {
                ShareLink(item:output) { Label("Chia sẻ / Lưu vào Tệp",systemImage:"square.and.arrow.up") }
                Button { Task { await save(output) } } label: { Label("Lưu vào ứng dụng Ảnh",systemImage:"square.and.arrow.down") }
            }
            Text("Xuất SDR sRGB, giữ kích thước gốc khi chọn Gốc, không sao chép GPS hoặc EXIF.").font(.caption).foregroundStyle(.secondary)
        }
    }
    @MainActor private func auto() async {
        guard let source,!busy else { return }
        let token=revision; busy=true; error=""
        do {
            let result=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.analyze(source) }.value
            guard !Task.isCancelled,token==revision else { return }
            remember(); plan=result; settings=result.settings; localFaces=true; compare=false; strength=1; revision=UUID(); busy=false
        } catch { if token==revision { self.error=error.localizedDescription; busy=false } }
    }
    @MainActor private func export() async {
        guard let source,!exporting else { return }
        exporting=true; error=""; output=nil
        let snapshot=key,f=faces,fmt=format,sz=size
        defer { exporting=false }
        do {
            let url=try await Task.detached(priority:.userInitiated) { try IntelligentPhotoEngine.export(source,settings:snapshot.settings,faces:f,strength:snapshot.strength,format:fmt,limit:sz,quality:0.96) }.value
            if key==snapshot { output=url } else { try? FileManager.default.removeItem(at:url) }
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
