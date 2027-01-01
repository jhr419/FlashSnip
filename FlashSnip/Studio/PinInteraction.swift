import AppKit
import Carbon
import UniformTypeIdentifiers

final class PinPanel: NSPanel {
    weak var owner: PinWindowController?
    var showContextMenu:(NSMenu,NSEvent,NSView)->Void = { menu,event,view in
        NSMenu.popUpContextMenu(menu,with:event,for:view)
    }
    private(set) var blueShadow:PinShadowPanel?
    override var alphaValue:CGFloat {
        didSet {blueShadow?.alphaValue=alphaValue}
    }
    func syncShadow() {
        guard isVisible,owner?.record.shadow==true else{removeShadow();return}
        let panel=blueShadow ?? PinShadowPanel(for:self)
        blueShadow=panel
        panel.match(self)
    }
    func removeShadow(){
        let previous=blueShadow
        blueShadow=nil
        previous?.remove()
    }
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if owner?.key(event) == true { return true }
        return super.performKeyEquivalent(with:event)
    }
    private var modifier=HeldModifier()
    override func sendEvent(_ event: NSEvent) {
        if let owner,owner.ink==nil{
            if event.type == .flagsChanged{
                let lens=LocalKeys.shared.get("lens"),format=LocalKeys.shared.get("format")
                if lens.code==KeyChord.standalone{
                    owner.canvas.showsLens=event.modifierFlags.contains(lens.flags);owner.canvas.needsDisplay=true
                }
                if format.code==KeyChord.standalone && event.modifierFlags.contains(format.flags) && !owner.canvas.switchingColor{owner.nextPinColor()}
                owner.canvas.switchingColor=event.modifierFlags.contains(format.flags)
                if let key=modifier.change(event.modifierFlags),let binding=LocalKeys.shared.lookup(key,in:owner.keyZones),!binding.modifier{owner.performKey(binding.id)}
            }
            if event.type == .keyUp && Int(event.keyCode)==LocalKeys.shared.get("lens").code{owner.canvas.showsLens=false;owner.canvas.needsDisplay=true}
            if [.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type){modifier.cancel()}
        }
        // The ink canvas may contain a text field or a selected shape. Route
        // contextual clicks here so those subviews never hide the tool menu.
        if let ink=owner?.ink, event.type == .rightMouseDown || event.isControlClick {
            showContextMenu(ink.menu(),event,ink.view)
            return
        }
        if let owner,owner.ink==nil,owner.canvas.handlePointer(event){return}
        if event.type == .keyDown,let owner,owner.ink != nil || owner.selectionMode {
            if owner.key(event){return}
        }
        if let owner,owner.selectionMode {
            if event.type == .rightMouseDown,owner.content.kind == .text, event.modifierFlags.contains(.option) {
                owner.cancelSelection();return
            }
        }
        super.sendEvent(event)
    }
}

/// Above VisionKit or NSTextView, so a lens or selection outline is visible while text
/// is selectable. Pass through all events to the canvas's existing router.
final class PinHUD: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { (superview as? PinCanvas)?.drawHUD() }
}

