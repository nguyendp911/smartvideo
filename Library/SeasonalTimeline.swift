import SwiftUI
import UIKit
import CryptoKit
import UniformTypeIdentifiers
import ImageIO

enum SeasonArt:String,CaseIterable,Identifiable{
    case winter,peach,red,gold,mai
    var id:String{rawValue}
    var title:String{
        switch self{case .winter:return "Đông Xuân";case .peach:return "Đào Xuân";case .red:return "Phú Quý";case .gold:return "Kim Xuân";case .mai:return "Mai Vàng"}
    }
    // Geometry measured from original 1254-square PNGs. No synthesized edge.
    var photoStart:CGFloat{
        switch self{case .winter:return 0.575;case .peach:return 0.475;case .red:return 0.445;case .gold:return 0.415;case .mai:return 0.47}
    }
    var artworkEnd:CGFloat{
        switch self{case .winter:return 0.65;case .peach:return 0.54;case .red:return 0.58;case .gold:return 0.53;case .mai:return 1}
    }
    var calendarTop:CGFloat{self == .peach ? 0.045:0.025}
    var calendarWidth:CGFloat{self == .winter ? 0.55:0.57}
    var calendarBottom:CGFloat{
        switch self{case .winter:return 0.39;case .peach:return 0.32;case .red:return 0.30;case .gold:return 0.28;case .mai:return 0.265}
    }
    var ink:Color{self == .gold || self == .mai || self == .peach ? Color(red:0.29,green:0.10,blue:0.07):Color(red:1,green:0.94,blue:0.76)}
    var hash:String{
        switch self{
        case .winter:return "00094a6e59145b13edc4cf3ff2bd25a7c0a4924d23de34110c76436286cf0d80"
        case .peach:return "a10512f0cff5f4461d0d46d20ba12ea218ff7989d0d093cf91f5b1c23232f093"
        case .red:return "c377b6fbdac973ab515c70314893b2fabb78ef8d802565351bf3698f5dffaa94"
        case .gold:return "c306c0cd51a80e18d5326141c61b18e2c13d1f9808ff7afffa12b15c4845af95"
        case .mai:return "1f2586dccc2e487b1cfff5ec753605b12c0c439385160308835d67d5150cac9c"
        }
    }
}
struct SeasonAssetPack:Codable{
    let version:Int
    let images:[String:Data]
    func validate()throws{
        guard version==1,images.count==SeasonArt.allCases.count else{throw CameraError.unreadable}
        for art in SeasonArt.allCases{
            guard let data=images[art.rawValue],data.count<4_000_000,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==art.hash,
                  let source=CGImageSourceCreateWithData(data as CFData,nil),
                  let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
                  properties[kCGImagePropertyPixelWidth as String] as? Int==1254,
                  properties[kCGImagePropertyPixelHeight as String] as? Int==1254 else{throw CameraError.unreadable}
        }
    }
}
@MainActor final class SeasonAssetStore:ObservableObject{
    static let shared=SeasonAssetStore()
    @Published private(set) var ready=false
    private var pack:SeasonAssetPack?
    private let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LivingSeasons",isDirectory:true)
    private var file:URL{root.appendingPathComponent("originals.json")}
    private init(){
        var originals:[String:Data]=[:]
        for art in SeasonArt.allCases{
            if let url=Bundle.main.url(forResource:"season_"+art.rawValue,withExtension:"png",subdirectory:"LivingSeasons"),
               let data=try? Data(contentsOf:url){originals[art.rawValue]=data}
        }
        let bundled=SeasonAssetPack(version:1,images:originals)
        if (try? bundled.validate()) != nil{pack=bundled;ready=true}
        else if let data=try? Data(contentsOf:file),let p=try? JSONDecoder().decode(SeasonAssetPack.self,from:data),(try? p.validate()) != nil{pack=p;ready=true}
        else if let url=Bundle.main.url(forResource:"VieLens_Living_Seasons",withExtension:"json"),let data=try? Data(contentsOf:url),let p=try? JSONDecoder().decode(SeasonAssetPack.self,from:data),(try? p.validate()) != nil{pack=p;ready=true}
    }
    func install(_ data:Data)throws{
        guard data.count<=20_000_000 else{throw CameraError.unreadable}
        let p=try JSONDecoder().decode(SeasonAssetPack.self,from:data);try p.validate()
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        try data.write(to:file,options:[.atomic,.completeFileProtection])
        pack=p;ready=true
    }
    func image(_ art:SeasonArt)->UIImage?{pack?.images[art.rawValue].flatMap{UIImage(data:$0)}}
}
enum SeasonalDates{
    static func initial(_ shots:[Shot],requested:String?)->Date{
        if let requested,let d=LifeDate.date(requested){return d}
        let today=LifeDate.key(Date())
        if shots.contains(where:{$0.day==today && $0.deleted==nil}){return Date()}
        if let latest=shots.filter({$0.deleted==nil}).map(\.day).max(),let d=LifeDate.date(latest){return d}
        return Date()
    }
    static func monthDays(_ date:Date)->[Date?]{
        let cells=LifeDate.monthCells(date)
        return cells+Array(repeating:nil,count:max(0,42-cells.count))
    }
}
struct SeasonalTimeline:View{
    let shots:[Shot]
    let vault:Vault
    var initialDay:String?=nil
    let open:(Shot)->Void
    let play:([Shot])->Void
    @ObservedObject private var assets=SeasonAssetStore.shared
    @ObservedObject private var stories=StoryArchive.shared
    @AppStorage("living.season.art") private var artValue=SeasonArt.winter.rawValue
    @State private var month=Date()
    @State private var day=""
    @State private var selected:UUID?
    @State private var artwork:UIImage?
    @State private var importing=false
    @State private var themes=false
    @State private var jump=false
    @State private var issue=""
    @State private var story:StoryTarget?
    private var art:SeasonArt{SeasonArt(rawValue:artValue) ?? .winter}
    private var groups:[String:[Shot]]{Dictionary(grouping:shots.filter{$0.deleted==nil},by:\.day)}
    private var items:[Shot]{(groups[day] ?? []).sorted{$0.date<$1.date}}
    private var monthTitle:String{
        let f=DateFormatter();f.locale=Locale(identifier:"vi_VN");f.dateFormat="'Tháng' M yyyy";return f.string(from:month)
    }
    var body:some View{
        GeometryReader{g in
            if assets.ready,let artwork{
                ScrollView{
                    VStack(spacing:10){
                        composite(width:g.size.width,artwork:artwork)
                        filmstrip
                        HStack{
                            Button("Câu chuyện",systemImage:"book.closed"){story=MemorySync.target(day:day,shots:shots)}
                            Spacer()
                            Button("Trình chiếu",systemImage:"play.rectangle"){play(items)}.disabled(items.isEmpty)
                        }.font(.caption).padding(.horizontal,14)
                        HStack{
                            Button("Chủ đề",systemImage:"paintpalette"){themes=true}
                            Spacer()
                            Button("Chọn ngày",systemImage:"calendar"){jump=true}
                        }.font(.subheadline).padding(.horizontal,14).padding(.bottom,12)
                    }
                }.scrollIndicators(.hidden)
            }else{
                VStack(spacing:12){
                    ContentUnavailableView("Living Seasons",systemImage:"calendar.badge.plus",description:Text("Nhập bộ năm PNG gốc để hiển thị lịch ảnh. Không sử dụng họa tiết thay thế."))
                    Button("Nhập bộ asset Living Seasons",systemImage:"square.and.arrow.down"){importing=true}.buttonStyle(.borderedProminent)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).padding()
            }
        }.background(Color.black).foregroundStyle(.white)
        .onAppear{
            if day.isEmpty{let d=SeasonalDates.initial(shots,requested:initialDay);month=d;day=LifeDate.key(d)}
            updatePhoto();artwork=assets.image(art)
        }
        .onChange(of:artValue){_,_ in artwork=assets.image(art)}
        .onChange(of:assets.ready){_,_ in artwork=assets.image(art)}
        .onChange(of:day){_,_ in updatePhoto()}
        .onChange(of:items.map(\.id)){_,_ in if !items.contains(where:{$0.id==selected}){updatePhoto()}}
        .sheet(isPresented:$themes){themePicker}
        .sheet(isPresented:$jump){NavigationStack{Form{DatePicker("Chọn ngày",selection:Binding(get:{LifeDate.date(day) ?? month},set:{month=$0;day=LifeDate.key($0)}),displayedComponents:.date).datePickerStyle(.graphical)}.navigationTitle("Chọn ngày").toolbar{Button("Xong"){jump=false}}}}
        .sheet(item:$story){LifeStorySheet(target:$0,vault:vault,archive:stories)}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]){result in
            do{
                let url=try result.get(),access=url.startAccessingSecurityScopedResource()
                defer{if access{url.stopAccessingSecurityScopedResource()}}
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<=20_000_000 else{throw CameraError.unreadable}
                try assets.install(Data(contentsOf:url));artwork=assets.image(art);issue=""
            }catch{issue="Không đọc được bộ asset gốc. Hãy chọn đúng tệp VieLens_Living_Seasons.json."}
        }
        .alert("Living Seasons",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0{issue=""}})){Button("OK"){issue=""}}message:{Text(issue)}
    }
    private func updatePhoto(){
        selected=MemorySync.cover(items,entry:stories.entry("period:"+day))?.id
    }
    private func shift(_ amount:Int){
        guard let next=LifeDate.calendar.date(byAdding:.month,value:amount,to:LifeDate.start(month)) else{return}
        month=next
        let prefix=String(LifeDate.key(next).prefix(7))
        day=groups.keys.filter{$0.hasPrefix(prefix)}.sorted().last ?? LifeDate.key(next)
    }
    private func composite(width w:CGFloat,artwork:UIImage)->some View{
        let start=w*art.photoStart,photoHeight=w*1.12,total=start+photoHeight
        return ZStack(alignment:.topLeading){
            Color.black
            photoStage(width:w,height:photoHeight).offset(y:start)
            // Original bitmap drawn at uniform scale. Only its real alpha exposes
            // the photo underneath. The opaque Mai artwork is behind the photo instead.
            if art != .mai{
                Image(uiImage:artwork).resizable().interpolation(.high).frame(width:w,height:w)
                    .frame(width:w,height:w*art.artworkEnd,alignment:.top).clipped().allowsHitTesting(false)
            }else{
                Image(uiImage:artwork).resizable().interpolation(.high).frame(width:w,height:w)
                    .frame(width:w,height:start,alignment:.top).clipped().allowsHitTesting(false)
            }
            calendar(width:w)
                .frame(width:w*art.calendarWidth,height:w*(art.calendarBottom-art.calendarTop),alignment:.top)
                .position(x:w/2,y:w*(art.calendarTop+art.calendarBottom)/2)
        }.frame(width:w,height:total).clipped()
    }
    private func calendar(width w:CGFloat)->some View{
        let available=w*(art.calendarBottom-art.calendarTop)
        let heading=max(16,min(25,available*0.17)),weekday=max(10,min(15,available*0.10))
        let cell=max(10,(available-heading-weekday-9)/6)
        return VStack(spacing:1){
            HStack(spacing:2){
                Button{shift(-1)}label:{Image(systemName:"chevron.left").frame(minWidth:22,minHeight:heading)}
                Spacer(minLength:0)
                Button{jump=true}label:{Text(monthTitle).font(.system(size:min(16,w*0.037),weight:.semibold,design:.serif)).lineLimit(1).minimumScaleFactor(0.7)}
                Spacer(minLength:0)
                Button{shift(1)}label:{Image(systemName:"chevron.right").frame(minWidth:22,minHeight:heading)}
            }.frame(height:heading)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:1),count:7),spacing:1){
                ForEach(["T2","T3","T4","T5","T6","T7","CN"],id:\.self){Text($0).font(.system(size:min(10,weekday*0.75),weight:.semibold)).frame(height:weekday)}
                let cells=SeasonalDates.monthDays(month)
                ForEach(cells.indices,id:\.self){index in
                    if let date=cells[index]{
                        let key=LifeDate.key(date),photos=groups[key] ?? []
                        Button{day=key}label:{
                            ZStack(alignment:.topLeading){
                                RoundedRectangle(cornerRadius:3).fill(.black.opacity(0.11))
                                if let cover=MemorySync.cover(photos,entry:stories.entry("period:"+key)){
                                    DiskImage(url:vault.thumbnail(cover.id),limit:100).scaledToFill().frame(maxWidth:.infinity).frame(height:cell).clipped()
                                    LinearGradient(colors:[.black.opacity(0.72),.clear],startPoint:.topLeading,endPoint:.bottomTrailing)
                                }
                                Text("\(LifeDate.calendar.component(.day,from:date))").font(.system(size:min(12,cell*0.68),weight:.semibold)).foregroundStyle(photos.isEmpty ? art.ink:.white).padding(2)
                            }.frame(height:cell).clipShape(RoundedRectangle(cornerRadius:3))
                                .overlay{RoundedRectangle(cornerRadius:3).strokeBorder(key==day ? gold:art.ink.opacity(0.22),lineWidth:key==day ? 2:0.4)}
                        }.buttonStyle(.plain).accessibilityLabel("\(key), \(photos.count) ảnh").accessibilityAddTraits(key==day ? .isSelected:[])
                    }else{Color.clear.frame(height:cell)}
                }
            }
        }.foregroundStyle(art.ink)
    }
    private func photoStage(width w:CGFloat,height h:CGFloat)->some View{
        ZStack(alignment:.bottomLeading){
            if items.isEmpty{
                Color.black
                VStack(spacing:6){Image(systemName:"photo").font(.title);Text("Ngày này chưa có ảnh").font(.subheadline)}.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                TabView(selection:$selected){
                    ForEach(items){shot in
                        Button{open(shot)}label:{
                            DiskImage(url:vault.picture(shot),limit:1800).scaledToFill().frame(width:w,height:h).clipped()
                        }.buttonStyle(.plain).tag(Optional(shot.id))
                    }
                }.tabViewStyle(.page(indexDisplayMode:.never)).frame(width:w,height:h)
            }
            LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.top,endPoint:.bottom).frame(height:110).allowsHitTesting(false)
            HStack(alignment:.bottom){
                VStack(alignment:.leading,spacing:4){
                    Text(TimelineIndex.label(day)).font(.caption.monospaced()).foregroundStyle(gold)
                    if let title=stories.entry("period:"+day)?.title,!title.isEmpty{Text(title).font(.system(.title2,design:.serif)).lineLimit(2)}
                    Text("\(items.count) ảnh").font(.caption)
                }
                Spacer()
                if let selected,let i=items.firstIndex(where:{$0.id==selected}){Text("\(i+1)/\(items.count)").font(.caption.monospacedDigit()).padding(7).background(.black.opacity(0.65),in:Capsule())}
            }.padding(14).allowsHitTesting(false)
        }.frame(width:w,height:h).clipped()
    }
    private var filmstrip:some View{
        ScrollViewReader{proxy in
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:7){
                    ForEach(items){shot in
                        Button{selected=shot.id}label:{
                            DiskImage(url:vault.thumbnail(shot.id),limit:180).scaledToFill().frame(width:65,height:53).clipped().clipShape(RoundedRectangle(cornerRadius:7))
                                .overlay{RoundedRectangle(cornerRadius:7).strokeBorder(selected==shot.id ? gold:.clear,lineWidth:2)}
                        }.buttonStyle(.plain).id(shot.id)
                    }
                }.padding(.horizontal,12)
            }.onChange(of:selected){_,id in if let id{withAnimation(.easeInOut(duration:0.18)){proxy.scrollTo(id,anchor:.center)}}}
        }
    }
    private var themePicker:some View{
        NavigationStack{
            ScrollView{
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12){
                    ForEach(SeasonArt.allCases){theme in
                        Button{artValue=theme.rawValue;themes=false}label:{
                            VStack{
                                if let im=assets.image(theme){Image(uiImage:im).resizable().scaledToFit().background(.black)}
                                Text(theme.title).font(.caption)
                            }.padding(5).overlay{RoundedRectangle(cornerRadius:8).strokeBorder(theme==art ? gold:.clear,lineWidth:2)}
                        }.buttonStyle(.plain)
                    }
                }.padding()
                Button("Nhập lại bộ PNG gốc"){themes=false;importing=true}.font(.caption)
            }.navigationTitle("Living Seasons").toolbar{Button("Xong"){themes=false}}
        }
    }
}
