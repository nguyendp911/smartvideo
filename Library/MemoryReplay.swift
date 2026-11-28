import SwiftUI
import UIKit

enum MemoryReplayIndex{
    static func orderedDays(_ days:Set<String>,newest:Bool=false)->[String]{
        days.filter{$0.count==10 && LifeDate.date($0) != nil}.sorted{newest ? $0>$1:$0<$1}
    }
    static func adjacent(_ day:String,in days:[String],step:Int)->String?{
        let sorted=Array(Set(days)).sorted()
        return step<0 ? sorted.last(where:{$0<day}):sorted.first(where:{$0>day})
    }
    static func related(_ source:Shot,shots:[Shot])->[Shot]{
        func normalized(_ text:String)->String{text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"vi_VN")).lowercased().replacingOccurrences(of:"đ",with:"d").trimmingCharacters(in:.whitespacesAndNewlines)}
        func tags(_ s:Shot)->Set<String>{Set(s.tags.components(separatedBy:CharacterSet(charactersIn:",;")).map(normalized).filter{!$0.isEmpty})}
        let sourceTags=tags(source),sourceCollections=Set((source.collections ?? []).map(normalized)),session=normalized(source.session)
        return shots.filter{$0.deleted==nil && $0.id != source.id && $0.day != source.day}.compactMap{s->(Shot,Int)? in
            let sameSession = !session.isEmpty && normalized(s.session)==session
            let count=sourceTags.intersection(tags(s)).count
            let collections=sourceCollections.intersection(Set((s.collections ?? []).map(normalized))).count
            let score=(sameSession ? 4:0)+count*2+collections*3
            return score>0 ? (s,score):nil
        }.sorted{a,b in a.1==b.1 ? a.0.date>b.0.date:a.1>b.1}.prefix(30).map{$0.0}
    }
}
struct MemoryReplay:View{
    let title:String
    let days:[String]
    let shots:[Shot]
    let vault:Vault
    @ObservedObject private var archive=StoryArchive.shared
    @ObservedObject private var life=LifeArchive.shared
    @StateObject private var voice=StoryVoice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var index=0
    @State private var photoIndex=0
    @State private var automatic=false
    @State private var speed=5
    @State private var target:StoryTarget?
    @State private var saved=false
    @State private var exporting=false
    @State private var movie:URL?
    @State private var message=""
    private var ordered:[String]{MemoryReplayIndex.orderedDays(Set(days))}
    private var day:String{ordered.indices.contains(index) ? ordered[index]:""}
    private var items:[Shot]{shots.filter{$0.deleted==nil && $0.day==day}.sorted{$0.date<$1.date}}
    private var entry:StoryEntry?{archive.entry("period:"+day)}
    private var current:Shot?{items.indices.contains(photoIndex) ? items[photoIndex]:nil}
    private var caption:String{current.flatMap{entry?.captions[$0.id.uuidString] ?? archive.entry("photo:"+$0.id.uuidString)?.title} ?? ""}
    private var filmShots:[Shot]{
        let groups=Dictionary(grouping:shots.filter{$0.deleted==nil},by:\.day)
        return Array(ordered.compactMap{d in MemorySync.cover(groups[d] ?? [],entry:archive.entry("period:"+d))}.prefix(60))
    }
    var body:some View{
        NavigationStack{
            VStack(spacing:12){
                if ordered.isEmpty{ContentUnavailableView("Chưa có ngày để phát lại",systemImage:"photo.stack")}
                else{
                    HStack(spacing:4){
                        ProgressView(value:Double(index+1),total:Double(ordered.count)).tint(gold)
                        Text("\(index+1)/\(ordered.count)").font(.caption.monospacedDigit())
                    }.padding(.horizontal)
                    ZStack(alignment:.bottomLeading){
                        Color.black
                        if let shot=current{
                            DiskImage(url:vault.picture(shot),limit:1600).scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                        }else{
                            VStack(spacing:12){Image(systemName:"book.closed").font(.system(size:44)).foregroundStyle(gold);Text("Ngày lưu bằng câu chuyện")}.frame(maxWidth:.infinity,maxHeight:.infinity)
                        }
                        if items.count>1{
                            HStack{Button{photoIndex=max(0,photoIndex-1)}label:{Image(systemName:"chevron.left").frame(width:42,height:44)}.disabled(photoIndex==0)
                                Spacer();Text("\(photoIndex+1)/\(items.count)").font(.caption.monospacedDigit());Spacer()
                                Button{photoIndex=min(items.count-1,photoIndex+1)}label:{Image(systemName:"chevron.right").frame(width:42,height:44)}.disabled(photoIndex+1>=items.count)
                            }.padding(.horizontal,6).background(.black.opacity(0.6))
                        }
                    }.frame(maxHeight:.infinity).clipShape(RoundedRectangle(cornerRadius:14)).padding(.horizontal,12)
                    ScrollView{
                        VStack(alignment:.leading,spacing:8){
                            Text(TimelineIndex.label(day)).font(.caption.monospaced()).foregroundStyle(gold)
                            if let entry,!entry.title.isEmpty{Text(entry.title).font(.system(.title2,design:.serif))}
                            if !caption.isEmpty{Text(caption).font(.subheadline)}
                            if let entry,!entry.body.isEmpty{Text(entry.body).font(.subheadline).lineSpacing(4)}
                            ForEach(life.milestones(day)){m in Label(m.title,systemImage:m.icon).font(.caption).foregroundStyle(gold)}
                            if let audio=entry?.audio ?? current.flatMap({archive.entry("photo:"+$0.id.uuidString)?.audio}){
                                Button(voice.playing ? "Dừng lời kể":"Nghe lời kể",systemImage:voice.playing ? "stop.circle":"waveform"){automatic=false;if voice.playing{voice.stopPlayback()}else{voice.play(audio)}}.font(.caption)
                            }
                            Button("Đọc / viết câu chuyện ngày này",systemImage:"book"){automatic=false;voice.stopPlayback();target=MemorySync.target(day:day,shots:shots)}.font(.caption)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,16)
                    }.frame(maxHeight:155)
                    HStack{
                        Button{move(-1)}label:{Image(systemName:"backward.end.fill").frame(width:44,height:44)}.disabled(index==0)
                        Spacer()
                        Button{voice.stopPlayback();automatic.toggle()}label:{Image(systemName:automatic ? "pause.circle.fill":"play.circle.fill").font(.system(size:43)).foregroundStyle(gold)}
                        Spacer()
                        Button{move(1)}label:{Image(systemName:"forward.end.fill").frame(width:44,height:44)}.disabled(index+1>=ordered.count)
                    }.padding(.horizontal,20)
                    HStack{
                        Picker("Tốc độ",selection:$speed){Text("3 giây").tag(3);Text("5 giây").tag(5);Text("8 giây").tag(8)}.font(.caption)
                        Spacer()
                        Menu{
                            Button("Lưu các ngày thành Memory Thread"){saveThread()}.disabled(saved || ordered.count<2)
                            Button("Xuất phim dọc từ ảnh đại diện"){exportFilm()}.disabled(exporting || filmShots.isEmpty)
                        }label:{Label("Lưu / Xuất",systemImage:"square.and.arrow.up").font(.caption)}
                    }.padding(.horizontal)
                    if exporting{ProgressView("Đang xuất phim…").font(.caption)}
                    if let movie{ShareLink(item:movie){Label("Chia sẻ phim đã xuất",systemImage:"film")}.font(.caption)}
                    if !message.isEmpty{Text(message).font(.caption2).foregroundStyle(.secondary).padding(.horizontal)}
                }
            }.padding(.bottom,8).background(night)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar{Button("Đóng"){dismiss()}}
        }
        .task(id:"\(automatic)-\(index)-\(photoIndex)-\(speed)"){
            guard automatic else{return}
            do{try await Task.sleep(for:.seconds(speed))}catch{return}
            guard !Task.isCancelled else{return}
            if photoIndex+1<items.count{photoIndex+=1}else if index+1<ordered.count{move(1)}else{automatic=false}
        }
        .onChange(of:index){_,_ in if let s=current{MemoryVisitLog.mark(s.id)}}
        .onChange(of:photoIndex){_,_ in voice.stopPlayback();if let s=current{MemoryVisitLog.mark(s.id)}}
        .onAppear{if let s=current{MemoryVisitLog.mark(s.id)}}
        .onChange(of:scene){_,phase in if phase != .active{automatic=false;voice.stopPlayback()}}
        .onDisappear{automatic=false;voice.cancel()}
        .sheet(item:$target){LifeStorySheet(target:$0,vault:vault,archive:archive)}
    }
    private func move(_ step:Int){voice.stopPlayback();photoIndex=0;index=max(0,min(ordered.count-1,index+step))}
    private func saveThread(){
        do{
            try life.update{p in
                var e=p.ecosystem ?? EcosystemData()
                if !e.threads.contains(where:{$0.days==Set(ordered)}){e.threads.append(MemoryThread(title:title,days:Set(ordered)))}
                p.ecosystem=e
            }
            saved=true;message="Đã lưu liên kết các ngày trong Memory Threads."
        }catch{message=error.localizedDescription}
    }
    private func exportFilm(){
        let items=filmShots
        guard !items.isEmpty else{return}
        automatic=false;voice.stopPlayback();exporting=true;message=""
        var story=StoryEntry(id:"replay:"+UUID().uuidString)
        story.title=title
        story.captions=Dictionary(uniqueKeysWithValues:items.map{s in
            let entry=archive.entry("period:"+s.day)
            let label=TimelineIndex.label(s.day)
            let text=entry?.title ?? ""
            return (s.id.uuidString,text.isEmpty ? label:label+"\n"+text)
        })
        let snapshot=story,v=vault
        Task{
            do{movie=try await Task.detached(priority:.userInitiated){try await StoryFilmExporter.export(story:snapshot,shots:items,vault:v,vertical:true,seconds:4)}.value;message="Đã xuất \(items.count) ảnh đại diện. Không ghép lời kể nhiều ngày."}
            catch{message=error.localizedDescription}
            exporting=false
        }
    }
}
