import AppKit
import CoreGraphics

/// All paths and layer rectangles are in AppKit points in the overlay's local coordinate system.
final class RegionCapture {
    struct Layer {
        var id:CGWindowID
        var frame:CGRect
        var image:NSImage
        var rank:Int
    }
    enum Operation {case replace,add,subtract}
    var operation:Operation?
    var vertices=[CGPoint]()
    var pointer=CGPoint.zero
    var path:CGPath?
    var layers=[Layer]()
    var hover:OverlayView.WindowSnapResult?
    var busy=false
    var buttonFrames=[(CGRect,RegionStyle)]()
    var extraFrames=[(CGRect,Operation)]()
    var choosing=false
    var suppressUp=false
    var active:Bool{!vertices.isEmpty || operation != nil || busy}
    var empty:Bool{path == nil && layers.isEmpty}
    var extent:CGRect {
        if let path {return path.boundingBoxOfPath}
        return layers.reduce(CGRect.null){$0.union($1.frame)}
    }
    static func outline(_ raw:[CGPoint],radius:CGFloat,close:Bool=true)->CGPath {
        let path=CGMutablePath()
        guard let first=raw.first else {return path}
        if radius<=0 || raw.count<3 || !close {
            path.move(to:first)
            for p in raw.dropFirst(){path.addLine(to:p)}
        }else{
            var points=raw
            if points.count>3,let last=points.last,hypot(first.x-last.x,first.y-last.y)<0.01{points.removeLast()}
            for i in points.indices{
                let here=points[i]
                let prev=points[(i+points.count-1)%points.count]
                let next=points[(i+1)%points.count]
                func near(_ end:CGPoint)->CGPoint{
                    let dx=end.x-here.x,dy=end.y-here.y
                    let weight=min(0.5,radius/max(0.001,hypot(dx,dy)))
                    return CGPoint(x:here.x+weight*dx,y:here.y+weight*dy)
                }
                if i==0 {path.move(to:near(prev))} else {path.addLine(to:near(prev))}
                path.addQuadCurve(to:near(next),control:here)
            }
        }
        if close{path.closeSubpath()}
        return path
    }
    func combine(_ next:CGPath,operation:Operation){
        guard let original=path else {if operation != .subtract {path=next};return}
        switch operation{
        case .replace:path=next
        case .add:path=original.union(next,using:.winding)
        case .subtract:path=original.subtracting(next,using:.winding)
        }
        if path?.isEmpty == true {path=nil}
    }
    func drawLayers(_ context:CGContext){
        for l in layers.sorted(by:{$0.rank>$1.rank}) {
            if let cg=l.image.loomCG{context.draw(cg,in:l.frame)}
        }
    }
    func clip(_ context:CGContext) {
        guard let path else {return}
        context.addPath(path);context.clip(using:.winding)
    }
    func clearWorking(){operation=nil;vertices=[];hover=nil;busy=false}
    func clear(){clearWorking();path=nil;layers=[];choosing=false;buttonFrames=[];extraFrames=[]}
}

