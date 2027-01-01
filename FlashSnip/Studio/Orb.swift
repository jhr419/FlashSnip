import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

struct OrbButton:Identifiable,Codable,Hashable {
    var raw:Int
    var id:Int{raw}
    var placement:Int
    var key:StudioKey { StudioKey(rawValue:raw) ?? .captureArea }
    var title:String {key == .customArea ? "延时截图":key.label}
    static var defaults:[OrbButton] {
        [StudioKey.captureArea,.pinFromClipboard,.customArea,.captureOCR,.scrollCapture,.recordArea,.captureTranslate,.captureDoc,.captureTable,.captureFormula,.showBoard,.recordGIF,.captureLive,.pickColor,.lasso,.polygon,.windows,.showLibrary,.historyOverlay,.togglePins,.restorePin].enumerated().map{OrbButton(raw:$0.element.rawValue,placement:$0.offset<3 ? 0:($0.offset<11 ? 1:2))}
    }
    static var current:[OrbButton] {
        guard let d=UserDefaults.standard.data(forKey:"loomOrbTools"),let items=try? JSONDecoder().decode([OrbButton].self,from:d) else {return defaults}
        let present=Set(items.map(\.id))
        return items.filter{StudioKey(rawValue:$0.raw) != nil}+defaults.filter{!present.contains($0.id)}
    }
    func fire(){
        CaptureOrb.shared.collapse()
        if key == .customArea {
            let seconds=UserDefaults.standard.object(forKey:"loomOrbDelay") as? Int ?? 3
            Loom.delegate?.startStudio(.init(delay:Double(seconds)))
        } else {key.start()}
    }
}

