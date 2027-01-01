import AppKit
import Foundation
import Combine
import ImageIO

struct PinGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var colorIndex = 0
    var created = Date()
    var color: NSColor { [.systemBlue,.systemTeal,.systemPurple,.systemPink,.systemOrange,.systemGreen][max(0,min(colorIndex,5))] }
}
struct PinRecord: Codable, Identifiable {
    var id = UUID()
    var group: UUID
    var title: String
    var kind: PinKind
    var created = Date()
    var closed: Date?
    var frame: CGRect
    var pointSize: CGSize
    var transform = PinTransform()
    var alpha: CGFloat = 1
    var shadow = true
    var pinned = true
    var locked = false
    var hidden = false
    var text: String?
    var paths = [String]()
    var html: String?
    var hasLayers = false
    var digest:String?
    var customTitle:Bool?
}

struct PinIndex: Codable {
    var groups: [PinGroup]
    var active: UUID
    var records: [PinRecord] = []
    init() {
        let first = PinGroup(name:"默认分组")
        groups = [first]; active = first.id
    }
}

enum PinAlignment: String, CaseIterable {
    case left = "左对齐", center = "水平居中", right = "右对齐", top = "顶端对齐", middle = "垂直居中", bottom = "底端对齐"
    case row = "横向排开", stack = "纵向排开", tiles = "平铺", width = "统一宽度", height = "统一高度"
}

/// Persistent pins live in a directory owned only by FlashSnip. A file pin
/// records references and a rendered card, never copies or alters its files.
@MainActor
final class PinLibrary: ObservableObject {
    static let shared = PinLibrary()
    @Published var index: PinIndex
    @Published var selected = Set<UUID>()
    @Published private(set) var activeWindows: [UUID:PinWindowController] = [:]
    var lastFocused: UUID?
    let dir: URL
    private let writeQueue = DispatchQueue(label:"local.pinloom.pins",qos:.utility)
    private var pendingFlush: DispatchWorkItem?
    private var started = false
    private var restoreBuffer = [UUID:PinPayload]()
    private var writing=[UUID:UUID]()
    private var hiddenOthers = Set<UUID>()
    private var watcher: Timer?
    var activeGroup: PinGroup { index.groups.first(where:{$0.id==index.active}) ?? index.groups[0] }
    var current: [PinRecord] { index.records.filter { $0.group == index.active } }
    var visible: [PinWindowController] { current.compactMap { activeWindows[$0.id] }.filter { $0.panel.isVisible } }
    var hasWindows: Bool { activeWindows.values.contains(where:{$0.panel.isVisible}) }
    var historyLimit: Int { min(99999,max(0,UserDefaults.standard.object(forKey:"pinRetention") as? Int ?? 100)) }
    private var indexURL: URL { dir.appendingPathComponent("index-v1.json") }

