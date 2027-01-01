import AppKit
import Carbon
import Vision

struct AreaHistoryEntry:Codable,Equatable {
    var rect:CGRect
    var screen:CGRect
    static var recent:[AreaHistoryEntry] {
        guard let data=UserDefaults.standard.data(forKey:"loomRecentAreas"),let result=try? JSONDecoder().decode([Self].self,from:data) else{return []}
        return result
    }
    static func save(_ rect:CGRect,on screen:CGRect){
        let next=Self(rect:rect,screen:screen)
        let records=[next]+recent.filter{$0 != next}.prefix(31)
        UserDefaults.standard.set(try? JSONEncoder().encode(records),forKey:"loomRecentAreas")
    }
}

struct PixelReadout {
    let pixel:CGPoint
    let relative:CGPoint
    let logical:CGPoint
    let screen:CGPoint
    let sample:PinColor
    let source:CGImage
    static func read(_ image:NSImage,at point:CGPoint,in rect:CGRect,frame:CGRect = .zero,primaryHeight:CGFloat = 0,selected:CGRect?=nil)->PixelReadout? {
        guard let cg=image.loomCG,rect.width>0,rect.height>0,cg.width>0,cg.height>0 else{return nil}
        let x=min(cg.width-1,max(0,Int(floor((point.x-rect.minX)*CGFloat(cg.width)/rect.width))))
        let y=min(cg.height-1,max(0,Int(floor((rect.maxY-point.y)*CGFloat(cg.height)/rect.height))))
        guard let tiny=cg.cropping(to:CGRect(x:x,y:y,width:1,height:1)),
            let ctx=CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                              bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),
            let bytes=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.setBlendMode(.copy);ctx.interpolationQuality = .none
        ctx.draw(tiny,in:CGRect(x:0,y:0,width:1,height:1))
        let alpha=Int(bytes[3])
        let rgb=(0...2).map{min(255,(Int(bytes[$0])*255+alpha/2)/max(1,alpha))}
        let hex=(rgb+[alpha]).reduce("#"){$0+String(format:"%02X",$1)}
        guard let color=PinColor(hex) else {return nil}
        let local=CGPoint(x:floor(point.x-rect.minX),y:floor(rect.maxY-point.y))
        let global=CGPoint(x:floor(frame.minX+point.x),y:floor(primaryHeight-frame.minY-point.y))
        let area=selected ?? rect
        let relative=CGPoint(x:CGFloat(x)-floor((area.minX-rect.minX)*CGFloat(cg.width)/rect.width),y:CGFloat(y)-floor((rect.maxY-area.maxY)*CGFloat(cg.height)/rect.height))
        return Self(pixel:.init(x:x,y:y),relative:relative,logical:local,screen:global,sample:color,source:cg)
    }
    static func pair(_ p:CGPoint)->String{"\(Int(p.x)), \(Int(p.y))"}
    var position:String {
        switch UserDefaults.standard.integer(forKey:"loomCoordMode"){
        case 1:return Self.pair(logical)
        case 2:return Self.pair(screen)
        case 3:return Self.pair(relative)
        default:return Self.pair(pixel)
        }
    }
    var formatted:(String,String) {
        ColorTemplate.formatted(sample)
    }
    func draw(in area:CGRect,at point:CGPoint){
        let n=7
        let grid=CGFloat(min(15,max(6,UserDefaults.standard.object(forKey:"loomLensStep") as? Int ?? 10)))
        let side=CGFloat(2*n+1)*grid
        let f=formatted
        let colorValue=(f.0+"  "+f.1) as NSString
        let labelWidth=colorValue.size(withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:11,weight:.semibold)]).width
        let width=max(212,side+18,min(390,min(area.width-14,labelWidth+52)))
        let height=side+79
        let left=point.x+22+width<area.maxX ? point.x+22:point.x-width-22
        let top=point.y-22-height>area.minY ? point.y-22:point.y+22+height
        let box=CGRect(x:max(area.minX+6,left),y:min(top-height,area.maxY-height-6),width:width,height:height)
        let center=CGPoint(x:floor(box.midX),y:floor(box.maxY-side/2-9))
        NSColor(srgbRed:0.06,green:0.075,blue:0.095,alpha:0.98).setFill()
        NSBezierPath(roundedRect:box,xRadius:12,yRadius:12).fill()
        NSGraphicsContext.saveGraphicsState()
        let ctx=NSGraphicsContext.current!.cgContext
        let frame=CGRect(x:center.x-side/2,y:center.y-side/2,width:side,height:side)
        NSBezierPath(roundedRect:frame,xRadius:5,yRadius:5).addClip()
        let crop=CGRect(x:Int(pixel.x)-n,y:Int(pixel.y)-n,width:2*n+1,height:2*n+1)
        let actual=crop.intersection(.init(x:0,y:0,width:source.width,height:source.height))
        if let raw=source.cropping(to:actual){
            ctx.interpolationQuality = .none
            ctx.draw(raw,in:.init(x:frame.minX+(actual.minX-crop.minX)*grid,y:frame.minY+(crop.maxY-actual.maxY)*grid,width:actual.width*grid,height:actual.height*grid))
        }
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor);ctx.setLineWidth(0.5)
        for i in 1...n*2 {
            let v=CGFloat(i)*grid
            ctx.move(to:.init(x:frame.minX+v,y:frame.minY));ctx.addLine(to:.init(x:frame.minX+v,y:frame.maxY))
            ctx.move(to:.init(x:frame.minX,y:frame.minY+v));ctx.addLine(to:.init(x:frame.maxX,y:frame.minY+v))
        }
        ctx.strokePath()
        ctx.setLineWidth(2);ctx.setStrokeColor(NSColor.white.cgColor)
        let hit=CGRect(x:center.x-grid/2,y:center.y-grid/2,width:grid,height:grid)
        ctx.stroke(hit.insetBy(dx:-1,dy:-1))
        ctx.setStrokeColor(NSColor.black.cgColor);ctx.setLineWidth(1);ctx.stroke(hit)
        NSGraphicsContext.restoreGraphicsState()
        let swatch=CGRect(x:box.minX+12,y:box.minY+37,width:17,height:17)
        sample.color.setFill();NSBezierPath(roundedRect:swatch,xRadius:5,yRadius:5).fill()
        NSColor.white.withAlphaComponent(0.35).setStroke();NSBezierPath(roundedRect:swatch,xRadius:5,yRadius:5).stroke()
        var size:CGFloat=12
        while size>8 && colorValue.size(withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:size,weight:.semibold)]).width>width-43 {size-=0.5}
        let paragraph=NSMutableParagraphStyle();paragraph.lineBreakMode = .byTruncatingMiddle
        colorValue.draw(in:CGRect(x:box.minX+36,y:box.minY+35,width:width-43,height:18),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:size,weight:.semibold),.foregroundColor:NSColor.white,.paragraphStyle:paragraph])
        let suffix=["px","pt","全局","选区 px"][max(0,UserDefaults.standard.integer(forKey:"loomCoordMode"))%4]
        ("\(position)  \(suffix)" as NSString).draw(at:CGPoint(x:box.minX+12,y:box.minY+12),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.white.withAlphaComponent(0.76)])
    }
}

