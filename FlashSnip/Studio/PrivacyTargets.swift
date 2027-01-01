import AppKit
import Vision

/// Detection only proposes boxes. The final image always comes from actual
/// annotation layers, never from the transient highlights.
final class PrivacyTargets {
    struct Item {
        var id=UUID()
        var frame:CGRect
        var token:String
        var sensitive:Bool
    }
    var items=[Item]()
    var message="正在本地识别…"
    var flash=false
    var settings:UserDefaults = .standard
    private var area:CGRect?
    private weak var original:NSImage?
    var held:NSEvent.ModifierFlags=[]
    private var scanID=UUID()
    private var processed=false
    private var schedule:DispatchWorkItem?
    var automatic:Bool{settings.object(forKey:"loomAutoMask") as? Bool ?? true}
    var sync:Bool{settings.object(forKey:"loomSyncMasks") as? Bool ?? true}
    var effect:CensorMode{
        let mode=CensorMode(rawValue:settings.integer(forKey:"loomMaskEffect")) ?? .pixelate
        return mode == .erase ? .pixelate:mode
    }
    var pad:CGFloat{CGFloat(max(0,min(30,settings.object(forKey:"loomMaskExpansion") as? Int ?? 3)))}
    var color:PinColor{PinColor(settings.string(forKey:"loomMaskFill") ?? "") ?? PinColor("#000")!}
    var strengthKey:String{effect == .blur ? "loomMaskBlur":"loomMaskBlock"}
    var strength:Int{min(48,max(2,settings.object(forKey:strengthKey) as? Int ?? (effect == .blur ? 9:12)))}
    nonisolated private static func regions(_ cg:CGImage)->[(CGRect,String)]{
        let face=VNDetectFaceRectanglesRequest()
        let code=VNDetectBarcodesRequest()
        let square=VNDetectRectanglesRequest()
        square.maximumObservations=32;square.minimumAspectRatio=0.90;square.maximumAspectRatio=1;square.minimumSize=0.035;square.minimumConfidence=0.74
        try? VNImageRequestHandler(cgImage:cg).perform([face,code,square])
        var results=[(CGRect,String)]()
        for row in face.results ?? []{
            let f=row.boundingBox
            results.append((f.insetBy(dx:-f.width*0.22,dy:-f.height*0.30),"face"))
        }
        for row in code.results ?? []{results.append((row.boundingBox,"code:"+(row.payloadStringValue ?? UUID().uuidString)))}
        for row in square.results ?? [] {
            let r=row.boundingBox
            if r.width<=0.19 && r.height<=0.27 && r.width*r.height<0.024 {results.append((r,"square"))}
        }
        return results
    }
    nonisolated static func patch(_ cg:CGImage,_ normalized:CGRect)->String? {
        let crop=CGRect(x:normalized.minX*CGFloat(cg.width),y:(1-normalized.maxY)*CGFloat(cg.height),width:normalized.width*CGFloat(cg.width),height:normalized.height*CGFloat(cg.height))
        guard let piece=cg.cropping(to:crop),let ctx=CGContext(data:nil,width:7,height:7,bitsPerComponent:8,bytesPerRow:28,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let bytes=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return nil}
        ctx.interpolationQuality = .high;ctx.draw(piece,in:.init(x:0,y:0,width:7,height:7))
        var colors=[UInt8]()
        for i in 0..<49 {for c in 0...2 {colors.append(bytes[i*4+c]>>5)}}
        return Data(colors).base64EncodedString()
    }
    static func sensitive(_ raw:String)->Bool {
        if AutoRedactor.containsSensitiveText(raw){return true}
        let patterns=[#"\b1[3-9][0-9](?:[ -]?[0-9]{4}){2}\b"#,#"(?:^|\D)\d{17}[\dxX](?:\D|$)"#,
                      #"(?i)(?:https?://|www\.|(?:微信|电话|昵称|手机|地址|姓名|联系人|账号|邮箱|QQ)\s*[:：])"#,
                      #"(?i)@[\p{L}0-9_.-]{2,}"#]
        return patterns.contains{raw.range(of:$0,options:.regularExpression) != nil}
    }
    func detect(_ image:CGImage,area:CGRect) async ->[Item] {
        async let extra=Task.detached(priority:.utility){Self.regions(image)}.value
        let lines=(try? await PageReader.recognize(image))?.lines ?? []
        let graphics=await extra
        var result=[Item]()
        func map(_ normalized:CGRect)->CGRect{
            CGRect(x:area.minX+area.width*normalized.minX,y:area.minY+area.height*normalized.minY,
                   width:area.width*normalized.width,height:area.height*normalized.height).intersection(area)
        }
        for line in lines {
            let r=map(line.boundingBox)
            let text=line.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty,!r.isEmpty else{continue}
            let token=text.lowercased().replacingOccurrences(of:" ",with:"")
            result.append(.init(frame:r,token:"text:"+token,sensitive:Self.sensitive(text)))
        }
        for (frame,type) in graphics {
            let r=map(frame)
            if r.isEmpty {continue}
            var token=type
            if type=="square"{
                let aligns=result.contains{item in item.token.hasPrefix("text:") && abs(item.frame.midY-r.midY)<r.height*1.6 && min(abs(item.frame.minX-r.maxX),abs(item.frame.maxX-r.minX))<r.width*1.7}
                guard aligns,!result.contains(where:{$0.sensitive && $0.frame.intersects(r)}) else{continue}
            }
            if type=="face" || type=="square" {token=type+":"+(Self.patch(image,frame) ?? UUID().uuidString)}
            result.append(.init(frame:r,token:token,sensitive:true))
        }
        return result
    }

    func scheduleUpdate(_ v:OverlayView) {
        schedule?.cancel()
        scanID=UUID()
        flash=false
        let work=DispatchWorkItem{[weak self,weak v] in
            guard let self,let v,v.markInput.mode == .privacy,v.markInput.privacy===self,!v.selectionRect.isEmpty else{return}
            self.start(v)
        }
        schedule=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35,execute:work)
    }
    func start(_ v:OverlayView,force:Bool=false){
        schedule?.cancel();schedule=nil
        if !force && processed && area==v.selectionRect && original===v.screenshotImage{return}
        scanID=UUID();processed=false;items=[];flash=false
        guard let cg=v.captureSelectedRegionRaw()?.loomCG else{message="无法读取当前图片";return}
        area=v.selectionRect;original=v.screenshotImage
        message="正在本地识别…"
        let ticket=scanID,region=v.selectionRect
        Task { [weak v,weak self] in
            guard let self else{return}
            var data=await self.detect(cg,area:region)
            guard let v,scanID==ticket,v.markInput.privacy===self,v.markInput.mode == .privacy,
                  v.selectionRect==region,original===v.screenshotImage else{return}
            var previous=v.annotations.compactMap(\.autoCover).filter{$0.source != nil}
            for i in data.indices{
                let r=data[i].frame
                if let index=previous.firstIndex(where:{mask in
                    guard let old=mask.source else{return false}
                    let shared=r.intersection(old)
                    return r == old || (!shared.isEmpty && shared.width*shared.height>0.8*max(r.width*r.height,old.width*old.height))
                }){
                    data[i].id=previous.remove(at:index).id
                }
            }
            items=data;processed=true
            if automatic{apply(v,records:items.filter(\.sensitive),obscure:true)}
            message=items.isEmpty ? "未找到目标 · ⌘ 拖动补充遮挡":"红色添加 · 绿色移除 · ⌘ 拖动补充 · 请逐处核对"
            flash=true;v.needsDisplay=true
            try? await Task.sleep(for:.milliseconds(1350))
            if scanID==ticket {flash=false;v.needsDisplay=true}
        }
    }
    private func all(_ v:OverlayView)->[Item]{
        var list=items
        var index=[UUID:Int]()
        for i in list.indices{index[list[i].id]=i}
        for a in v.annotations{
            guard let m=a.autoCover else{continue}
            if let i=index[m.id]{list[i].frame=a.boundingRect}
            else{list.append(Item(id:m.id,frame:a.boundingRect,token:m.id.uuidString,sensitive:false))}
        }
        return list.filter{$0.frame.intersects(v.selectionRect)}
    }
    func covered(_ v:OverlayView,_ item:Item)->Bool{
        v.annotations.contains{$0.autoCover?.id==item.id}
    }
    private func targets(_ p:CGPoint,in list:[Item])->[Item]{
        guard let selected=list.reversed().filter({$0.frame.insetBy(dx:-2,dy:-2).contains(p)}).min(by:{$0.frame.width*$0.frame.height<$1.frame.width*$1.frame.height}) else{return []}
        return sync ? list.filter{$0.token==selected.token}:[selected]
    }
    private func addMask(_ v:OverlayView,_ box:CGRect,meta:MaskMetadata)->Annotation? {
        guard !box.isNull,box.width>=1,box.height>=1 else{return nil}
        let a=Annotation(tool:.pixelate,startPoint:box.origin,endPoint:.init(x:box.maxX,y:box.maxY),
                         color:color.color.withAlphaComponent(1),strokeWidth:3)
        a.sourceImage=v.screenshotImage;a.sourceImageBounds=v.captureDrawRect
        a.censorMode=min(box.width,box.height)<=4 ? .solid:effect;a.autoCover=meta
        a.bakePixelate()
        if a.bakedBlurNSImage==nil{a.censorMode = .solid;a.bakePixelate()}
        return a
    }
    func apply(_ v:OverlayView,records:[Item],obscure:Bool) {
        guard !records.isEmpty else{return}
        var next=v.annotations
        if obscure {
            var known=Set(next.compactMap{$0.autoCover?.id})
            for target in records where known.insert(target.id).inserted {
                let box=target.frame.insetBy(dx:-pad,dy:-pad).intersection(v.selectionRect)
                if let mask=addMask(v,box,meta:.init(id:target.id,source:target.frame,adjusted:false,strength:strength)){next.append(mask)}
            }
        }else{
            let ids=Set(records.map(\.id))
            next.removeAll{a in a.autoCover.map{ids.contains($0.id)} ?? false}
        }
        if next.count != v.annotations.count {v.replaceMarks(next)}
    }
    func updateStyle(_ v:OverlayView,resize:Bool=false){
        var changed=false
        let next=v.annotations.map{a in
            guard var m=a.autoCover else{return a}
            var box=a.boundingRect
            if resize,!m.adjusted,let source=m.source{
                box=source.insetBy(dx:-pad,dy:-pad).intersection(v.selectionRect)
            }
            m.strength=strength
            guard let new=addMask(v,box,meta:m) else{return a}
            changed=true
            return new
        }
        if changed{v.replaceMarks(next)}
    }
    private struct Edge{
        let item:Item
        let dx:Int,dy:Int
        func frame(_ p:CGPoint,clip:CGRect)->CGRect{
            let r=item.frame
            let left=dx<0 ? min(p.x,r.maxX-1):r.minX
            let right=dx>0 ? max(p.x,r.minX+1):r.maxX
            let bottom=dy<0 ? min(p.y,r.maxY-1):r.minY
            let top=dy>0 ? max(p.y,r.minY+1):r.maxY
            return CGRect(x:left,y:bottom,width:right-left,height:top-bottom).intersection(clip)
        }
    }
    private func edge(_ p:CGPoint,in list:[Item])->Edge? {
        var best:Edge?,distance=CGFloat.greatestFiniteMagnitude
        for item in list.reversed(){
            let r=item.frame
            guard r.insetBy(dx:-4,dy:-4).contains(p) else{continue}
            let l=abs(p.x-r.minX),h=abs(p.x-r.maxX),b=abs(p.y-r.minY),t=abs(p.y-r.maxY)
            let dx=min(l,h)<=4 ? (l<h ? -1:1):0
            let dy=min(b,t)<=4 ? (b<t ? -1:1):0
            let d=min(l,h,b,t)
            if (dx != 0 || dy != 0) && d<distance {
                best=Edge(item:item,dx:dx,dy:dy);distance=d
            }
        }
        return best
    }
    func cursor(_ p:CGPoint,view:OverlayView)->NSCursor{
        let list=all(view)
        if let edge=edge(p,in:list){
            if edge.dx*edge.dy != 0 {
                if #available(macOS 15.0,*) {
                    return .frameResize(position:edge.dx*edge.dy>0 ? .topRight:.topLeft,directions:.all)
                }
                return .crosshair
            }
            return edge.dx==0 ? .resizeUpDown:.resizeLeftRight
        }
        return targets(p,in:list).isEmpty ? .crosshair:.pointingHand
    }
    private func manual(_ modifiers:NSEvent.ModifierFlags)->Bool{!modifiers.intersection([.control,.command]).isEmpty}
    private func dragged(_ start:CGPoint,_ end:CGPoint,_ v:OverlayView)->CGRect{
        CGRect(x:min(start.x,end.x),y:min(start.y,end.y),width:abs(end.x-start.x),height:abs(end.y-start.y)).intersection(v.selectionRect)
    }
    func mouseUp(_ v:OverlayView,start:CGPoint,end:CGPoint,modifiers:NSEvent.ModifierFlags){
        let list=all(v)
        if hypot(end.x-start.x,end.y-start.y)<4{
            let matches=targets(start,in:list)
            apply(v,records:matches,obscure:!matches.contains{covered(v,$0)})
            return
        }
        let frame=dragged(start,end,v)
        if manual(modifiers) {
            if let mask=addMask(v,frame,meta:.init(id:UUID(),source:nil,adjusted:true,strength:strength)){v.replaceMarks(v.annotations+[mask])}
        }else if let edge=edge(start,in:list){
            let idx=v.annotations.firstIndex{$0.autoCover?.id==edge.item.id}
            let existing=idx.flatMap{v.annotations[$0].autoCover}
            var meta=existing ?? MaskMetadata(id:edge.item.id,source:edge.item.frame,adjusted:true,strength:strength)
            meta.adjusted=true;meta.strength=strength
            guard let a=addMask(v,edge.frame(end,clip:v.selectionRect),meta:meta) else{return}
            var next=v.annotations
            if let idx{next[idx]=a}else{next.append(a)}
            v.replaceMarks(next)
        }else{
            let matches=list.filter{frame.intersects($0.frame)}
            apply(v,records:matches,obscure:!matches.allSatisfy{covered(v,$0)})
        }
    }
    func draw(_ v:OverlayView){
        let p=v.markInput.cursor ?? CGPoint(x:-20,y:-20)
        let list=all(v)
        func drawBox(_ box:CGRect,_ color:NSColor){
            let clipped=box.intersection(v.selectionRect)
            guard !clipped.isEmpty else{return}
            let a=v.canvasToView(clipped.origin),b=v.canvasToView(.init(x:clipped.maxX,y:clipped.maxY))
            let r=CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y))
            let path=NSBezierPath(roundedRect:r,xRadius:3,yRadius:3)
            color.withAlphaComponent(0.12).setFill();path.fill();color.setStroke();path.lineWidth=1.4;path.stroke()
        }
        if v.markInput.path.count>1,let start=v.markInput.path.first,let end=v.markInput.path.last,hypot(start.x-end.x,start.y-end.y)>=4{
            let box=dragged(start,end,v)
            if manual(held){drawBox(box,.systemRed);return}
            if let edge=edge(start,in:list){drawBox(edge.frame(end,clip:v.selectionRect),.systemRed);return}
            let matches=list.filter{box.intersects($0.frame)}
            let c:NSColor=matches.isEmpty ? .systemBlue:matches.allSatisfy{covered(v,$0)} ? .systemGreen:.systemRed
            for hit in matches{drawBox(hit.frame,c)}
            drawBox(box,c)
        }else{
            let matches=flash ? list:targets(p,in:list)
            let c:NSColor=flash ? .systemBlue:matches.contains{covered(v,$0)} ? .systemGreen:.systemRed
            for hit in matches{drawBox(hit.frame,c)}
        }
    }
}