final class PinCanvas: NSView,NSDraggingSource {
    private lazy var hud: PinHUD = {
        let surface = PinHUD(frame: bounds)
        surface.autoresizingMask = [.width, .height]
        return surface
    }()
    func updateHUD() {
        if owner?.selectionMode == true {
            if subviews.last !== hud { addSubview(hud, positioned: .above, relativeTo: nil) }
            hud.frame = bounds
            hud.needsDisplay = true
        } else {
            if hud.superview != nil { hud.removeFromSuperview() }
            needsDisplay = true
        }
    }
    weak var owner: PinWindowController?
    private var tracking: NSTrackingArea?
    var showsLens=false { didSet { if showsLens != oldValue { updateHUD() } } }
    var switchingColor=false
    private var dragStart: CGPoint = .zero
    private var starts: [UUID:CGRect] = [:]
    private var edge = 0
    private var dragPin:UUID?
    private var captured:NSEvent?
    private var pressAction:String?
    private var dragAction:String?
    private var gestureMoved=false
    private var thumbRegion:CGRect? { didSet { updateHUD() } }
    private var previousPoint=CGPoint.zero
    private var shakeDelta:CGFloat=0,shakeStart:TimeInterval=0,shakeCount=0
    private var shakeLock:TimeInterval=0
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        registerForDraggedTypes([.fileURL,.png,.tiff,.string])
        autoresizingMask = [.width,.height]
    }
    required init?(coder:NSCoder){fatalError("init(coder:)")}
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {removeTrackingArea(tracking)}
        let t = NSTrackingArea(rect:.zero,options:[.activeAlways,.mouseEnteredAndExited,.mouseMoved,.inVisibleRect],owner:self,userInfo:nil)
        tracking=t;addTrackingArea(t)
    }
    override func mouseExited(with event:NSEvent){NSCursor.arrow.set()}
    override func mouseMoved(with event:NSEvent) {
        guard let owner else{return}
        if showsLens { updateHUD() }
        guard !owner.record.locked else {return}
        let p=convert(event.locationInWindow,from:nil)
        if owner.selectionMode && owner.overText(p) { NSCursor.iBeam.set() }
        else if p.x<5 || p.x>bounds.width-5 {NSCursor.resizeLeftRight.set()}
        else if p.y<5 || p.y>bounds.height-5 {NSCursor.resizeUpDown.set()}
        else {NSCursor.openHand.set()}
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let owner else {return}
        let image=owner.image
        let ctx = NSGraphicsContext.current?.cgContext
        ctx?.clear(bounds)
        NSGraphicsContext.current?.imageInterpolation = PinOption.flag("pinSmooth") ? .high:.none
        guard owner.ink==nil else{return}
        if UserDefaults.standard.integer(forKey:"pinTransparentMode")==0,let cg=image.loomCG,[CGImageAlphaInfo.first,.last,.premultipliedFirst,.premultipliedLast].contains(cg.alphaInfo){chessboard()}
        if owner.selectionMode { return }
        image.draw(in:bounds,from:owner.sourcePortion,operation:.sourceOver,fraction:1)
        drawHUD()
    }
    fileprivate func drawHUD() {
        guard let owner,owner.ink == nil else{return}
        if owner.record.customTitle==true{drawTitle(owner.record.title)}
        if showsLens,let info=owner.pinPixel(){info.draw(in:bounds,at:convert(owner.panel.mouseLocationOutsideOfEventStream,from:nil))}
        if let r=thumbRegion,!r.isEmpty {
            let mask=NSBezierPath(rect:bounds)
            mask.appendRect(r);mask.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.42).setFill();mask.fill()
            NSColor.white.setStroke()
            let line=NSBezierPath(rect:r);line.lineWidth=1.5;line.stroke()
        }
        if owner.multiSelected || owner.record.locked || owner.passThrough {
            (owner.passThrough ? LoomTheme.pass : owner.record.locked ? LoomTheme.lock : ToolbarLayout.accentColor).setStroke()
            let border=NSBezierPath(rect:bounds.insetBy(dx:2,dy:2));border.lineWidth=4;border.stroke()
        }
    }
    func handlePointer(_ event:NSEvent)->Bool {
        guard let owner else{return false}
        switch event.type {
        case .scrollWheel:
            if owner.textNeedsScrolling && ShortcutProfiles.carbonModifiers(event.modifierFlags) == 0{return false}
            scrollWheel(with:event);return true
        case .leftMouseDown,.otherMouseDown,.rightMouseDown:
            captured=nil;gestureMoved=false;thumbRegion=nil;starts=[:];edge=0
            let p=convert(event.locationInWindow,from:nil)
            guard bounds.contains(p) else{return false}
            let flags=Int(ShortcutProfiles.carbonModifiers(event.modifierFlags))
            let mouse=MouseBook.shared
            let move=mouse.action(button:event.pinButton,mods:flags,verb:.drag)
            let down=mouse.action(button:event.pinButton,mods:flags,verb:event.clickCount>=2 ? .twice:.click)
                ?? (event.isControlClick && move==nil ? MouseCommand.index["menu"] : nil)
            let position=move?.id=="move" || move?.id=="force"
            let edgeActive=owner.thumbnailFrame==nil && PinOption.flag("pinResizeEdge") && !bounds.insetBy(dx:6,dy:6).contains(p)
            // Keep ordinary drags available for text selection. A double
            // click bound to close also works over automatically detected text.
            let closeGesture = owner.automaticSelection && event.clickCount>=2 &&
                (down?.id=="close" || down?.id=="copyClose")
            if owner.selectionMode && !closeGesture && move?.id=="move" && !edgeActive && owner.overText(p){return false}
            owner.panel.makeKey()
            if !owner.selectionMode{owner.panel.makeFirstResponder(self)}
            if down?.id != "multi" && move?.id != "drag"{owner.library.select(owner,keep:true)}
            captured=event;pressAction=down?.id;dragAction=move?.id
            previousPoint=p;dragStart=owner.panel.convertPoint(toScreen:event.locationInWindow);dragPin=owner.id
            if position && edgeActive{
                if p.x<=6{edge|=1};if p.x>bounds.maxX-6{edge|=2}
                if p.y<=6{edge|=4};if p.y>bounds.maxY-6{edge|=8}
            }
            if position{
                for w in owner.library.visible where owner.focusIDs.contains(w.id) && w.unlockedMove{starts[w.id]=w.panel.frame}
            }
            return true
        case .leftMouseDragged,.rightMouseDragged,.otherMouseDragged:
            guard let original=captured,original.pinButton==event.pinButton else{return false}
            let point=owner.panel.convertPoint(toScreen:event.locationInWindow)
            let dx=point.x-dragStart.x,dy=point.y-dragStart.y
            if !gestureMoved && hypot(dx,dy)<3{return true}
            if !gestureMoved && (dragAction=="move" || dragAction=="force" || dragAction=="crop") && !owner.unlockedMove{owner.lockedHint()}
            gestureMoved=true
            let p=convert(event.locationInWindow,from:nil)
            switch dragAction{
            case "drag":
                captured=nil;starts=[:];dragOutside(owner,event:original)
            case "crop":
                guard owner.unlockedMove else{return true}
                let begin=convert(original.locationInWindow,from:nil)
                thumbRegion=CGRect(x:min(begin.x,p.x),y:min(begin.y,p.y),width:abs(begin.x-p.x),height:abs(begin.y-p.y)).intersection(bounds)
                needsDisplay=true;NSCursor.crosshair.set()
            case "pan":
                owner.panPortion(p.x-previousPoint.x,p.y-previousPoint.y)
                previousPoint=p
            case "move","force":
                guard let first=starts[owner.id] else{return true}
                NSCursor.closedHand.set()
                if edge==0{
                    for (id,frame) in starts{owner.library.activeWindows[id]?.setFrame(frame.offsetBy(dx:dx,dy:dy),save:false)}
                    if PinOption.flag("pinShake") {shake(velocity:event.deltaX,at:event.timestamp)}
                }else{
                    let factor=edge&3 != 0 ? ((edge&1==1 ? -dx:dx)/first.width):((edge&4==4 ? -dy:dy)/first.height)
                    let m=max(24/max(1,first.width,first.height),min(1+factor,16384/max(1,first.width,first.height)))
                    let w=first.width*m,h=first.height*m
                    owner.setFrame(.init(x:edge&1==1 ? first.maxX-w:first.minX,y:edge&4==4 ? first.maxY-h:first.minY,width:w,height:h),save:false)
                }
            default:break
            }
            return true
        case .leftMouseUp,.rightMouseUp,.otherMouseUp:
            guard let original=captured,original.pinButton==event.pinButton else{return false}
            let action=pressAction
            captured=nil;pressAction=nil;dragAction=nil;dragPin=nil
            if let rect=thumbRegion{owner.selectPortion(rect);thumbRegion=nil;needsDisplay=true}
            for key in starts.keys{if let w=owner.library.activeWindows[key]{owner.library.update(w)}}
            starts=[:];NSCursor.arrow.set()
            if !gestureMoved,let action{click(action,event:original)}
            return true
        default:return false
        }
    }
    private func shake(velocity:CGFloat,at time:Double){
        guard abs(velocity)>6,time>shakeLock else{return}
        if time-shakeStart>0.7{shakeCount=0;shakeDelta=0;shakeStart=time}
        if shakeDelta*velocity<0{shakeCount+=1}
        shakeDelta=velocity
        if shakeCount>=4{shakeLock=time+1.5;shakeCount=0;owner?.library.toggleOthers()}
    }
    private func click(_ action:String,event:NSEvent){
        guard let p=owner else{return}
        switch action {
        case "close","copyClose":
            if action=="copyClose" {p.copy()}
            p.requestClose(source:event.clickCount>=2 ? .doubleClick:.pointer)
        case "destroy":p.requestClose(destroy:true)
        case "copy":p.copy()
        case "plain":p.copyExistingText()
        case "thumb":p.toggleThumbnail()
        case "reset":p.switchScale()
        case "annotate":p.annotate()
        case "multi":p.library.select(p,extend:true)
        case "menu":
            if let menu=menu(for:event){p.panel.showContextMenu(menu,event,self)}
        default:break
        }
    }
    private func dragOutside(_ p:PinWindowController,event:NSEvent){
        let output=p.pinOutput
        var files=[NSPasteboardWriting]()
        if p.content.kind == .files{
            files=p.content.paths.filter{FileManager.default.fileExists(atPath:$0)}.map{NSURL(fileURLWithPath:$0)}
        }else if (p.content.kind == .text || p.content.kind == .formula),let text=p.content.text{
            files=[text as NSString]
        }else if let file=EditorDragHandleView.writeDragFile(for:output){files=[file as NSURL]}
        guard !files.isEmpty else{return}
        let size=EditorDragHandleView.previewSize(for:output.size)
        let point=convert(event.locationInWindow,from:nil)
        let rect=CGRect(x:point.x-size.width/2,y:point.y-size.height/2,width:size.width,height:size.height)
        let items=files.enumerated().map{n,f in
            let item=NSDraggingItem(pasteboardWriter:f)
            item.setDraggingFrame(rect.offsetBy(dx:CGFloat(min(6,n))*3,dy:CGFloat(min(6,n))*(-3)),contents:output)
            return item
        }
        beginDraggingSession(with:items,event:event,source:self).animatesToStartingPositionsOnCancelOrFail=true
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation{context == .outsideApplication ? .copy:[]}
    override func scrollWheel(with event:NSEvent) {
        guard let owner else{return}
        let mods=Int(ShortcutProfiles.carbonModifiers(event.modifierFlags))
        if mods==shiftKey && owner.thumbnailFrame != nil{
            let dy=event.scrollingDeltaY != 0 ? event.scrollingDeltaY:event.scrollingDeltaX
            owner.panPortion(0,-dy*(event.hasPreciseScrollingDeltas ? 1:30));return
        }
        guard abs(event.scrollingDeltaY)>0,let command=MouseBook.shared.action(button:0,mods:mods,verb:.wheel) else{return}
        let step=event.hasPreciseScrollingDeltas ? max(-1,min(1,event.scrollingDeltaY/18)):(event.scrollingDeltaY>0 ? 1.0:-1.0)
        owner.wheel(command.id,step:step,point:convert(event.locationInWindow,from:nil))
    }
    override func magnify(with event:NSEvent) {owner?.zoom(1+event.magnification,anchor:convert(event.locationInWindow,from:nil))}
    override func menu(for event:NSEvent) -> NSMenu? {
        guard let owner else {return nil}
        owner.library.select(owner,keep:true)
        let point=convert(event.locationInWindow,from:nil)
        let y=bounds.maxY-point.y
        owner.hoveredFile=max(0,min(owner.content.paths.count-1,Int((y*owner.image.size.height/max(1,bounds.height)-10)/52)))
        return owner.menu(at:point)
    }
    override func keyDown(with event:NSEvent) { if owner?.key(event) != true {super.keyDown(with:event)} }
    override func draggingEntered(_ sender:any NSDraggingInfo) -> NSDragOperation { owner?.canAcceptDrag == true ? .copy:[] }
    override func performDragOperation(_ sender:any NSDraggingInfo) -> Bool {
        guard let owner,owner.canAcceptDrag else {return false}
        let pb=sender.draggingPasteboard
        if let files=pb.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],let p=PinPayload.files(files) {owner.replaceFromInput(p,fromDrop:true);return true}
        if let image=NSImage(pasteboard:pb) {owner.replaceFromInput(PinPayload(image:image),fromDrop:true);return true}
        if let s=pb.string(forType:.string) {Task {if let p=await PinPayload.fromText(s){owner.replaceFromInput(p,fromDrop:true)}};return true}
        return false
    }
}

extension PinWindowController {
    func sendToBoard() {
        let images = library.visible.filter{library.selected.contains($0.id)}.map(\.image)
        BoardSession.shared.open(images.isEmpty ? [image] : images)
    }
}


extension NSEvent {
    var isControlClick:Bool {
        type == .leftMouseDown && ShortcutProfiles.carbonModifiers(modifierFlags)==UInt32(controlKey)
    }
    var pinButton:Int{
        switch type {
        case .leftMouseDown,.leftMouseDragged,.leftMouseUp:return 0
        case .rightMouseDown,.rightMouseDragged,.rightMouseUp:return 1
        default:return buttonNumber
        }
    }
}
