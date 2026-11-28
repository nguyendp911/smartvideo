import SwiftUI
import UIKit

struct StudioReviewRow:Identifiable{
    let shot:Shot
    let stats:ProColorStatistics
    var id:UUID{shot.id}
    var warning:Bool{stats.white>0.08 || stats.black>0.08}
}
struct StudioPhotoReview:View{
    let shots:[Shot]
    let vault:Vault
    @State private var rows:[StudioReviewRow]=[]
    @State private var selected=Set<UUID>()
    @State private var progress=0
    @State private var scanning=false
    @State private var scanned=false
    @State private var filter="Tất cả"
    @State private var task:Task<Void,Never>?
    private var visible:[StudioReviewRow]{
        switch filter{
        case "Sáng tối":return rows.filter(\.warning)
        case "Ít chi tiết":return rows.sorted{$0.stats.edge<$1.stats.edge}
        case "Đã chọn":return rows.filter{selected.contains($0.id)}
        default:return rows
        }
    }
    private var chosen:[Shot]{shots.filter{selected.contains($0.id)}}
    var body:some View{
        VStack(spacing:10){
            HStack{
                VStack(alignment:.leading,spacing:3){Text("PHOTO REVIEW").font(.caption2.monospaced()).foregroundStyle(gold);Text("Tuyển chọn ảnh").font(.system(.title,design:.serif))}
                Spacer()
                Button(scanned ? "Quét lại":"Phân tích"){scan()}.buttonStyle(.borderedProminent).disabled(scanning || shots.isEmpty)
            }.padding(.horizontal)
            if scanning{ProgressView(value:Double(progress),total:Double(max(1,shots.count))){Text("\(progress)/\(shots.count) ảnh")}.padding(.horizontal)}
            if scanned{Text("Đọc được \(rows.count)/\(shots.count) ảnh · \(rows.filter(\.warning).count) ảnh cần xem sáng/tối").font(.caption).foregroundStyle(.secondary)}
            Picker("Lọc",selection:$filter){ForEach(["Tất cả","Sáng tối","Ít chi tiết","Đã chọn"],id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented).padding(.horizontal)
            ScrollView{
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                    ForEach(visible){r in
                        Button{
                            if selected.contains(r.id){selected.remove(r.id)}else{selected.insert(r.id)}
                        }label:{
                            VStack(alignment:.leading,spacing:4){
                                DiskImage(url:vault.thumbnail(r.id),limit:350).scaledToFill().frame(height:130).clipped()
                                    .overlay(alignment:.topTrailing){Image(systemName:selected.contains(r.id) ? "checkmark.circle.fill":"circle").foregroundStyle(selected.contains(r.id) ? gold:.white).padding(8).background(.black.opacity(0.5),in:Circle()).padding(5)}
                                Text(r.shot.day).font(.caption.weight(.medium))
                                Text("Sát trắng \(r.stats.white*100,specifier:"%.0f")% · đen \(r.stats.black*100,specifier:"%.0f")%").font(.caption2).foregroundStyle(r.warning ? .orange:.secondary)
                                Text("Chi tiết \(r.stats.edge,specifier:"%.3f")").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }.padding(5).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
                if visible.isEmpty && !scanning{Text(scanned ? "Không có ảnh trong bộ lọc.":"Phân tích ảnh gốc để bắt đầu.").font(.caption).padding()}
                Text("Chỉ số kỹ thuật từ ảnh mẫu thu nhỏ, không phải điểm đẹp hoặc kết luận ảnh bị mờ. Không tự xóa ảnh.").font(.caption2).foregroundStyle(.secondary).padding()
            }
            HStack{
                Button("Bỏ chọn"){selected=[]}.disabled(selected.isEmpty)
                Spacer()
                NavigationLink{CreativeStudio(shots:chosen,vault:vault)}label:{Label("Chỉnh \(chosen.count) ảnh",systemImage:"slider.horizontal.3")}.buttonStyle(.borderedProminent).disabled(chosen.isEmpty || scanning)
            }.padding(.horizontal).padding(.bottom,8)
        }.background(night).navigationTitle("Photo Review").navigationBarTitleDisplayMode(.inline)
        .onDisappear{task?.cancel();scanning=false}
    }
    private func scan(){
        task?.cancel();rows=[];selected=[];progress=0;scanned=false;scanning=true
        let input=shots,v=vault
        task=Task{
            for shot in input{
                guard !Task.isCancelled else{return}
                let url=v.picture(shot,original:true)
                let stats=await Task.detached(priority:.utility){ProColorStatistics.url(url)}.value
                guard !Task.isCancelled else{return}
                if let stats{rows.append(StudioReviewRow(shot:shot,stats:stats))}
                progress+=1
            }
            scanning=false;scanned=true
        }
    }
}
