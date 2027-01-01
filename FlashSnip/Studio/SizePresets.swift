import AppKit
import SwiftUI
import Combine

struct SizePreset:Identifiable,Codable,Equatable {
    var id = UUID()
    var name:String
    var width:Int
    var height:Int
    var lock=true
    var x=0
    var y=0
    var anchored=false
    var delay:Double=0
    var display=""
    var summary:String {
        "\(width) × \(height)"+(anchored ? "    (\(x), \(y))":"")+(delay>0 ? "    "+delay.formatted()+" 秒":"")
    }
    var valid:Bool{
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        (1...100000).contains(width) && (1...100000).contains(height) &&
        (0...100000).contains(x) && (0...100000).contains(y) && (0...3600).contains(delay)
    }
    static var last:Self?{
        guard let a=AreaHistoryEntry.recent.first else{return nil}
        let screen=NSScreen.screens.first{$0.frame==a.screen}
        let scale=screen?.backingScaleFactor ?? NSScreen.preferred?.backingScaleFactor ?? 1
        return Self(name:"上次截图区域",width:Int((a.rect.width*scale).rounded()),height:Int((a.rect.height*scale).rounded()),x:Int((a.rect.minX*scale).rounded()),y:Int(((a.screen.height-a.rect.maxY)*scale).rounded()),anchored:true,display:screen?.localizedName ?? "")
    }
}

final class SizeShelf:ObservableObject {
    static let shared=SizeShelf()
    static let key="loomSizeShelf"
    @Published var entries:[SizePreset] = [] {

        didSet {if !loading,let encoded=try? JSONEncoder().encode(entries){UserDefaults.standard.set(encoded,forKey:Self.key)}}
    }
    private var loading=false
    init(){reload()}
    func reload(){
        loading=true;defer{loading=false}
        if let data=UserDefaults.standard.data(forKey:Self.key),let list=try? JSONDecoder().decode([SizePreset].self,from:data){entries=list.filter(\.valid)}
        else{ entries=[.init(name:"演示文稿",width:1280,height:720),.init(name:"竖版封面",width:1080,height:1440),.init(name:"正方形",width:1024,height:1024)] }
    }
    func update(_ preset:SizePreset) {
        guard preset.valid else{return}
        if let i=entries.firstIndex(where:{$0.id==preset.id}) {entries[i]=preset}
        else{entries.append(preset)}
    }
    func create(_ value:SizePreset) {
        var draft=value
        guard let n=Loom.prompt("添加到预设列表",initial:"\(value.width) × \(value.height)",hint:"请输入名称",ok:"添加") else{return}
        draft.name=n.trimmingCharacters(in:.whitespacesAndNewlines)
        update(draft)
    }
    static func open(_ item:SizePreset?=nil) {
        LoomWindow.present(id:"size-presets",title:"管理截图预设",size:.init(width:620,height:428),minimum:.init(width:580,height:420)){
            SizeManager(draft:item ?? shared.entries.first ?? .init(name:"新预设",width:1280,height:720))
        }
    }
}

struct SizeMenu:View {
    @ObservedObject var shelf=SizeShelf.shared
    var preset:SizePreset
    var apply:(SizePreset)->Void
    var body:some View {
        Menu("预设") {
            if let p=SizePreset.last {Button("上次截图区域  \(p.width) × \(p.height)"){apply(p)};Divider()}
            ForEach(shelf.entries){p in Button(p.name+"   "+p.summary){apply(p)}}
            Divider()
            Button("添加当前预设…"){shelf.create(preset)}.disabled(!preset.valid)
            Button("管理预设…"){SizeShelf.open()}
        }.fixedSize()
    }
}

struct SizeManager:View{
    @ObservedObject private var shelf=SizeShelf.shared
    @State var draft:SizePreset
    private var existing:Bool{shelf.entries.contains{$0.id==draft.id}}
    var body:some View{
        VStack(spacing:0){
            HStack{StudioTitle(title:"截图与保存预设");Spacer();Button("新建",systemImage:"plus"){draft=SizePreset(name:"新预设",width:1280,height:720)}}.padding(.trailing,16)
            Divider()
            HStack(spacing:0){
                ScrollView{
                    LazyVStack(spacing:3){
                        ForEach(shelf.entries){p in
                            Button{
                                draft=p
                            }label:{
                                VStack(alignment:.leading,spacing:4){Text(p.name).lineLimit(1);Text(p.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                    .padding(10).frame(maxWidth:.infinity,alignment:.leading).background(RoundedRectangle(cornerRadius:9).fill(draft.id==p.id ? Color.accentColor.opacity(0.15):Color.clear))
                            }.buttonStyle(.plain)
                        }
                    }.padding(9)
                }.frame(width:192)
                Divider()
                Form{
                    TextField("名称",text:$draft.name)
                    HStack{TextField("宽",value:$draft.width,format:.number.grouping(.never));Text("×");TextField("高",value:$draft.height,format:.number.grouping(.never));Text("px").foregroundStyle(.secondary)}
                    Toggle("锁定纵横比",isOn:$draft.lock)
                    Toggle("固定左上角",isOn:$draft.anchored)
                    HStack{TextField("X",value:$draft.x,format:.number.grouping(.never));TextField("Y",value:$draft.y,format:.number.grouping(.never))}.disabled(!draft.anchored)
                    TextField("延时（秒）",value:$draft.delay,format:.number)
                    Text("保存图像时仅应用尺寸与锁定状态。").font(.caption).foregroundStyle(.secondary)
                }.formStyle(.grouped)
            }
            Divider()
            HStack{
                Button("删除",role:.destructive){
                    guard Loom.confirm("删除此预设？",draft.name,ok:"删除") else{return}
                    shelf.entries.removeAll{$0.id==draft.id}
                    draft=shelf.entries.first ?? .init(name:"新预设",width:1280,height:720)
                }.disabled(!existing)
                Button("复制"){draft.id=UUID();draft.name+=" 副本"}.disabled(!existing)
                Spacer()
                Button(existing ? "保存更改":"添加预设"){shelf.update(draft)}.buttonStyle(.borderedProminent).disabled(!draft.valid).keyboardShortcut(.defaultAction)
            }.padding(15)
        }.background(Color(nsColor:.windowBackgroundColor))
    }
}
