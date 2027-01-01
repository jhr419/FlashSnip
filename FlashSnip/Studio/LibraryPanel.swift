import SwiftUI
import AppKit

extension PinLibrary {
    func showLibrary(){
        let controller=LoomWindow.present(id:"library",title:"FlashSnip · 贴图管理",size:.init(width:855,height:558),minimum:.init(width:710,height:430)){LibraryPanel(library:self)}
        controller.window?.level = .floating
        controller.window?.makeKeyAndOrderFront(nil)
    }
    func renameGroup(_ group:PinGroup){
        guard let name=Loom.prompt("重命名贴图组",initial:group.name),let i=index.groups.firstIndex(where:{$0.id==group.id}) else {return}
        guard !index.groups.contains(where:{$0.id != group.id && $0.name==name}) else { Loom.warn("分组名称重复。");return }
        index.groups[i].name=name;persist()
    }
    func rename(_ record:PinRecord) {
        guard let name=Loom.prompt("重命名贴图",initial:record.title),let i=index.records.firstIndex(where:{$0.id==record.id}) else {return}
        activeWindows[record.id]?.record.title=name;index.records[i].title=name;persist()
    }
    func finderSelection(){
        let script=NSAppleScript(source:"""
        tell application "Finder"
            set theSelection to selection
            set fileList to {}
            repeat with eachItem in theSelection
                try
                    set end of fileList to POSIX path of (eachItem as alias)
                end try
            end repeat
            return fileList
        end tell
        """)
        var error:NSDictionary?
        guard let result=script?.executeAndReturnError(&error),error==nil else {
            Loom.warn("读取失败，请允许 FlashSnip 自动化控制访达，或直接拖入文件。");return
        }
        guard result.numberOfItems>0 else {Loom.warn("请先在访达中选中文件。");return}
        let selected=(1...result.numberOfItems).compactMap{result.atIndex($0)?.stringValue}.map{URL(fileURLWithPath:$0)}
        if let payload=PinPayload.files(selected){add(payload)}
    }
}
struct LibraryPanel:View {
    @ObservedObject var library:PinLibrary
    @State private var filter=0
    @State private var search=""
    @State private var ids=Set<UUID>()
    @State private var anchor:UUID?
    private var visible:[PinRecord] {
        library.current.filter{r in
            (filter==0 || (filter==1 && r.closed==nil) || (filter==2 && r.closed != nil)) &&
            (search.isEmpty || [r.title,r.kind.rawValue,r.text ?? "",r.paths.joined(separator:" ")].joined(separator:" ").localizedCaseInsensitiveContains(search))
        }.sorted{($0.closed ?? $0.created) > ($1.closed ?? $1.created)}
    }
    var body:some View {
        HStack(spacing:0) {
            sidebar.frame(width:177).background(Color(nsColor:.windowBackgroundColor))
            Divider()
            VStack(spacing:0) {
                HStack(spacing:12){
                    Picker("",selection:$filter){
                        Text("全部").tag(0);Text("已打开").tag(1);Text("已关闭").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:222)
                    Spacer()
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("名称、文字或路径",text:$search).textFieldStyle(.plain)
                        if !search.isEmpty { Button {search=""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).foregroundStyle(.secondary) }
                    }.padding(.horizontal,10).frame(maxWidth:215,minHeight:28).background(Color.primary.opacity(0.052),in:RoundedRectangle(cornerRadius:9))
                    Menu{
                        Button("从剪贴板贴图"){library.paste()}
                        Button("新建文字、颜色或公式…"){library.makeText()}
                        Button("添加文件或文件夹…"){library.pickFiles()}
                        Button("截图并贴图"){StudioKey.pinSelection.start()}
                    } label:{Image(systemName:"plus")}.menuIndicator(.hidden).fixedSize()
                }.padding(.horizontal,18).frame(height:55)
                Divider()
                if visible.isEmpty {
                    VStack(spacing:10) {
                        Image(systemName:search.isEmpty ? "pin":"magnifyingglass").font(.system(size:34,weight:.light)).foregroundStyle(.tertiary)
                        Text(search.isEmpty ? "这里还没有贴图":"没有匹配的贴图").font(.headline)
                        if search.isEmpty { Text("按 \(StudioKey.pinFromClipboard.keyHint) 贴出剪贴板内容").foregroundStyle(.secondary).font(.callout) }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollView{
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:156,maximum:275),spacing:14)],spacing:15) {
                            ForEach(visible){r in tile(r)}
                        }.padding(17)
                    }
                }
                Divider()
                HStack(spacing:10){
                    Text(ids.isEmpty ? "\(visible.count) 张贴图":"已选 \(ids.count) 张").foregroundStyle(.secondary).font(.callout)
                    Button(ids.isEmpty ? "全选":"取消选择"){ids=ids.isEmpty ? Set(visible.map(\.id)):[]}.buttonStyle(.link)
                    Spacer()
                    if !ids.isEmpty {
                        Menu("移动到"){groups(ids)}.fixedSize()
                        Button("拼图"){board(ids)}
                        Button("显示"){restore(ids)}
                        Button("关闭"){close(ids)}
                        Button {destroy(ids)} label:{Image(systemName:"trash")}.help("销毁选中的记录")
                    } else {
                        Button("解除穿透"){library.undoPass()}
                        Button(library.hasWindows ? "隐藏全部":"显示全部"){library.toggleAll()}
                        Button("恢复上次贴图"){library.restoreLast()}
                    }
                }.padding(.horizontal,18).frame(height:51)
            }.background(Color(nsColor:.textBackgroundColor))
        }.onChange(of:filter){_,_ in ids=[]}.onChange(of:search){_,_ in ids=[]}
            .onChange(of:library.index.active){_,_ in ids=[];search=""}
            .onChange(of:library.index.records.map(\.id)){_,new in ids=ids.intersection(new)}
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:8) {
            Spacer().frame(height:36)
            HStack{
                Text("贴图分组").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button{library.newGroup()}label:{Image(systemName:"plus")}.buttonStyle(.borderless).help("新建分组")
            }.padding(.horizontal,17)
            ScrollView{
                VStack(spacing:3) {
                    ForEach(library.index.groups){g in
                        HStack(spacing:10){
                            Circle().fill(Color(nsColor:g.color)).frame(width:9,height:9)
                            Text(g.name).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(library.index.records.filter{$0.group==g.id}.count)").font(.caption).foregroundStyle(.secondary)
                        }.padding(.horizontal,11).frame(height:34)
                            .background(library.index.active==g.id ? Color.primary.opacity(0.09):.clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle()).onTapGesture{library.switchGroup(g.id)}
                            .contextMenu{groupOptions(g)}
                    }
                }.padding(.horizontal,9)
            }
            Divider()
            HStack {
                Menu{groupOptions(library.activeGroup)}label:{Label("分组设置",systemImage:"gearshape")}.fixedSize().menuStyle(.borderlessButton)
                Spacer()
            }.padding(.horizontal,16).frame(height:36)
        }
    }
    @ViewBuilder private func groupOptions(_ group:PinGroup)->some View {
        Button("重命名…"){library.renameGroup(group)}
        Menu("标记颜色"){
            ForEach(0..<6,id:\.self){i in
                Button {if let j=library.index.groups.firstIndex(where:{$0.id==group.id}){library.index.groups[j].colorIndex=i;library.persist()}}
                label:{Label(["蓝","青","紫","粉","橙","绿"][i],systemImage:i==group.colorIndex ? "checkmark.circle":"circle")}
            }
        }
        if group.id != library.index.groups.first?.id {
            Divider()
            Button("移回默认组并删除此组…"){
                if Loom.confirm("删除分组「\(group.name)」？","普通贴图和历史会移到第一个分组，实时窗口贴图将停止。",ok:"合并分组"){library.mergeGroup(group.id)}
            }
        }
    }
    @ViewBuilder private func groups(_ items:Set<UUID>)->some View {
        ForEach(library.index.groups.filter{$0.id != library.index.active}){g in
            Button(g.name){library.move(items,to:g.id);ids=[]}
        }
        Button("新分组…"){library.newGroup(moving:items)}
    }
    private func board(_ items:Set<UUID>){
        let images=visible.filter{items.contains($0.id)}.compactMap{library.activeWindows[$0.id]?.image ?? library.load($0)?.image}
        if !images.isEmpty{BoardSession.shared.open(images)}
    }
    private func restore(_ items:Set<UUID>){for id in items { library.restore(id) };ids=[]}
    private func close(_ items:Set<UUID>){for r in visible where items.contains(r.id) && r.closed==nil{library.remove(r.id)};ids=[]}
    private func destroy(_ items:Set<UUID>){
        guard Loom.confirm("销毁 \(items.count) 张贴图？","将删除本地贴图和恢复记录。文件贴图所指向的原始文件会保留。",ok:"销毁") else {return}
        for id in items {library.remove(id,destroy:true,force:true)}
        ids=[]
    }
    private func select(_ record:PinRecord) {
        let keys=NSEvent.modifierFlags
        if keys.contains(.command) {
            if ids.contains(record.id){ids.remove(record.id)}else{ids.insert(record.id)}
        } else if keys.contains(.shift),let a=visible.firstIndex(where:{$0.id==anchor}),let b=visible.firstIndex(where:{$0.id==record.id}){
            ids=Set(visible[min(a,b)...max(a,b)].map(\.id));return
        } else {ids=[record.id]}
        anchor=record.id
    }
    private func tile(_ record:PinRecord)->some View {
        let selected=ids.contains(record.id)
        let items=selected ? ids : [record.id]
        return VStack(alignment:.leading,spacing:7) {
            ZStack{
                Color.primary.opacity(0.04)
                if let img=library.preview(record.id){Image(nsImage:img).resizable().scaledToFit().padding(9)}
            }.frame(maxWidth:.infinity).frame(height:106).clipShape(RoundedRectangle(cornerRadius:8))
            HStack(spacing:5){
                Image(systemName:record.kind.icon).foregroundStyle(.secondary)
                Text(record.title).lineLimit(1).font(.system(size:12,weight:.medium))
                Spacer(minLength:0)
                if record.locked {Image(systemName:"lock.fill").font(.caption2)}
            }
            HStack{
                Text(record.closed != nil ? "已关闭":(record.hidden ? "已隐藏":"已打开"))
                Spacer()
                Text(record.created.formatted(date:.numeric,time:.shortened)).lineLimit(1)
            }.font(.system(size:10)).foregroundStyle(.secondary)
        }.padding(8)
        .background(selected ? Loom.blue.opacity(0.085):.clear,in:RoundedRectangle(cornerRadius:11))
        .overlay(RoundedRectangle(cornerRadius:11).stroke(selected ? Loom.blue:Color.secondary.opacity(0.2),lineWidth:selected ? 1.5:1))
        .contentShape(Rectangle()).help("双击显示 · 按住 ⌘ 多选")
        .onTapGesture(count:2){restore([record.id])}.onTapGesture{select(record)}
        .contextMenu{
            Button("显示贴图"){restore(items)}
            Button("加入拼图"){board(items)}
            if items.count==1 {
                Button("重命名…"){library.rename(record)}
                Button("编辑图片"){if let img=library.activeWindows[record.id]?.image ?? library.load(record)?.image { ImportAction.edit.open([img]) }}
                Button("识别内容"){if let img=library.activeWindows[record.id]?.image ?? library.load(record)?.image {ReadingSession.open(img)}}
                Button("复制图片"){if let img=library.activeWindows[record.id]?.image ?? library.load(record)?.image {ImageEncoder.copyToClipboard(img)}}
            }
            Menu("移动到"){groups(items)}
            Divider()
            Button("关闭"){close(items)}
            Button("销毁…",role:.destructive){destroy(items)}
        }
    }
}