extension OverlayView {
    var regionStyle:RegionStyle {capturePlan.style}
    private var isFree:Bool{[RegionStyle.lasso,.polygon,.windows].contains(regionStyle)}
    var regionIsEditing:Bool { isFree && (region.active || state == .idle) }
    func changeRegion(_ next:RegionStyle) {
        guard next != regionStyle else{return}
        if state != .idle && !annotations.isEmpty {
            showOverlayError("请先保留或清除当前标注。");return
        }
        let picking=region.choosing
        region=RegionCapture();region.choosing=picking
        capturePlan.style=next
        if state != .idle {clearSelection()}
        hoveredSnapRect=nil;hoveredSnapWindowID=nil;snappedWindowID=nil;snappedWindowImage=nil;selectionIsWindowSnap=false
        if let win=window {region.pointer=convert(win.mouseLocationOutsideOfEventStream,from:nil)}
        needsDisplay=true
    }
    func cycleRegion(_ backwards:Bool) {
        let modes:[RegionStyle]=[.box,.lasso,.polygon,.windows]
        let i=modes.firstIndex(of:regionStyle) ?? 0
        region.choosing=true
        changeRegion(modes[(i+(backwards ? 3:1))%4])
        region.choosing=true;needsDisplay=true
    }
    func changeAreaOperation(_ mode:RegionCapture.Operation){
        guard isFree && !region.empty && !region.busy else {return}
        region.operation=mode;region.vertices=[];showToolbars=false;needsDisplay=true
    }
    func cancelPartialRegion()->Bool {
        guard isFree,region.active else {return false}
        if region.busy {
            region=RegionCapture();clearSelection()
        } else {
            region.clearWorking()
            if !region.empty {showToolbars=true}
        }
        needsDisplay=true;return true
    }
    func moveRegionPointer(_ p:CGPoint)->Bool {
        region.pointer=p
        if regionIsEditing {
            if regionStyle == .windows,let win=window {
                region.hover=Self.windowRectOnBackground(screenPoint:win.convertPoint(toScreen:p),overlayWindowNumber:win.windowNumber,
                   windowOrigin:win.frame.origin,viewBounds:bounds,screenH:NSScreen.screens.first?.frame.height ?? win.frame.height)
            }
            needsDisplay=true
            NSCursor.crosshair.set()
            return true
        }
        return false
    }
    func regionMouseDown(_ event:NSEvent)->Bool {
        guard !isEditorMode,!isRecording,!isScrollCapturing else {return false}
        let p=convert(event.locationInWindow,from:nil)
        if let row=region.buttonFrames.first(where:{$0.0.contains(p)}) {
            changeRegion(row.1);region.choosing=false;region.suppressUp=true;needsDisplay=true;return true
        }
        if let row=region.extraFrames.first(where:{$0.0.contains(p)}){
            changeAreaOperation(row.1);region.suppressUp=true;return true
        }
        guard regionIsEditing else {return false}
        if region.busy{return true}
        if region.vertices.isEmpty {
            if region.operation==nil {region.operation = .replace}
            if state == .idle {overlayDelegate?.overlayViewDidBeginSelection()}
        }
        region.pointer=p
        switch regionStyle {
        case .lasso,.windows:region.vertices=[p]
        case .polygon:
            if event.clickCount>=2 && region.vertices.count>=3{
                region.suppressUp=true;finishShape()
            } else if region.vertices.count>=3,let start=region.vertices.first,hypot(p.x-start.x,p.y-start.y)<5 {
                region.suppressUp=true;finishShape()
            } else if region.vertices.last != p {region.vertices.append(p)}
        default:break
        }
        needsDisplay=true;return true
    }
    func regionDrag(_ event:NSEvent)->Bool {
        guard !isEditorMode else{return false}
        if region.suppressUp{return true}
        guard regionIsEditing else {return false}
        let p=convert(event.locationInWindow,from:nil)
        region.pointer=CGPoint(x:min(bounds.maxX,max(bounds.minX,p.x)),y:min(bounds.maxY,max(bounds.minY,p.y)))
        if regionStyle == .lasso,let q=region.vertices.last,hypot(q.x-p.x,q.y-p.y)>0.7 {
            region.vertices.append(region.pointer)
        }
        needsDisplay=true;return true
    }
    func regionUp(_ event:NSEvent)->Bool{
        if region.suppressUp {region.suppressUp=false;return true}
        guard regionIsEditing else {return false}
        guard !region.busy else{return true}
        let p=convert(event.locationInWindow,from:nil)
        switch regionStyle{
        case .lasso:finishShape()
        case .windows:finishWindows(at:p)
        default:break
        }
        return true
    }
    func regionRight()->Bool{
        guard regionIsEditing else {return false}
        if regionStyle == .polygon,region.vertices.count>=3 {finishShape()}
        else if !cancelPartialRegion(){overlayDelegate?.overlayViewDidCancel()}
        return true
    }
    func finishShape(){
        guard region.vertices.count>=3 else {_=cancelPartialRegion();return}
        let corner=UserDefaults.standard.object(forKey:"polygonCorner") as? Double ?? 2
        let next=RegionCapture.outline(region.vertices,radius:regionStyle == .polygon ? min(10,max(0,corner)):0)
        if next.boundingBoxOfPath.width>=1 && next.boundingBoxOfPath.height>=1{
            region.combine(next,operation:region.operation ?? .replace)
        }
        acceptRegion()
    }
    func acceptRegion() {
        region.clearWorking()
        let r=region.extent.integral.intersection(bounds)
        if region.empty || r.isNull || r.width<1 || r.height<1 {
            region.clear();clearSelection();return
        }
        overlayDelegate?.overlayViewDidFinishSelection(r)
        applySelection(r)
        needsDisplay=true
    }
    private func finishWindows(at point:CGPoint) {
        guard let win=window,let screen=win.screen,let start=region.vertices.first else {region.clearWorking();return}
        let rect=CGRect(x:min(point.x,start.x),y:min(point.y,start.y),width:abs(point.x-start.x),height:abs(point.y-start.y))
        let click=rect.width<5 && rect.height<5
        let mode=region.operation ?? .replace
        if mode == .subtract {
            if click,let l=region.layers.filter({$0.frame.contains(point)}).min(by:{$0.rank<$1.rank}) {region.layers.removeAll{$0.id==l.id}}
            else {region.layers.removeAll{$0.frame.intersects(rect)}}
            acceptRegion();return
        }
        let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        var include=[(CGWindowID,CGRect,Int)]()
        let primary=NSScreen.screens.first?.frame.height ?? screen.frame.height
        for (rank,info) in rows.enumerated(){
            guard let id=info[kCGWindowNumber as String] as? CGWindowID,(info[kCGWindowLayer as String] as? Int)==0,
                (info[kCGWindowOwnerPID as String] as? Int32) != getpid(),
                let b=info[kCGWindowBounds as String] as? [String:CGFloat],let x=b["X"],let y=b["Y"],let w=b["Width"],let h=b["Height"],w>=10,h>=10 else {continue}
            let frame=CGRect(x:x-win.frame.minX,y:primary-y-h-win.frame.minY,width:w,height:h)
            guard click ? frame.contains(point):(rect.contains(CGPoint(x:frame.midX,y:frame.midY)) || rect.contains(frame)) else {continue}
            if !region.layers.contains(where:{$0.id==id}){include.append((id,frame,rank))}
            if click {break}
        }
        guard !include.isEmpty else {showOverlayError("请单击窗口，或框住要合成的窗口中心。",isError:false);acceptRegion();return}
        let session=region
        session.busy=true;session.vertices=[];needsDisplay=true
        Task { [weak self,weak session] in
            guard let session else{return}
            var layers=[RegionCapture.Layer]()
            for (id,r,z) in include {
                guard self?.region === session,session.busy else{return}
                if let cg=await ScreenCaptureManager.captureWindow(windowID:id,screen:screen) {
                    layers.append(.init(id:id,frame:r,image:NSImage(cgImage:cg,size:r.size),rank:z))
                }
            }
            guard let self,self.region === session,session.busy else{return}
            if mode == .replace{session.layers=[]}
            session.layers.append(contentsOf:layers)
            if layers.count != include.count {self.showOverlayError("部分窗口已关闭或不允许捕捉。")}
            self.acceptRegion()
        }
    }
    func drawRegionSurface(_ ctx:CGContext){
        if !region.layers.isEmpty {
            NSColor(white:0.18,alpha:1).setFill()
            selectionRect.fill()
            let w=selectionRect.width,h=selectionRect.height
            NSColor(white:0.23,alpha:1).setFill()
            if w*h < 16_000_000 {
                for y in stride(from:0,to:Int(h),by:16){
                    for x in stride(from:((y/16)%2)*16,to:Int(w),by:32){ctx.fill(CGRect(x:selectionRect.minX+CGFloat(x),y:selectionRect.minY+CGFloat(y),width:16,height:16))}
                }
            }
            region.drawLayers(ctx)
        }
    }
    func drawRegionUI(){
        guard !isEditorMode,!isScrollCapturing,!isRecording,screenshotImage != nil else{return}
        region.buttonFrames=[];region.extraFrames=[]
        let cg=NSGraphicsContext.current!.cgContext
        cg.saveGState();defer{cg.restoreGState()}
        let blue=LoomTheme.stroke
        if let path=region.path,LoomTheme.width(self)>0 {
            cg.addPath(path);cg.setLineWidth(LoomTheme.width(self));cg.setStrokeColor(blue.cgColor);cg.strokePath()
        }
        if regionIsEditing {
            let color=region.operation == .subtract ? NSColor.systemRed:blue
            if regionStyle == .windows,let r=region.hover?.rect,region.vertices.isEmpty{
                color.withAlphaComponent(0.12).setFill();r.fill()
                color.setStroke();let box=NSBezierPath(rect:r);box.lineWidth=2;box.stroke()
            }
            if let first=region.vertices.first {
                let path:CGPath
                if regionStyle == .windows {
                    let end=region.pointer
                    path=CGPath(rect:CGRect(x:min(first.x,end.x),y:min(first.y,end.y),width:abs(end.x-first.x),height:abs(end.y-first.y)),transform:nil)
                }else{
                    path=RegionCapture.outline(region.vertices+[region.pointer],radius:0,close:false)
                }
                cg.addPath(path);cg.setFillColor(color.withAlphaComponent(0.18).cgColor)
                cg.setStrokeColor(color.cgColor);cg.setLineWidth(2);cg.drawPath(using:.fillStroke)
                if regionStyle == .polygon{
                    for p in region.vertices {color.setFill();NSBezierPath(ovalIn:.init(x:p.x-3.5,y:p.y-3.5,width:7,height:7)).fill()}
                }
            }
        }
        if region.choosing || (state == .idle && region.vertices.isEmpty && !UserDefaults.standard.bool(forKey:"hideCaptureInstructions") && regionStyle != .color) {
            let modes:[RegionStyle]=[.box,.lasso,.polygon,.windows]
            let labels=["矩形","自由","多边形","多窗口"]
            let frame=CGRect(x:bounds.midX-167,y:bounds.maxY-94,width:334,height:43)
            studioBubble(frame)
            for (i,mode) in modes.enumerated(){
                let rect=CGRect(x:frame.minX+6+CGFloat(i)*81,y:frame.minY+6,width:79,height:31)
                region.buttonFrames.append((rect,mode))
                if regionStyle==mode { NSColor.controlAccentColor.setFill();NSBezierPath(roundedRect:rect,xRadius:8,yRadius:8).fill() }
                if let img=NSImage(systemSymbolName:mode.icon,accessibilityDescription:nil)?.withSymbolConfiguration(.init(paletteColors:[.white])){
                    img.draw(in:CGRect(x:rect.minX+8,y:rect.midY-7.5,width:16,height:15))
                }
                studioText(labels[i],at:.init(x:rect.minX+30,y:rect.midY-8.5),size:12.5)
            }
        }
        if isFree && !region.empty && !region.active && showToolbars {
            let y=selectionRect.midY < bounds.midY ? bounds.maxY-88:32
            let frame=CGRect(x:bounds.midX-110,y:y,width:220,height:40)
            studioBubble(frame)
            for i in 0..<2 {
                let r=CGRect(x:frame.minX+CGFloat(i)*110,y:frame.minY,width:110,height:40)
                region.extraFrames.append((r,i==0 ? .add:.subtract))
                studioText(i==0 ? "＋ 增加   Q":"－ 减去   E",at:.init(x:r.minX+17,y:r.midY-9),size:13)
            }
        }
        if regionIsEditing && !UserDefaults.standard.bool(forKey:"hideCaptureInstructions") {
            let tip:String
            if region.busy {tip="正在合成窗口…"}
            else if regionStyle == .polygon {tip="单击添加顶点  ·  双击或右键闭合  ·  Esc 取消"}
            else if regionStyle == .windows {tip="点击要保留的窗口，或拖动框住多个窗口的中心"}
            else {tip="按住鼠标拖出轮廓，松开完成选区"}
            let w=(tip as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:13)]).width+38
            let f=CGRect(x:bounds.midX-w/2,y:26,width:w,height:36)
            studioBubble(f);studioText(tip,at:.init(x:f.minX+16,y:f.minY+9),size:13)
        }
    }
    func studioBubble(_ rect:CGRect){
        NSColor(srgbRed:0.09,green:0.105,blue:0.14,alpha:0.95).setFill()
        let p=NSBezierPath(roundedRect:rect,xRadius:12,yRadius:12);p.fill()
        NSColor.white.withAlphaComponent(0.17).setStroke();p.lineWidth=1;p.stroke()
    }
    func studioText(_ value:String,at p:CGPoint,size:CGFloat=13,color:NSColor = .white,weight:NSFont.Weight = .medium){
        (value as NSString).draw(at:p,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color])
    }
}
