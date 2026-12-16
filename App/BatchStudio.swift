import SwiftUI
import PhotosUI

struct BatchStudio: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items:[PhotosPickerItem]=[]
    @State private var files:[URL]=[]
    @State private var busy=false
    @State private var completed=0
    @State private var failures=0
    @State private var task:Task<Void,Never>?
    @State private var strength=1.0
    @State private var format="JPEG"
    var body:some View {
        NavigationStack {
            List {
                Section("Ảnh trong album") {
                    PhotosPicker(selection:$items,maxSelectionCount:30,matching:.images) { Label("Chọn ảnh (\(items.count))",systemImage:"photo.stack") }.disabled(busy)
                    Slider(value:$strength,in:0...1){Text("Cường độ")}
                    Text("Cường độ \(Int(strength*100))%").font(.caption)
                    Picker("Định dạng",selection:$format){Text("JPEG").tag("JPEG");Text("HEIC").tag("HEIC");Text("PNG").tag("PNG")}
                }.disabled(busy)
                Section("Tự chỉnh từng ảnh") {
                    Button("Bắt đầu tự chỉnh"){start()}.disabled(items.isEmpty || busy)
                    if busy { ProgressView(value:Double(completed),total:Double(max(1,items.count)));Button("Dừng",role:.destructive){task?.cancel()} }
                    Text(failures>0 ? "Đã xử lý \(completed)/\(items.count) · \(failures) ảnh lỗi":"Đã xử lý \(completed)/\(items.count)")
                    if !files.isEmpty { ShareLink(items:files){Label("Chia sẻ \(files.count) ảnh",systemImage:"square.and.arrow.up")} }
                }
                Text("Mỗi ảnh được chỉnh riêng và xuất ở kích thước gốc. Ảnh không rời khỏi máy.").font(.caption)
            }.navigationTitle("Chỉnh hàng loạt").toolbar{Button("Xong"){dismiss()}.disabled(busy)}
        }.onDisappear{task?.cancel()}
    }
    @MainActor private func start(){
        let input=items,s=strength,f=format
        files=[];completed=0;failures=0;busy=true
        task=Task {
            defer{busy=false}
            for item in input {
                if Task.isCancelled{break}
                do {
                    guard let data=try await item.loadTransferable(type:Data.self) else{throw PhotoEngineError.invalid}
                    let result=try await Task.detached(priority:.utility){
                        try autoreleasepool {
                            let p=try IntelligentPhotoEngine.analyze(data)
                            return try IntelligentPhotoEngine.export(data,settings:p.settings,faces:p.faces,strength:s,format:f,limit:100000,quality:0.96)
                        }
                    }.value
                    if Task.isCancelled {try? FileManager.default.removeItem(at:result);break}
                    files.append(result)
                } catch {if Task.isCancelled{break};failures+=1}
                completed+=1
            }
        }
    }
}