    init(location:URL? = nil) {
        let folder = location ?? Loom.storage.appendingPathComponent("Pins",isDirectory:true)
        dir = folder
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let url = folder.appendingPathComponent("index-v1.json")
        if let data = try? Data(contentsOf:url), let db = try? JSONDecoder().decode(PinIndex.self,from:data),
           !db.groups.isEmpty,db.groups.contains(where:{$0.id==db.active}) { index=db }
        else { index = PinIndex() }
    }
    func start() {
        guard !started else { return }; started = true
        if UserDefaults.standard.object(forKey:"reopenPins") as? Bool ?? true { restoreCurrent() }
        else {
            for i in index.records.indices where index.records[i].closed == nil { index.records[i].closed = Date() }
            prune(); persist()
        }
        configureWatcher()
    }
    func configureWatcher() {
        watcher?.invalidate();watcher=nil
        guard UserDefaults.standard.bool(forKey:"pinAlphaPass") else {
            for w in activeWindows.values {w.updateMousePass()}
            return
        }
        watcher = Timer.scheduledTimer(withTimeInterval:0.09,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.activeWindows.isEmpty else { return }
                for win in self.activeWindows.values where win.panel.isVisible { win.updateMousePass() }
            }
        }
    }
    func shutdown() {
        watcher?.invalidate();watcher=nil
        for w in Array(activeWindows.values) { w.ink?.finish();w.stopMedia() }
        persist(immediate:true);writeQueue.sync {}
    }
    private func asset(_ id:UUID,_ ext:String) -> URL { dir.appendingPathComponent(id.uuidString+"."+ext) }
    func persist(immediate:Bool = false) {
        pendingFlush?.cancel()
        if immediate { flushIndex();return }
        let job = DispatchWorkItem { [weak self] in self?.flushIndex() }
        pendingFlush = job;DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:job)
    }
    private func flushIndex() {
        var value = index
        value.records.removeAll(where:{$0.kind == .live})
        guard let bytes = try? JSONEncoder().encode(value) else { Loom.warn("贴图记录编码失败");return }
        let url = indexURL
        writeQueue.async {
            do { try bytes.write(to:url,options:.atomic) }
            catch { DispatchQueue.main.async { Loom.warn("无法保存贴图索引，请检查磁盘空间。") } }
        }
    }
    private func store(_ content:PinPayload,record:PinRecord) {
        if content.kind == .live { return }
        guard let pixels = content.image.loomCG else { return }
        let png = asset(record.id,"png"), movie = asset(record.id,"motion"), layers = asset(record.id,"pinloom")
        let animation = content.animation
        let snapshot = content.editable.flatMap { try? FlashSnipProjectFile.Snapshot(rawImage:$0.rawImage,flattenedImage:content.image,annotations:$0.annotations,editState:$0.editState) }
        let id = record.id
        let revision=UUID();writing[id]=revision
        restoreBuffer[id] = content
        writeQueue.async { [weak self] in
            do {
                guard let data = ImageEncoder.encodeWithCGImageDestination(cgImage:pixels,type:"public.png",lossyQuality:nil) else { throw StudioError("贴图图片编码失败。") }
                try data.write(to:png,options:.atomic)
                if let animation { try animation.write(to:movie,options:.atomic) } else { try? FileManager.default.removeItem(at:movie) }
                if let snapshot { try snapshot.encoded().write(to:layers,options:.atomic) } else { try? FileManager.default.removeItem(at:layers) }
                DispatchQueue.main.async { [weak self] in if self?.writing[id]==revision{self?.restoreBuffer[id]=nil;self?.writing[id]=nil} }
            } catch { DispatchQueue.main.async { Loom.warn("贴图未能写入磁盘，重启前请另存。") } }
        }
    }
    func preview(_ id:UUID) -> NSImage? {
        if let current = activeWindows[id]?.image ?? restoreBuffer[id]?.image { return current }
        guard let src = CGImageSourceCreateWithURL(asset(id,"png") as CFURL,nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:320] as CFDictionary) else { return nil }
        return NSImage(cgImage:cg,size:.zero)
    }
    func load(_ record: PinRecord) -> PinPayload? {
        if let content = restoreBuffer[record.id] { return content }
        guard let image = NSImage(contentsOf:asset(record.id,"png")),image.isValid else { return nil }
        image.size = record.pointSize
        var payload = PinPayload(kind:record.kind,image:image,text:record.text,html:record.html,paths:record.paths,title:record.title)
        if record.kind == .animation { payload.animation = try? Data(contentsOf:asset(record.id,"motion"),options:.mappedIfSafe) }
        if record.hasLayers, let archive = try? FlashSnipProjectFile.decode(contentsOf:asset(record.id,"pinloom")),
           let decoded = try? FlashSnipProjectFile.contents(of:archive),
           case .editable(let raw,let annotations,let state) = decoded {
            payload.editable = .init(rawImage:raw,annotations:annotations,editState:state)
        }
        return payload
    }
    private func restoreCurrent() {
        for record in current where record.closed == nil && activeWindows[record.id] == nil {
            guard let content = load(record) else { continue }
            makeWindow(record,content)
        }
    }
    @discardableResult private func makeWindow(_ record:PinRecord,_ payload:PinPayload) -> PinWindowController {
        let w = PinWindowController(record:record,content:payload,library:self)
        activeWindows[record.id] = w
        if !record.hidden { w.show() }
        return w
    }
    @discardableResult func add(_ content: PinPayload,at frame:CGRect? = nil) -> PinWindowController? {
        let size = content.image.size
        guard size.width>0,size.height>0,size.width.isFinite,size.height.isFinite else { Loom.warn("贴图没有可显示的内容。");return nil }
        let settings=UserDefaults.standard
        let digest=content.identity
        let duplicate=settings.integer(forKey:"pinDuplicate")
        if content.kind != .live,frame==nil,let digest,duplicate != 3 {
            if let old=current.reversed().first(where:{$0.digest==digest && $0.closed==nil}),let w=activeWindows[old.id]{
                if duplicate != 1{w.setHidden(false);select(w);w.panel.orderFrontRegardless();w.hint("已有相同贴图");w.pulse()}
                return w
            }
            if duplicate==2,let old=current.filter({$0.digest==digest && $0.closed != nil}).max(by:{($0.closed ?? $0.created)<($1.closed ?? $1.created)}){
                restore(old.id);return activeWindows[old.id]
            }
        }
        if !PinOption.flag("pinKeepHidden",false),activeWindows.values.contains(where:{$0.record.hidden}){revealAll()}
        let placement=settings.integer(forKey:"pinPlacement")
        let display=placement==3 ? NSScreen.screens.first?.visibleFrame ?? NSScreen.preferredVisibleFrame:NSScreen.preferredVisibleFrame
        var f = frame ?? PinWindowController.initialFrame(imageSize:size,source:content.source,placement:PinPlacement.current,
                   screenFrames:NSScreen.screens.map(\.frame), preferredVisibleFrame:display)
        if frame==nil && (content.source==nil || placement != 1){
            if content.kind == .text && PinOption.flag("pinSelectable") {
                let viewport = PinText.viewport(for:size,on:display)
                f=CGRect(x:display.midX-viewport.width/2,y:display.midY-viewport.height/2,width:viewport.width,height:viewport.height)
            } else if !PinOption.flag("pinFit") && size.width<=16384 && size.height<=16384{
                f=CGRect(x:display.midX-size.width/2,y:display.midY-size.height/2,width:size.width,height:size.height)
            }
            if placement==2{
                let p=NSEvent.mouseLocation
                f.origin.x=max(display.minX,min(display.maxX-f.width,p.x-f.width/2))
                f.origin.y=max(display.minY,min(display.maxY-f.height,p.y-f.height/2))
            }
        }
        if content.source == nil && frame == nil {
            var offset = 0
            while activeWindows.values.contains(where:{ abs($0.panel.frame.minX-f.minX)<3 && abs($0.panel.frame.maxY-f.maxY)<3 }) && offset<8 {
                f = f.offsetBy(dx:20,dy:-20);offset += 1
            }
        }
        let title = content.title.isEmpty ? content.kind.rawValue + " · " + Date().formatted(date:.omitted,time:.standard) : content.title
        var record = PinRecord(group:index.active,title:title,kind:content.kind,frame:f,pointSize:size,text:content.text,paths:content.paths,html:content.html,hasLayers:content.editable != nil)
        record.alpha = min(1,max(0.1,UserDefaults.standard.object(forKey:"pinOpacity") as? Double ?? 1))
        record.shadow=PinOption.flag("pinShadow")
        record.pinned=PinOption.flag("pinTop")
        record.digest=digest
        index.records.append(record)
        let win = makeWindow(record,content)
        store(content,record:record); select(win); persist()
        return win
    }
    func paste() {
        Task {
            guard let content = await PinPayload.read() else { Loom.warn("剪贴板中没有可贴出的图片、文字或文件。");return }
            add(content)
        }
    }
    func pickFiles() {
        let urls = Loom.pick([],many:true,folders:true)
        if let content = PinPayload.files(urls) { add(content) }
    }
    func makeText(_ value:String? = nil) {
        guard let text=value else{PinNoteEditor.open{[weak self] payload in self?.add(payload)};return}
        Task { if let payload = await PinPayload.fromText(text) { add(payload) } }
    }
    func archiveReplacement(_ window:PinWindowController){
        guard historyLimit>0,window.record.kind != .live else{return}
        var retired=window.record
        retired.id=UUID();retired.closed=Date();retired.hidden=false
        index.records.append(retired)
        store(window.content,record:retired)
        prune()
    }
    func update(_ window:PinWindowController, rewrite:Bool = false) {
        guard let i = index.records.firstIndex(where:{$0.id == window.id}) else { return }
        if rewrite{window.record.digest=window.content.identity}
        index.records[i] = window.record
        if rewrite { store(window.content,record:window.record) }
        persist()
    }
    func remove(_ id:UUID,destroy:Bool = false,force:Bool = false) {
        guard let i = index.records.firstIndex(where:{$0.id==id}) else { return }
        let record = index.records[i]
        if !force && record.locked { activeWindows[id]?.lockedHint(); return }
        activeWindows.removeValue(forKey:id)?.tearDown()
        selected.remove(id);hiddenOthers.remove(id)
        if destroy || record.kind == .live {
            index.records.remove(at:i)
            restoreBuffer[id] = nil;writing[id]=nil
            let urls = ["png","motion","pinloom"].map{asset(id,$0)}
            writeQueue.async { for u in urls { try? FileManager.default.removeItem(at:u) } }
        } else {
            index.records[i].closed = Date()
            index.records[i].hidden = false
            prune()
        }
        refreshSelection(); persist()
    }
    func prune() {
        for g in index.groups {
            let closed = index.records.filter{ $0.group==g.id && $0.closed != nil }.sorted{ ($0.closed ?? .distantPast) > ($1.closed ?? .distantPast) }
            for item in closed.dropFirst(historyLimit) { remove(item.id,destroy:true,force:true) }
        }
    }
    func restore(_ id:UUID) {
        guard let record = index.records.first(where:{$0.id==id}) else { return }
        if record.group != index.active { switchGroup(record.group) }
        if let w = activeWindows[id] {
            w.record.hidden = false;w.show();select(w);update(w);return
        }
        guard let p=load(record),let i=index.records.firstIndex(where:{$0.id==id}) else { Loom.warn("这张贴图的本地文件已不可用。"); return }
        index.records[i].closed=nil;index.records[i].hidden=false
        let w = makeWindow(index.records[i],p)
        select(w);persist()
    }
    func restoreLast() {
        let byCreated = UserDefaults.standard.bool(forKey:"restoreByCreation")
        let item = current.filter{$0.closed != nil}.max{ (byCreated ? $0.created : $0.closed!) < (byCreated ? $1.created : $1.closed!) }
        if let item { restore(item.id) } else { Loom.warn("当前分组没有已关闭的贴图。") }
    }
    func closeCurrent() { for r in current where r.closed == nil { remove(r.id) } }
    func toggleAll() {
        let hide = hasWindows
        for w in activeWindows.values { w.setHidden(hide) }
        hiddenOthers.removeAll()
    }
    func revealAll() { for w in activeWindows.values { w.setHidden(false) };hiddenOthers.removeAll() }
    func toggleOthers() {
        if !hiddenOthers.isEmpty {
            for id in hiddenOthers { activeWindows[id]?.setHidden(false) }
            hiddenOthers.removeAll()
        } else {
            for win in visible where !selected.contains(win.id) { hiddenOthers.insert(win.id); win.setHidden(true) }
        }
    }
    func togglePass() {
        let p = NSEvent.mouseLocation
        if let w = visible.first(where:{ $0.panel.frame.contains(p) }) { w.passThrough.toggle() }
        else { undoPass() }
    }
    func undoPass() { for w in activeWindows.values { w.passThrough=false } }
    func select(_ pin:PinWindowController, extend:Bool = false, keep:Bool = false) {
        if extend {
            if selected.contains(pin.id) { selected.remove(pin.id) } else { selected.insert(pin.id) }
        } else if !keep || !selected.contains(pin.id) { selected = [pin.id] }
        lastFocused = pin.id
        refreshSelection()
    }
    func selectVisible() { selected = Set(visible.map(\.id)); refreshSelection() }
    func refreshSelection() {
        for w in activeWindows.values { w.multiSelected = selected.count>1 && selected.contains(w.id) }
    }
    func next() {
        let list = visible
        guard !list.isEmpty else { return }
        let n = list.firstIndex(where:{$0.id==lastFocused}) ?? -1
        let win = list[(n+1)%list.count]
        select(win);win.panel.makeKeyAndOrderFront(nil);win.hint(win.record.title)
    }
    func align(_ mode:PinAlignment,reference:PinWindowController) {
        var list = visible.filter { selected.contains($0.id) && $0.id != reference.id && !$0.record.locked }
        guard !list.isEmpty else { return }
        let base = reference.panel.frame
        list.sort { $0.record.created < $1.record.created }
        let cols = Int(ceil(sqrt(Double(list.count+1))))
        var last = base
        for (i,w) in list.enumerated() {
            var f = w.panel.frame
            switch mode {
            case .left: f.origin.x = base.minX
            case .right: f.origin.x = base.maxX-f.width
            case .center: f.origin.x = base.midX-f.width/2
            case .top: f.origin.y = base.maxY-f.height
            case .bottom: f.origin.y = base.minY
            case .middle: f.origin.y = base.midY-f.height/2
            case .row: f.origin = CGPoint(x:last.maxX+8,y:base.maxY-f.height)
            case .stack: f.origin = CGPoint(x:base.minX,y:last.minY-8-f.height)
            case .tiles:
                f.origin = CGPoint(x:base.minX+CGFloat((i+1)%cols)*(base.width+8),y:base.maxY-f.height-CGFloat((i+1)/cols)*(base.height+8))
            case .width: f.size = CGSize(width:base.width,height:f.height*base.width/f.width)
            case .height: f.size = CGSize(width:f.width*base.height/f.height,height:base.height)
            }
            w.setFrame(f);last=f
        }
    }
    func switchGroup(_ id:UUID) {
        guard index.groups.contains(where:{$0.id==id}),index.active != id else {return}
        for live in current where live.kind == .live { remove(live.id,destroy:true,force:true) }
        for w in Array(activeWindows.values) {w.ink?.finish();w.tearDown()}
        activeWindows = [:];index.active = id;selected=[];hiddenOthers=[]
        restoreCurrent();persist()
    }
    func cycleGroup() {
        if let i = index.groups.firstIndex(where:{$0.id==index.active}) { switchGroup(index.groups[(i+1)%index.groups.count].id) }
    }
    func newGroup(moving:Set<UUID> = []) {
        guard let name=Loom.prompt("创建贴图组",hint:"分组名称",ok:"创建") else { return }
        guard !index.groups.contains(where:{$0.name==name}) else { Loom.warn("这个分组名称已经存在。");return }
        let g=PinGroup(name:name,colorIndex:index.groups.count%6);index.groups.append(g)
        move(moving,to:g.id); switchGroup(g.id)
    }
    func move(_ ids: Set<UUID>, to group:UUID) {
        for id in ids {
            guard let i = index.records.firstIndex(where:{$0.id==id}),index.records[i].group != group,
                  index.records[i].kind != .live else {continue}
            activeWindows.removeValue(forKey:id)?.tearDown();selected.remove(id)
            index.records[i].group = group
        }
        restoreCurrent();refreshSelection();persist()
    }
    func mergeGroup(_ id:UUID) {
        guard let first = index.groups.first?.id,first != id else { return }
        if index.active == id { switchGroup(first) }
        move(Set(index.records.filter{$0.group==id}.map(\.id)),to:first)
        index.groups.removeAll{$0.id==id};prune();persist()
    }
}
