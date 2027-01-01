import AppKit
import SwiftUI
import Carbon

enum MarkTool:String {
    case penEraser="画笔橡皮擦",boxEraser="矩形橡皮擦",links="折线",privacy="自动马赛克",paint="画笔"
}
final class MarkGesture {
    var mode:MarkTool?
    var path=[CGPoint]()
    var cursor:CGPoint?
    var settings:UserDefaults = .standard
    var paintMode:CensorMode = .pixelate
    var widthKey:String{mode == .paint ? "loomPaintWidth":"loomEraser"}
    var width:CGFloat {
        get{max(2,min(260,settings.object(forKey:widthKey) as? Double ?? (mode == .paint ? 26:12)))}
        set{settings.set(max(2,min(260,newValue)),forKey:widthKey)}
    }
    var roundBrush:Bool{mode == .paint || mode == .penEraser}
    var powerKey:String{paintMode == .blur ? "loomPaintBlur":"loomPaintBlock"}
    var power:Int{
        get{max(2,min(48,settings.object(forKey:powerKey) as? Int ?? (paintMode == .blur ? 8:12)))}
        set{settings.set(max(2,min(48,newValue)),forKey:powerKey)}
    }
    var consumed=false
    var rectID:UUID?
    var rectStart:CGRect?
    var rectCorner:CGPoint?
    var privacy=PrivacyTargets()
    var active:Bool{mode != nil}
    func clear(){
        mode=nil;path=[];cursor=nil;consumed=false;rectID=nil;rectStart=nil;rectCorner=nil;privacy.held=[]
    }
}
extension OverlayView {
    func arm(_ mode:MarkTool){
        guard state == .selected else{return}
        markInput.clear()
        handleToolbarAction(.tool(mode == .links ? .line:(mode == .privacy || mode == .paint) ? .pixelate:.select))
        markInput.mode=mode
        showToolbars=true
        if mode == .privacy {markInput.privacy.start(self)}
        needsDisplay=true
    }
    func markPress(_ event:NSEvent)->Bool{
        let input=markInput
        guard let mode=input.mode,!isRecording,!isScrollCapturing,state == .selected,textEditView==nil else{return false}
        let p=viewToCanvas(convert(event.locationInWindow,from:nil))
        guard selectionRect.insetBy(dx:-1,dy:-1).contains(p) else{return false}
        input.consumed=true;input.cursor=p
        if mode == .privacy{input.privacy.held=event.modifierFlags}
        switch mode {
        case .links:
            if event.clickCount>=2 {commitLinks();input.consumed=true;return true}
            let v=snapLinkPoint(p,event:event)
            if input.path.last != v {input.path.append(v)}
        case .boxEraser:
            input.rectStart=nil;input.rectID=nil;input.rectCorner=nil
            if UserDefaults.standard.bool(forKey:"loomEditEraser") && !event.modifierFlags.contains(.option) {
                for ann in annotations.reversed() {
                    if let found=ann.erasures.last(where:{$0.rect && $0.outline.boundingBoxOfPath.insetBy(dx:-5,dy:-5).contains(p)}){
                        let f=found.outline.boundingBoxOfPath
                        input.rectStart=f;input.rectID=found.id
                        let corners=[CGPoint(x:f.minX,y:f.minY),.init(x:f.minX,y:f.maxY),.init(x:f.maxX,y:f.minY),.init(x:f.maxX,y:f.maxY)]
                        if let nearest=corners.first(where:{hypot($0.x-p.x,$0.y-p.y)<10}) {
                            input.rectCorner=CGPoint(x:f.midX*2-nearest.x,y:f.midY*2-nearest.y)
                        }
                        break
                    }
                }
            }
            input.path=[p]
        case .paint,.penEraser,.privacy:input.path=[p]
        }
        needsDisplay=true;return true
    }
    func markMotion(_ event:NSEvent,drag:Bool=false)->Bool {
        let input=markInput
        guard let mode=input.mode,!isRecording,!isScrollCapturing,state == .selected else{return false}
        if drag && !input.consumed{return false}
        let p=viewToCanvas(convert(event.locationInWindow,from:nil))
        input.cursor=mode == .links ? snapLinkPoint(p,event:event):p
        if mode == .privacy && drag {input.privacy.held.formUnion(event.modifierFlags)}
        if drag && !input.path.isEmpty {
            switch mode {
            case .paint,.penEraser:
                if event.modifierFlags.contains(.shift){input.path=[input.path[0],p]}
                else if let last=input.path.last,hypot(last.x-p.x,last.y-p.y)>0.6 {input.path.append(p)}
            case .boxEraser,.privacy: input.path=[input.path[0],p]
            case .links:break
            }
        }
        needsDisplay=true
        if !drag{(mode == .privacy ? input.privacy.cursor(p,view:self):.crosshair).set()}
        return true
    }
    func markRelease(_ event:NSEvent)->Bool{
        let input=markInput
        guard input.consumed else {return false}
        input.consumed=false
        switch input.mode {
        case .links:break
        case .privacy:
            let p=viewToCanvas(convert(event.locationInWindow,from:nil))
            let first=input.path.first ?? p
            input.privacy.mouseUp(self,start:first,end:p,modifiers:event.modifierFlags.union(input.privacy.held))
            input.privacy.held=[];input.path=[]
        case .paint:
            let p=viewToCanvas(convert(event.locationInWindow,from:nil))
            if let last=input.path.last,last != p {input.path.append(p)}
            if let area=tentativeErase(){finishPaint(area)}
            input.path=[];input.cursor=p
        case .penEraser,.boxEraser:
            if let area=tentativeErase(),input.path.count>1 {erase(area,replacing:input.rectID)}
            input.path=[];input.rectStart=nil;input.rectCorner=nil
        case nil:break
        }
        needsDisplay=true;return true
    }
    func snapLinkPoint(_ p:CGPoint,event:NSEvent)->CGPoint {
        guard event.modifierFlags.contains(.shift),let base=markInput.path.last else {return p}
        let d=hypot(p.x-base.x,p.y-base.y)
        let angle=(atan2(p.y-base.y,p.x-base.x)/(.pi/4)).rounded()*(.pi/4)
        return .init(x:base.x+d*cos(angle),y:base.y+d*sin(angle))
    }
    func commitLinks() {
        let points=markInput.path
        markInput.path=[]
        guard let first=points.first,let last=points.last,points.count>=2 else{needsDisplay=true;return}
        let a=Annotation(tool:.line,startPoint:first,endPoint:last,color:currentColor.withAlphaComponent(currentColorOpacity),strokeWidth:currentStrokeWidth)
        a.anchorPoints=points;a.linkStyle=LinkStyle.current;a.lineStyle=currentLineStyle
        annotations.append(a);undoStack.append(.added(a));redoStack=[]
        markInput.clear();cachedCompositedImage=nil;needsDisplay=true
    }
    func tentativeErase()->EraseArea?{
        let input=markInput
        guard let start=input.path.first,let end=input.path.last else{return nil}
        if let original=input.rectStart{
            if let corner=input.rectCorner {return EraseArea(path:[corner,end],width:1,rect:true)}
            let f=original.offsetBy(dx:end.x-start.x,dy:end.y-start.y)
            return EraseArea(path:[f.origin,CGPoint(x:f.maxX,y:f.maxY)],width:1,rect:true)
        }
        return EraseArea(path:input.path,width:input.width,rect:input.mode == .boxEraser)
    }
    func erase(_ area:EraseArea?,replacing:UUID?=nil){
        guard area != nil || replacing != nil,!annotations.isEmpty else{return}
        var updated=[Annotation](),changed=false
        for ann in annotations {
            if area==nil && !ann.erasures.contains(where:{$0.id==replacing}) {updated.append(ann);continue}
            let copy=ann.clone()
            copy.sourceImage=ann.sourceImage;copy.sourceImageBounds=ann.sourceImageBounds
            if let replacing {copy.erasures.removeAll{$0.id==replacing}}
            if let area {copy.erasures.append(area)}
            updated.append(copy);changed=true
        }
        if changed {replaceMarks(updated)}
        markInput.rectID=area?.rect == true ? area?.id:nil
    }
    func replaceMarks(_ list:[Annotation]){
        undoStack.append(.listChange(annotations))
        redoStack=[];annotations=list;cachedCompositedImage=nil;needsDisplay=true
    }
    func drawMarkGesture(){
        let input=markInput
        guard let mode=input.mode,state == .selected,!isRecording,!isScrollCapturing else{return}
        let blue=NSColor(srgbRed:0.09,green:0.53,blue:1,alpha:1)
        let info:String
        let ctx=NSGraphicsContext.current!.cgContext
        ctx.saveGState();defer{ctx.restoreGState()}
        switch mode{
        case .links:
            info="单击添加节点   ·   双击 / 右键完成   ·   退格删除节点"
            if !input.path.isEmpty{
                let points=(input.path+[input.cursor ?? .zero]).map{canvasToView($0)}
                let line=LinkStyle.current.trace(points)
                line.lineWidth=currentStrokeWidth;currentColor.setStroke();line.stroke()
                for p in points.dropLast(){blue.setFill();NSBezierPath(ovalIn:.init(x:p.x-3,y:p.y-3,width:6,height:6)).fill()}
            }
        case .privacy:
            info=input.privacy.message
            input.privacy.draw(self)
        case .paint,.boxEraser,.penEraser:
            if let draft=tentativeErase(),draft.path.count>=2{
                var t=CGAffineTransform.identity
                let zero=canvasToView(.zero)
                let one=canvasToView(CGPoint(x:1,y:1))
                t=t.translatedBy(x:zero.x,y:zero.y).scaledBy(x:one.x-zero.x,y:one.y-zero.y)
                if let path=draft.outline.copy(using:&t) {
                    ctx.addPath(path);ctx.setFillColor(blue.withAlphaComponent(0.28).cgColor);ctx.setStrokeColor(blue.cgColor);ctx.setLineWidth(1);ctx.drawPath(using:.fillStroke)
                }
            }
            if input.roundBrush,let cursor=input.cursor{
                let pt=canvasToView(cursor)
                let width=abs(canvasToView(.init(x:input.width,y:0)).x-canvasToView(.zero).x)
                let p=NSBezierPath(ovalIn:.init(x:pt.x-width/2,y:pt.y-width/2,width:width,height:width))
                NSColor.white.setStroke();p.lineWidth=3;p.stroke()
                blue.setStroke();p.lineWidth=1;p.stroke()
            }
            if mode == .boxEraser && UserDefaults.standard.bool(forKey:"loomEditEraser"),let cursor=input.cursor,
               let area=annotations.flatMap(\.erasures).last(where:{$0.rect && ($0.id==input.rectID || $0.outline.boundingBoxOfPath.insetBy(dx:-5,dy:-5).contains(cursor))}){
                let f=area.outline.boundingBoxOfPath
                let a=canvasToView(f.origin),b=canvasToView(.init(x:f.maxX,y:f.maxY))
                blue.setStroke();NSBezierPath(rect:.init(x:a.x,y:a.y,width:b.x-a.x,height:b.y-a.y)).stroke()
                for x in [a.x,b.x]{for y in [a.y,b.y]{blue.setFill();CGRect(x:x-3,y:y-3,width:6,height:6).fill()}}
            }
            info=mode == .boxEraser ? "拖动擦除矩形区域   ·   Esc 结束":"直径 \(Int(input.width))   ·   滚轮调节   ·   按住 ⇧ 拉直   ·   Esc 结束"
        }
        let name=mode == .paint ? (input.paintMode == .erase ? "智能擦除":input.paintMode.label+"画笔"):mode.rawValue
        let text=name+"    "+info
        let w=(text as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12.5,weight:.medium)]).width+28
        let f=CGRect(x:visibleRect.midX-w/2,y:visibleRect.maxY-52,width:w,height:34)
        studioBubble(f);studioText(text,at:.init(x:f.minX+14,y:f.minY+9),size:12.5)
    }
    func markKey(_ event:NSEvent)->Bool{
        guard let mode=markInput.mode else{return false}
        let code=Int(event.keyCode)
        if code==kVK_Escape {
            if !markInput.path.isEmpty {markInput.path=[];markInput.consumed=false}
            else {markInput.clear();handleToolbarAction(.tool(.select))}
            needsDisplay=true;return true
        }
        if mode == .links {
            if code==kVK_Return || code==kVK_ANSI_KeypadEnter {commitLinks();return true}
            if code==kVK_Delete || (code==kVK_ANSI_Z && event.modifierFlags.contains(.command) && !markInput.path.isEmpty){
                if !markInput.path.isEmpty{markInput.path.removeLast()};needsDisplay=true;return true
            }
        }
        if mode == .boxEraser && code==kVK_Delete && UserDefaults.standard.bool(forKey:"loomEditEraser"),let id=markInput.rectID{
            erase(nil,replacing:id);return true
        }
        return false
    }
}