final class CaptureAssist {
    var point:CGPoint?
    var previousPoint:CGPoint?
    var option=false
    var shift=false
    var help=false
    var showingCursor=false
    var cursor:NSImage?
    var cursorAt=CGPoint.zero
    var live=false
    var refresh:Task<Void,Never>?
    var areaIndex = -1
    var historyIndex = -1
    var initialImage:NSImage?
    var scanID=UUID()
    var codes=[(rect:CGRect,value:String)]()
    var barcodeEnabled=UserDefaults.standard.bool(forKey:"loomAutomaticCodes")
    var targetCode:Int?
    var nextScan:DispatchWorkItem?
    var toast:String?
    var toastID=UUID()
    var showLens:Bool {
        switch UserDefaults.standard.integer(forKey:"loomLensMode") {case 1:return true;case 2:return false;default:return option}
    }
    var drawGuides:Bool {
        switch UserDefaults.standard.integer(forKey:"loomGuidesMode"){case 1:return true;case 2:return false;default:return option}
    }
    func invalidate(){refresh?.cancel();refresh=nil;nextScan?.cancel();scanID=UUID();codes=[]}
    func recordCursor(_ view:OverlayView) {
        guard let w=view.window else{return}
        let cursor=NSCursor.currentSystem ?? NSCursor.arrow
        let p=w.convertPoint(fromScreen:NSEvent.mouseLocation)
        let s=cursor.image.size
        self.cursor=cursor.image
        cursorAt=CGPoint(x:p.x-cursor.hotSpot.x,y:p.y-s.height+cursor.hotSpot.y)
        if !view.bounds.contains(p){self.cursor=nil}
        point=p
    }
    func drawCursor(){
        if showingCursor,let cursor {cursor.draw(at:cursorAt,from:.zero,operation:.sourceOver,fraction:1)}
    }
    func updateCodes(_ view:OverlayView){
        nextScan?.cancel()
        scanID=UUID();codes=[];targetCode=nil
        guard barcodeEnabled,!view.isRecording,!view.isScrollCapturing else{return}
        let generation=scanID
        let work=DispatchWorkItem { [weak self,weak view] in
            guard let self,let view,generation==self.scanID,view.state == .selected,let image=view.captureSelectedRegionRaw()?.loomCG else{return}
            let area=view.selectionRect
            Task {
                let values=await Task.detached(priority:.utility){()->[(CGRect,String)] in
                    let req=VNDetectBarcodesRequest()
                    try? VNImageRequestHandler(cgImage:image).perform([req])
                    return (req.results ?? []).compactMap {obs in
                        guard let s=obs.payloadStringValue,!s.isEmpty else{return nil}
                        return (obs.boundingBox,s)
                    }
                }.value
                guard generation==self.scanID,view.selectionRect==area else{return}
                self.codes=values.map{(box,text) in (CGRect(x:area.minX+area.width*box.minX,y:area.minY+area.height*box.minY,width:area.width*box.width,height:area.height*box.height),text)}
                if values.isEmpty && self.barcodeEnabled && !UserDefaults.standard.bool(forKey:"loomAutomaticCodes"){view.showOverlayError("没有检测到二维码或条码。",isError:false)}
                view.needsDisplay=true
            }
        }
        nextScan=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.22,execute:work)
    }
}

