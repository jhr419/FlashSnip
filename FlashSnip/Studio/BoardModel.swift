import AppKit
import Foundation
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum BoardMode: String, Codable, CaseIterable { case vertical = "纵向", horizontal = "横向", free = "自由" }
enum BoardFill: String, Codable, CaseIterable { case paper = "白色", dark = "黑色", none = "透明", edge = "自动", tint = "自定义" }

struct BoardTile: Identifiable, Codable {
    var id = UUID()
    var title: String
    var size: CGSize
    var free: CGRect
    var gap: Double?
}
struct BoardState: Codable {
    var tiles:[BoardTile] = []
    var mode:BoardMode = .vertical
    var align = 1
    var fill:BoardFill = .paper
    var rgb = "#E6EAF2"
    var gap:Double = 12
    var margin: [Double] = [16,16,16,16]  // top right bottom left
    var fixedWidth:Double?
    var fixedHeight:Double?
    var stretch = false
    var individual = false
    var freeSize = CGSize(width:1200,height:900)
    var layout: BoardLayout {
        let vertical = mode == .vertical
        let l = margin[3], t = margin[0], r = margin[1], b = margin[2]
        let xPads = l+r, yPads = t+b
        let natural = tiles.map { vertical ? $0.size.width : $0.size.height }.max() ?? 1
        let gaps: [Double] = tiles.enumerated().map { i, tile in
            i+1 == tiles.count ? 0 : (individual ? tile.gap ?? gap : gap)
        }
        let space = gaps.reduce(0,+)
        let limit = vertical ? fixedWidth.map{ max(1,$0-xPads) } : fixedHeight.map{max(1,$0-yPads)}
        var dims = tiles.map { tile -> CGSize in
            let cross = vertical ? tile.size.width : tile.size.height
            let m = (stretch ? (limit ?? natural) : min(cross,limit ?? natural))/max(1,cross)
            return CGSize(width:(tile.size.width*m).rounded(),height:(tile.size.height*m).rounded())
        }
        let length = dims.reduce(0.0) { $0+(vertical ? $1.height:$1.width) }
        let maxLength = (vertical ? fixedHeight.map{$0-yPads}:fixedWidth.map{$0-xPads}) ?? (length+space)
        let squeeze = min(1,max(1,maxLength-space)/max(1,length))
        dims = dims.map { CGSize(width:max(1,($0.width*squeeze).rounded()),height:max(1,($0.height*squeeze).rounded())) }
        let maxCross = dims.map{vertical ? $0.width:$0.height}.max() ?? 1
        let fullLength = dims.reduce(space){ $0+(vertical ? $1.height:$1.width) }
        let size:CGSize
        if mode == .free {
            size=CGSize(width:fixedWidth ?? freeSize.width,height:fixedHeight ?? freeSize.height)
        } else {
            size=CGSize(width:fixedWidth ?? ((vertical ? maxCross:fullLength)+xPads),
                        height:fixedHeight ?? ((vertical ? fullLength:maxCross)+yPads))
        }
        let actual = CGSize(width:max(1,size.width.rounded()),height:max(1,size.height.rounded()))
        var y = t, x = l
        var rects = [UUID:CGRect]()
        for i in tiles.indices {
            let tile = tiles[i],s = dims[i]
            let offset = CGFloat(align)/2
            if mode == .free { rects[tile.id] = tile.free }
            else if vertical {
                let left = (l+(actual.width-xPads-s.width)*offset).rounded()
                rects[tile.id] = CGRect(x:left,y:y,width:s.width,height:s.height)
                y += s.height+gaps[i]
            } else {
                let top = (t+(actual.height-yPads-s.height)*offset).rounded()
                rects[tile.id] = CGRect(x:x,y:top,width:s.width,height:s.height)
                x += s.width+gaps[i]
            }
        }
        return BoardLayout(size:actual,tiles:rects)
    }
}

struct BoardLayout {
    let size:CGSize
    let tiles:[UUID:CGRect]   // top-left pixel coordinates
    var safe:Bool { size.width<=100_000 && size.height<=100_000 && size.width*size.height<=100_000_000 }
}

