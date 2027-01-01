import AppKit
import SwiftUI
import Carbon
import VisionKit

enum PinOption {
    static func flag(_ name:String,_ value:Bool=true)->Bool{
        UserDefaults.standard.object(forKey:name) as? Bool ?? value
    }
    static func step(_ name:String,_ standard:Int)->CGFloat{
        CGFloat(min(100,max(1,UserDefaults.standard.object(forKey:name) as? Int ?? standard)))/100
    }
    static func enabled(_ kind:PinKind)->Bool {
        switch kind{
        case .live:return true
        case .animation:return flag("pinKind"+PinKind.image.rawValue)
        default:return flag("pinKind"+kind.rawValue)
        }
    }
}

enum PinCloseSource {
    case pointer, doubleClick, keyboard

    /// Double-click only closes. Destruction always uses its own confirmation
    /// preference, even if the user remapped it to a double click.
    func shouldAsk(destroy:Bool,defaults:UserDefaults = .standard)->Bool {
        if !destroy && self == .doubleClick {return defaults.bool(forKey:"pinAskDoubleClose")}
        let key="pinAsk"+(self == .keyboard ? "Key":"Click")+(destroy ? "Destroy":"Close")
        return defaults.object(forKey:key) as? Bool ?? true
    }
}

extension PinWindowController {
    var keyZones:[KeyZone] {
        switch content.kind {
        case .live:return [.live,.pin,.common]
        case .animation:return [.motion,.pin,.common]
        case .text,.formula:return [.text,.pin,.common]
        case .image,.color:return [.image,.pin,.common]
        default:return [.pin,.common]
        }
    }
    var focusIDs:Set<UUID>{library.selected.contains(id) ? library.selected:[id]}
    var unlockedMove:Bool{!record.locked || !PinOption.flag("pinLockMove")}
    var canAcceptDrag:Bool{!record.locked || !PinOption.flag("pinLockDrop")}
    func lockedHint(){
        if PinOption.flag("pinLockHint"){hint("已锁定 · "+LocalKeys.shared.label("lock")+" 解锁")}
    }
    func requestClose(destroy:Bool=false,source:PinCloseSource = .pointer){
        let lockedKey=source == .keyboard ? "pinLockKey":"pinLockClick"
        let ids=focusIDs.filter{key in
            guard let w=library.activeWindows[key] else{return false}
            return !w.record.locked || !PinOption.flag(lockedKey)
        }
        guard !ids.isEmpty else{lockedHint();return}
        let action=destroy ? "销毁":"关闭"
        if source.shouldAsk(destroy:destroy){
            let summary=destroy || library.historyLimit==0 ? "这些贴图会从贴图历史中删除。原始文件会保留。":"可从“贴图库”重新打开。实时窗口贴图不会保留。"
            if !confirmClose("要\(action) \(ids.count) 张贴图吗？",summary,action){return}
        }
        for key in ids {library.remove(key,destroy:destroy,force:true)}
    }
    var sourcePortion:CGRect {
        let s=image.size
        guard thumbnailFrame != nil,s.width>0,s.height>0 else{return CGRect(origin:.zero,size:s)}
        let span=thumbnailSpan ?? panel.frame.size
        let w=min(s.width,max(1,span.width)),h=min(s.height,max(1,span.height))
        return CGRect(x:max(0,min(s.width-w,s.width*thumbnailPoint.x-w/2)),y:max(0,min(s.height-h,s.height*thumbnailPoint.y-h/2)),width:w,height:h)
    }
    func selectPortion(_ box:CGRect){
        let r=box.standardized.intersection(canvas.bounds)
        guard r.width>=10,r.height>=10,!r.isNull,unlockedMove else{return}
        if selectionMode{cancelSelection()}
        let rect=sourcePortion
        let sx=rect.width/max(1,canvas.bounds.width),sy=rect.height/max(1,canvas.bounds.height)
        let center=CGPoint(x:rect.minX+r.midX*sx,y:rect.minY+r.midY*sy)
        thumbnailSpan=CGSize(width:r.width*sx,height:r.height*sy)
        thumbnailPoint=CGPoint(x:center.x/image.size.width,y:center.y/image.size.height)
        let location=panel.convertToScreen(r)
        if thumbnailFrame==nil{thumbnailFrame=panel.frame}
        setFrame(location)
        canvas.needsDisplay=true
    }
    func panPortion(_ x:CGFloat,_ y:CGFloat){
        guard thumbnailFrame != nil,unlockedMove else{return}
        let crop=sourcePortion
        let w=image.size.width,h=image.size.height
        let centerX=max(crop.width/2,min(w-crop.width/2,crop.midX-x*crop.width/max(1,canvas.bounds.width)))
        let centerY=max(crop.height/2,min(h-crop.height/2,crop.midY-y*crop.height/max(1,canvas.bounds.height)))
        thumbnailPoint = .init(x:centerX/w,y:centerY/h)
        canvas.needsDisplay=true
    }
    func scaledPortion(_ multiplier:CGFloat,anchor:CGPoint){
        guard PinOption.flag("pinThumbWheel"),unlockedMove,thumbnailFrame != nil else{return}
        let crop=sourcePortion
        if PinOption.flag("pinOnlyScaleContent",false){
            let m=max(max(crop.width/image.size.width,crop.height/image.size.height),min(multiplier,max(1,min(crop.width,crop.height)/5)))
            thumbnailSpan=CGSize(width:crop.width/m,height:crop.height/m)
        }else{
            let f=panel.frame
            let m=max(16/min(f.width,f.height),min(multiplier,16384/max(f.width,f.height)))
            setFrame(CGRect(x:f.minX+anchor.x*(1-m),y:f.minY+anchor.y*(1-m),width:f.width*m,height:f.height*m))
        }
        canvas.needsDisplay=true
    }
    var pinOutput:NSImage {
        if PinOption.flag("pinOriginalOutput",false){return content.image}
        if let ink,let preview=ink.snapshot(){return preview}
        if content.kind == .text && textNeedsScrolling { return image }
        let rect=sourcePortion
        let dest=canvas.bounds.size
        if dest==image.size && rect==CGRect(origin:.zero,size:image.size) && record.alpha==1 {return image}
        let scale=image.loomPixelSize.width/max(1,image.size.width)
        return Loom.bitmap(dest,scale:scale){r in
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in:r,from:rect,operation:.sourceOver,fraction:record.alpha)
        } ?? image
    }
    func pinPixel(at point:CGPoint?=nil)->PixelReadout?{
        let p=point ?? canvas.convert(panel.mouseLocationOutsideOfEventStream,from:nil)
        let bounds=canvas.bounds
        guard bounds.contains(p) else{return nil}
        let r=sourcePortion
        let sampleAt=CGPoint(x:r.minX+p.x*r.width/max(1,bounds.width),y:r.minY+p.y*r.height/max(1,bounds.height))
        return PixelReadout.read(image,at:sampleAt,in:CGRect(origin:.zero,size:image.size))
    }
    func copyExistingText(){
        guard let text=resolvedText,!text.isEmpty else{hint("暂无文字，可用 "+LocalKeys.shared.label("text")+" 识别");return}
        Loom.paste(text);hint("已复制文字")
    }
    func pinAnchor(_ key:String,point:CGPoint?=nil)->CGPoint?{
        let area=canvas.bounds
        let mode=(UserDefaults.standard.object(forKey:key) as? Int) ?? (key=="pinCenterReset" || PinOption.flag("pinMouseAnchor",false) ? 1:0)
        switch mode {
        case 1:return point ?? canvas.convert(panel.mouseLocationOutsideOfEventStream,from:nil)
        case 2:return CGPoint(x:area.midX,y:area.midY)
        case 3:return CGPoint(x:area.maxX,y:area.maxY)
        case 4:return .zero
        case 5:return CGPoint(x:area.maxX,y:area.minY)
        case 6:return nil
        default:return CGPoint(x:area.minX,y:area.maxY)
        }
    }
    func wheel(_ action:String,step:CGFloat,point:CGPoint?=nil){
        let list=focusIDs.compactMap{library.activeWindows[$0]}
        let anchor=pinAnchor("pinCenterZoom",point:point)
        for w in list where w.unlockedMove {
            if action=="alpha"{w.alpha(w.record.alpha+step*PinOption.step("pinAlphaStep",5));continue}
            guard let anchor else{continue}
            let value=action=="fine" ? PinOption.step("pinFineStep",1):PinOption.step("pinZoomStep",10)
            let factor=max(0.05,1+step*value)
            let p=w===self ? anchor:w.pinAnchor("pinCenterZoom",point:CGPoint(x:w.canvas.bounds.midX,y:w.canvas.bounds.midY)) ?? .zero
            if w.thumbnailFrame != nil{w.scaledPortion(factor,anchor:p)}
            else{w.zoom(factor,anchor:p)}
        }
    }
    func switchScale(){
        guard unlockedMove,let anchor=pinAnchor("pinCenterReset") else{return}
        if thumbnailFrame != nil{toggleThumbnail()}
        if abs(panel.frame.width-image.size.width)<0.1,record.alpha>=0.999,let old=previousScale{
            zoom(old.0/panel.frame.width,anchor:anchor);alpha(old.1);previousScale=nil
        }else{
            previousScale=(panel.frame.width,record.alpha)
            zoom(image.size.width/max(1,panel.frame.width),anchor:anchor);alpha(1)
        }
    }
    func key(_ event:NSEvent)->Bool{
        if let ink,ink.view.textEditView != nil{return false}
        let keys=LocalKeys.shared
        let chord=KeyChord(event)
        if let spec=keys.lookup(chord,in:keyZones){
            if event.isARepeat && !spec.id.hasPrefix("cursor.") && !spec.id.hasPrefix("nudge.") && !["step","back","brighter","dimmer","wheelUp","wheelDown"].contains(spec.id){return true}
            if let ink {
                if spec.id=="color",ink.tool != "select",let read=pinPixel(){
                    ink.changeColor(Color(nsColor:read.sample.color))
                    hint("颜色已应用 "+read.sample.hex);return true
                }
                if spec.id=="exit",ink.view.markInput.active {return ink.view.markKey(spec.standard.substitute(event))}
                if spec.id=="undo" && !ink.view.markInput.path.isEmpty{ink.view.undo();return true}
                if spec.zone == .common || spec.id=="annotate"{
                    if ["copy","save","quick","undo","redo","clear","reedit","annotate","exit","close"].contains(spec.id) || spec.id.hasPrefix("mark") || ["privacy","loupe","water","background"].contains(spec.id){ink.select(spec.id);return true}
                }
                return false
            }
            return performKey(spec.id)
        }
        if keys.suppressed(chord,in:keyZones){return true}
        if event.modifierFlags.intersection(KeyboardShortcutMatcher.relevantModifiers)==[.command]{
            switch Int(event.keyCode){
            case kVK_ANSI_0:resetZoom()
            case kVK_ANSI_Equal:zoom(1.1)
            case kVK_ANSI_Minus:zoom(0.9)
            default:return false
            }
            return true
        }
        return false
    }
    @discardableResult func performKey(_ name:String)->Bool {
        switch name{
        case "exit","close":if selectionMode && !automaticSelection{cancelSelection()}else{requestClose(source:.keyboard)}
        case "destroy","destroyAlt":requestClose(destroy:true,source:.keyboard)
        case "copy":copy()
        case "save":save()
        case "quick":ImageSaveService.saveToConfiguredFolder(pinOutput)
        case "print":Loom.printImage(pinOutput)
        case "text":readPinText()
        case "translate":ReadingSession.open(pinOutput,.translate,source:self)
        case "document":ReadingSession.open(pinOutput,.document,source:self)
        case "table":ReadingSession.open(pinOutput,.table,source:self)
        case "formula":ReadingSession.open(pinOutput,.formula,source:self)
        case "scan":ReadingSession.open(pinOutput,.codes,source:self)
        case "board":sendToBoard()
        case "annotate":annotate()
        case "undo","redo","clear":
            if content.editable != nil{annotate(name)}
        case "reedit":let d=UserDefaults.standard;d.set(!d.bool(forKey:"loomNoReedit"),forKey:"loomNoReedit")
        case "water","privacy","background","loupe":annotate(name)
        case "color","point":
            if let info=pinPixel(){
                let value=name=="color" ? info.formatted.1:PixelReadout.pair(info.pixel)
                Loom.paste(value);hint(value)
            }
        case "lens":canvas.showsLens=true;canvas.needsDisplay=true
        case "format":nextPinColor()
        case "wheelUp","wheelDown":wheel("scale",step:name=="wheelUp" ? 1:-1)
        case "lock":toggleLock()
        case "paste":replaceClipboard()
        case "top":toggleTop()
        case "shadow":toggleShadow()
        case "prefs":StudioPrefs.open()
        case "plain":copyExistingText()
        case "html":if let html=content.html{Loom.paste(html,as:.html)}
        case "thumb":toggleThumbnail()
        case "name":rename()
        case "hideMarks":hideMarks.toggle()
        case "newGroup":library.newGroup(moving:focusIDs)
        case "others":library.toggleOthers()
        case "hide":for key in focusIDs{library.activeWindows[key]?.setHidden(true)}
        case "selectPins":library.selectVisible()
        case "next":library.next()
        case "selectReading","selectText":selectAllPinText()
        case "brighter":alpha(record.alpha+0.1)
        case "dimmer":alpha(record.alpha-0.1)
        case "selection","selectionText":toggleTextSelection()
        case "noFormat":usePlain.toggle();applyFilters()
        case "freeze":freeze()
        case "play":animated?.toggle();canvas.needsDisplay=true
        case "step","back":
            guard let a=animated else{return false}
            a.step(name=="step" ? 1:-1);hint("第 \(a.index+1) / \(a.count) 帧")
        case "slower","faster","normal":
            guard let a=animated else{return false}
            a.speed=name=="normal" ? 1:min(5,max(0.1,a.speed+(name=="faster" ? 0.25:-0.25)))
            hint(String(format:"%.2g ×",a.speed))
        default:
            if name.hasPrefix("mark"){annotate(name);return true}
            if name.hasPrefix("nudge.") || name.hasPrefix("cursor."){
                let dx:CGFloat=name.hasSuffix(".left") ? -1:name.hasSuffix(".right") ? 1:0
                let dy:CGFloat=name.hasSuffix(".down") ? -1:name.hasSuffix(".up") ? 1:0
                if name.hasPrefix("nudge."){
                    if unlockedMove {setFrame(panel.frame.offsetBy(dx:dx,dy:dy))}
                }else{
                    let p=NSEvent.mouseLocation
                    let stride=1/max(1,panel.backingScaleFactor)
                    CGWarpMouseCursorPosition(CGPoint(x:p.x+dx*stride,y:ScriptRouter.top-p.y-dy*stride))
                    canvas.needsDisplay=true
                }
                return true
            }
            if (name.hasPrefix("image") || name.hasPrefix("window")),let n=Int(name.suffix(1)){transform(n);return true}
            return false
        }
        return true
    }
    func nextPinColor(){
        guard canvas.showsLens else{return}
        ColorTemplate.advance()
        canvas.updateHUD()
    }
}