@MainActor final class CaptureOrb {
    static let shared=CaptureOrb()
    let panel:NSPanel
    let toolbar:NSPanel
    var expanded=false
    private var tucked=false
    private var capturing=false
    private var anchor=CGPoint.zero
    private var fade:Timer?
    private var checkDay:Timer?
    private let prefs=UserDefaults.standard
    var fixed:Bool {prefs.bool(forKey:"loomOrbFixed")}
    var enabled:Bool {prefs.bool(forKey:"loomBall")}
    private var deferred:Bool {guard let t=prefs.object(forKey:"loomOrbRest") as? Date else {return false};return Calendar.current.isDateInToday(t)}
    private init(){
        func floating(_ side:CGFloat)->NSPanel{
            let p=NSPanel(contentRect:.init(x:0,y:0,width:side,height:side),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            p.becomesKeyOnlyIfNeeded=true;p.isFloatingPanel=true;p.hidesOnDeactivate=false;p.isOpaque=false;p.backgroundColor = .clear
            p.level = .statusBar;p.hasShadow=true;p.acceptsMouseMovedEvents=true;p.isReleasedWhenClosed=false
            p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            return p
        }
        panel=floating(50);toolbar=floating(46)
        let initial=NSScreen.preferredVisibleFrame
        anchor=CGPoint(x:initial.maxX-72,y:initial.midY)
        if let p=prefs.string(forKey:"loomOrbPosition") {anchor=NSPointFromString(p)}
        let view=OrbSurface(frame:panel.contentView!.bounds)
        view.owner=self;panel.contentView=view
        let bar=OrbSurface(frame:toolbar.contentView!.bounds)
        bar.bar=true;bar.owner=self;toolbar.contentView=bar
    }
    func toggle(){
        if enabled && !deferred {prefs.set(false,forKey:"loomBall");hide()}
        else {prefs.set(true,forKey:"loomBall");prefs.removeObject(forKey:"loomOrbRest");show()}
        NotificationCenter.default.post(name:.loomChanged,object:nil)
    }
    func today(){
        prefs.set(Date(),forKey:"loomOrbRest");hide();watchMidnight()
    }
    private func watchMidnight(){
        checkDay?.invalidate()
        if let time=Calendar.current.dateInterval(of:.day,for:Date())?.end {
            checkDay=Timer.scheduledTimer(withTimeInterval:max(1,time.timeIntervalSinceNow+1),repeats:false){[weak self] _ in
                MainActor.assumeIsolated {self?.show()}
            }
        }
    }
    var hideByApp:Bool {
        let current=NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if (prefs.stringArray(forKey:"loomOrbBlocked") ?? []).contains(current){return true}
        if prefs.bool(forKey:"loomOrbFullScreen"),let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]]{
            for row in list where (row[kCGWindowOwnerPID as String] as? Int32)==pid && (row[kCGWindowLayer as String] as? Int)==0 {
                if let b=row[kCGWindowBounds as String] as? [String:CGFloat],let w=b["Width"],let h=b["Height"], NSScreen.screens.contains(where:{abs($0.frame.width-w)<1 && abs($0.frame.height-h)<1}) {return true}
            }
        }
        return false
    }
    func update(){
        guard enabled else {return}
        if hideByApp || deferred || capturing {hide()}
        else if !panel.isVisible {show()}
    }
    func show(){
        if deferred{watchMidnight();return}
        guard enabled && !capturing && !hideByApp else {hide();return}
        move(anchor,save:false)
        panel.orderFrontRegardless()
        if fixed {expand()} else {collapse()}
        awake();scheduleFade()
    }
    func hide(){toolbar.orderOut(nil);panel.orderOut(nil);expanded=false;fade?.invalidate()}
    func hideForCapture(){
        if prefs.object(forKey:"loomOrbHideOnCapture") as? Bool ?? true {capturing=true;hide()}
    }
    func restoreIfEnabled(){capturing=false;update()}
    func move(_ p:CGPoint,save:Bool=true){
        let center=CGPoint(x:p.x+25,y:p.y+25)
        let f=(NSScreen.screens.first{$0.frame.contains(center)} ?? panel.screen ?? NSScreen.main)?.visibleFrame ?? NSScreen.preferredVisibleFrame
        anchor=CGPoint(x:min(f.maxX-50,max(f.minX,p.x)),y:min(f.maxY-50,max(f.minY,p.y)))
        tucked=false;panel.setFrameOrigin(anchor)
        if expanded {placeBar()}
        if save {prefs.set(NSStringFromPoint(anchor),forKey:"loomOrbPosition")}
    }
    func collapse(){if fixed{return};toolbar.orderOut(nil);expanded=false;scheduleFade()}
    func expand(){
        awake()
        let actions=OrbButton.current.filter{$0.placement==0}
        let limit=Int((panel.screen?.visibleFrame.width ?? 1280)/70)
        let items=Array(actions.prefix(max(1,limit)))
        (toolbar.contentView as? OrbSurface)?.items=items
        toolbar.setContentSize(CGSize(width:CGFloat(items.count+1)*36+14,height:42))
        expanded=true;placeBar();toolbar.orderFrontRegardless();toolbar.contentView?.needsDisplay=true
    }
    private func placeBar(){
        let visible=panel.screen?.visibleFrame ?? NSScreen.preferredVisibleFrame
        let right=panel.frame.maxX+2,left=panel.frame.minX-toolbar.frame.width-2
        let x=right+toolbar.frame.width<=visible.maxX ? right:left
        let y=x>=visible.minX ? anchor.y+4 : (panel.frame.midY>visible.midY ? anchor.y-46:anchor.y+54)
        toolbar.setFrameOrigin(.init(x:min(visible.maxX-toolbar.frame.width,max(x,visible.minX)),y:y))
    }
    func awake(){
        fade?.invalidate()
        if tucked{panel.setFrameOrigin(anchor);tucked=false}
        panel.alphaValue=1;toolbar.alphaValue=1
    }
    func scheduleFade(){
        fade?.invalidate()
        fade=Timer.scheduledTimer(withTimeInterval:3,repeats:false){[weak self] _ in
            MainActor.assumeIsolated{
                guard let self,self.panel.isVisible else{return}
                let p=NSEvent.mouseLocation
                if self.panel.frame.contains(p) || (self.toolbar.isVisible && self.toolbar.frame.contains(p)) {return}
                if !self.fixed{self.expanded=false;self.toolbar.orderOut(nil)}
                let a=self.prefs.object(forKey:"loomOrbOpacity") as? Double ?? 0.6
                self.panel.alphaValue=max(0.2,min(1,a));self.toolbar.alphaValue=self.panel.alphaValue
                if !self.fixed,let f=self.panel.screen?.frame {
                    if self.anchor.x<f.minX+14 {self.panel.setFrameOrigin(.init(x:f.minX-23,y:self.anchor.y));self.tucked=true}
                    else if self.anchor.x+50>f.maxX-14{self.panel.setFrameOrigin(.init(x:f.maxX-27,y:self.anchor.y));self.tucked=true}
                }
            }
        }
    }
    func menu(more:Bool=false)->NSMenu{
        let m=NSMenu();m.autoenablesItems=false
        if more{
            let shown=Set((toolbar.contentView as? OrbSurface)?.items.map(\.id) ?? [])
            for item in OrbButton.current where item.placement<2 && !shown.contains(item.id) {
                m.loom(item.title,item.key.glyph){item.fire()}
            }
            m.divider()
        } else {
            m.loom(fixed ? "切换至图标模式":"切换至工具栏模式",fixed ? "circle":"rectangle.split.3x1"){[weak self] in
                guard let self else {return}
                self.prefs.set(!self.fixed,forKey:"loomOrbFixed");self.show()
            }
            let delay=m.branch("延时截图","timer")
            for n in [3,5,10] {delay.loom("\(n) 秒",checked:n==(prefs.object(forKey:"loomOrbDelay") as? Int ?? 3)){UserDefaults.standard.set(n,forKey:"loomOrbDelay")}}
            let idle=m.branch("空闲时不透明度","circle.lefthalf.filled")
            for n in [1.0,0.8,0.6,0.5,0.2]{idle.loom("\(Int(n*100))%",checked:n==(prefs.object(forKey:"loomOrbOpacity") as? Double ?? 0.6)){UserDefaults.standard.set(n,forKey:"loomOrbOpacity")}}
            m.divider()
        }
        m.loom("自定义按钮…","slider.horizontal.3"){StudioPrefs.open(.orb)}
        m.loom("打开 FlashSnip","house"){Home.open()}
        m.divider()
        m.loom("今天不再显示","moon"){[weak self] in self?.today()}
        m.loom("关闭悬浮球","xmark"){[weak self] in self?.toggle()}
        return m
    }
}
final class OrbSurface:NSView {
    weak var owner:CaptureOrb?
    var bar=false
    var items=[OrbButton]()
    private var origin=CGPoint.zero
    private var start=CGPoint.zero
    private var moved=false
    private var dropping=false
    private var hovered=false
    private var over:Int?
    private var closeRect:CGRect{.init(x:bounds.maxX-14,y:bounds.maxY-14,width:14,height:14)}
    override init(frame:NSRect){
        super.init(frame:frame)
        registerForDraggedTypes([.fileURL,.string,.png,.tiff,.html,.URL,.init(UTType.gif.identifier),.init(UTType.webP.identifier)])
        toolTip="单击展开 · 双击截图 · 拖入内容贴图"
    }
    required init?(coder:NSCoder){fatalError()}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool{true}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        for a in trackingAreas {removeTrackingArea(a)}
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited,.mouseMoved],owner:self,userInfo:nil))
    }
    override func mouseEntered(with event:NSEvent){owner?.awake();hovered=true;needsDisplay=true}
    override func mouseExited(with event:NSEvent){owner?.scheduleFade();hovered=false;over=nil;needsDisplay=true}
    private func hit(_ point:CGPoint)->Int?{let x=Int((point.x-7)/36);return bar && x>=0 && x<=items.count ? x:nil}
    override func mouseMoved(with event:NSEvent){
        let next=hit(convert(event.locationInWindow,from:nil))
        if next != over {over=next;needsDisplay=true;toolTip=next.map{$0<items.count ? items[$0].title:"更多"}}
    }
    override func draw(_ dirtyRect:NSRect){
        if bar {
            NSColor.windowBackgroundColor.setFill();NSBezierPath(roundedRect:bounds,xRadius:21,yRadius:21).fill()
            for i in 0...items.count {
                let r=NSRect(x:CGFloat(i)*36+8,y:4,width:34,height:34)
                if over==i {NSColor.controlAccentColor.withAlphaComponent(0.15).setFill();NSBezierPath(roundedRect:r,xRadius:13,yRadius:13).fill()}
                let name=i<items.count ? items[i].key.glyph:"ellipsis"
                if let img=NSImage(systemSymbolName:name,accessibilityDescription:name)?.withSymbolConfiguration(.init(pointSize:16,weight:.medium)){
                    let s=img.size
                    img.draw(in:.init(x:r.midX-s.width/2,y:r.midY-s.height/2,width:s.width,height:s.height))
                }
            }
        }else{
            NSApp.applicationIconImage.draw(in:bounds.insetBy(dx:-2,dy:-2))
            if hovered,let x=NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:"关闭"){
                NSColor.windowBackgroundColor.setFill();NSBezierPath(ovalIn:closeRect).fill();x.draw(in:closeRect)
            }
        }
        if dropping {NSColor.controlAccentColor.setStroke();let p=NSBezierPath(roundedRect:bounds.insetBy(dx:2,dy:2),xRadius:14,yRadius:14);p.lineWidth=3;p.stroke()}
    }
    override func mouseDown(with event:NSEvent){
        origin=owner?.panel.frame.origin ?? .zero;start=NSEvent.mouseLocation;moved=false
    }
    override func mouseDragged(with event:NSEvent){
        let point=NSEvent.mouseLocation
        if hypot(point.x-start.x,point.y-start.y)>2{moved=true}
        if moved {owner?.move(CGPoint(x:origin.x+point.x-start.x,y:origin.y+point.y-start.y),save:false)}
    }
    override func mouseUp(with event:NSEvent){
        guard let owner else {return}
        if moved {owner.move(owner.panel.frame.origin);owner.scheduleFade();return}
        let p=convert(event.locationInWindow,from:nil)
        if bar {
            guard let index=hit(p) else {return}
            if index<items.count {items[index].fire()}
            else {owner.menu(more:true).popUp(positioning:nil,at:.init(x:bounds.maxX-30,y:0),in:self)}
        } else if closeRect.contains(p){owner.toggle()}
        else if event.clickCount>=2{owner.collapse();StudioKey.captureArea.start()}
        else if owner.expanded {owner.collapse()}else{owner.expand()}
    }
    override func menu(for event:NSEvent)->NSMenu?{owner?.menu()}
    override func draggingEntered(_ sender:any NSDraggingInfo)->NSDragOperation{dropping=true;needsDisplay=true;owner?.awake();return .copy}
    override func draggingExited(_ sender:(any NSDraggingInfo)?){dropping=false;needsDisplay=true;owner?.scheduleFade()}
    override func performDragOperation(_ sender:any NSDraggingInfo)->Bool{
        draggingExited(sender)
        let pb=sender.draggingPasteboard
        let snapshot=NSPasteboard.withUniqueName()
        let items=(pb.pasteboardItems ?? []).map{src in
            let item=NSPasteboardItem()
            for type in src.types where [NSPasteboard.PasteboardType.fileURL,.string,.png,.tiff,.html,.rtf,.URL,.init(UTType.gif.identifier),.init(UTType.webP.identifier)].contains(type){
                if let d=src.data(forType:type){item.setData(d,forType:type)}
            }
            return item
        }
        guard !items.isEmpty,snapshot.writeObjects(items) else {snapshot.releaseGlobally();return false}
        Task {
            defer {snapshot.releaseGlobally()}
            if let payload=await PinPayload.read(snapshot){PinLibrary.shared.add(payload)}
            else {Loom.warn("拖入的内容不支持贴图。")}
        }
        return true
    }
}
struct OrbPreferences:View{
    @AppStorage("loomBall") private var show=false
    @AppStorage("loomOrbFixed") private var toolbar=false
    @AppStorage("loomOrbFullScreen") private var full=false
    @AppStorage("loomOrbHideOnCapture") private var hide=true
    @AppStorage("loomOrbDelay") private var seconds=3
    @AppStorage("loomOrbOpacity") private var opacity=0.6
    @State private var blocked=UserDefaults.standard.stringArray(forKey:"loomOrbBlocked") ?? []
    @State private var tools=OrbButton.current
    @State private var dragging:Int?
    var body:some View {
        HStack(spacing:0){
            Form{
                Section("显示方式"){
                    Picker("桌面",selection:Binding(get:{show ? (toolbar ? 2:1):0},set:{v in
                        show=v != 0;toolbar=v==2
                        UserDefaults.standard.removeObject(forKey:"loomOrbRest")
                        if show{CaptureOrb.shared.show()}else{CaptureOrb.shared.hide()}
                    })) {Text("关闭").tag(0);Text("悬浮球").tag(1);Text("工具栏").tag(2)}
                    Picker("延时截图",selection:$seconds){ForEach([3,5,10],id:\.self){s in Text("\(s) 秒").tag(s)}}
                    Picker("空闲不透明度",selection:$opacity){ForEach([1.0,0.8,0.6,0.5,0.2],id:\.self){a in Text("\(Int(a*100))%").tag(a)}}
                    Toggle("截图时隐藏",isOn:$hide)
                    Toggle("全屏应用中隐藏",isOn:$full).onChange(of:full){_,_ in CaptureOrb.shared.update()}
                }
                Section("在指定应用中隐藏") {
                    ForEach(blocked,id:\.self){id in
                        HStack{Text(id).lineLimit(1).truncationMode(.middle);Spacer();Button{blocked.removeAll{$0==id};saveApps()}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain)}
                    }
                    Button("添加应用…"){
                        let urls=Loom.pick([.applicationBundle],many:true)
                        for url in urls { if let id=Bundle(url:url)?.bundleIdentifier,!blocked.contains(id){blocked.append(id)} }
                        saveApps()
                    }
                }
                Text("单击展开，双击截图。可以拖动悬浮球，也可以拖入图片、文字和文件来贴图。").font(.caption).foregroundStyle(.secondary)
            }.formStyle(.grouped).frame(width:278)
            Divider()
            VStack(spacing:0) {
                HStack{
                    Text("拖动调整工具顺序").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认"){tools=OrbButton.defaults;save()}
                }.padding(13)
                Divider()
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach($tools){$tool in
                            HStack(spacing:9){
                                Image(systemName:"line.3.horizontal").foregroundStyle(.tertiary).frame(width:12)
                                Image(systemName:tool.key.glyph).frame(width:20)
                                Text(tool.title).font(.callout).lineLimit(1)
                                Spacer()
                                Picker("",selection:$tool.placement){Text("始终显示").tag(0);Text("更多工具").tag(1);Text("隐藏").tag(2)}.labelsHidden().frame(width:104)
                                    .onChange(of:tool.placement){_,_ in save()}
                            }.padding(.horizontal,13).frame(height:39).contentShape(Rectangle())
                                .onDrag{dragging=tool.id;return NSItemProvider(object:"\(tool.id)" as NSString)}
                                .onDrop(of:[UTType.text],isTargeted:nil){_ in
                                    guard let start=tools.firstIndex(where:{$0.id==dragging}),let end=tools.firstIndex(where:{$0.id==tool.id}) else{return false}
                                    let moved=tools.remove(at:start);tools.insert(moved,at:end);dragging=nil;save();return true
                                }
                            Divider().padding(.leading,37)
                        }
                    }
                }.background(Color(nsColor:.textBackgroundColor))
            }
        }
    }
    private func saveApps(){UserDefaults.standard.set(blocked,forKey:"loomOrbBlocked");CaptureOrb.shared.update()}
    private func save(){
        UserDefaults.standard.set(try? JSONEncoder().encode(tools),forKey:"loomOrbTools")
        if show{CaptureOrb.shared.show()}
    }
}