extension OverlayView {
    var assistPoint:CGPoint {
        assist.point ?? window.map{convert($0.mouseLocationOutsideOfEventStream,from:nil)} ?? .zero
    }
    func assistPixel(at point:CGPoint?=nil)->PixelReadout? {
        guard let image=captureSourceImage ?? screenshotImage else{return nil}
        let p=point ?? assistPoint
        return PixelReadout.read(image,at:p,in:isEditorMode ? selectionRect:bounds,frame:window?.frame ?? .zero,primaryHeight:NSScreen.screens.first?.frame.height ?? bounds.height,selected:state == .selected ? selectionRect:nil)
    }
    func updateAssist(_ point:CGPoint){
        guard !isEditorMode && !isRecording && !isScrollCapturing else{return}
        assist.point=point
        if assist.showLens || assist.drawGuides || regionStyle == .color || !assist.codes.isEmpty {
            assist.targetCode=assist.codes.firstIndex{$0.rect.contains(point)}
            needsDisplay=true
        }
    }
    func advanceColorMode(_ direction:Int=1){
        ColorTemplate.advance(direction)
        needsDisplay=true
    }
    func modifierAssist(_ modifiers:NSEvent.ModifierFlags) {
        guard !isEditorMode && !isRecording && !isScrollCapturing else {return}
        let lens=LocalKeys.shared.get("lens"),format=LocalKeys.shared.get("format")
        let was=assist.option
        if lens.code==KeyChord.standalone{assist.option=modifiers.contains(lens.flags)}
        let changed=was != assist.option
        let shift=format.code==KeyChord.standalone && modifiers.contains(format.flags)
        if !assist.shift && shift && (assist.showLens || regionStyle == .color) {advanceColorMode()}
        assist.shift=shift
        if changed || assist.showLens || regionStyle == .color {needsDisplay=true}
    }
    func copyPixel(coordinate:Bool=false,point:CGPoint?=nil) {
        guard let read=assistPixel(at:point) else {return}
        let text=coordinate ? read.position:read.formatted.1
        Loom.paste(text)
        if !isEditorMode && (state == .idle || regionStyle == .color){overlayDelegate?.overlayViewDidCancel()}
        else {showOverlayError("已复制 "+text,isError:false)}
    }
    func assistClick(_ event:NSEvent)->Bool{
        guard !isEditorMode,!isRecording,!isScrollCapturing else{return false}
        let point=convert(event.locationInWindow,from:nil)
        if regionStyle == .color {
            copyPixel(coordinate:event.modifierFlags.contains(.option),point:point);return true
        }
        if let code=assist.codes.first(where:{$0.rect.contains(point)}),state == .selected,!region.active {
            let menu=NSMenu()
            menu.loom(String(code.value.prefix(55)),"barcode",enabled:false){}
            menu.loom("复制内容","doc.on.doc"){Loom.paste(code.value)}
            menu.loom("贴为文字","pin"){PinLibrary.shared.makeText(code.value)}
            menu.loom("查看所有条码","qrcode.viewfinder"){[weak self] in self?.performOutput(.read(.codes))}
            menu.divider()
            menu.loom("关闭检测"){[weak self] in self?.assist.barcodeEnabled=false;self?.assist.codes=[];self?.needsDisplay=true}
            menu.autoenablesItems=false
            menu.popUp(positioning:nil,at:point,in:self)
            return true
        }
        return false
    }
    func drawAssist(){
        guard !isEditorMode,!isRecording,!isScrollCapturing,screenshotImage != nil else{return}
        assist.drawCursor()
        guard let cg=NSGraphicsContext.current?.cgContext else{return}
        cg.saveGState();defer{cg.restoreGState()}
        if assist.barcodeEnabled && state == .selected && !region.active {
            for (i,code) in assist.codes.enumerated() {
                let p=NSBezierPath(roundedRect:code.rect.insetBy(dx:-3,dy:-3),xRadius:6,yRadius:6)
                NSColor.systemGreen.setStroke();p.lineWidth=2;p.stroke()
                if assist.targetCode==i {
                    let label=String(code.value.prefix(40))
                    let r=CGRect(x:max(0,min(code.rect.minX,bounds.maxX-300)),y:max(0,code.rect.minY-38),width:300,height:30)
                    studioBubble(r)
                    (label as NSString).draw(in:r.insetBy(dx:9,dy:6),withAttributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.white])
                }
            }
        }
        let p=assistPoint
        if assist.drawGuides && bounds.contains(p) {
            cg.setLineWidth(0.7);cg.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            cg.setLineDash(phase:0,lengths:[4,4])
            cg.move(to:.init(x:0,y:p.y));cg.addLine(to:.init(x:bounds.width,y:p.y))
            cg.move(to:.init(x:p.x,y:0));cg.addLine(to:.init(x:p.x,y:bounds.height));cg.strokePath()
            if state != .idle && UserDefaults.standard.bool(forKey:"loomThirds"){
                for t:CGFloat in [1.0/3,2.0/3]{
                    let x=selectionRect.minX+t*selectionRect.width,y=selectionRect.minY+t*selectionRect.height
                    cg.move(to:.init(x:x,y:selectionRect.minY));cg.addLine(to:.init(x:x,y:selectionRect.maxY))
                    cg.move(to:.init(x:selectionRect.minX,y:y));cg.addLine(to:.init(x:selectionRect.maxX,y:y))
                }
                cg.strokePath()
            }
            cg.setLineDash(phase:0,lengths:[])
        }
        if (assist.showLens || regionStyle == .color) && bounds.contains(p) {
            assistPixel()?.draw(in:bounds,at:p)
        }
        if assist.help {drawKeyHints()}
    }
    func drawKeyHints(){
        let keys=LocalKeys.shared
        func label(_ names:String)->String{
            let text=names.split(separator:" ").map{keys.label(String($0))}.joined(separator:" / ")
            return text.count<=13 ? text:String(text.prefix(12))+"…"
        }
        let rows=[(label("nextMode"),"切换形状"),(label("snap"),"窗口 / 元素"),(label("refresh"),"按住刷新"),(label("olderArea newerArea"),"切换区域"),(label("older newer"),"浏览历史"),(label("lens"),"放大镜与辅助线"),(label("color point"),"取色 / 坐标"),(label("cursor.up cursor.left cursor.down cursor.right").replacingOccurrences(of:" / ",with:" "),"微调光标"),(label("move.up move.down move.left move.right").replacingOccurrences(of:" / ",with:" "),"移动选区"),(label("shrink.up expand.up"),"收缩 / 扩展上边"),(label("mark1")+" … "+label("mark0"),"标注工具"),(label("water loupe"),"水印 / 放大镜"),(label("text table"),"文字 / 表格"),(label("document formula"),"文档 / 公式"),(label("translate"),"翻译"),(label("long movie"),"长截图 / 录屏"),(label("pin window"),"贴图 / 实时窗口"),(label("board"),"加入拼图"),(label("save quick"),"保存 / 快速保存"),(label("accept"),"复制并结束")]
        let box=CGRect(x:bounds.midX-278,y:bounds.midY-184,width:556,height:368)
        studioBubble(box)
        studioText("快捷键",at:.init(x:box.minX+20,y:box.maxY-38),size:16,weight:.bold)
        studioText(label("help")+"  收起",at:.init(x:box.maxX-87,y:box.maxY-36),color:.lightGray)
        for (i,row) in rows.enumerated(){
            let x=box.minX+20+CGFloat(i/10)*263,y=box.maxY-76-CGFloat(i%10)*30
            studioText(row.0,at:.init(x:x,y:y),size:12.5,color:NSColor(srgbRed:0.51,green:0.79,blue:1,alpha:1),weight:.semibold)
            studioText(row.1,at:.init(x:x+114,y:y))
        }
    }
}
