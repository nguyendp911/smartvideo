import SwiftUI

enum TimelineToolGroup:String,CaseIterable,Identifiable{
    case photo="Nhiếp ảnh & sáng tạo",organize="Quản lý ảnh thông minh",time="Dòng thời gian",memory="Thế giới ký ức",life="Nhật ký cuộc đời",design="Thiết kế & cá nhân hóa",data="Dữ liệu & bảo mật"
    var id:String{rawValue}
}
enum TimelineTool:String,CaseIterable,Codable,Identifiable{
    case photoLab,photoReview,photoIntelligence,duplicates,visualCollections,atlas,smartEvents,collage,cinema,thenNow,privateVault,signature,compare,slideshow,story,importPhotos,calendar,jump,anniversary,tree,slides,focus,gardens,portal,threads,world,discovery,search,box,journey,river,today,chapters,intelligence,letters,podcast,secret,memorySignature,gardenDesigner,vines,designer,lifeBackup,backup,restore
    var id:String{rawValue}
    var group:TimelineToolGroup{
        switch self{
        case .photoLab,.signature,.compare,.slideshow,.story,.importPhotos,.collage,.cinema,.thenNow:return .photo
        case .photoReview,.photoIntelligence,.duplicates,.visualCollections,.atlas,.smartEvents:return .organize
        case .calendar,.jump,.anniversary,.tree,.slides,.focus:return .time
        case .gardens,.portal,.threads,.world,.discovery,.search,.box,.journey,.river:return .memory
        case .today,.chapters,.intelligence,.letters,.podcast:return .life
        case .memorySignature,.gardenDesigner,.vines,.designer:return .design
        case .secret,.lifeBackup,.backup,.restore,.privateVault:return .data
        }
    }
    var title:String{
        switch self{
        case .photoReview:return "Photo Review"
        case .photoIntelligence:return "Photo Intelligence"
        case .duplicates:return "Dọn ảnh trùng"
        case .visualCollections:return "Album theo nội dung"
        case .atlas:return "Bản đồ ảnh"
        case .smartEvents:return "Nhóm sự kiện"
        case .collage:return "Ghép ảnh"
        case .cinema:return "Tạo phim ảnh"
        case .thenNow:return "So sánh trượt"
        case .privateVault:return "Kho ảnh mã hóa"
        case .photoLab:return "Photo Lab"
        case .signature:return "Signature Studio"
        case .compare:return "So sánh hai ảnh"
        case .slideshow:return "Trình chiếu"
        case .story:return "Story Studio"
        case .importPhotos:return "Nhập ảnh"
        case .calendar:return "Lịch ảnh"
        case .jump:return "Đi đến tháng/năm"
        case .anniversary:return "Ngày này qua các năm"
        case .tree:return "Cây thời gian"
        case .slides:return "Slide ký ức"
        case .focus:return "Timeline Focus"
        case .gardens:return "Khu vườn riêng"
        case .portal:return "Memory Portal"
        case .threads:return "Memory Threads"
        case .world:return "Memory World"
        case .discovery:return "Khám phá ký ức"
        case .search:return "Memory Search"
        case .box:return "Memory Box & Echo"
        case .journey:return "Life Journey"
        case .river:return "Memory River"
        case .today:return "Hôm nay của tôi"
        case .chapters:return "Life Chapters"
        case .intelligence:return "Memory Intelligence"
        case .letters:return "Thư tương lai"
        case .podcast:return "Memory Podcast"
        case .secret:return "Secret Letter"
        case .memorySignature:return "Memory Signature & hình nền"
        case .gardenDesigner:return "Vine Designer"
        case .vines:return "Bộ sưu tập dây leo"
        case .designer:return "Thiết kế Timeline"
        case .lifeBackup:return "Sao lưu nhật ký & cuộc đời"
        case .backup:return "Sao lưu vào Tệp"
        case .restore:return "Phục hồi từ thư mục"
        }
    }
    var icon:String{
        switch self{
        case .photoReview:return "checkmark.rectangle.stack"
        case .photoIntelligence:return "viewfinder"
        case .duplicates:return "square.on.square"
        case .visualCollections:return "photo.stack"
        case .atlas:return "map"
        case .smartEvents:return "calendar.badge.clock"
        case .collage:return "square.grid.2x2"
        case .cinema:return "film"
        case .thenNow:return "rectangle.split.2x1"
        case .privateVault:return "lock.shield"
        case .photoLab:return "slider.horizontal.3"
        case .signature:return "sparkles"
        case .compare:return "rectangle.split.2x1"
        case .slideshow:return "play.rectangle"
        case .story:return "book.closed"
        case .importPhotos:return "photo.badge.plus"
        case .calendar:return "calendar"
        case .jump:return "calendar.badge.clock"
        case .anniversary,.discovery:return "clock.arrow.circlepath"
        case .tree,.journey:return "point.topleft.down.to.point.bottomright.curvepath"
        case .slides:return "rectangle.on.rectangle"
        case .focus:return "arrow.up.left.and.arrow.down.right"
        case .gardens:return "heart.fill"
        case .portal:return "door.left.hand.open"
        case .threads:return "link"
        case .world:return "sparkles.rectangle.stack"
        case .search:return "magnifyingglass"
        case .box:return "shippingbox"
        case .river:return "water.waves"
        case .today:return "sun.max"
        case .chapters:return "book.pages"
        case .intelligence:return "sparkles"
        case .letters:return "envelope"
        case .podcast:return "waveform"
        case .secret:return "lock.envelope"
        case .memorySignature:return "signature"
        case .gardenDesigner:return "paintpalette"
        case .vines:return "leaf.fill"
        case .designer:return "paintbrush.pointed"
        case .lifeBackup:return "externaldrive"
        case .backup:return "square.and.arrow.up"
        case .restore:return "arrow.counterclockwise"
        }
    }
    var subtitle:String{
        switch self{
        case .photoLab:return "Hậu kỳ màu, ánh sáng, chân dung"
        case .photoReview:return "Đo ảnh, tuyển chọn và chỉnh hàng loạt"
        case .duplicates:return "Kiểm tra tệp gốc giống hệt"
        case .photoIntelligence:return "Tìm nội dung và ảnh gần giống"
        case .visualCollections:return "Phân loại ảnh trên thiết bị"
        case .atlas:return "Xem nơi chụp từ GPS gốc"
        case .smartEvents:return "Gom ảnh theo thời điểm"
        case .collage:return "Ghép nhiều ảnh thành một"
        case .cinema:return "Xuất video từ bộ ảnh"
        case .thenNow:return "Đối chiếu hai ảnh"
        case .privateVault:return "Tạo bản sao mã hóa"
        case .importPhotos:return "Thêm ảnh vào thư viện"
        default:return group.rawValue
        }
    }
    static let featured:[Self]=[.photoLab,.photoReview,.duplicates,.photoIntelligence,.cinema,.collage]
    static let secondaryGroups:[TimelineToolGroup]=[.time,.memory,.life,.design,.data]
    var keywords:String{
        switch self{
        case .photoReview:return "tuyển chọn ảnh mờ sáng tối kiểm tra cull best shot"
        case .duplicates:return "duplicate dọn dẹp ảnh giống trùng"
        case .photoIntelligence:return "tìm nội dung chất lượng Vision AI"
        case .privateVault:return "riêng tư bảo mật AES khóa ảnh"
        case .photoLab:return "hậu kỳ chỉnh ảnh màu preset AI masking mockup crop Lightroom"
        case .signature:return "studio collage cinema video sáng tạo"
        case .calendar:return "lịch âm ngày tháng ký ức"
        case .gardens,.gardenDesigner,.vines:return "vườn cây hoa dây leo botanical"
        case .backup,.lifeBackup,.restore:return "backup restore dữ liệu khôi phục"
        case .search:return "tìm ảnh câu chuyện"
        case .compare:return "đối chiếu trước sau"
        default:return title
        }
    }
    func matches(_ query:String)->Bool{
        let needle=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !needle.isEmpty else{return true}
        let options:String.CompareOptions=[.caseInsensitive,.diacriticInsensitive]
        func fold(_ text:String)->String{text.folding(options:options,locale:Locale(identifier:"vi_VN")).replacingOccurrences(of:"đ",with:"d").replacingOccurrences(of:"Đ",with:"D")}
        let hay=fold(title+" "+group.rawValue+" "+keywords)
        return fold(needle).split(whereSeparator:{$0.isWhitespace}).allSatisfy{hay.contains($0)}
    }
}
struct TimelineToolPreferences:Codable,Equatable{
    var pinned:[TimelineTool]=[.photoLab,.calendar,.importPhotos,.today]
    var recent:[TimelineTool]=[]
    mutating func toggle(_ tool:TimelineTool){
        if pinned.contains(tool){pinned.removeAll{$0==tool}}
        else if pinned.count<4{pinned.append(tool)}
    }
    mutating func used(_ tool:TimelineTool){
        recent.removeAll{$0==tool};recent.insert(tool,at:0);recent=Array(recent.prefix(6))
    }
    static func decode(_ data:Data)->Self{
        guard var p=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
        var seen=Set<TimelineTool>()
        p.pinned=Array(p.pinned.filter{seen.insert($0).inserted}.prefix(4))
        seen.removeAll()
        p.recent=Array(p.recent.filter{seen.insert($0).inserted}.prefix(6))
        return p
    }
}
struct TimelineControlCenter:View{
    @Binding var preferences:TimelineToolPreferences
    let available:(TimelineTool)->Bool
    let open:(TimelineTool)->Void
    let selectedCount:Int
    let photoCount:Int
    let cover:URL?
    @State private var showArchive=false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query=""
    @State private var editing=false
    @FocusState private var searching:Bool
    private var columns:[GridItem]{Array(repeating:GridItem(.flexible(),spacing:9),count:typeSize.isAccessibilitySize ? 2:3)}
    var body:some View{
        VStack(spacing:0){
            header
            searchField
            ScrollView{
                LazyVStack(alignment:.leading,spacing:22){
                    if query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                        hero
                        sectionHeader("Công cụ nổi bật",detail:nil)
                        ForEach(TimelineTool.featured.filter{$0 != .photoLab}){tool in actionRow(tool)}
                        if !preferences.pinned.isEmpty{sectionHeader("Đã ghim",detail:"\(preferences.pinned.count)/4");grid(preferences.pinned)}
                        if !preferences.recent.isEmpty{sectionHeader("Vừa sử dụng",detail:nil);grid(preferences.recent)}
                        ForEach([TimelineToolGroup.photo,.organize]){group in
                            let items=TimelineTool.allCases.filter{$0.group==group && !TimelineTool.featured.contains($0)}
                            if !items.isEmpty{sectionHeader(group.rawValue,detail:nil);ForEach(items){tool in actionRow(tool)}}
                        }
                        DisclosureGroup(isExpanded:$showArchive){
                            ForEach(TimelineTool.secondaryGroups){group in
                                sectionHeader(group.rawValue,detail:nil)
                                ForEach(TimelineTool.allCases.filter{$0.group==group}){tool in actionRow(tool)}
                            }
                        }label:{Label("Ký ức, dòng thời gian & thiết lập",systemImage:"books.vertical").font(.headline)}
                    }else{
                        ForEach(TimelineToolGroup.allCases){group in
                            let tools=TimelineTool.allCases.filter{$0.group==group && $0.matches(query)}
                            if !tools.isEmpty{sectionHeader(group.rawValue,detail:nil);ForEach(tools){tool in actionRow(tool)}}
                        }
                    }
                    if !TimelineTool.allCases.contains(where:{$0.matches(query)}){
                        ContentUnavailableView("Không tìm thấy công cụ",systemImage:"magnifyingglass",description:Text("Thử tên khác, ví dụ hậu kỳ hoặc lịch ảnh."))
                    }
                }.padding(.horizontal,18).padding(.vertical,20)
            }.scrollDismissesKeyboard(.interactively)
        }.background(night).preferredColorScheme(.dark)
        .sheet(isPresented:$editing){pinEditor}
    }
    private var header:some View{
        HStack(alignment:.center){
            VStack(alignment:.leading,spacing:5){
                Text("V I E L E N S   /   T O O L S").font(.caption2.monospaced()).foregroundStyle(gold)
                Text("Studio").font(.system(.largeTitle,design:.serif))
                Text(selectedCount>0 ? "\(selectedCount) ảnh đã chọn":"\(photoCount) ảnh trong thư viện").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button{editing=true}label:{Image(systemName:"slider.horizontal.3").frame(width:44,height:44).background(.white.opacity(0.08),in:Circle())}.accessibilityLabel("Sắp xếp lối tắt")
            Button{dismiss()}label:{Image(systemName:"xmark").frame(width:44,height:44).background(.white.opacity(0.08),in:Circle())}.accessibilityLabel("Đóng trung tâm công cụ")
        }.padding(.horizontal,18).padding(.vertical,12)
    }
    private var hero:some View{
        Button{searching=false;open(.photoLab)}label:{
            ZStack(alignment:.bottomLeading){
                if let cover{DiskImage(url:cover,limit:700).scaledToFill().frame(height:172).clipped()}
                else{Color(white:0.13).frame(height:172)}
                LinearGradient(colors:[.clear,.black.opacity(0.93)],startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading,spacing:4){
                    Text("PHOTO LAB").font(.caption2.monospaced()).foregroundStyle(gold)
                    Text("Tiếp tục sáng tạo").font(.system(.title2,design:.serif)).foregroundStyle(.white)
                    Text(selectedCount>0 ? "\(selectedCount) ảnh đã chọn":"Chỉnh màu, ánh sáng và chân dung").font(.caption).foregroundStyle(.white.opacity(0.8))
                }.padding(14)
            }.frame(height:172).clipShape(RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain).disabled(!available(.photoLab)).opacity(available(.photoLab) ? 1:0.5)
    }
    private func actionRow(_ tool:TimelineTool)->some View{
        HStack(spacing:12){
            Button{searching=false;open(tool)}label:{
                HStack(spacing:12){
                    Image(systemName:tool.icon).font(.title3).foregroundStyle(gold).frame(width:42,height:42).background(gold.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
                    VStack(alignment:.leading,spacing:3){Text(tool.title).font(.subheadline.weight(.semibold));Text(tool.subtitle).font(.caption).foregroundStyle(.secondary)}
                    Spacer(minLength:0);Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!available(tool)).opacity(available(tool) ? 1:0.4)
            Button{preferences.toggle(tool)}label:{Image(systemName:preferences.pinned.contains(tool) ? "star.fill":"star").foregroundStyle(preferences.pinned.contains(tool) ? gold:.secondary).frame(width:32,height:44)}.buttonStyle(.plain).disabled(!preferences.pinned.contains(tool) && preferences.pinned.count>=4)
        }.padding(9).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
    }
    private var searchField:some View{
        HStack{
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("Tìm công cụ",text:$query).focused($searching).autocorrectionDisabled()
            if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("Xóa tìm kiếm")}
        }.padding(12).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:12)).padding(.horizontal,18)
    }
    private func sectionHeader(_ title:String,detail:String?)->some View{
        HStack{Text(title).font(.system(.headline,design:.serif)).foregroundStyle(gold);Spacer();if let detail{Text(detail).font(.caption).foregroundStyle(.secondary)}}
    }
    private func grid(_ tools:[TimelineTool])->some View{
        LazyVGrid(columns:columns,spacing:9){ForEach(tools){tool in tile(tool)}}
    }
    private func tile(_ tool:TimelineTool)->some View{
        let enabled=available(tool),pinned=preferences.pinned.contains(tool)
        return VStack(spacing:0){
            Button{searching=false;open(tool)}label:{
                VStack(spacing:9){
                    Image(systemName:tool.icon).font(.system(size:23,weight:.medium)).foregroundStyle(gold).frame(height:34)
                    Text(tool.title).font(.caption.weight(.medium)).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                }.frame(maxWidth:.infinity,minHeight:80).padding(.horizontal,5).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1:0.40)
            Button{preferences.toggle(tool)}label:{
                Image(systemName:pinned ? "star.fill":"star").font(.system(size:13)).foregroundStyle(pinned ? gold:Color.secondary).frame(maxWidth:.infinity,minHeight:32)
            }.buttonStyle(.plain).disabled(!pinned && preferences.pinned.count>=4).accessibilityLabel(pinned ? "Bỏ ghim \(tool.title)":"Ghim \(tool.title)")
        }.background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:14))
    }
    private var pinEditor:some View{
        NavigationStack{
            List{
                Section("Kéo để đổi thứ tự"){
                    ForEach(preferences.pinned){tool in Label(tool.title,systemImage:tool.icon)}
                        .onMove{from,to in preferences.pinned.move(fromOffsets:from,toOffset:to)}
                        .onDelete{preferences.pinned.remove(atOffsets:$0)}
                }
                Section("Công cụ chưa ghim"){
                    ForEach(TimelineTool.allCases.filter{!preferences.pinned.contains($0)}){tool in
                        Button{preferences.toggle(tool)}label:{Label(tool.title,systemImage:"plus.circle")}.disabled(preferences.pinned.count>=4)
                    }
                }
            }.environment(\.editMode,.constant(.active)).navigationTitle("Lối tắt").navigationBarTitleDisplayMode(.inline)
                .toolbar{Button("Xong"){editing=false}}
        }.presentationDetents([.large])
    }
}