@MainActor
final class BoardSession:ObservableObject {
    static let shared = BoardSession()
    @Published var state = BoardState()
    @Published var selection = Set<UUID>()
    @Published var zoom:CGFloat=1
    @Published var help=""
    @Published var pictures = [UUID:NSImage]()
    @Published var undoList=[BoardState]()
    @Published var redoList=[BoardState]()
    private var dirty=false
    private var pending:DispatchWorkItem?
    private var backupChecked=false
    private var dragStart: BoardState?
    private var dragLayout:BoardLayout?
    @Published var snapX:CGFloat?
    @Published var snapY:CGFloat?
    var draftFolder:URL
    private var metadata:URL {draftFolder.appendingPathComponent("layout.json")}
    init(_ folder: URL? = nil) {draftFolder = folder ?? Loom.storage.appendingPathComponent("Collage",isDirectory:true)}
    var layout:BoardLayout { state.layout }
    var selectedIndex:Int? {state.tiles.firstIndex(where:{selection.contains($0.id)})}
    func show() {
        if !backupChecked {
            backupChecked=true
            if FileManager.default.fileExists(atPath:metadata.path) && state.tiles.isEmpty {
                if Loom.confirm("继续上次的拼图？","找到未完成的本地拼图，可以恢复所有图片和布局。",ok:"恢复") { recover() }
                else {clearDraft()}
            }
        }
        let win = LoomWindow.present(id:"board",title:"FlashSnip · 拼接图片",size:CGSize(width:1040,height:700),minimum:CGSize(width:776,height:520)) { BoardPanel(model:self) }
        win.canClose = { [weak self] in
            guard let self,self.dirty && !self.state.tiles.isEmpty else {return true}
            let confirm = NSAlert()
            confirm.messageText = "保留这份未完成的拼图？"
            confirm.informativeText="保留后，下次打开拼图窗口可以继续编辑。"
            confirm.addButton(withTitle:"保留草稿");confirm.addButton(withTitle:"取消");confirm.addButton(withTitle:"丢弃")
            let reply=confirm.runModal()
            if reply == .alertSecondButtonReturn {return false}
            if reply == .alertThirdButtonReturn {self.clearDraft();self.reset()}
            else { self.backup() }
            return true
        }
        win.closed = { [weak self] in if self?.dirty == false { self?.reset() } }
    }
    func open(_ images: [NSImage] = []) { show(); if !images.isEmpty { add(images) } }
    private func reset() { state=BoardState();selection=[];pictures=[:];undoList=[];redoList=[];dirty=false;zoom=1;help="" }
    private func remember() {
        undoList.append(state); if undoList.count>50 {undoList.removeFirst()}
        redoList=[]
    }
    func changed() {
        dirty=true;help=""
        pending?.cancel()
        if state.tiles.isEmpty {clearDraft();return}
        let work=DispatchWorkItem{ [weak self] in self?.backup() };pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.7,execute:work)
    }
    func modify(_ body:(inout BoardState)->Void) {
        remember();var copy=state;body(&copy);state=copy;changed()
    }
    func undo() {
        guard let prev=undoList.popLast() else {return}
        redoList.append(state);state=prev;selection = selection.intersection(prev.tiles.map(\.id));changed()
    }
    func redo() {
        guard let next=redoList.popLast() else {return}
        undoList.append(state);state=next;selection = selection.intersection(next.tiles.map(\.id));changed()
    }
    func add(_ images:[NSImage],names:[String] = []) {
        guard !images.isEmpty else {help="未找到可用的图片";return}
        remember()
        var select=Set<UUID>()
        for (index,img) in images.enumerated() {
            let size=img.loomPixelSize
            guard size.width>0,size.height>0,size.width*size.height<=100_000_000 else {continue}
            let name = names.indices.contains(index) ? names[index] : "图片 \(state.tiles.count+1)"
            let area = state.mode == .free ? layout.size : state.freeSize
            let m=min(1,area.width*0.72/size.width,area.height*0.72/size.height)
            let off=Double(state.tiles.count%6)*15
            let r=CGRect(x:(area.width-size.width*m)/2+off,y:(area.height-size.height*m)/2+off,width:size.width*m,height:size.height*m)
            let tile=BoardTile(title:name,size:size,free:r)
            if state.mode == .free {state.tiles.insert(tile,at:0)} else {state.tiles.append(tile)}
            pictures[tile.id]=img;select.insert(tile.id)
        }
        selection=select;changed()
    }
    func files() {
        let urls = Loom.pick(many:true)
        guard !urls.isEmpty else {return}
        let inputs = urls.compactMap{ url in NSImage(contentsOf:url).map{($0,url.lastPathComponent)} }
        add(inputs.map(\.0),names:inputs.map(\.1))
    }
    func paste() {
        let pb=NSPasteboard.general
        if let urls=pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL], !urls.isEmpty {
            add(urls.compactMap{ NSImage(contentsOf:$0) }); return
        }
        if let img=NSImage(pasteboard:pb) { add([img]) } else {help="剪贴板中没有图片"}
    }
    func discard() {
        guard !selection.isEmpty else {return}
        modify { $0.tiles.removeAll{selection.contains($0.id)} };selection=[]
    }
    func select(_ id:UUID, modifiers:NSEvent.ModifierFlags = NSEvent.modifierFlags, preserve:Bool = false) {
        if modifiers.contains(.command) {
            if selection.contains(id) {selection.remove(id)} else {selection.insert(id)}
        } else if modifiers.contains(.shift),let start=selectedIndex,let end=state.tiles.firstIndex(where:{$0.id==id}) {
            selection = Set(state.tiles[min(start,end)...max(start,end)].map(\.id))
        } else if !preserve || !selection.contains(id) {selection=[id]}
    }
    func changeMode(_ mode:BoardMode) {
        guard state.mode != mode else {return}
        let old = layout
        modify { state in
            if mode == .free && !state.tiles.isEmpty {
                state.freeSize=old.size
                for i in state.tiles.indices {if let r=old.tiles[state.tiles[i].id] {state.tiles[i].free=r}}
            }
            state.mode=mode
        }
        zoom=1
    }
    func grid() {
        guard !state.tiles.isEmpty else {return}
        let n=Int(ceil(sqrt(Double(state.tiles.count))))
        let rows=(state.tiles.count+n-1)/n, b=layout.size
        let m=state.margin,gap=state.gap
        let w=max(1,(b.width-m[1]-m[3]-Double(n-1)*gap)/Double(n))
        let h=max(1,(b.height-m[0]-m[2]-Double(rows-1)*gap)/Double(rows))
        modify { value in
            for i in value.tiles.indices {
                let s=value.tiles[i].size
                let ratio=min(w/s.width,h/s.height)
                let x=m[3]+Double(i%n)*(w+gap)+(w-s.width*ratio)/2
                let y=m[0]+Double(i/n)*(h+gap)+(h-s.height*ratio)/2
                value.tiles[i].free=CGRect(x:x.rounded(),y:y.rounded(),width:(s.width*ratio).rounded(),height:(s.height*ratio).rounded())
            }
        }
    }
    func reorder(top:Bool) {
        let a=state.tiles.filter{selection.contains($0.id)},b=state.tiles.filter{!selection.contains($0.id)}
        modify{$0.tiles=top ? a+b:b+a}
    }
    func move(_ delta:Int) {
        if let i=selectedIndex,state.tiles.indices.contains(i+delta) { modify{$0.tiles.swapAt(i,i+delta)} }
    }
    func align(_ mode:PinAlignment) {
        let positions=state.tiles.indices.filter{selection.contains(state.tiles[$0].id)}
        guard !positions.isEmpty else {return}
        let target = positions.count==1 ? CGRect(origin:.zero,size:layout.size):positions.reduce(CGRect.null){$0.union(state.tiles[$1].free)}
        modify { state in
            for i in positions {
                var f=state.tiles[i].free
                switch mode {
                case .left: f.origin.x=target.minX
                case .center:f.origin.x=target.midX-f.width/2
                case .right:f.origin.x=target.maxX-f.width
                case .top:f.origin.y=target.minY
                case .middle:f.origin.y=target.midY-f.height/2
                case .bottom:f.origin.y=target.maxY-f.height
                default: break
                }
                state.tiles[i].free=f
            }
        }
    }
    func drag(_ id:UUID,move:CGSize,resize:Bool,scale:CGFloat) {
        guard state.mode == .free,scale>0 else {return}
        if dragStart == nil {
            remember();dragStart=state;dragLayout=layout
            if !selection.contains(id) { selection=[id] }
        }
        guard let ref=dragStart,let d=dragLayout,let rect=d.tiles[id] else {return}
        var dx = (move.width/scale).rounded(),dy = (move.height/scale).rounded()
        snapX=nil;snapY=nil
        if !resize && !NSEvent.modifierFlags.contains(.command) {
            let others = d.tiles.filter{ !selection.contains($0.key) }.map(\.value) + [CGRect(origin:.zero,size:d.size)]
            let xs = others.flatMap{ [$0.minX,$0.midX,$0.maxX] }, ys=others.flatMap{[$0.minY,$0.midY,$0.maxY]}
            for start in [rect.minX,rect.midX,rect.maxX] {
                if let x=xs.first(where:{abs($0-start-dx)*scale<4}) {dx=x-start;snapX=x;break}
            }
            for start in [rect.minY,rect.midY,rect.maxY] {
                if let y=ys.first(where:{abs($0-start-dy)*scale<4}) {dy=y-start;snapY=y;break}
            }
        }
        var new=ref
        for i in ref.tiles.indices where selection.contains(ref.tiles[i].id) {
            let old=ref.tiles[i].free
            if resize {
                if ref.tiles[i].id==id {
                    let ratio=max(0.03,min(30,1+(dx*rect.width+dy*rect.height)/max(1,rect.width*rect.width+rect.height*rect.height)))
                    new.tiles[i].free.size=CGSize(width:max(1,(rect.width*ratio).rounded()),height:max(1,(rect.height*ratio).rounded()))
                }
            } else {
                new.tiles[i].free=old.offsetBy(dx:dx,dy:dy)
            }
        }
        state=new
    }
    func endDrag() { dragStart=nil;dragLayout=nil;snapX=nil;snapY=nil;changed() }
    var background:NSColor {
        switch state.fill {
        case .none:return .clear
        case .paper:return .white
        case .dark:return .black
        case .tint:return PinColor(state.rgb)?.color ?? .white
        case .edge:
            if let id=state.tiles.first?.id,let cg=pictures[id]?.loomCG,let pixel=cg.cropping(to:.init(x:0,y:0,width:1,height:1)) {
                return NSBitmapImageRep(cgImage:pixel).colorAt(x:0,y:0) ?? .white
            }
            return .white
        }
    }
    func render() -> NSImage? {
        let l=layout
        guard !state.tiles.isEmpty, l.safe else { return nil }
        return Loom.bitmap(l.size){ r in
            background.setFill();r.fill()
            NSGraphicsContext.current?.imageInterpolation = .high
            for tile in state.tiles.reversed() {
                guard var f=l.tiles[tile.id] else { continue }
                f.origin.y=l.size.height-f.maxY
                pictures[tile.id]?.draw(in:f,from:.zero,operation:.sourceOver,fraction:1)
            }
        }
    }
    func export(_ method:String) {
        guard let image=render() else {help="图片太大，请缩小画布后重试。";return}
        switch method {
        case "copy":ImageEncoder.copyToClipboard(image);help="拼图已复制";finish("copy")
        case "edit":DetachedEditorWindowController.open(image:image,disableBeautify:true);finish("edit")
        case "pin":PinLibrary.shared.add(PinPayload(image:image));help="已贴到屏幕"
        default:ImageSaveService.save(image,using:.askWhereToSave) { [weak self] result in
            if result { self?.help="已保存";self?.finish("save") }
        }
        }
    }
    private func finish(_ method:String) {
        dirty=false;clearDraft()
        if method=="edit" || UserDefaults.standard.bool(forKey:"closeBoardAfter"+method) { LoomWindow.active["board"]?.window?.close() }
    }
    func backup() {
        guard dirty else {return}
        guard !state.tiles.isEmpty else {clearDraft();return}
        do {
            try FileManager.default.createDirectory(at:draftFolder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            for tile in state.tiles {
                let url=draftFolder.appendingPathComponent(tile.id.uuidString+".png")
                if !FileManager.default.fileExists(atPath:url.path) {
                    guard let data=pictures[tile.id]?.loomPNG else {throw StudioError("无法编码拼图草稿")}
                    try data.write(to:url,options:.atomic)
                }
            }
            try JSONEncoder().encode(state).write(to:metadata,options:.atomic)
            let kept = Set(state.tiles.map(\.id))
            for file in try FileManager.default.contentsOfDirectory(at:draftFolder,includingPropertiesForKeys:nil) where file.pathExtension=="png" {
                if let id = UUID(uuidString:file.deletingPathExtension().lastPathComponent),!kept.contains(id) { try? FileManager.default.removeItem(at:file) }
            }
        } catch {help="草稿未保存，请及时导出。"}
    }
    func recover() {
        guard let data=try? Data(contentsOf:metadata),let recovered=try? JSONDecoder().decode(BoardState.self,from:data),recovered.margin.count==4 else {return}
        var loaded=[UUID:NSImage]()
        for tile in recovered.tiles {
            loaded[tile.id]=NSImage(contentsOf:draftFolder.appendingPathComponent(tile.id.uuidString+".png"))
        }
        pictures=loaded;state=recovered;state.tiles.removeAll{loaded[$0.id]==nil};dirty=true
    }
    func clearDraft() {
        pending?.cancel()
        if let files=try? FileManager.default.contentsOfDirectory(at:draftFolder,includingPropertiesForKeys:nil) {
            for file in files where file.lastPathComponent=="layout.json" || (file.pathExtension=="png" && UUID(uuidString:file.deletingPathExtension().lastPathComponent) != nil) { try? FileManager.default.removeItem(at:file) }
        }
    }
}
